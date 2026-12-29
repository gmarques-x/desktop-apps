import Foundation
import ImageIO

public enum NotesLibraryError: LocalizedError, Equatable, Sendable {
    case invalidName
    case alreadyExists(String)
    case notFound(String)
    case ioFailed(String)
    case corruptDiagram(String)
    case unsupportedImage(String)

    public var errorDescription: String? {
        switch self {
        case .invalidName:
            return "Name cannot be empty or contain invalid path characters."
        case let .alreadyExists(name):
            return "An item named “\(name)” already exists here."
        case let .notFound(path):
            return "Item not found: \(path)"
        case let .ioFailed(message):
            return message
        case let .corruptDiagram(message):
            return "Could not read diagram: \(message)"
        case let .unsupportedImage(message):
            return "Unsupported or invalid image: \(message)"
        }
    }
}

public final class NotesLibraryStore: @unchecked Sendable {
    public static let metaFileName = ".notes-meta.json"
    public static let assetsFolderName = "assets"
    public static let diagramExtension = ".diagram.json"
    public static let supportedImageExtensions: [String] = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "tif", "bmp"
    ]

    public static func normalizedImageExtension(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix(".") ? String(trimmed.dropFirst()) : trimmed
        let lower = stripped.lowercased()
        guard !lower.isEmpty, supportedImageExtensions.contains(lower) else {
            return nil
        }
        return lower
    }

    public let rootURL: URL
    private let fileManager: FileManager

    public init(
        rootURL: URL = NotesLibraryStore.defaultRootURL(),
        fileManager: FileManager = .default
    ) {
        self.rootURL = rootURL.standardizedFileURL
        self.fileManager = fileManager
    }

    public static func defaultRootURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        if let raw = environment["NOTES_ROOT"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
        }
        return homeDirectory.appendingPathComponent("Notes", isDirectory: true).standardizedFileURL
    }

    public func ensureRootExists() throws {
        do {
            try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        } catch {
            throw NotesLibraryError.ioFailed("Failed to create \(rootURL.path): \(error.localizedDescription)")
        }
    }

    // MARK: - Discovery

    public func loadBooks() throws -> [NotesBookEntry] {
        try ensureRootExists()
        let rootMeta = readMeta(in: rootURL)
        let bookURLs = try childEntries(in: rootURL, directoriesOnly: true)
        let orderedBooks = sortURLs(bookURLs, using: rootMeta.order)

        return try orderedBooks.map { bookURL in
            let bookName = bookURL.lastPathComponent
            let bookMeta = readMeta(in: bookURL)
            let chapterURLs = try childEntries(in: bookURL, directoriesOnly: true)
            let orderedChapters = sortURLs(chapterURLs, using: bookMeta.order)

            let chapters = try orderedChapters.map { chapterURL -> NotesChapterEntry in
                let chMeta = readMeta(in: chapterURL)
                let rawItems = try childEntries(in: chapterURL, directoriesOnly: false)
                    .filter { url in
                        let name = url.lastPathComponent.lowercased()
                        return name.hasSuffix(".md") || name.hasSuffix(Self.diagramExtension)
                    }
                let orderedItems = sortURLs(rawItems, using: chMeta.order)
                let pages = orderedItems.map { itemURL -> NotesPageEntry in
                    let isDiagram = itemURL.lastPathComponent.lowercased().hasSuffix(Self.diagramExtension)
                    let title = Self.displayTitle(for: itemURL)
                    return NotesPageEntry(
                        url: itemURL.standardizedFileURL,
                        title: title,
                        icon: chMeta.icons[itemURL.lastPathComponent],
                        isStandaloneDiagram: isDiagram
                    )
                }
                return NotesChapterEntry(
                    url: chapterURL.standardizedFileURL,
                    name: chapterURL.lastPathComponent,
                    icon: bookMeta.icons[chapterURL.lastPathComponent],
                    items: pages
                )
            }

            return NotesBookEntry(
                url: bookURL.standardizedFileURL,
                name: bookName,
                icon: rootMeta.icons[bookName],
                color: NotesBookColorValue.normalizedStorageValue(bookMeta.bookColor),
                chapters: chapters
            )
        }
    }

    // MARK: - Creation

    public func createBook(named name: String, icon: String? = nil) throws -> NotesBookEntry {
        try ensureRootExists()
        let clean = Self.sanitizeFileName(name)
        guard !clean.isEmpty else { throw NotesLibraryError.invalidName }
        let bookURL = uniqueDirectoryURL(baseName: clean, in: rootURL)
        try fileManager.createDirectory(at: bookURL, withIntermediateDirectories: true)
        if let icon {
            var meta = readMeta(in: rootURL)
            meta.icons[bookURL.lastPathComponent] = icon
            try writeMeta(meta, in: rootURL)
        }
        return NotesBookEntry(url: bookURL.standardizedFileURL, name: bookURL.lastPathComponent, icon: icon, chapters: [])
    }

    public func createChapter(named name: String, in bookURL: URL, icon: String? = nil) throws -> NotesChapterEntry {
        let clean = Self.sanitizeFileName(name)
        guard !clean.isEmpty else { throw NotesLibraryError.invalidName }
        let chapterURL = uniqueDirectoryURL(baseName: clean, in: bookURL)
        try fileManager.createDirectory(at: chapterURL, withIntermediateDirectories: true)
        if let icon {
            var meta = readMeta(in: bookURL)
            meta.icons[chapterURL.lastPathComponent] = icon
            try writeMeta(meta, in: bookURL)
        }
        return NotesChapterEntry(url: chapterURL.standardizedFileURL, name: chapterURL.lastPathComponent, icon: icon, items: [])
    }

    public func createPage(named name: String, in chapterURL: URL, initialContent: String = "") throws -> NotesPageEntry {
        let clean = Self.sanitizeFileName(name)
        guard !clean.isEmpty else { throw NotesLibraryError.invalidName }
        let pageURL = uniqueFileURL(baseName: clean, ext: ".md", in: chapterURL)
        try Data(initialContent.utf8).write(to: pageURL, options: .atomic)
        return NotesPageEntry(url: pageURL.standardizedFileURL, title: Self.displayTitle(for: pageURL), isStandaloneDiagram: false)
    }

    public func createStandaloneDiagram(named name: String, in chapterURL: URL) throws -> NotesPageEntry {
        let clean = Self.sanitizeFileName(name)
        guard !clean.isEmpty else { throw NotesLibraryError.invalidName }
        let diagURL = uniqueFileURL(baseName: clean, ext: Self.diagramExtension, in: chapterURL)
        let id = Self.slugify(Self.displayTitle(for: diagURL))
        let payload = Self.minimalDiagramJSON(id: id, title: Self.displayTitle(for: diagURL), sampleNodes: false)
        try payload.write(to: diagURL, options: .atomic)
        return NotesPageEntry(url: diagURL.standardizedFileURL, title: Self.displayTitle(for: diagURL), isStandaloneDiagram: true)
    }

    public func createInlineDiagram(title: String, forPageAt pageURL: URL) throws -> (url: URL, relativePath: String) {
        let chapterURL = pageURL.deletingLastPathComponent()
        let assetsURL = chapterURL.appendingPathComponent(Self.assetsFolderName, isDirectory: true)
        try fileManager.createDirectory(at: assetsURL, withIntermediateDirectories: true)
        let baseSlug = Self.slugify(title.isEmpty ? "diagram" : title)
        let diagURL = uniqueFileURL(baseName: baseSlug, ext: Self.diagramExtension, in: assetsURL)
        let fileName = diagURL.lastPathComponent
        let id = String(fileName.dropLast(Self.diagramExtension.count))
        let payload = Self.minimalDiagramJSON(id: id, title: title.isEmpty ? "Diagram" : title, sampleNodes: false)
        try payload.write(to: diagURL, options: .atomic)
        return (diagURL.standardizedFileURL, "\(Self.assetsFolderName)/\(fileName)")
    }

    public static func isValidImageData(_ data: Data) -> Bool {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else {
            return false
        }
        return true
    }

    public func saveInlineImage(
        data: Data,
        preferredName: String = "pasted-image",
        fileExtension: String = "png",
        forPageAt pageURL: URL
    ) throws -> (url: URL, relativePath: String) {
        guard let normalizedExt = Self.normalizedImageExtension(fileExtension) else {
            throw NotesLibraryError.unsupportedImage("Unsupported image format “\(fileExtension)”.")
        }
        guard Self.isValidImageData(data) else {
            throw NotesLibraryError.unsupportedImage("File does not contain valid image data.")
        }
        let chapterURL = pageURL.deletingLastPathComponent()
        let assetsURL = chapterURL.appendingPathComponent(Self.assetsFolderName, isDirectory: true)
        try fileManager.createDirectory(at: assetsURL, withIntermediateDirectories: true)

        let slug = Self.slugify(preferredName, fallback: "pasted-image")
        let targetURL = uniqueAssetFileURL(baseName: slug, ext: ".\(normalizedExt)", in: assetsURL)
        do {
            try data.write(to: targetURL, options: .atomic)
        } catch {
            throw NotesLibraryError.ioFailed("Failed to save image \(targetURL.lastPathComponent): \(error.localizedDescription)")
        }
        return (targetURL.standardizedFileURL, "\(Self.assetsFolderName)/\(targetURL.lastPathComponent)")
    }

    public func importInlineImage(
        from sourceURL: URL,
        forPageAt pageURL: URL
    ) throws -> (url: URL, relativePath: String) {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
            throw NotesLibraryError.notFound(sourceURL.path)
        }
        guard !isDir.boolValue else {
            throw NotesLibraryError.unsupportedImage("Cannot import a directory as an image.")
        }
        guard let ext = Self.normalizedImageExtension(sourceURL.pathExtension) else {
            throw NotesLibraryError.unsupportedImage("Unsupported image format “\(sourceURL.pathExtension)”.")
        }
        let data: Data
        do {
            data = try Data(contentsOf: sourceURL)
        } catch {
            throw NotesLibraryError.ioFailed("Failed to read \(sourceURL.lastPathComponent): \(error.localizedDescription)")
        }
        let stem = sourceURL.deletingPathExtension().lastPathComponent
        return try saveInlineImage(
            data: data,
            preferredName: stem.isEmpty ? "pasted-image" : stem,
            fileExtension: ext,
            forPageAt: pageURL
        )
    }

    public func createStarterBook() throws -> NotesBookEntry {
        let book = try createBook(named: "Projects", icon: "folder")
        let chapter = try createChapter(named: "Getting Started", in: book.url, icon: "sparkles")
        let assetsURL = chapter.url.appendingPathComponent(Self.assetsFolderName, isDirectory: true)
        try fileManager.createDirectory(at: assetsURL, withIntermediateDirectories: true)
        let diagFile = "getting-started-flow\(Self.diagramExtension)"
        let diagURL = assetsURL.appendingPathComponent(diagFile)
        try Self.minimalDiagramJSON(id: "getting-started-flow", title: "Idea to Launch", sampleNodes: true)
            .write(to: diagURL, options: .atomic)

        let welcomeMarkdown = """
        Welcome to **Notes** — your local-first workspace stored cleanly in `~/Notes`.

        ## Organize with Books, Chapters & Pages

        - Create **Books** for big areas like *Projects* or *Education*
        - Add **Chapters** inside each book for individual projects or courses
        - Write rich **Pages** without seeing raw Markdown syntax

        > [!TIP] Try Slash Commands
        > Type `/` on any empty line to insert headings, checklists, callouts, code blocks, or an inline diagram.

        ## Connected Diagram

        Click the **maximize** button on the diagram below to open it full-pane inside the app.

        ![Idea to Launch](assets/\(diagFile))
        """

        let page = try createPage(named: "Welcome", in: chapter.url, initialContent: welcomeMarkdown)
        var updatedChapter = chapter
        updatedChapter.items = [page]
        var updatedBook = book
        updatedBook.chapters = [updatedChapter]
        return updatedBook
    }

    // MARK: - Page Read / Save

    public func readPage(at url: URL) throws -> MarkdownDocument {
        do {
            let content = try String(contentsOf: url, encoding: .utf8)
            return MarkdownBlockCodec.parse(content, pageTitle: Self.displayTitle(for: url))
        } catch {
            throw NotesLibraryError.ioFailed("Failed to read \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    public func savePage(_ document: MarkdownDocument, to url: URL) throws {
        let serialized = MarkdownBlockCodec.serialize(document)
        do {
            try Data(serialized.utf8).write(to: url, options: .atomic)
        } catch {
            throw NotesLibraryError.ioFailed("Failed to save \(url.lastPathComponent): \(error.localizedDescription)")
        }
    }

    // MARK: - Rename

    public func renameBook(at url: URL, to newName: String) throws -> URL {
        let oldURL = url.standardizedFileURL
        let newURL = try renameDirectory(at: oldURL, to: newName)
        if newURL != oldURL {
            NotesReferenceRefactorer.refactorAfterBookChange(
                oldURL: oldURL,
                newURL: newURL,
                libraryRoot: rootURL,
                fileManager: fileManager
            )
        }
        return newURL
    }

    public func renameChapter(at url: URL, to newName: String) throws -> URL {
        let oldURL = url.standardizedFileURL
        let newURL = try renameDirectory(at: oldURL, to: newName)
        if newURL != oldURL {
            NotesReferenceRefactorer.refactorAfterChapterChange(
                oldURL: oldURL,
                newURL: newURL,
                libraryRoot: rootURL,
                fileManager: fileManager
            )
        }
        return newURL
    }

    public func renamePage(at url: URL, to newName: String) throws -> URL {
        let clean = Self.sanitizeFileName(newName)
        guard !clean.isEmpty else { throw NotesLibraryError.invalidName }

        let parent = url.deletingLastPathComponent()
        let isDiagram = url.lastPathComponent.lowercased().hasSuffix(Self.diagramExtension)
        let ext = isDiagram ? Self.diagramExtension : ".md"
        let targetName = "\(clean)\(ext)"
        let targetURL = parent.appendingPathComponent(targetName)
        let oldName = url.lastPathComponent

        if oldName == targetName { return url.standardizedFileURL }

        let isCaseOnlyRename = oldName.compare(targetName, options: .caseInsensitive) == .orderedSame
        if !isCaseOnlyRename && fileManager.fileExists(atPath: targetURL.path) {
            throw NotesLibraryError.alreadyExists(clean)
        }

        try moveRespectingCaseOnlyRename(from: url, to: targetURL, isCaseOnly: isCaseOnlyRename)

        // Update matching leading H1 inside Markdown file.
        if !isDiagram {
            let oldTitle = Self.displayTitle(for: url)
            if let raw = try? String(contentsOf: targetURL, encoding: .utf8) {
                var doc = MarkdownBlockCodec.parse(raw, pageTitle: oldTitle)
                if doc.hasMatchingLeadingH1 {
                    doc.title = clean
                    try Data(MarkdownBlockCodec.serialize(doc).utf8).write(to: targetURL, options: .atomic)
                }
            }
        }

        updateMetaKey(in: parent, from: oldName, to: targetName)
        let standardizedTarget = targetURL.standardizedFileURL
        if !isDiagram {
            NotesReferenceRefactorer.refactorAfterPageChange(
                oldURL: url.standardizedFileURL,
                newURL: standardizedTarget,
                libraryRoot: rootURL,
                fileManager: fileManager
            )
        }
        return standardizedTarget
    }

    // MARK: - Duplicate / Move / Delete / Reorder

    public static func validatedInlineDiagramURL(relativePath: String, inChapter chapterURL: URL) -> URL? {
        guard MarkdownBlockCodec.isSafeAssetRelativePath(relativePath) else { return nil }
        return containedAssetURL(relativePath: relativePath, inChapter: chapterURL)
    }

    public static func validatedInlineImageURL(relativePath: String, inChapter chapterURL: URL) -> URL? {
        guard MarkdownBlockCodec.isSafeImageRelativePath(relativePath) else { return nil }
        return containedAssetURL(relativePath: relativePath, inChapter: chapterURL)
    }

    public static func validatedInlineAssetURL(relativePath: String, inChapter chapterURL: URL) -> URL? {
        guard MarkdownBlockCodec.isSafeInlineAssetRelativePath(relativePath) else { return nil }
        return containedAssetURL(relativePath: relativePath, inChapter: chapterURL)
    }

    private static func containedAssetURL(relativePath: String, inChapter chapterURL: URL) -> URL? {
        let assetsDir = chapterURL.appendingPathComponent(assetsFolderName, isDirectory: true).standardizedFileURL
        let candidate = chapterURL.appendingPathComponent(relativePath).standardizedFileURL
        let prefix = assetsDir.path.hasSuffix("/") ? assetsDir.path : assetsDir.path + "/"
        guard candidate.path.hasPrefix(prefix),
              candidate.deletingLastPathComponent() == assetsDir else {
            return nil
        }

        // Reject symbolic links on either the assets folder or the target asset file.
        if (try? assetsDir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
            || (try? candidate.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            return nil
        }

        // Verify symlink-resolved containment so neither ancestor nor leaf symlinks escape assets/.
        let resolvedChapter = chapterURL.resolvingSymlinksInPath().standardizedFileURL
        let resolvedAssets = assetsDir.resolvingSymlinksInPath().standardizedFileURL
        let resolvedCandidate = candidate.resolvingSymlinksInPath().standardizedFileURL
        let chapterPrefix = resolvedChapter.path.hasSuffix("/") ? resolvedChapter.path : resolvedChapter.path + "/"
        let resolvedAssetsPrefix = resolvedAssets.path.hasSuffix("/") ? resolvedAssets.path : resolvedAssets.path + "/"
        guard resolvedAssets.path.hasPrefix(chapterPrefix),
              resolvedCandidate.path.hasPrefix(resolvedAssetsPrefix),
              resolvedCandidate.deletingLastPathComponent() == resolvedAssets else {
            return nil
        }
        return candidate
    }

    public func duplicatePage(at url: URL) throws -> NotesPageEntry {
        let parent = url.deletingLastPathComponent()
        let isDiagram = url.lastPathComponent.lowercased().hasSuffix(Self.diagramExtension)
        let ext = isDiagram ? Self.diagramExtension : ".md"
        let copyBase = "\(Self.displayTitle(for: url)) Copy"
        let copyURL = uniqueFileURL(baseName: copyBase, ext: ext, in: parent)

        if isDiagram {
            try fileManager.copyItem(at: url, to: copyURL)
            return NotesPageEntry(url: copyURL.standardizedFileURL, title: Self.displayTitle(for: copyURL), isStandaloneDiagram: true)
        }

        var content = try String(contentsOf: url, encoding: .utf8)
        let refs = MarkdownBlockCodec.referencedInlineAssetRelativePaths(in: content)
        if !refs.isEmpty {
            let assetsURL = parent.appendingPathComponent(Self.assetsFolderName, isDirectory: true)
            try fileManager.createDirectory(at: assetsURL, withIntermediateDirectories: true)
            for relPath in refs {
                guard let srcAsset = Self.validatedInlineAssetURL(relativePath: relPath, inChapter: parent),
                      fileManager.fileExists(atPath: srcAsset.path) else { continue }
                let (assetStem, assetExt) = Self.assetStemAndExtension(for: srcAsset)
                let dstAsset = assetExt == Self.diagramExtension
                    ? uniqueFileURL(baseName: "\(assetStem)-copy", ext: assetExt, in: assetsURL)
                    : uniqueAssetFileURL(baseName: "\(assetStem)-copy", ext: assetExt, in: assetsURL)
                try fileManager.copyItem(at: srcAsset, to: dstAsset)
                let newRel = "\(Self.assetsFolderName)/\(dstAsset.lastPathComponent)"
                content = MarkdownBlockCodec.rewritingInlineAssetLink(in: content, from: relPath, to: newRel)
            }
        }
        try Data(content.utf8).write(to: copyURL, options: .atomic)
        return NotesPageEntry(url: copyURL.standardizedFileURL, title: Self.displayTitle(for: copyURL), isStandaloneDiagram: false)
    }

    public func moveItem(at url: URL, toParent parentURL: URL) throws -> URL {
        let srcParent = url.deletingLastPathComponent().standardizedFileURL
        let dstParent = parentURL.standardizedFileURL
        if srcParent == dstParent { return url.standardizedFileURL }

        try fileManager.createDirectory(at: dstParent, withIntermediateDirectories: true)
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw NotesLibraryError.notFound(url.path)
        }

        let targetURL: URL
        if isDir.boolValue {
            targetURL = uniqueDirectoryURL(baseName: url.lastPathComponent, in: dstParent)
            try fileManager.moveItem(at: url, to: targetURL)
        } else {
            let isDiagram = url.lastPathComponent.lowercased().hasSuffix(Self.diagramExtension)
            let ext = isDiagram ? Self.diagramExtension : ".md"
            targetURL = uniqueFileURL(baseName: Self.displayTitle(for: url), ext: ext, in: dstParent)

            if !isDiagram, let raw = try? String(contentsOf: url, encoding: .utf8) {
                var content = raw
                let refs = MarkdownBlockCodec.referencedInlineAssetRelativePaths(in: raw)
                if !refs.isEmpty {
                    let otherRefs = referencedAssetsByOtherPages(in: srcParent, excluding: url)
                    let dstAssets = dstParent.appendingPathComponent(Self.assetsFolderName, isDirectory: true)
                    try fileManager.createDirectory(at: dstAssets, withIntermediateDirectories: true)

                    var copiedDstAssets: [URL] = []
                    var exclusiveSrcToRemove: [URL] = []
                    do {
                        for relPath in refs {
                            guard let srcAsset = Self.validatedInlineAssetURL(relativePath: relPath, inChapter: srcParent),
                                  let desiredDst = Self.validatedInlineAssetURL(relativePath: relPath, inChapter: dstParent),
                                  fileManager.fileExists(atPath: srcAsset.path) else { continue }
                            let finalDst: URL
                            if fileManager.fileExists(atPath: desiredDst.path) {
                                let (assetStem, assetExt) = Self.assetStemAndExtension(for: srcAsset)
                                finalDst = assetExt == Self.diagramExtension
                                    ? uniqueFileURL(baseName: assetStem, ext: assetExt, in: dstAssets)
                                    : uniqueAssetFileURL(baseName: assetStem, ext: assetExt, in: dstAssets)
                            } else {
                                finalDst = desiredDst
                            }

                            // Always copy into destination first so source stays intact if a later asset or page write fails.
                            try fileManager.copyItem(at: srcAsset, to: finalDst)
                            copiedDstAssets.append(finalDst)
                            if !otherRefs.contains(relPath.lowercased()) {
                                exclusiveSrcToRemove.append(srcAsset)
                            }
                            let newRel = "\(Self.assetsFolderName)/\(finalDst.lastPathComponent)"
                            if newRel != relPath {
                                content = MarkdownBlockCodec.rewritingInlineAssetLink(in: content, from: relPath, to: newRel)
                            }
                        }
                        try Data(content.utf8).write(to: targetURL, options: .atomic)
                    } catch {
                        for dstAsset in copiedDstAssets {
                            try? fileManager.removeItem(at: dstAsset)
                        }
                        throw error
                    }

                    // Destination page and all assets are safely on disk; now remove old page and exclusive source assets.
                    try fileManager.removeItem(at: url)
                    for srcAsset in exclusiveSrcToRemove {
                        try? fileManager.removeItem(at: srcAsset)
                    }
                } else {
                    try fileManager.moveItem(at: url, to: targetURL)
                }
            } else {
                try fileManager.moveItem(at: url, to: targetURL)
            }
        }

        removeMetaEntry(in: srcParent, named: url.lastPathComponent)
        let standardizedTarget = targetURL.standardizedFileURL
        if isDir.boolValue {
            NotesReferenceRefactorer.refactorAfterChapterChange(
                oldURL: url.standardizedFileURL,
                newURL: standardizedTarget,
                libraryRoot: rootURL,
                fileManager: fileManager
            )
        } else if url.lastPathComponent.lowercased().hasSuffix(".md") {
            NotesReferenceRefactorer.refactorAfterPageChange(
                oldURL: url.standardizedFileURL,
                newURL: standardizedTarget,
                libraryRoot: rootURL,
                fileManager: fileManager
            )
        }
        return standardizedTarget
    }

    public func sharedAssetCount(whenDeletingPageAt pageURL: URL) -> (exclusiveAssets: [URL], sharedAssets: [URL]) {
        let chapterURL = pageURL.deletingLastPathComponent()
        guard let raw = try? String(contentsOf: pageURL, encoding: .utf8) else { return ([], []) }
        let refs = MarkdownBlockCodec.referencedInlineAssetRelativePaths(in: raw)
        let otherRefs = referencedAssetsByOtherPages(in: chapterURL, excluding: pageURL)

        var exclusive: [URL] = []
        var shared: [URL] = []
        for rel in refs {
            guard let assetURL = Self.validatedInlineAssetURL(relativePath: rel, inChapter: chapterURL),
                  fileManager.fileExists(atPath: assetURL.path) else { continue }
            if otherRefs.contains(rel.lowercased()) {
                shared.append(assetURL)
            } else {
                exclusive.append(assetURL)
            }
        }
        return (exclusive, shared)
    }

    @discardableResult
    public func deleteItem(at url: URL) throws -> Int {
        guard fileManager.fileExists(atPath: url.path) else {
            throw NotesLibraryError.notFound(url.path)
        }
        let parent = url.deletingLastPathComponent()
        var removedAssets = 0

        if url.lastPathComponent.lowercased().hasSuffix(".md") {
            let (exclusive, _) = sharedAssetCount(whenDeletingPageAt: url)
            for asset in exclusive {
                if (try? fileManager.removeItem(at: asset)) != nil {
                    removedAssets += 1
                }
            }
        }

        try fileManager.removeItem(at: url)
        removeMetaEntry(in: parent, named: url.lastPathComponent)
        return removedAssets
    }

    public func reorderEntries(in parentURL: URL, orderedFileNames: [String]) throws {
        var meta = readMeta(in: parentURL)
        meta.order = orderedFileNames
        try writeMeta(meta, in: parentURL)
    }

    /// Sets or clears (`nil`) the persisted spine color in a book's own `.notes-meta.json`.
    /// Validates that `bookURL` is a direct non-symlink child directory of `rootURL` and refuses to clobber corrupt metadata.
    public func setBookColor(_ color: String?, forBookAt bookURL: URL) throws {
        let candidate = bookURL.standardizedFileURL
        let bookName = candidate.lastPathComponent
        guard candidate.deletingLastPathComponent() == rootURL,
              !bookName.isEmpty,
              !bookName.hasPrefix("."),
              bookName.lowercased() != Self.assetsFolderName else {
            throw NotesLibraryError.invalidName
        }

        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: candidate.path, isDirectory: &isDir) else {
            throw NotesLibraryError.notFound(candidate.path)
        }
        guard isDir.boolValue else {
            throw NotesLibraryError.invalidName
        }
        if (try? candidate.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            throw NotesLibraryError.invalidName
        }
        let resolvedRoot = rootURL.resolvingSymlinksInPath().standardizedFileURL
        let resolvedCandidate = candidate.resolvingSymlinksInPath().standardizedFileURL
        guard resolvedCandidate.deletingLastPathComponent() == resolvedRoot else {
            throw NotesLibraryError.invalidName
        }

        let normalizedColor: String?
        if NotesBookColorValue.isAutomaticToken(color) {
            normalizedColor = nil
        } else if let parsed = NotesBookColorValue(rawValue: color) {
            normalizedColor = parsed.rawStorageValue
        } else {
            throw NotesLibraryError.invalidName
        }

        let fileURL = metaURL(in: candidate)
        var metaIsDir: ObjCBool = false
        let metaExists = fileManager.fileExists(atPath: fileURL.path, isDirectory: &metaIsDir)
        var meta: NotesMeta

        if metaExists {
            guard !metaIsDir.boolValue,
                  (try? fileURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
                throw NotesLibraryError.ioFailed("Refusing to write unsafe metadata file at \(fileURL.path).")
            }
            do {
                let data = try Data(contentsOf: fileURL)
                meta = try JSONDecoder().decode(NotesMeta.self, from: data)
            } catch {
                throw NotesLibraryError.ioFailed("Could not read existing \(Self.metaFileName); refusing to overwrite.")
            }
        } else {
            guard normalizedColor != nil else { return }
            meta = NotesMeta()
        }

        if meta.bookColor == normalizedColor {
            return
        }
        meta.bookColor = normalizedColor
        try writeMeta(meta, in: candidate)
    }

    /// Sets or clears (`nil` or blank) a custom SF Symbol icon for any Book, Chapter, Page, or Standalone Diagram.
    /// Validates safe library containment, rejects symlinks, and refuses to clobber corrupt `.notes-meta.json`.
    public func setIcon(_ icon: String?, forItemAt itemURL: URL) throws {
        let candidate = itemURL.standardizedFileURL
        let itemName = candidate.lastPathComponent
        guard !itemName.isEmpty,
              !itemName.hasPrefix("."),
              itemName.lowercased() != Self.assetsFolderName else {
            throw NotesLibraryError.invalidName
        }

        let parent = candidate.deletingLastPathComponent().standardizedFileURL
        let rootPrefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        guard candidate.path.hasPrefix(rootPrefix) else {
            throw NotesLibraryError.invalidName
        }
        guard fileManager.fileExists(atPath: candidate.path) else {
            throw NotesLibraryError.notFound(candidate.path)
        }
        if (try? candidate.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
            || (try? parent.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            throw NotesLibraryError.invalidName
        }

        let resolvedRoot = rootURL.resolvingSymlinksInPath().standardizedFileURL
        let resolvedCandidate = candidate.resolvingSymlinksInPath().standardizedFileURL
        let resolvedPrefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"
        guard resolvedCandidate.path.hasPrefix(resolvedPrefix) else {
            throw NotesLibraryError.invalidName
        }

        let relSegments = String(resolvedCandidate.path.dropFirst(resolvedPrefix.count))
            .split(separator: "/", omittingEmptySubsequences: true)
        guard (1...3).contains(relSegments.count) else {
            throw NotesLibraryError.invalidName
        }

        let cleanedIcon: String? = {
            guard let raw = icon?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return nil
            }
            return raw
        }()

        let fileURL = metaURL(in: parent)
        var metaIsDir: ObjCBool = false
        let metaExists = fileManager.fileExists(atPath: fileURL.path, isDirectory: &metaIsDir)
        var meta: NotesMeta

        if metaExists {
            guard !metaIsDir.boolValue,
                  (try? fileURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
                throw NotesLibraryError.ioFailed("Refusing to write unsafe metadata file at \(fileURL.path).")
            }
            do {
                let data = try Data(contentsOf: fileURL)
                meta = try JSONDecoder().decode(NotesMeta.self, from: data)
            } catch {
                throw NotesLibraryError.ioFailed("Could not read existing \(Self.metaFileName); refusing to overwrite.")
            }
        } else {
            guard cleanedIcon != nil else { return }
            meta = NotesMeta()
        }

        if meta.icons[itemName] == cleanedIcon {
            return
        }
        if let cleanedIcon {
            meta.icons[itemName] = cleanedIcon
        } else {
            meta.icons.removeValue(forKey: itemName)
        }
        try writeMeta(meta, in: parent)
    }

    // MARK: - Search

    public func search(query: String, in books: [NotesBookEntry]? = nil) -> [NotesSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let allBooks = (try? (books ?? loadBooks())) ?? []
        var results: [NotesSearchResult] = []

        for book in allBooks {
            for chapter in book.chapters {
                for item in chapter.items {
                    let titleMatch = item.title.localizedCaseInsensitiveContains(trimmed)
                        || chapter.name.localizedCaseInsensitiveContains(trimmed)
                        || book.name.localizedCaseInsensitiveContains(trimmed)

                    if item.isStandaloneDiagram {
                        if titleMatch {
                            results.append(NotesSearchResult(
                                url: item.url,
                                bookName: book.name,
                                chapterName: chapter.name,
                                title: item.title,
                                snippet: "Standalone diagram",
                                isStandaloneDiagram: true
                            ))
                        }
                        continue
                    }

                    let raw = (try? String(contentsOf: item.url, encoding: .utf8)) ?? ""
                    let bodyMatchRange = raw.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive])
                    if titleMatch || bodyMatchRange != nil {
                        let snippet = bodyMatchRange.map { Self.makeSnippet(in: raw, matchRange: $0) }
                            ?? Self.firstPreviewLine(in: raw)
                        results.append(NotesSearchResult(
                            url: item.url,
                            bookName: book.name,
                            chapterName: chapter.name,
                            title: item.title,
                            snippet: snippet,
                            isStandaloneDiagram: false
                        ))
                    }
                }
            }
        }
        return results
    }

    // MARK: - Helpers

    public static func sanitizeFileName(_ raw: String) -> String {
        let replaced = raw
            .replacingOccurrences(of: "\0", with: "")
            .replacingOccurrences(of: "/", with: " ")
            .replacingOccurrences(of: ":", with: " ")
        let collapsed = replaced
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if collapsed == "." || collapsed == ".." { return "" }
        return collapsed
    }

    public static func displayTitle(for url: URL) -> String {
        let name = url.lastPathComponent
        if name.lowercased().hasSuffix(diagramExtension) {
            return String(name.dropLast(diagramExtension.count))
        }
        if name.lowercased().hasSuffix(".md") {
            return String(name.dropLast(3))
        }
        return name
    }

    public static func slugify(_ raw: String, fallback: String = "diagram") -> String {
        let lower = raw.lowercased()
        let allowed = lower.map { ch -> Character in
            ch.isLetter || ch.isNumber ? ch : "-"
        }
        let collapsed = String(allowed)
            .components(separatedBy: "-")
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        return collapsed.isEmpty ? fallback : collapsed
    }

    private static func assetStemAndExtension(for assetURL: URL) -> (stem: String, ext: String) {
        let name = assetURL.lastPathComponent
        if name.lowercased().hasSuffix(Self.diagramExtension) {
            return (String(name.dropLast(Self.diagramExtension.count)), Self.diagramExtension)
        }
        let ext = assetURL.pathExtension
        if !ext.isEmpty {
            return (assetURL.deletingPathExtension().lastPathComponent, ".\(ext.lowercased())")
        }
        return (name, "")
    }

    private func renameDirectory(at url: URL, to newName: String) throws -> URL {
        let clean = Self.sanitizeFileName(newName)
        guard !clean.isEmpty else { throw NotesLibraryError.invalidName }
        let parent = url.deletingLastPathComponent()
        let oldName = url.lastPathComponent
        if oldName == clean { return url.standardizedFileURL }
        let targetURL = parent.appendingPathComponent(clean, isDirectory: true)
        let isCaseOnly = oldName.compare(clean, options: .caseInsensitive) == .orderedSame
        if !isCaseOnly && fileManager.fileExists(atPath: targetURL.path) {
            throw NotesLibraryError.alreadyExists(clean)
        }
        try moveRespectingCaseOnlyRename(from: url, to: targetURL, isCaseOnly: isCaseOnly)
        updateMetaKey(in: parent, from: oldName, to: clean)
        return targetURL.standardizedFileURL
    }

    private func moveRespectingCaseOnlyRename(from src: URL, to dst: URL, isCaseOnly: Bool) throws {
        if isCaseOnly {
            let tmp = src.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)-rename-tmp")
            try fileManager.moveItem(at: src, to: tmp)
            try fileManager.moveItem(at: tmp, to: dst)
        } else {
            try fileManager.moveItem(at: src, to: dst)
        }
    }

    private func childEntries(in directory: URL, directoriesOnly: Bool) throws -> [URL] {
        let urls = try fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )
        return urls.filter { url in
            let name = url.lastPathComponent
            if name.hasPrefix(".") { return false }
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if directoriesOnly {
                if !isDir { return false }
                return name.lowercased() != Self.assetsFolderName
            } else {
                return !isDir
            }
        }
    }

    private func sortURLs(_ urls: [URL], using order: [String]) -> [URL] {
        let rankMap = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        return urls.sorted { lhs, rhs in
            let lName = lhs.lastPathComponent
            let rName = rhs.lastPathComponent
            switch (rankMap[lName], rankMap[rName]) {
            case let (l?, r?): return l < r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lName.localizedStandardCompare(rName) == .orderedAscending
            }
        }
    }

    private func uniqueDirectoryURL(baseName: String, in parent: URL) -> URL {
        var candidate = parent.appendingPathComponent(baseName, isDirectory: true)
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = parent.appendingPathComponent("\(baseName) \(counter)", isDirectory: true)
            counter += 1
        }
        return candidate
    }

    private func uniqueFileURL(baseName: String, ext: String, in parent: URL) -> URL {
        var candidate = parent.appendingPathComponent("\(baseName)\(ext)")
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = parent.appendingPathComponent("\(baseName) \(counter)\(ext)")
            counter += 1
        }
        return candidate
    }

    private func uniqueAssetFileURL(baseName: String, ext: String, in parent: URL) -> URL {
        var candidate = parent.appendingPathComponent("\(baseName)\(ext)")
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = parent.appendingPathComponent("\(baseName)-\(counter)\(ext)")
            counter += 1
        }
        return candidate
    }

    private func referencedAssetsByOtherPages(in chapterURL: URL, excluding pageURL: URL) -> Set<String> {
        let excluded = pageURL.standardizedFileURL
        guard let urls = try? fileManager.contentsOfDirectory(
            at: chapterURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var refs: Set<String> = []
        for url in urls where url.standardizedFileURL != excluded && url.lastPathComponent.lowercased().hasSuffix(".md") {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                refs.formUnion(
                    MarkdownBlockCodec.referencedInlineAssetRelativePaths(in: text).map { $0.lowercased() }
                )
            }
        }
        return refs
    }

    private func metaURL(in dir: URL) -> URL {
        dir.appendingPathComponent(Self.metaFileName)
    }

    private func readMeta(in dir: URL) -> NotesMeta {
        guard let data = try? Data(contentsOf: metaURL(in: dir)),
              let meta = try? JSONDecoder().decode(NotesMeta.self, from: data) else {
            return NotesMeta()
        }
        return meta
    }

    private func writeMeta(_ meta: NotesMeta, in dir: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(meta)
        try data.write(to: metaURL(in: dir), options: .atomic)
    }

    private func updateMetaKey(in dir: URL, from oldName: String, to newName: String) {
        var meta = readMeta(in: dir)
        var changed = false
        if let idx = meta.order.firstIndex(of: oldName) {
            meta.order[idx] = newName
            changed = true
        }
        if let icon = meta.icons.removeValue(forKey: oldName) {
            meta.icons[newName] = icon
            changed = true
        }
        if changed { try? writeMeta(meta, in: dir) }
    }

    private func removeMetaEntry(in dir: URL, named name: String) {
        var meta = readMeta(in: dir)
        var changed = false
        let oldCount = meta.order.count
        meta.order.removeAll { $0 == name }
        if meta.order.count != oldCount { changed = true }
        if meta.icons.removeValue(forKey: name) != nil { changed = true }
        if changed { try? writeMeta(meta, in: dir) }
    }

    private static func makeSnippet(in text: String, matchRange: Range<String.Index>) -> String {
        let start = text.index(matchRange.lowerBound, offsetBy: -36, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(matchRange.upperBound, offsetBy: 60, limitedBy: text.endIndex) ?? text.endIndex
        let raw = String(text[start..<end]).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return (start > text.startIndex ? "…" : "") + raw + (end < text.endIndex ? "…" : "")
    }

    private static func firstPreviewLine(in text: String) -> String {
        let line = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("![") } ?? ""
        return String(line.prefix(90))
    }

    private static func minimalDiagramJSON(id: String, title: String, sampleNodes: Bool) -> Data {
        let nodes: [DiagramNode]
        let edges: [DiagramEdge]
        if sampleNodes {
            nodes = [
                DiagramNode(id: "n1", kind: .roundedRect, x: 70, y: 120, width: 132, height: 56, text: "Idea", fillColor: .green, strokeColor: .green, strokeWidth: 1.5, fontSize: 13, zIndex: 0),
                DiagramNode(id: "n2", kind: .roundedRect, x: 264, y: 120, width: 132, height: 56, text: "Design", fillColor: .blue, strokeColor: .blue, strokeWidth: 1.5, fontSize: 13, zIndex: 1),
                DiagramNode(id: "n3", kind: .roundedRect, x: 458, y: 120, width: 132, height: 56, text: "Ship", fillColor: .orange, strokeColor: .orange, strokeWidth: 1.5, fontSize: 13, zIndex: 2)
            ]
            edges = [
                DiagramEdge(id: "e1", style: .curved, start: .nodePort(nodeId: "n1", port: .right), end: .nodePort(nodeId: "n2", port: .left), startArrow: .none, endArrow: .arrow, dashed: false, strokeColor: .neutral, strokeWidth: 1.5, label: ""),
                DiagramEdge(id: "e2", style: .curved, start: .nodePort(nodeId: "n2", port: .right), end: .nodePort(nodeId: "n3", port: .left), startArrow: .none, endArrow: .arrow, dashed: false, strokeColor: .neutral, strokeWidth: 1.5, label: "")
            ]
        } else {
            nodes = []
            edges = []
        }
        let doc = DiagramDocument(version: 1, id: id, title: title, canvas: DiagramCanvasState(), nodes: nodes, edges: edges)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(doc)) ?? Data("{}".utf8)
    }
}
