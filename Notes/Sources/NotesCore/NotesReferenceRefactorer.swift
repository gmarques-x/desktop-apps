import Foundation

/// Automatically updates `.diagram.json` `linkedNotePath` references and Markdown `[[wiki-links]]`
/// across a library whenever a page, chapter, or book is renamed or moved.
public enum NotesReferenceRefactorer {
    // MARK: - Public Entry Points

    public static func refactorAfterPageChange(
        oldURL: URL,
        newURL: URL,
        libraryRoot: URL,
        fileManager: FileManager = .default
    ) {
        let stdRoot = libraryRoot.standardizedFileURL
        guard let oldComps = relativeComponents(for: oldURL, root: stdRoot), oldComps.count == 3,
              let newComps = relativeComponents(for: newURL, root: stdRoot), newComps.count == 3 else {
            return
        }
        let oldBook = oldComps[0]
        let oldChapter = oldComps[1]
        let oldFile = oldComps[2]
        let newBook = newComps[0]
        let newChapter = newComps[1]
        let newFile = newComps[2]

        guard oldFile.lowercased().hasSuffix(".md"), newFile.lowercased().hasSuffix(".md") else {
            return
        }

        let oldRelPath = "\(oldBook)/\(oldChapter)/\(oldFile)"
        let newRelPath = "\(newBook)/\(newChapter)/\(newFile)"
        guard oldRelPath != newRelPath else { return }

        rewriteDiagramLinkedNotePaths(in: stdRoot, fileManager: fileManager) { current in
            current == oldRelPath ? newRelPath : nil
        }

        let oldTitle = String(oldFile.dropLast(3))
        let newTitle = String(newFile.dropLast(3))
        let otherSharesOldTitle = existsAnotherMarkdownPage(
            titled: oldTitle,
            excluding: newURL,
            in: stdRoot,
            fileManager: fileManager
        )
        let rewriteBare = (oldTitle.compare(newTitle, options: .caseInsensitive) != .orderedSame) && !otherSharesOldTitle

        rewriteMarkdownFiles(in: stdRoot, fileManager: fileManager) { content in
            rewriteWikiLinks(
                in: content,
                oldTitle: oldTitle,
                newTitle: newTitle,
                oldChapter: oldChapter,
                newChapter: newChapter,
                oldBook: oldBook,
                newBook: newBook,
                rewriteBareTitle: rewriteBare
            )
        }
    }

    public static func refactorAfterChapterChange(
        oldURL: URL,
        newURL: URL,
        libraryRoot: URL,
        fileManager: FileManager = .default
    ) {
        let stdRoot = libraryRoot.standardizedFileURL
        guard let oldComps = relativeComponents(for: oldURL, root: stdRoot), oldComps.count == 2,
              let newComps = relativeComponents(for: newURL, root: stdRoot), newComps.count == 2 else {
            return
        }
        let oldBook = oldComps[0]
        let oldChapter = oldComps[1]
        let newBook = newComps[0]
        let newChapter = newComps[1]

        let oldPrefix = "\(oldBook)/\(oldChapter)/"
        let newPrefix = "\(newBook)/\(newChapter)/"
        guard oldPrefix != newPrefix else { return }

        rewriteDiagramLinkedNotePaths(in: stdRoot, fileManager: fileManager) { current in
            guard current.hasPrefix(oldPrefix) else { return nil }
            return newPrefix + current.dropFirst(oldPrefix.count)
        }

        rewriteMarkdownFiles(in: stdRoot, fileManager: fileManager) { content in
            rewriteWikiLinks(
                in: content,
                oldTitle: nil,
                newTitle: nil,
                oldChapter: oldChapter,
                newChapter: newChapter,
                oldBook: oldBook,
                newBook: newBook,
                rewriteBareTitle: false
            )
        }
    }

    public static func refactorAfterBookChange(
        oldURL: URL,
        newURL: URL,
        libraryRoot: URL,
        fileManager: FileManager = .default
    ) {
        let stdRoot = libraryRoot.standardizedFileURL
        guard let oldComps = relativeComponents(for: oldURL, root: stdRoot), oldComps.count == 1,
              let newComps = relativeComponents(for: newURL, root: stdRoot), newComps.count == 1 else {
            return
        }
        let oldBook = oldComps[0]
        let newBook = newComps[0]
        guard oldBook != newBook else { return }

        let oldPrefix = "\(oldBook)/"
        let newPrefix = "\(newBook)/"

        rewriteDiagramLinkedNotePaths(in: stdRoot, fileManager: fileManager) { current in
            guard current.hasPrefix(oldPrefix) else { return nil }
            return newPrefix + current.dropFirst(oldPrefix.count)
        }

        rewriteMarkdownFiles(in: stdRoot, fileManager: fileManager) { content in
            rewriteWikiLinks(
                in: content,
                oldTitle: nil,
                newTitle: nil,
                oldChapter: nil,
                newChapter: nil,
                oldBook: oldBook,
                newBook: newBook,
                rewriteBareTitle: false
            )
        }
    }

    // MARK: - Pure Markdown Wiki-Link Rewriter

    public static func rewriteWikiLinks(
        in markdown: String,
        oldTitle: String?,
        newTitle: String?,
        oldChapter: String?,
        newChapter: String?,
        oldBook: String,
        newBook: String,
        rewriteBareTitle: Bool
    ) -> String {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var inFence = false
        var outLines: [String] = []
        outLines.reserveCapacity(lines.count)

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                outLines.append(line)
                continue
            }
            if inFence {
                outLines.append(line)
                continue
            }
            outLines.append(
                rewriteLine(
                    line,
                    oldTitle: oldTitle,
                    newTitle: newTitle,
                    oldChapter: oldChapter,
                    newChapter: newChapter,
                    oldBook: oldBook,
                    newBook: newBook,
                    rewriteBareTitle: rewriteBareTitle
                )
            )
        }
        return outLines.joined(separator: "\n")
    }

    private static func rewriteLine(
        _ line: String,
        oldTitle: String?,
        newTitle: String?,
        oldChapter: String?,
        newChapter: String?,
        oldBook: String,
        newBook: String,
        rewriteBareTitle: Bool
    ) -> String {
        guard line.contains("[[") && line.contains("]]") else { return line }
        let chars = Array(line)
        var result = ""
        result.reserveCapacity(line.count)
        var i = 0
        var inInlineCode = false

        while i < chars.count {
            let ch = chars[i]
            if ch == "`" {
                inInlineCode.toggle()
                result.append(ch)
                i += 1
                continue
            }
            if inInlineCode {
                result.append(ch)
                i += 1
                continue
            }

            // Preserve embedded `![[...]]` verbatim
            if ch == "!", i + 2 < chars.count, chars[i + 1] == "[", chars[i + 2] == "[" {
                if let close = findDoubleBracketClose(in: chars, from: i + 3) {
                    result.append(contentsOf: chars[i..<(close + 2)])
                    i = close + 2
                    continue
                }
            }

            if ch == "[", i + 1 < chars.count, chars[i + 1] == "[" {
                if let close = findDoubleBracketClose(in: chars, from: i + 2) {
                    let inner = String(chars[(i + 2)..<close])
                    let rewrittenInner = rewriteWikiInner(
                        inner,
                        oldTitle: oldTitle,
                        newTitle: newTitle,
                        oldChapter: oldChapter,
                        newChapter: newChapter,
                        oldBook: oldBook,
                        newBook: newBook,
                        rewriteBareTitle: rewriteBareTitle
                    )
                    result += "[[\(rewrittenInner)]]"
                    i = close + 2
                    continue
                }
            }

            result.append(ch)
            i += 1
        }
        return result
    }

    private static func rewriteWikiInner(
        _ rawInner: String,
        oldTitle: String?,
        newTitle: String?,
        oldChapter: String?,
        newChapter: String?,
        oldBook: String,
        newBook: String,
        rewriteBareTitle: Bool
    ) -> String {
        var aliasSuffix = ""
        var targetAndHeading = rawInner
        if let pipeIdx = rawInner.firstIndex(of: "|") {
            aliasSuffix = String(rawInner[pipeIdx...])
            targetAndHeading = String(rawInner[..<pipeIdx])
        }

        var headingSuffix = ""
        var targetPart = targetAndHeading
        if let hashIdx = targetAndHeading.firstIndex(of: "#") {
            headingSuffix = String(targetAndHeading[hashIdx...])
            targetPart = String(targetAndHeading[..<hashIdx])
        }

        let trimmedTarget = targetPart.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTarget.isEmpty else { return rawInner }

        let hadMDExt = trimmedTarget.lowercased().hasSuffix(".md")
        let cleanNoExt = hadMDExt ? String(trimmedTarget.dropLast(3)) : trimmedTarget
        var segments = cleanNoExt
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        guard !segments.isEmpty else { return rawInner }

        var changed = false

        switch segments.count {
        case 1:
            if rewriteBareTitle,
               let oldTitle, let newTitle,
               matchesKey(segments[0], oldTitle) {
                segments[0] = newTitle
                changed = true
            }

        case 2:
            if let oldChapter, let newChapter, matchesKey(segments[0], oldChapter) {
                if let oldTitle, let newTitle {
                    if matchesKey(segments[1], oldTitle) {
                        segments[0] = newChapter
                        segments[1] = newTitle
                        changed = true
                    }
                } else {
                    segments[0] = newChapter
                    changed = true
                }
            }

        case 3:
            if matchesKey(segments[0], oldBook) {
                if let oldChapter, let newChapter {
                    if matchesKey(segments[1], oldChapter) {
                        if let oldTitle, let newTitle {
                            if matchesKey(segments[2], oldTitle) {
                                segments[0] = newBook
                                segments[1] = newChapter
                                segments[2] = newTitle
                                changed = true
                            }
                        } else {
                            segments[0] = newBook
                            segments[1] = newChapter
                            changed = true
                        }
                    }
                } else {
                    segments[0] = newBook
                    changed = true
                }
            }

        default:
            break
        }

        guard changed else { return rawInner }
        let rebuiltTarget = segments.joined(separator: "/") + (hadMDExt ? ".md" : "")
        return rebuiltTarget + headingSuffix + aliasSuffix
    }

    // MARK: - Library Scanners (Symlink-Safe)

    private static func rewriteDiagramLinkedNotePaths(
        in root: URL,
        fileManager: FileManager,
        transform: (String) -> String?
    ) {
        for diagramURL in allDiagramFiles(in: root, fileManager: fileManager) {
            guard var doc = try? DiagramDocument.load(from: diagramURL) else { continue }
            var modified = false
            for idx in doc.nodes.indices where doc.nodes[idx].kind == .linkedNote {
                guard let current = doc.nodes[idx].linkedNotePath,
                      let replacement = transform(current),
                      replacement != current else {
                    continue
                }
                doc.nodes[idx].linkedNotePath = replacement
                modified = true
            }
            if modified {
                try? doc.save(to: diagramURL)
            }
        }
    }

    private static func rewriteMarkdownFiles(
        in root: URL,
        fileManager: FileManager,
        transform: (String) -> String
    ) {
        for mdURL in allMarkdownFiles(in: root, fileManager: fileManager) {
            guard let original = try? String(contentsOf: mdURL, encoding: .utf8) else { continue }
            let updated = transform(original)
            if updated != original {
                try? Data(updated.utf8).write(to: mdURL, options: .atomic)
            }
        }
    }

    private static func allMarkdownFiles(in root: URL, fileManager: FileManager) -> [URL] {
        var result: [URL] = []
        for bookURL in safeSubdirectories(in: root, fileManager: fileManager) {
            for chapterURL in safeSubdirectories(in: bookURL, fileManager: fileManager) {
                for fileURL in safeRegularFiles(in: chapterURL, fileManager: fileManager)
                where fileURL.lastPathComponent.lowercased().hasSuffix(".md") {
                    result.append(fileURL)
                }
            }
        }
        return result
    }

    private static func allDiagramFiles(in root: URL, fileManager: FileManager) -> [URL] {
        var result: [URL] = []
        for bookURL in safeSubdirectories(in: root, fileManager: fileManager) {
            for chapterURL in safeSubdirectories(in: bookURL, fileManager: fileManager) {
                for fileURL in safeRegularFiles(in: chapterURL, fileManager: fileManager)
                where fileURL.lastPathComponent.lowercased().hasSuffix(NotesLibraryStore.diagramExtension) {
                    result.append(fileURL)
                }
                let assetsURL = chapterURL.appendingPathComponent(NotesLibraryStore.assetsFolderName, isDirectory: true)
                if isSafeDirectory(assetsURL, fileManager: fileManager) {
                    for assetURL in safeRegularFiles(in: assetsURL, fileManager: fileManager)
                    where assetURL.lastPathComponent.lowercased().hasSuffix(NotesLibraryStore.diagramExtension) {
                        result.append(assetURL)
                    }
                }
            }
        }
        return result
    }

    private static func existsAnotherMarkdownPage(
        titled title: String,
        excluding excludedURL: URL,
        in root: URL,
        fileManager: FileManager
    ) -> Bool {
        let excludedPath = excludedURL.standardizedFileURL.path
        for mdURL in allMarkdownFiles(in: root, fileManager: fileManager) {
            if mdURL.standardizedFileURL.path == excludedPath { continue }
            if matchesKey(NotesLibraryStore.displayTitle(for: mdURL), title) {
                return true
            }
        }
        return false
    }

    private static func safeSubdirectories(in dir: URL, fileManager: FileManager) -> [URL] {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return urls.filter { url in
            let name = url.lastPathComponent
            guard !name.hasPrefix("."), name.lowercased() != NotesLibraryStore.assetsFolderName else {
                return false
            }
            return isSafeDirectory(url, fileManager: fileManager)
        }
    }

    private static func safeRegularFiles(in dir: URL, fileManager: FileManager) -> [URL] {
        guard let urls = try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return urls.filter { url in
            guard !url.lastPathComponent.hasPrefix(".") else { return false }
            let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return vals?.isDirectory == false && vals?.isSymbolicLink != true
        }
    }

    private static func isSafeDirectory(_ url: URL, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        return (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
    }

    private static func relativeComponents(for url: URL, root: URL) -> [String]? {
        let std = url.standardizedFileURL.path
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard std.hasPrefix(prefix) else { return nil }
        let rel = String(std.dropFirst(prefix.count))
        let parts = rel.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        return parts.isEmpty ? nil : parts
    }

    private static func matchesKey(_ lhs: String, _ rhs: String) -> Bool {
        ParsedWikiLink.normalizeKey(lhs) == ParsedWikiLink.normalizeKey(rhs)
    }

    private static func findDoubleBracketClose(in chars: [Character], from start: Int) -> Int? {
        var idx = start
        while idx + 1 < chars.count {
            if chars[idx] == "\n" || chars[idx] == "[" { return nil }
            if chars[idx] == "]", chars[idx + 1] == "]" { return idx }
            idx += 1
        }
        return nil
    }
}
