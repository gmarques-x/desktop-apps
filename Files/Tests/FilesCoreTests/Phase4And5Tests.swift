import CoreGraphics
import Foundation
import Testing
@testable import FilesCore
@testable import FilesUI

private struct MockSpotlightProvider: SpotlightSearchProviding {
    let urls: [URL]
    func search(
        in rootURL: URL,
        criteria: FileSearchCriteria,
        includeHidden: Bool,
        maxResults: Int,
        cancellation: SearchCancellationToken
    ) -> [URL] {
        cancellation.isCancelled ? [] : Array(urls.prefix(maxResults))
    }
}

@Suite("Phase4InterfaceAndPhase5Workflows")
struct Phase4And5Tests {
    @Test("Phase 4: Smart breadcrumbs keep active location & parent visible and collapse intermediate ancestors")
    func smartBreadcrumbsKeepActiveAndParentVisible() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        let deep = URL(
            fileURLWithPath: "/Users/tester/Developer/clients/acme-corp/2026/frontend-app/src/components/navigation",
            isDirectory: true
        )
        let segments = BreadcrumbBuilder.segments(for: deep, homeDirectory: home, bootVolumeName: "Macintosh HD")
        #expect(segments.count == 9)

        let compact = BreadcrumbBuilder.compactDisplayItems(from: segments, availableWidth: 210, keepLeadingRoot: true)
        // Must end with parent ("components") and active ("navigation")
        #expect(compact.count >= 3)
        let lastTwo = compact.suffix(2)
        let titles: [String] = lastTwo.compactMap { item in
            if case let .segment(seg, _, _) = item { return seg.title }
            return nil
        }
        #expect(titles == ["components", "navigation"])

        let hasEllipsis = compact.contains { item in
            if case let .collapsedMenu(_, hidden) = item { return !hidden.isEmpty }
            return false
        }
        #expect(hasEllipsis == true)

        // Narrow quad pane width (130pt) with long names still retains [..., parent, active]
        let longDeep = URL(
            fileURLWithPath: "/Users/tester/Workspace/very-long-intermediate-folder/super-long-parent-directory-name/super-long-active-destination-folder",
            isDirectory: true
        )
        let longSegs = BreadcrumbBuilder.segments(for: longDeep, homeDirectory: home, bootVolumeName: "Macintosh HD")
        let narrowCompact = BreadcrumbBuilder.compactDisplayItems(from: longSegs, availableWidth: 130, keepLeadingRoot: false)
        let narrowTrailing: [String] = narrowCompact.suffix(2).compactMap { item in
            if case let .segment(seg, _, _) = item { return seg.title }
            return nil
        }
        #expect(narrowTrailing == ["super-long-parent-directory-name", "super-long-active-destination-folder"])
    }

    @Test("Phase 4: Split 1120x700 and Quad 780x480 layout geometry, columns, densities, sidebar customization, and inspector metadata")
    func interfaceGeometryColumnsDensitySidebarAndInspector() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase4-\(UUID().uuidString)", isDirectory: true)
        let nested = tempRoot.appendingPathComponent("Sub", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 1. Verify Split at 1120x700 (workspace area minus 220 sidebar, 40 topbar, 12 padding)
        let p1 = UUID()
        let p2 = UUID()
        let splitTree = SplitNode.leaf(paneID: p1).splitting(paneID: p1, axis: .horizontal, newPaneID: p2)
        let splitBounds = CGRect(x: 0, y: 0, width: 1120 - 220 - 12, height: 700 - 40 - 12)
        let splitLayout = SplitLayoutGeometry.compute(node: splitTree, in: splitBounds, gap: 6)
        let splitWidth1 = try #require(splitLayout.paneRects[p1]?.width)
        let splitWidth2 = try #require(splitLayout.paneRects[p2]?.width)
        #expect(splitWidth1 >= 430 && splitWidth2 >= 430)

        let defaultCols = PaneColumnLayout()
        let splitVisibleCols = defaultCols.effectiveVisibleColumns(forPaneWidth: Double(splitWidth1), isCompactQuad: false)
        #expect(splitVisibleCols.map(\.id) == [.name, .modifiedDate, .size])

        // 2. Verify Quad at 780x480 (with sidebar hidden and visible)
        let quad = SplitNode.quadLayout(existingPaneIDs: [p1, p2]).node
        let quadNoSidebarBounds = CGRect(x: 0, y: 0, width: 780 - 12, height: 480 - 40 - 12)
        let quadLayout = SplitLayoutGeometry.compute(node: quad, in: quadNoSidebarBounds, gap: 6)
        #expect(quadLayout.paneRects.count == 4)
        for rect in quadLayout.paneRects.values {
            #expect(rect.width >= 370)
            #expect(rect.height >= 200)
        }

        // Quad WITH 220 sidebar at 780x480 -> each pane is ~271pt wide -> compact quad prioritizes Name column exclusively
        let quadWithSidebarBounds = CGRect(x: 0, y: 0, width: 780 - 220 - 12, height: 480 - 40 - 12)
        let narrowQuadLayout = SplitLayoutGeometry.compute(node: quad, in: quadWithSidebarBounds, gap: 6)
        for rect in narrowQuadLayout.paneRects.values {
            #expect(rect.width >= 260)
            let cols = defaultCols.effectiveVisibleColumns(forPaneWidth: Double(rect.width), isCompactQuad: true)
            #expect(cols.map(\.id) == [.name])
        }

        // 3. Per-pane column reorder, resize, toggle, and reset
        var customCols = PaneColumnLayout()
        customCols.toggleColumn(.kind)
        customCols.toggleColumn(.permissions)
        customCols.setWidth(145, for: .kind)
        customCols.moveColumn(id: .size, before: .modifiedDate)
        #expect(customCols.columns.first(where: { $0.id == .kind })?.isVisible == true)
        #expect(customCols.columns.first(where: { $0.id == .kind })?.width == 145)
        let sizeIdx = try #require(customCols.columns.firstIndex(where: { $0.id == .size }))
        let modIdx = try #require(customCols.columns.firstIndex(where: { $0.id == .modifiedDate }))
        #expect(sizeIdx < modIdx)

        // 4. Row densities scale monotonically
        #expect(FileRowDensity.compact.rowHeight < FileRowDensity.standard.rowHeight)
        #expect(FileRowDensity.standard.rowHeight < FileRowDensity.comfortable.rowHeight)

        // 5. Inspector metadata, symlink destination, permissions, and async directory size
        let sampleCode = tempRoot.appendingPathComponent("hello.swift")
        try "let greeting = \"hi\"\n".write(to: sampleCode, atomically: true, encoding: .utf8)
        let nestedFile = nested.appendingPathComponent("payload.bin")
        try Data(repeating: 0x41, count: 1024).write(to: nestedFile)
        let sym = tempRoot.appendingPathComponent("hello-link")
        try fm.createSymbolicLink(at: sym, withDestinationURL: sampleCode)

        let codeMeta = try #require(FileInspectorService.loadMetadata(for: sampleCode))
        #expect(codeMeta.previewKind == .text)
        #expect(codeMeta.textSnippet?.contains("greeting") == true)
        #expect(codeMeta.permissions != nil)

        let symMeta = try #require(FileInspectorService.loadMetadata(for: sym))
        #expect(symMeta.isSymlink == true)
        #expect(symMeta.isBrokenSymlink == false)
        #expect(symMeta.symlinkTarget == sampleCode.path)

        let dirSize = try #require(FileInspectorService.computeDirectorySize(at: tempRoot))
        #expect(dirSize.totalBytes >= 1024)
        #expect(dirSize.itemCount >= 3)
    }

    @Test("Phase 5: Incremental search filters (extension, size, date, content, scope, Spotlight mock)")
    func incrementalSearchFiltersAndSpotlight() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase5Search-\(UUID().uuidString)", isDirectory: true)
        let sub = tempRoot.appendingPathComponent("Nested", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let topSwift = tempRoot.appendingPathComponent("App.swift")
        let subSwift = sub.appendingPathComponent("Engine.swift")
        let subMD = sub.appendingPathComponent("README.md")
        let bigFile = sub.appendingPathComponent("big.txt")

        try "struct App { let needle = \"magic-token\" }".write(to: topSwift, atomically: true, encoding: .utf8)
        try "func engine() { /* magic-token inside nested */ }".write(to: subSwift, atomically: true, encoding: .utf8)
        try "# Docs without token".write(to: subMD, atomically: true, encoding: .utf8)
        try String(repeating: "x", count: 8000).write(to: bigFile, atomically: true, encoding: .utf8)

        // Extension filter + recursive scope
        let extRes = FileSearchService.search(
            in: tempRoot,
            criteria: FileSearchCriteria(extensions: ["swift"], scope: .recursive)
        )
        #expect(Set(extRes.entries.map(\.name)) == ["App.swift", "Engine.swift"])

        // Current-folder scope excludes nested Engine.swift
        let currentOnly = FileSearchService.search(
            in: tempRoot,
            criteria: FileSearchCriteria(extensions: ["swift"], scope: .currentFolder)
        )
        #expect(currentOnly.entries.map(\.name) == ["App.swift"])

        // Content filter finds both swift files containing "magic-token"
        let contentRes = FileSearchService.search(
            in: tempRoot,
            criteria: FileSearchCriteria(contentQuery: "magic-token", scope: .recursive)
        )
        #expect(Set(contentRes.entries.map(\.name)) == ["App.swift", "Engine.swift"])

        // Size filter finds only big.txt (> 4000 bytes)
        let sizeRes = FileSearchService.search(
            in: tempRoot,
            criteria: FileSearchCriteria(minSizeBytes: 4000, scope: .recursive)
        )
        #expect(sizeRes.entries.map(\.name) == ["big.txt"])

        // Mock Spotlight provider integration
        let spotlightRes = FileSearchService.search(
            in: tempRoot,
            criteria: FileSearchCriteria(filenameQuery: "Engine", scope: .spotlight),
            spotlightProvider: MockSpotlightProvider(urls: [subSwift, subMD])
        )
        #expect(spotlightRes.entries.map(\.name) == ["Engine.swift"])

        // Date filter (old file vs recent file) with .last7Days and .custom range
        let oldDate = Date().addingTimeInterval(-60 * 60 * 24 * 45) // 45 days ago
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: subMD.path)

        let recentOnly = FileSearchService.search(
            in: tempRoot,
            criteria: FileSearchCriteria(datePreset: .last7Days, scope: .recursive)
        )
        #expect(recentOnly.entries.map(\.name).contains("App.swift"))
        #expect(!recentOnly.entries.map(\.name).contains("README.md"))

        let customOldRange = FileSearchService.search(
            in: tempRoot,
            criteria: FileSearchCriteria(
                datePreset: .custom,
                modifiedAfter: Date().addingTimeInterval(-60 * 60 * 24 * 60),
                modifiedBefore: Date().addingTimeInterval(-60 * 60 * 24 * 15),
                scope: .recursive
            )
        )
        #expect(customOldRange.entries.map(\.name) == ["README.md"])
    }

    @Test("Phase 5: Git status detection, safe archive create/extract + Zip-Slip guard, checksums, compare, relative path, and bulk permissions")
    func gitArchiveChecksumsCompareAndPermissions() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("FilesPhase5Tools-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 1. Git status indicators on an isolated temp repo
        let repoDir = tempRoot.appendingPathComponent("repo", isDirectory: true)
        let repoSrc = repoDir.appendingPathComponent("src", isDirectory: true)
        try fm.createDirectory(at: repoSrc, withIntermediateDirectories: true)

        func runGit(_ args: [String]) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["-C", repoDir.path] + args
            var env = ProcessInfo.processInfo.environment
            env["GIT_CONFIG_NOSYSTEM"] = "1"
            env["GIT_CONFIG_GLOBAL"] = "/dev/null"
            env["GIT_AUTHOR_NAME"] = "Test"
            env["GIT_AUTHOR_EMAIL"] = "test@example.com"
            env["GIT_COMMITTER_NAME"] = "Test"
            env["GIT_COMMITTER_EMAIL"] = "test@example.com"
            p.environment = env
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            #expect(p.terminationStatus == 0)
        }

        try runGit(["init", "-b", "main"])
        let committedFile = repoSrc.appendingPathComponent("main.swift")
        try "print(1)\n".write(to: committedFile, atomically: true, encoding: .utf8)
        try runGit(["add", "src/main.swift"])
        try runGit(["commit", "-m", "init"])
        try "print(2)\n".write(to: committedFile, atomically: true, encoding: .utf8) // modified
        let untrackedFile = repoDir.appendingPathComponent("new.txt")
        try "untracked".write(to: untrackedFile, atomically: true, encoding: .utf8)

        let gitSnap = try #require(GitStatusService.inspect(directory: repoDir))
        #expect(gitSnap.branchName == "main")
        #expect(gitSnap.status(for: committedFile) == .modified)
        #expect(gitSnap.status(for: repoSrc) == .modified) // propagated dirty folder
        #expect(gitSnap.status(for: untrackedFile) == .untracked)

        // 2. Safe Archive creation & extraction + Zip-Slip path traversal rejection
        let zipSource = tempRoot.appendingPathComponent("pack-me", isDirectory: true)
        try fm.createDirectory(at: zipSource, withIntermediateDirectories: true)
        try "packed content".write(to: zipSource.appendingPathComponent("item.txt"), atomically: true, encoding: .utf8)

        let zipURL = try ArchiveService.createZip(sources: [zipSource], in: tempRoot, archiveName: "bundle.zip")
        #expect(fm.fileExists(atPath: zipURL.path))

        let extractDest = tempRoot.appendingPathComponent("extracted-out", isDirectory: true)
        try fm.createDirectory(at: extractDest, withIntermediateDirectories: true)
        let extracted = try ArchiveService.extractArchive(at: zipURL, into: extractDest)
        #expect(fm.fileExists(atPath: extracted.appendingPathComponent("item.txt").path))

        #expect(throws: ArchiveError.unsafeArchivePath("../escape.txt")) {
            try ArchiveService.validateEntryPaths(["ok.txt", "../escape.txt"], destinationRoot: extractDest)
        }
        #expect(throws: ArchiveError.unsafeArchivePath("/etc/passwd")) {
            try ArchiveService.validateEntryPaths(["/etc/passwd"], destinationRoot: extractDest)
        }

        // Symlink escape detection inside extracted staging folder
        let badStage = tempRoot.appendingPathComponent("bad-stage", isDirectory: true)
        try fm.createDirectory(at: badStage, withIntermediateDirectories: true)
        let escapeLink = badStage.appendingPathComponent("escape")
        try fm.createSymbolicLink(atPath: escapeLink.path, withDestinationPath: "/etc/hosts")
        #expect(throws: ArchiveError.symlinkEscape("escape")) {
            try ArchiveService.validateExtractedSymlinks(in: badStage)
        }

        // End-to-end malicious tar archive with "../tar-slip.txt" path traversal is rejected before extraction
        let maliciousTar = tempRoot.appendingPathComponent("malicious.tar")
        try writeSingleEntryPOSIXTar(entryName: "../tar-slip.txt", content: Data("pwned".utf8), to: maliciousTar)
        let tarExtractDir = tempRoot.appendingPathComponent("tar-safe-out", isDirectory: true)
        try fm.createDirectory(at: tarExtractDir, withIntermediateDirectories: true)
        #expect(throws: ArchiveError.unsafeArchivePath("../tar-slip.txt")) {
            _ = try ArchiveService.extractArchive(at: maliciousTar, into: tarExtractDir)
        }
        #expect(!fm.fileExists(atPath: tempRoot.appendingPathComponent("tar-slip.txt").path))

        // 3. Checksums via CryptoKit (known vectors for "hello world\n")
        let hashFile = tempRoot.appendingPathComponent("hash.txt")
        try "hello world\n".write(to: hashFile, atomically: true, encoding: .utf8)
        let report = try ChecksumService.compute(for: hashFile)
        let expectedSHA256 = "a948904f2f0f479b8f8197694b30184b0d2ed1c1cd2a1ec0fb85d299a192a447"
        #expect(report.digests[.sha256] == expectedSHA256)
        #expect(report.matchingAlgorithm(for: expectedSHA256.uppercased()) == .sha256)
        #expect(report.matchingAlgorithm(for: "000000") == nil)

        // 4. Compare two files & two folders
        let leftFile = tempRoot.appendingPathComponent("left.txt")
        let rightFile = tempRoot.appendingPathComponent("right.txt")
        try "line 1\nline 2\nline 3\n".write(to: leftFile, atomically: true, encoding: .utf8)
        try "line 1\nline 2 modified\nline 3\nline 4\n".write(to: rightFile, atomically: true, encoding: .utf8)

        let fileCompare = try CompareService.compare(lhs: leftFile, rhs: rightFile)
        guard case let .files(fc) = fileCompare else {
            Issue.record("Expected file comparison")
            return
        }
        #expect(fc.areIdentical == false)
        #expect(fc.addedLineCount >= 2)
        #expect(fc.removedLineCount >= 1)

        let dirL = tempRoot.appendingPathComponent("DirL", isDirectory: true)
        let dirR = tempRoot.appendingPathComponent("DirR", isDirectory: true)
        try fm.createDirectory(at: dirL, withIntermediateDirectories: true)
        try fm.createDirectory(at: dirR, withIntermediateDirectories: true)
        try "same".write(to: dirL.appendingPathComponent("same.txt"), atomically: true, encoding: .utf8)
        try "same".write(to: dirR.appendingPathComponent("same.txt"), atomically: true, encoding: .utf8)
        try "L".write(to: dirL.appendingPathComponent("only-left.txt"), atomically: true, encoding: .utf8)
        try "R".write(to: dirR.appendingPathComponent("only-right.txt"), atomically: true, encoding: .utf8)
        try "v1".write(to: dirL.appendingPathComponent("diff.txt"), atomically: true, encoding: .utf8)
        try "v2".write(to: dirR.appendingPathComponent("diff.txt"), atomically: true, encoding: .utf8)

        let folderCompare = try CompareService.compare(lhs: dirL, rhs: dirR)
        guard case let .folders(dc) = folderCompare else {
            Issue.record("Expected folder comparison")
            return
        }
        #expect(dc.onlyInLeftCount == 1)
        #expect(dc.onlyInRightCount == 1)
        #expect(dc.differentCount == 1)
        #expect(dc.identicalCount == 1)

        // 5. Relative path helper
        #expect(FileTreeService.relativePath(of: committedFile, to: repoDir) == "src/main.swift")
        #expect(FileTreeService.relativePath(of: untrackedFile, to: repoSrc) == "../new.txt")

        // 6. Bulk Permissions review & apply
        let permTarget1 = tempRoot.appendingPathComponent("script1.sh")
        let permTarget2 = tempRoot.appendingPathComponent("script2.sh")
        try "#!/bin/sh\n".write(to: permTarget1, atomically: true, encoding: .utf8)
        try "#!/bin/sh\n".write(to: permTarget2, atomically: true, encoding: .utf8)
        let targetBits = try #require(POSIXPermissionBits(octalString: "755"))
        #expect(targetBits.symbolicString == "rwxr-xr-x")

        let reviewPlan = PermissionsService.buildReviewPlan(urls: [permTarget1, permTarget2], proposedBits: targetBits, recursive: false)
        #expect(reviewPlan.totalAffectedItems == 2)
        let permOutcome = PermissionsService.apply(plan: reviewPlan)
        #expect(permOutcome.succeededCount == 2)
        #expect(permOutcome.failedItems.isEmpty)
        #expect(PermissionsService.inspect(url: permTarget1)?.octalString == "755")
        #expect(PermissionsService.inspect(url: permTarget2)?.octalString == "755")

        // Top-level symlink is skipped safely by PermissionsService.apply so external target isn't chmodded
        let externalTarget = tempRoot.appendingPathComponent("external-target.txt")
        try "keep600".write(to: externalTarget, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: NSNumber(value: 0o600)], ofItemAtPath: externalTarget.path)
        let topSymlink = tempRoot.appendingPathComponent("sym-to-external")
        try fm.createSymbolicLink(at: topSymlink, withDestinationURL: externalTarget)
        let symPlan = PermissionsService.buildReviewPlan(urls: [topSymlink], proposedBits: targetBits, recursive: false)
        _ = PermissionsService.apply(plan: symPlan)
        #expect(PermissionsService.inspect(url: externalTarget)?.octalString == "600")

        // 7. Saved searches & collapsible/reordered sidebar persistence
        let stateStore = FilesStateStore(stateFileURL: tempRoot.appendingPathComponent("p5-state.json"))
        var persisted = FilesPersistedState.defaultState(homeDirectory: tempRoot, fileManager: fm)
        persisted.collapsedSidebarSections = [.cloudStorage]
        persisted.sidebarSectionOrder = [.system, .favorites, .cloudStorage, .networkShares, .savedSearches, .workspaces]
        persisted.saveSearch(SavedSearchItem(
            name: "Swift Files",
            criteria: FileSearchCriteria(extensions: ["swift"], scope: .recursive),
            pinnedRootPath: repoDir.path
        ))
        try stateStore.save(persisted)
        let reloaded = stateStore.load(homeDirectory: tempRoot, fileManager: fm)
        #expect(reloaded.collapsedSidebarSections == [.cloudStorage])
        #expect(reloaded.sidebarSectionOrder.first == .system)
        #expect(reloaded.savedSearches.map(\.name) == ["Swift Files"])
    }
}

private func writeSingleEntryPOSIXTar(entryName: String, content: Data, to url: URL) throws {
    var header = Data(repeating: 0, count: 512)
    func putString(_ str: String, at offset: Int, maxLen: Int) {
        let bytes = Array(str.utf8.prefix(maxLen))
        header.replaceSubrange(offset..<(offset + bytes.count), with: bytes)
    }
    putString(entryName, at: 0, maxLen: 100)
    putString("0000644\0", at: 100, maxLen: 8)
    putString("0000000\0", at: 108, maxLen: 8)
    putString("0000000\0", at: 116, maxLen: 8)
    putString(String(format: "%011o\0", content.count), at: 124, maxLen: 12)
    putString("00000000000\0", at: 136, maxLen: 12)
    // Checksum field filled with spaces while computing checksum
    header.replaceSubrange(148..<156, with: Array(repeating: UInt8(ascii: " "), count: 8))
    header[156] = UInt8(ascii: "0")
    putString("ustar\0", at: 257, maxLen: 6)
    putString("00", at: 263, maxLen: 2)

    let checksum = header.reduce(0) { $0 + Int($1) }
    putString(String(format: "%06o\0 ", checksum), at: 148, maxLen: 8)

    var archive = Data()
    archive.append(header)
    archive.append(content)
    let pad = (512 - (content.count % 512)) % 512
    if pad > 0 {
        archive.append(Data(repeating: 0, count: pad))
    }
    archive.append(Data(repeating: 0, count: 1024)) // end-of-archive zero blocks
    try archive.write(to: url, options: [.atomic])
}
