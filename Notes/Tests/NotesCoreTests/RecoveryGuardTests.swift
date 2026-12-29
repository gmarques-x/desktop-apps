import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@MainActor
@Suite("RecoveryGuard")
struct RecoveryGuardTests {
    private func makeTempWorkspace(
        maxSnapshotsPerPage: Int = 20,
        maxTrackedPages: Int = 200,
        maxDeletedPages: Int = 30,
        maxSnapshotBytes: Int = 2 * 1024 * 1024,
        maxAssetBytes: Int = 10 * 1024 * 1024,
        maxTotalSnapshotBytes: Int = 8 * 1024 * 1024
    ) throws -> (NotesWorkspaceStore, NotesLibraryStore, NotesHistoryStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesRecovery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let libDir = dir.appendingPathComponent("Notes", isDirectory: true)
        let stateURL = dir.appendingPathComponent("state.json")
        let library = NotesLibraryStore(rootURL: libDir)
        let stateStore = NotesStateStore(stateURL: stateURL)
        let historyStore = NotesHistoryStore(
            directoryURL: stateStore.historyDirectoryURL,
            forbiddenLibraryRootURL: libDir,
            maxSnapshotsPerPage: maxSnapshotsPerPage,
            maxTrackedPages: maxTrackedPages,
            maxDeletedPages: maxDeletedPages,
            maxSnapshotBytes: maxSnapshotBytes,
            maxAssetBytes: maxAssetBytes,
            maxTotalSnapshotBytes: maxTotalSnapshotBytes
        )
        let ws = NotesWorkspaceStore(
            library: library,
            stateStore: stateStore,
            enableWatcher: false,
            historyStore: historyStore
        )
        return (ws, library, historyStore, dir)
    }

    @Test("Deleting a single page aborts when an exclusive asset exceeds maxAssetBytes")
    func testDeleteSinglePageAbortsWhenExclusiveAssetExceedsLimit() throws {
        let (ws, library, _, dir) = try makeTempWorkspace(maxAssetBytes: 1024)
        defer { try? FileManager.default.removeItem(at: dir) }

        let book = try library.createBook(named: "Projects")
        let chapter = try library.createChapter(named: "Media", in: book.url)
        let assetsDir = chapter.url.appendingPathComponent(NotesLibraryStore.assetsFolderName, isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        let hugeAssetURL = assetsDir.appendingPathComponent("huge.png")
        try Data(repeating: 0xAB, count: 2048).write(to: hugeAssetURL)

        let page = try library.createPage(
            named: "Photo",
            in: chapter.url,
            initialContent: "![Huge](\(NotesLibraryStore.assetsFolderName)/huge.png)"
        )
        ws.reloadLibrary()
        ws.selectEntry(page)

        ws.deleteEntry(url: page.url)

        #expect(FileManager.default.fileExists(atPath: page.url.path))
        #expect(FileManager.default.fileExists(atPath: hugeAssetURL.path))
        #expect(ws.deletedPages.isEmpty)
        #expect(ws.alertErrorMessage != nil)
    }

    @Test("Deleting a single page or standalone diagram aborts when archive fails, while chapter delete keeps existing semantics")
    func testSingleItemArchiveFailureAbortsWhileChapterDeleteProceeds() throws {
        let (ws, library, _, dir) = try makeTempWorkspace(maxSnapshotBytes: 1024)
        defer { try? FileManager.default.removeItem(at: dir) }

        let book = try library.createBook(named: "Projects")
        let chapter = try library.createChapter(named: "Large", in: book.url)
        let oversizedText = String(repeating: "A", count: 2048)
        let page = try library.createPage(named: "BigNote", in: chapter.url, initialContent: oversizedText)
        let diagram = try library.createStandaloneDiagram(named: "BigDiagram", in: chapter.url)
        try Data(oversizedText.utf8).write(to: diagram.url, options: .atomic)
        ws.reloadLibrary()

        ws.deleteEntry(url: page.url)
        #expect(FileManager.default.fileExists(atPath: page.url.path))
        #expect(ws.alertErrorMessage != nil)

        ws.alertErrorMessage = nil
        ws.deleteEntry(url: diagram.url)
        #expect(FileManager.default.fileExists(atPath: diagram.url.path))
        #expect(ws.alertErrorMessage != nil)

        // Existing book/chapter delete semantics are preserved.
        ws.alertErrorMessage = nil
        ws.deleteEntry(url: chapter.url)
        #expect(!FileManager.default.fileExists(atPath: chapter.url.path))
    }

    @Test("recordDeletedPage rejects missing, unsafe, or symlink exclusive assets without leaking blobs")
    func testRecordDeletedPageRejectsInvalidAssets() throws {
        let (_, library, history, dir) = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }

        let book = try library.createBook(named: "Projects")
        let chapter = try library.createChapter(named: "Safety", in: book.url)
        let page = try library.createPage(named: "Doc", in: chapter.url, initialContent: "Body")
        let assetsDir = chapter.url.appendingPathComponent(NotesLibraryStore.assetsFolderName, isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        let validAsset = assetsDir.appendingPathComponent("ok.png")
        try Data([1, 2, 3, 4]).write(to: validAsset)
        let missingAsset = assetsDir.appendingPathComponent("missing.png")

        #expect(throws: NotesHistoryError.self) {
            try history.recordDeletedPage(
                url: page.url,
                title: page.title,
                bookName: book.name,
                chapterName: chapter.name,
                content: "Body",
                exclusiveAssets: [
                    ("\(NotesLibraryStore.assetsFolderName)/ok.png", validAsset),
                    ("\(NotesLibraryStore.assetsFolderName)/missing.png", missingAsset)
                ]
            )
        }

        #expect(throws: NotesHistoryError.self) {
            try history.recordDeletedPage(
                url: page.url,
                title: page.title,
                bookName: book.name,
                chapterName: chapter.name,
                content: "Body",
                exclusiveAssets: [("../outside.png", validAsset)]
            )
        }

        let outsideFile = dir.appendingPathComponent("secret.txt")
        try Data("secret".utf8).write(to: outsideFile)
        let symlinkAsset = assetsDir.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: symlinkAsset, withDestinationURL: outsideFile)

        #expect(throws: NotesHistoryError.self) {
            try history.recordDeletedPage(
                url: page.url,
                title: page.title,
                bookName: book.name,
                chapterName: chapter.name,
                content: "Body",
                exclusiveAssets: [("\(NotesLibraryStore.assetsFolderName)/link.png", symlinkAsset)]
            )
        }

        #expect(history.deletedPages().isEmpty)
        let leakedBlobs = (try? FileManager.default.contentsOfDirectory(atPath: history.deletedAssetsDirectoryURL.path)) ?? []
        #expect(leakedBlobs.isEmpty)
    }

    @Test("Delete blocks on external conflict and follows flushed title rename without stale path loss")
    func testDeleteBlockedOnConflictAndFlushesTitleRename() throws {
        let (ws, library, _, dir) = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }

        let book = try library.createBook(named: "Projects")
        let chapter = try library.createChapter(named: "Alpha", in: book.url)
        let page = try library.createPage(named: "Draft", in: chapter.url, initialContent: "v1")
        ws.reloadLibrary()
        ws.selectEntry(page)

        // External conflict must block deletion.
        ws.updateActiveDocument(MarkdownDocument(
            title: "Draft",
            blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Local unsaved")]))]
        ), coalesceKey: nil)
        try Data("External change".utf8).write(to: page.url, options: .atomic)
        ws.handleExternalFilesystemChange()
        #expect(ws.externalConflictDetected)

        ws.deleteEntry(url: page.url)
        #expect(FileManager.default.fileExists(atPath: page.url.path))
        #expect(ws.selectedEntry != nil)
        #expect(ws.deletedPages.isEmpty)

        // Resolve conflict, edit body, and commit a title rename during flush on delete.
        ws.dismissConflictKeepMine()
        #expect(!ws.externalConflictDetected)

        ws.updateActiveDocument(MarkdownDocument(
            title: "Draft",
            blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Final flushed body")]))]
        ), coalesceKey: nil)
        let preRenameURL = page.url
        ws.activePageCommitTitleAction = { [weak ws] in
            MainActor.assumeIsolated {
                ws?.renameEntry(url: preRenameURL, kind: .page, to: "Renamed")
            }
        }

        ws.deleteEntry(url: preRenameURL)
        ws.activePageCommitTitleAction = nil

        let renamedURL = chapter.url.appendingPathComponent("Renamed.md")
        #expect(!FileManager.default.fileExists(atPath: preRenameURL.path))
        #expect(!FileManager.default.fileExists(atPath: renamedURL.path))
        #expect(ws.selectedEntry == nil)
        let archived = try #require(ws.deletedPages.first)
        #expect(archived.title == "Renamed")
        #expect(archived.content.contains("Final flushed body"))
    }

    @Test("saveActivePageImmediately protects live edits and disk file when disk read fails")
    func testSaveActivePageProtectsLiveTextWhenDiskReadFails() throws {
        let (ws, library, _, dir) = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }

        let book = try library.createBook(named: "Projects")
        let chapter = try library.createChapter(named: "Notes", in: book.url)
        let page = try library.createPage(named: "Guard", in: chapter.url, initialContent: "Original")
        ws.reloadLibrary()
        ws.selectEntry(page)

        ws.updateActiveDocument(MarkdownDocument(
            title: "Guard",
            blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Live unsaved text")]))]
        ), coalesceKey: nil)

        // Replace disk file with invalid UTF-8 bytes so reading as UTF-8 fails while fileExists is true.
        let invalidUTF8 = Data([0xFF, 0xFE, 0xFD])
        try invalidUTF8.write(to: page.url, options: .atomic)

        ws.saveActivePageImmediately()

        #expect(ws.externalConflictDetected)
        #expect(ws.isPageDirty)
        #expect(ws.activeDocument?.blocks.first?.kind.plainText == "Live unsaved text")
        #expect(ws.alertErrorMessage != nil)
        #expect(try Data(contentsOf: page.url) == invalidUTF8)
    }

    @Test("restoreDeletedPage blocks symlink assets directory and avoids overwriting live page history")
    func testRestoreDeletedPageAssetSafetyAndNoStaleOverwrite() throws {
        let (ws, library, history, dir) = try makeTempWorkspace()
        defer { try? FileManager.default.removeItem(at: dir) }

        let book = try library.createBook(named: "Projects")
        let chapter = try library.createChapter(named: "Restore", in: book.url)
        let assetsDir = chapter.url.appendingPathComponent(NotesLibraryStore.assetsFolderName, isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        let assetURL = assetsDir.appendingPathComponent("diagram.png")
        let assetBytes = Data("png-bytes".utf8)
        try assetBytes.write(to: assetURL)
        let originalContent = "Old Spec\n\n![Diagram](\(NotesLibraryStore.assetsFolderName)/diagram.png)"
        let page = try library.createPage(
            named: "Spec",
            in: chapter.url,
            initialContent: originalContent
        )
        ws.reloadLibrary()
        ws.selectEntry(page)
        ws.deleteEntry(url: page.url)
        let deletedRecord = try #require(ws.deletedPages.first)
        let backedUpAsset = try #require(deletedRecord.assets.first)
        #expect(deletedRecord.assets.count == 1)
        #expect(backedUpAsset.originalRelativePath == "\(NotesLibraryStore.assetsFolderName)/diagram.png")
        #expect(history.loadBackedUpAssetData(for: backedUpAsset) == assetBytes)

        // Replace assets/ with a symlink pointing outside the library; restore must refuse.
        let outsideDir = dir.appendingPathComponent("OutsideAssets", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: assetsDir)
        try FileManager.default.createSymbolicLink(at: assetsDir, withDestinationURL: outsideDir)

        #expect(!ws.restoreDeletedPage(deletedRecord))
        #expect(ws.alertErrorMessage != nil)
        let escapedFiles = try FileManager.default.contentsOfDirectory(atPath: outsideDir.path)
        #expect(escapedFiles.isEmpty)

        // Restore real assets dir and create a new live Spec.md at the same path with its own snapshot.
        try FileManager.default.removeItem(at: assetsDir)
        let livePage = try library.createPage(named: "Spec", in: chapter.url, initialContent: "New live spec")
        try history.recordSnapshot(for: livePage.url, title: "Spec", content: "New live spec", reason: "Saved")
        ws.reloadLibrary()

        ws.alertErrorMessage = nil
        #expect(ws.restoreDeletedPage(deletedRecord))

        // Live Spec.md and its snapshot history must remain intact; restored page gets a unique name.
        #expect(try String(contentsOf: livePage.url, encoding: .utf8) == "New live spec")
        #expect(history.snapshots(for: livePage.url).contains(where: { $0.content == "New live spec" }))
        let restoredEntry = try #require(ws.selectedEntry)
        #expect(restoredEntry.url != livePage.url)
        #expect(restoredEntry.title.contains("Restored"))
        #expect(try String(contentsOf: restoredEntry.url, encoding: .utf8) == originalContent)
        #expect(FileManager.default.fileExists(atPath: assetURL.path))
        #expect(try Data(contentsOf: assetURL) == assetBytes)
    }

    @Test("Aggregate snapshot byte budget prunes oldest snapshots first across pages")
    func testAggregateSnapshotByteBudgetPrunesOldestFirst() throws {
        let (_, library, history, dir) = try makeTempWorkspace(
            maxSnapshotsPerPage: 20,
            maxTrackedPages: 200,
            maxSnapshotBytes: 2048,
            maxTotalSnapshotBytes: 2500
        )
        defer { try? FileManager.default.removeItem(at: dir) }

        let book = try library.createBook(named: "Projects")
        let chapter = try library.createChapter(named: "Budget", in: book.url)
        let pageA = try library.createPage(named: "PageA", in: chapter.url, initialContent: "")
        let pageB = try library.createPage(named: "PageB", in: chapter.url, initialContent: "")

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = t0.addingTimeInterval(10)
        let t2 = t0.addingTimeInterval(20)

        let snapA1 = String(repeating: "a", count: 1000)
        let snapB1 = String(repeating: "b", count: 1000)
        let snapA2 = String(repeating: "c", count: 1000)

        try history.recordSnapshot(for: pageA.url, title: "PageA", content: snapA1, createdAt: t0)
        try history.recordSnapshot(for: pageB.url, title: "PageB", content: snapB1, createdAt: t1)
        try history.recordSnapshot(for: pageA.url, title: "PageA", content: snapA2, createdAt: t2)

        let remainingA = history.snapshots(for: pageA.url)
        let remainingB = history.snapshots(for: pageB.url)
        let totalBytes = (remainingA + remainingB).reduce(0) { $0 + $1.content.utf8.count }

        #expect(totalBytes <= 2500)
        #expect(!remainingA.contains(where: { $0.content == snapA1 }))
        #expect(remainingB.contains(where: { $0.content == snapB1 }))
        #expect(remainingA.contains(where: { $0.content == snapA2 }))
    }
}
