import EditorCore
import Foundation
import Testing
@testable import FilesCore
@testable import FilesUI

@Suite("Phase2FileOperationsAndPhase3Productivity")
struct Phase2And3Tests {
    @Test("Phase 2: Conflict resolution supports Skip, Keep Both, Replace, Cancel, Apply to All, and preserves retryable items")
    func transferConflictResolutionAndRetryableItems() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase2Conflicts-\(UUID().uuidString)", isDirectory: true)
        let src = tempRoot.appendingPathComponent("src", isDirectory: true)
        let dst = tempRoot.appendingPathComponent("dst", isDirectory: true)
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let s1 = src.appendingPathComponent("one.txt")
        let s2 = src.appendingPathComponent("two.txt")
        let d1 = dst.appendingPathComponent("one.txt")
        let d2 = dst.appendingPathComponent("two.txt")
        try "NEW-1".write(to: s1, atomically: true, encoding: .utf8)
        try "NEW-2".write(to: s2, atomically: true, encoding: .utf8)
        try "OLD-1".write(to: d1, atomically: true, encoding: .utf8)
        try "OLD-2".write(to: d2, atomically: true, encoding: .utf8)

        // 1. Skip + Apply to All prompts once and leaves both destination files untouched
        final class Counter: @unchecked Sendable { var value = 0 }
        let skipPrompts = Counter()
        let skipRes = await FileOperationEngine.executeTransfer(
            kind: .copy,
            sources: [s1, s2],
            to: dst,
            resolveConflict: { _ in
                skipPrompts.value += 1
                return FileConflictDecision(resolution: .skip, applyToAll: true)
            }
        )
        #expect(skipPrompts.value == 1)
        #expect(skipRes.skippedCount == 2)
        #expect(try String(contentsOf: d1, encoding: .utf8) == "OLD-1")
        #expect(try String(contentsOf: d2, encoding: .utf8) == "OLD-2")

        // 2. Keep Both + Apply to All creates unique copies alongside originals
        let keepRes = await FileOperationEngine.executeTransfer(
            kind: .copy,
            sources: [s1, s2],
            to: dst,
            resolveConflict: { _ in
                FileConflictDecision(resolution: .keepBoth, applyToAll: true)
            }
        )
        #expect(keepRes.succeededCount == 2)
        #expect(fm.fileExists(atPath: dst.appendingPathComponent("one 2.txt").path))
        #expect(fm.fileExists(atPath: dst.appendingPathComponent("two 2.txt").path))
        #expect(try String(contentsOf: d1, encoding: .utf8) == "OLD-1")

        // 3. Replace atomically overwrites existing files with incoming content
        let replaceRes = await FileOperationEngine.executeTransfer(
            kind: .copy,
            sources: [s1],
            to: dst,
            resolveConflict: { _ in
                FileConflictDecision(resolution: .replace, applyToAll: false)
            }
        )
        #expect(replaceRes.succeededCount == 1)
        #expect(try String(contentsOf: d1, encoding: .utf8) == "NEW-1")

        // 4. Cancel stops remaining items and preserves retryableSourceURLs
        let cancelRes = await FileOperationEngine.executeTransfer(
            kind: .copy,
            sources: [s1, s2],
            to: dst,
            resolveConflict: { _ in
                FileConflictDecision(resolution: .cancel, applyToAll: false)
            }
        )
        #expect(cancelRes.wasCancelled == true)
        #expect(cancelRes.retryableSourceURLs.count == 2)

        // 5. Chunked progress copy reports bytes & speed and cancellation cleans up incomplete target
        let largeSrc = src.appendingPathComponent("large.bin")
        try Data(repeating: 0x5A, count: 1_200_000).write(to: largeSrc)
        final class ProgressTracker: @unchecked Sendable {
            let lock = NSLock()
            var maxBytes: Int64 = 0
            func record(_ p: FileTransferProgress) {
                lock.lock()
                maxBytes = max(maxBytes, p.completedBytes)
                lock.unlock()
            }
        }
        let tracker = ProgressTracker()
        let copyDst = tempRoot.appendingPathComponent("progress-dst", isDirectory: true)
        try fm.createDirectory(at: copyDst, withIntermediateDirectories: true)
        let copyRes = await FileOperationEngine.executeTransfer(
            kind: .copy,
            sources: [largeSrc],
            to: copyDst,
            resolveConflict: { _ in FileConflictDecision(resolution: .keepBoth) },
            onProgress: { tracker.record($0) }
        )
        #expect(copyRes.succeededCount == 1)
        #expect(tracker.maxBytes == 1_200_000)

        let cancelToken = SearchCancellationToken()
        let cancelDst = tempRoot.appendingPathComponent("cancel-dst", isDirectory: true)
        try fm.createDirectory(at: cancelDst, withIntermediateDirectories: true)
        let midCancelRes = await FileOperationEngine.executeTransfer(
            kind: .copy,
            sources: [largeSrc],
            to: cancelDst,
            cancellation: cancelToken,
            resolveConflict: { _ in FileConflictDecision(resolution: .skip) },
            onProgress: { p in
                if p.completedBytes > 0 { cancelToken.cancel() }
            }
        )
        #expect(midCancelRes.wasCancelled == true)
        #expect(!fm.fileExists(atPath: cancelDst.appendingPathComponent("large.bin").path))
    }

    @Test("Phase 2: Undo and Redo cover move, rename, batch rename, duplicate, createFolder, symlink, trash, and conflict safety")
    func undoRedoCoverageAndConflictSafety() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase2Undo-\(UUID().uuidString)", isDirectory: true)
        let folderA = tempRoot.appendingPathComponent("A", isDirectory: true)
        let folderB = tempRoot.appendingPathComponent("B", isDirectory: true)
        let isolatedTrash = IsolatedTrashHandler(trashDirectory: tempRoot.appendingPathComponent("Trash", isDirectory: true))
        try fm.createDirectory(at: folderA, withIntermediateDirectories: true)
        try fm.createDirectory(at: folderB, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let stack = FileUndoStack()

        // 1. Create folder -> Undo removes -> Redo recreates
        let createdDir = try FileTreeService.createFolder(in: folderA, name: "NewDir")
        stack.record(.createFolder(url: createdDir))
        _ = try stack.undo(trashHandler: isolatedTrash)
        #expect(!fm.fileExists(atPath: createdDir.path))
        _ = try stack.redo(trashHandler: isolatedTrash)
        #expect(fm.fileExists(atPath: createdDir.path))

        // Non-empty folder refuses undo safely
        try "guard".write(to: createdDir.appendingPathComponent("keep.txt"), atomically: true, encoding: .utf8)
        #expect(throws: FileUndoError.folderNotEmpty("NewDir")) {
            try stack.undo(trashHandler: isolatedTrash)
        }

        // 2. Rename -> Undo -> Redo
        let origFile = folderA.appendingPathComponent("orig.txt")
        try "data".write(to: origFile, atomically: true, encoding: .utf8)
        let renamedFile = try FileTreeService.renameItem(at: origFile, to: "renamed.txt")
        stack.record(.rename(pairs: [UndoMovePair(originalURL: origFile, currentURL: renamedFile)]))
        _ = try stack.undo(trashHandler: isolatedTrash)
        #expect(fm.fileExists(atPath: origFile.path))
        #expect(!fm.fileExists(atPath: renamedFile.path))
        _ = try stack.redo(trashHandler: isolatedTrash)
        #expect(fm.fileExists(atPath: renamedFile.path))

        // Safe conflict check on Undo: create a new file at origFile -> Undo must NOT overwrite it
        try "newer-user-file".write(to: origFile, atomically: true, encoding: .utf8)
        #expect(throws: FileUndoError.destinationConflict("orig.txt")) {
            try stack.undo(trashHandler: isolatedTrash)
        }
        #expect(try String(contentsOf: origFile, encoding: .utf8) == "newer-user-file")

        // 3. Move -> Undo -> Redo
        let movedURL = folderB.appendingPathComponent("renamed.txt")
        try fm.moveItem(at: renamedFile, to: movedURL)
        stack.record(.move(pairs: [UndoMovePair(originalURL: renamedFile, currentURL: movedURL)]))
        _ = try stack.undo(trashHandler: isolatedTrash)
        #expect(fm.fileExists(atPath: renamedFile.path))
        _ = try stack.redo(trashHandler: isolatedTrash)
        #expect(fm.fileExists(atPath: movedURL.path))

        // 4. Duplicate -> Undo trashes copy -> Redo restores copy
        let dupes = try FileTreeService.duplicateItems([movedURL])
        stack.record(.duplicate(createdURLs: dupes))
        #expect(fm.fileExists(atPath: dupes[0].path))
        _ = try stack.undo(trashHandler: isolatedTrash)
        #expect(!fm.fileExists(atPath: dupes[0].path))
        _ = try stack.redo(trashHandler: isolatedTrash)
        #expect(fm.fileExists(atPath: dupes[0].path))

        // 5. Trash -> Undo restores from isolated trash -> Redo re-trashes
        let trashRes = FileOperationEngine.executeTrash(sources: [movedURL], trashHandler: isolatedTrash)
        let trashUndo = try #require(trashRes.undoRecord)
        stack.record(trashUndo)
        #expect(!fm.fileExists(atPath: movedURL.path))
        _ = try stack.undo(trashHandler: isolatedTrash)
        #expect(fm.fileExists(atPath: movedURL.path))
        _ = try stack.redo(trashHandler: isolatedTrash)
        #expect(!fm.fileExists(atPath: movedURL.path))

        // 6. Symlink -> Undo removes -> Redo recreates
        let linkURL = try FileTreeService.createSymbolicLink(to: origFile, in: folderB, name: "orig-link", useRelativeTarget: true)
        let linkTarget = try fm.destinationOfSymbolicLink(atPath: linkURL.path)
        stack.record(.createSymlink(url: linkURL, targetPath: linkTarget))
        _ = try stack.undo(trashHandler: isolatedTrash)
        #expect((try? fm.destinationOfSymbolicLink(atPath: linkURL.path)) == nil)
        _ = try stack.redo(trashHandler: isolatedTrash)
        #expect((try? fm.destinationOfSymbolicLink(atPath: linkURL.path)) == linkTarget)
    }

    @Test("Phase 2: Batch rename detects conflicts & invalid names and handles cyclic/chained renames with Undo")
    func batchRenamePreviewValidationAndCyclicExecution() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase2BatchRename-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let f1 = tempRoot.appendingPathComponent("photo_1.jpg")
        let f2 = tempRoot.appendingPathComponent("photo_2.jpg")
        let existing = tempRoot.appendingPathComponent("photo_3.jpg")
        try "1".write(to: f1, atomically: true, encoding: .utf8)
        try "2".write(to: f2, atomically: true, encoding: .utf8)
        try "3".write(to: existing, atomically: true, encoding: .utf8)

        // Conflict with existing sibling detected
        let conflictPlan = BatchRenameService.preview(
            urls: [f1, f2],
            mode: .formatNumbering(baseName: "photo", startIndex: 2, zeroPadding: 1, separator: "_", position: .afterBaseName)
        )
        #expect(conflictPlan.hasErrors == true)
        #expect(conflictPlan.canApply == false)
        #expect(conflictPlan.rows[1].error == .conflictsWithExisting("photo_3.jpg"))

        // Invalid name detected ("/" in replacement)
        let invalidPlan = BatchRenameService.preview(
            urls: [f1],
            mode: .addText(text: "bad/", position: .prefix)
        )
        #expect(invalidPlan.hasErrors == true)

        // Valid numbering + execution + undo
        let validPlan = BatchRenameService.preview(
            urls: [f1, f2],
            mode: .formatNumbering(baseName: "trip", startIndex: 1, zeroPadding: 2, separator: "-", position: .afterBaseName)
        )
        #expect(validPlan.canApply == true)
        #expect(validPlan.rows.map(\.proposedName) == ["trip-01.jpg", "trip-02.jpg"])

        let exec = try BatchRenameService.execute(plan: validPlan)
        #expect(fm.fileExists(atPath: tempRoot.appendingPathComponent("trip-01.jpg").path))
        #expect(fm.fileExists(atPath: tempRoot.appendingPathComponent("trip-02.jpg").path))

        // Cyclic swap via safe batch move (trip-01 <-> trip-02)
        let t1 = tempRoot.appendingPathComponent("trip-01.jpg")
        let t2 = tempRoot.appendingPathComponent("trip-02.jpg")
        try FileUndoStack.executeSafeBatchMove([(from: t1, to: t2), (from: t2, to: t1)])
        #expect(try String(contentsOf: t1, encoding: .utf8) == "2")
        #expect(try String(contentsOf: t2, encoding: .utf8) == "1")

        // Undo original batch rename (after restoring swap)
        try FileUndoStack.executeSafeBatchMove([(from: t1, to: t2), (from: t2, to: t1)])
        let stack = FileUndoStack()
        stack.record(exec.undoOperation)
        _ = try stack.undo()
        #expect(fm.fileExists(atPath: f1.path))
        #expect(fm.fileExists(atPath: f2.path))
    }

    @MainActor
    @Test("Phase 3: Session restore, named workspaces, missing volume diagnosis, and Command Palette")
    func sessionRestoreNamedWorkspacesMissingVolumeAndCommandPalette() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase3-\(UUID().uuidString)", isDirectory: true)
        let dirLeft = tempRoot.appendingPathComponent("Left", isDirectory: true)
        let dirRight = tempRoot.appendingPathComponent("Right", isDirectory: true)
        let subLeft = dirLeft.appendingPathComponent("Sub", isDirectory: true)
        try fm.createDirectory(at: subLeft, withIntermediateDirectories: true)
        try fm.createDirectory(at: dirRight, withIntermediateDirectories: true)
        try "hello".write(to: dirLeft.appendingPathComponent("readme.md"), atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: tempRoot) }

        let stateURL = tempRoot.appendingPathComponent("state.json")
        let editorStateURL = tempRoot.appendingPathComponent("ed-state.json")
        let creds = InMemoryNetworkCredentialStore()
        let trash = IsolatedTrashHandler(trashDirectory: tempRoot.appendingPathComponent("trash", isDirectory: true))

        // Build custom multi-pane session with distinct per-pane sort, hidden files, columns, and split ratio
        let store1 = WorkspaceStore(
            initialLocation: dirLeft,
            stateStore: FilesStateStore(stateFileURL: stateURL),
            editorStateStore: EditorStateStore(stateFileURL: editorStateURL),
            credentialStore: creds,
            trashHandler: trash
        )
        store1.activePane.showHiddenFiles = true
        store1.activePane.setSort(key: .modifiedDate)
        store1.activePane.toggleColumn(.permissions)
        store1.activePane.activeTab.expandedPaths.insert(FileEntry.standardize(subLeft).path)

        store1.splitActivePane(axis: .horizontal, location: .directory(dirRight))
        store1.activePane.showHiddenFiles = false
        store1.activePane.setSort(key: .size)
        if case let .split(splitID, _, _, _, _) = store1.rootNode {
            store1.rootNode = store1.rootNode.updatingRatio(splitID: splitID, ratio: 0.35)
        }

        // Save named workspace & persist session
        store1.saveCurrentNamedWorkspace(name: "Split Work")
        store1.persistCurrentSessionNow()
        let expectedPaneCount = store1.panes.count
        store1.shutdown()

        // Restore into brand-new WorkspaceStore with restoreLastSession = true
        let store2 = WorkspaceStore(
            initialLocation: nil,
            stateStore: FilesStateStore(stateFileURL: stateURL),
            editorStateStore: EditorStateStore(stateFileURL: editorStateURL),
            credentialStore: creds,
            trashHandler: trash,
            restoreLastSession: true
        )
        defer { store2.shutdown() }

        #expect(store2.panes.count == expectedPaneCount)
        #expect(store2.panes[0].showHiddenFiles == true)
        #expect(store2.panes[0].sortKey == .modifiedDate)
        #expect(store2.panes[0].columnLayout.columns.first(where: { $0.id == .permissions })?.isVisible == true)
        #expect(store2.panes[1].showHiddenFiles == false)
        #expect(store2.panes[1].sortKey == .size)
        if case let .split(_, _, ratio, _, _) = store2.rootNode {
            #expect(abs(ratio - 0.35) < 0.001)
        } else {
            Issue.record("Expected restored split node")
        }

        // Named workspace round-trip
        let savedWS = try #require(store2.sessionCoordinator.namedWorkspaces.first(where: { $0.name == "Split Work" }))
        store2.closePane(id: store2.panes[1].id)
        #expect(store2.panes.count == 1)
        store2.loadNamedWorkspace(id: savedWS.id)
        #expect(store2.panes.count == 2)

        // Missing volume diagnosis
        let missingVol = MissingLocationInfo.diagnose(url: URL(fileURLWithPath: "/Volumes/UnmountedDrive-XYZ/Media"))
        #expect(missingVol?.reason == .missingVolume(volumeName: "UnmountedDrive-XYZ"))
        #expect(missingVol?.fallbackAncestorURL?.path == "/Volumes")

        // Command Palette indexes open tabs, favorites, workspaces, and actions and executes jump cleanly
        store2.openCommandPalette()
        #expect(store2.commandPalette.isPresented == true)
        store2.commandPalette.query = "Split Work"
        #expect(store2.commandPalette.filteredItems.contains(where: { $0.title == "Split Work" && $0.category == .workspace }))
        store2.commandPalette.query = "Inspector"
        let inspectorItem = try #require(store2.commandPalette.filteredItems.first(where: { $0.title.contains("Inspector") }))
        let wasVisible = store2.inspectorVisible
        store2.executeCommandPaletteItem(inspectorItem)
        #expect(store2.commandPalette.isPresented == false)
        #expect(store2.inspectorVisible != wasVisible)

        // Command Palette direct path jump resolves existing directory paths directly
        store2.openCommandPalette()
        store2.commandPalette.query = dirRight.path
        let pathJump = try #require(store2.commandPalette.filteredItems.first(where: { $0.id.hasPrefix("direct-path.") }))
        #expect(pathJump.target == .navigateDirectory(FileEntry.standardize(dirRight)))
        store2.commandPalette.close()

        // Rename named workspace persists cleanly
        store2.sessionCoordinator.renameNamedWorkspace(id: savedWS.id, to: "Renamed Split")
        let reloadedAfterRename = FilesStateStore(stateFileURL: stateURL).load()
        #expect(reloadedAfterRename.namedWorkspaces.contains(where: { $0.id == savedWS.id && $0.name == "Renamed Split" }))

        // Cross-pane compare resolves 1 selected item in pane 0 + 1 selected item in pane 1
        let leftFile = dirLeft.appendingPathComponent("readme.md")
        let rightFile = dirRight.appendingPathComponent("other.md")
        try "right".write(to: rightFile, atomically: true, encoding: .utf8)
        let tab0 = store2.panes[0].activeTab
        let tab1 = store2.panes[1].activeTab
        tab0.visibleRows = [VisibleTreeRow(entry: FileEntry(url: leftFile, name: "readme.md", isDirectory: false), depth: 0, isExpanded: false, isLoading: false, ancestorHasMoreSiblings: [])]
        tab1.visibleRows = [VisibleTreeRow(entry: FileEntry(url: rightFile, name: "other.md", isDirectory: false), depth: 0, isExpanded: false, isLoading: false, ancestorHasMoreSiblings: [])]
        tab0.isTransitioning = false
        tab1.isTransitioning = false
        tab0.select(id: FileEntry.standardize(leftFile).path, extending: false, range: false)
        tab1.select(id: FileEntry.standardize(rightFile).path, extending: false, range: false)
        let pair = try #require(store2.comparableSelectedPair())
        #expect(Set([pair.0.path, pair.1.path]) == Set([FileEntry.standardize(leftFile).path, FileEntry.standardize(rightFile).path]))
    }

    @MainActor
    @Test("Phase 2b: Directory Replace, Copy undo title, partial failure recovery, retryable items, and cached batch rename")
    func directoryReplaceCopyUndoTitlePartialFailureRetryAndCachedRename() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase2Extra-\(UUID().uuidString)", isDirectory: true)
        let src = tempRoot.appendingPathComponent("src", isDirectory: true)
        let dst = tempRoot.appendingPathComponent("dst", isDirectory: true)
        let trashDir = tempRoot.appendingPathComponent("trash", isDirectory: true)
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 1. Replace an existing directory safely via FileOperationEngine
        let srcFolder = src.appendingPathComponent("Assets", isDirectory: true)
        let dstFolder = dst.appendingPathComponent("Assets", isDirectory: true)
        try fm.createDirectory(at: srcFolder, withIntermediateDirectories: true)
        try fm.createDirectory(at: dstFolder, withIntermediateDirectories: true)
        try "NEW".write(to: srcFolder.appendingPathComponent("new.txt"), atomically: true, encoding: .utf8)
        try "OLD".write(to: dstFolder.appendingPathComponent("old.txt"), atomically: true, encoding: .utf8)

        let replaceDirRes = await FileOperationEngine.executeTransfer(
            kind: .copy,
            sources: [srcFolder],
            to: dst,
            resolveConflict: { _ in FileConflictDecision(resolution: .replace) }
        )
        #expect(replaceDirRes.succeededCount == 1)
        #expect(fm.fileExists(atPath: dstFolder.appendingPathComponent("new.txt").path))
        #expect(!fm.fileExists(atPath: dstFolder.appendingPathComponent("old.txt").path))
        // Copy operation records distinct "Copy ..." undo title
        #expect(replaceDirRes.undoRecord?.actionTitle.hasPrefix("Copy ") == true)

        // 2. Partial failure recovery + retryFailedItems through FileOperationsCoordinator
        let okFile = src.appendingPathComponent("ok.txt")
        let lockedFile = src.appendingPathComponent("locked.txt")
        try "ok".write(to: okFile, atomically: true, encoding: .utf8)
        try "locked".write(to: lockedFile, atomically: true, encoding: .utf8)

        var failedPaths: Set<String> = [FileEntry.standardize(lockedFile).path]
        final class MutableTrashHandler: TrashHandling, @unchecked Sendable {
            let trashDir: URL
            private let lock = NSLock()
            private var failSet: Set<String>
            init(trashDir: URL, failSet: Set<String>) {
                self.trashDir = trashDir
                self.failSet = failSet
            }
            func allow(_ path: String) {
                lock.lock()
                failSet.remove(path)
                lock.unlock()
            }
            func trashItem(at url: URL) throws -> URL? {
                let std = FileEntry.standardize(url)
                lock.lock()
                let shouldFail = failSet.contains(std.path)
                lock.unlock()
                if shouldFail {
                    throw FileOperationError.operationFailed("Transient failure for \(std.lastPathComponent)")
                }
                return try IsolatedTrashHandler(trashDirectory: trashDir).trashItem(at: std)
            }
            func emptyTrash() throws { try IsolatedTrashHandler(trashDirectory: trashDir).emptyTrash() }
            func trashItemCount() -> Int { IsolatedTrashHandler(trashDirectory: trashDir).trashItemCount() }
        }

        let trash = MutableTrashHandler(trashDir: trashDir, failSet: failedPaths)
        let coords = FileOperationsCoordinator(trashHandler: trash)
        let partialTask = coords.runTrash([okFile, lockedFile])
        let partialRes = await partialTask.value
        #expect(partialRes.succeededCount == 1)
        #expect(partialRes.failedOutcomes.count == 1)
        #expect(partialRes.retryableSourceURLs == [FileEntry.standardize(lockedFile)])
        #expect(coords.hasRecentIssues == true)

        let jobID = try #require(coords.jobs.first?.id)
        #expect(coords.jobs.first?.state == .completedWithIssues)

        // Allow lockedFile and retry ONLY retryable items
        trash.allow(FileEntry.standardize(lockedFile).path)
        failedPaths.removeAll()
        coords.retryFailedItems(forJobID: jobID)
        let deadline = Date().addingTimeInterval(3.0)
        while Date() < deadline && fm.fileExists(atPath: lockedFile.path) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(!fm.fileExists(atPath: lockedFile.path))

        // 3. Cached sibling snapshot in BatchRenameService detects existing conflict without live stat calls
        let r1 = src.appendingPathComponent("alpha.txt")
        let r2 = src.appendingPathComponent("beta.txt")
        try "1".write(to: r1, atomically: true, encoding: .utf8)
        try "2".write(to: r2, atomically: true, encoding: .utf8)
        let cached = BatchRenameService.snapshotExistingSiblings(for: [r1])
        let cachedPlan = BatchRenameService.preview(
            urls: [r1],
            mode: .findReplace(find: "alpha", replace: "beta", isRegex: false, caseSensitive: false, stemOnly: true),
            existingSiblingsByParent: cached
        )
        #expect(cachedPlan.hasErrors == true)
        #expect(cachedPlan.rows[0].error == .conflictsWithExisting("beta.txt"))
    }
}
