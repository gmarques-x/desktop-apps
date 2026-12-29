import Foundation

public enum ArchiveFormat: String, CaseIterable, Equatable, Sendable {
    case zip
    case tar
    case tarGz
    case tarBz2
    case tarXz

    public static func detect(for url: URL) -> ArchiveFormat? {
        let lower = url.lastPathComponent.lowercased()
        if lower.hasSuffix(".tar.gz") || lower.hasSuffix(".tgz") { return .tarGz }
        if lower.hasSuffix(".tar.bz2") || lower.hasSuffix(".tbz2") || lower.hasSuffix(".tbz") { return .tarBz2 }
        if lower.hasSuffix(".tar.xz") || lower.hasSuffix(".txz") { return .tarXz }
        if lower.hasSuffix(".tar") { return .tar }
        if lower.hasSuffix(".zip") { return .zip }
        return nil
    }

    public var baseNameStripSuffixes: [String] {
        switch self {
        case .zip: return [".zip"]
        case .tar: return [".tar"]
        case .tarGz: return [".tar.gz", ".tgz"]
        case .tarBz2: return [".tar.bz2", ".tbz2", ".tbz"]
        case .tarXz: return [".tar.xz", ".txz"]
        }
    }
}

public enum ArchiveError: LocalizedError, Equatable, Sendable {
    case emptySelection
    case unsupportedFormat(String)
    case unsafeArchivePath(String)
    case symlinkEscape(String)
    case cancelled
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptySelection:
            return "Select at least one item to archive."
        case let .unsupportedFormat(name):
            return "“\(name)” is not a supported archive format (.zip, .tar, .tar.gz, .tgz, .tar.bz2, .tar.xz)."
        case let .unsafeArchivePath(entry):
            return "Blocked unsafe archive entry “\(entry)” (path traversal or absolute path detected)."
        case let .symlinkEscape(entry):
            return "Blocked unsafe symlink “\(entry)” pointing outside the extraction folder."
        case .cancelled:
            return "Archive operation was cancelled."
        case let .commandFailed(msg):
            return msg
        }
    }
}

public enum ArchiveService {
    /// Validates every entry path inside an archive before extraction to prevent Zip-Slip / path-traversal attacks.
    public static func validateEntryPaths(_ rawEntries: [String], destinationRoot: URL) throws {
        let canonicalRoot = FileEntry.standardize(destinationRoot.resolvingSymlinksInPath()).path
        for raw in rawEntries {
            let trimmed = raw.trimmingCharacters(in: .newlines)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("/") || trimmed.hasPrefix("\\") {
                throw ArchiveError.unsafeArchivePath(trimmed)
            }
            let normalizedSlashes = trimmed.replacingOccurrences(of: "\\", with: "/")
            let components = normalizedSlashes.split(separator: "/").map(String.init)
            if components.contains("..") {
                throw ArchiveError.unsafeArchivePath(trimmed)
            }
            let candidate = FileEntry.standardize(URL(fileURLWithPath: canonicalRoot).appendingPathComponent(normalizedSlashes)).path
            if candidate != canonicalRoot && !candidate.hasPrefix(canonicalRoot + "/") {
                throw ArchiveError.unsafeArchivePath(trimmed)
            }
        }
    }

    /// Scans an extracted staging directory to verify no symlink escapes outside `stagingRoot`.
    public static func validateExtractedSymlinks(in stagingRoot: URL, fileManager fm: FileManager = .default) throws {
        let canonicalRoot = FileEntry.standardize(stagingRoot.resolvingSymlinksInPath()).path
        guard let enumerator = fm.enumerator(
            at: stagingRoot,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return
        }
        for case let itemURL as URL in enumerator {
            let vals = try? itemURL.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard vals?.isSymbolicLink == true else { continue }
            guard let target = try? fm.destinationOfSymbolicLink(atPath: itemURL.path) else {
                throw ArchiveError.symlinkEscape(itemURL.lastPathComponent)
            }
            let resolved: URL
            if target.hasPrefix("/") {
                resolved = FileEntry.standardize(URL(fileURLWithPath: target))
            } else {
                resolved = FileEntry.standardize(itemURL.deletingLastPathComponent().appendingPathComponent(target))
            }
            let resolvedCanonical = FileEntry.standardize(resolved.resolvingSymlinksInPath()).path
            if resolvedCanonical != canonicalRoot && !resolvedCanonical.hasPrefix(canonicalRoot + "/") {
                throw ArchiveError.symlinkEscape(itemURL.lastPathComponent)
            }
        }
    }

    @discardableResult
    public static func createZip(
        sources: [URL],
        in destinationDir: URL? = nil,
        archiveName: String? = nil,
        cancellation: SearchCancellationToken = SearchCancellationToken()
    ) throws -> URL {
        let pruned = FileTreeService.pruneDescendantURLs(sources)
        guard let first = pruned.first else {
            throw ArchiveError.emptySelection
        }
        let fm = FileManager.default
        let targetDir = FileEntry.standardize(destinationDir ?? first.deletingLastPathComponent())
        let desiredBase: String
        if let archiveName, !archiveName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let clean = try FileTreeService.validateName(archiveName, itemLabel: "Archive name")
            desiredBase = clean.lowercased().hasSuffix(".zip") ? clean : "\(clean).zip"
        } else if pruned.count == 1 {
            desiredBase = "\(first.lastPathComponent).zip"
        } else {
            desiredBase = "Archive.zip"
        }
        let finalZipURL = FileEntry.standardize(
            FileTreeService.uniqueURL(forDesiredURL: targetDir.appendingPathComponent(desiredBase), fileManager: fm)
        )

        // Stage into a temporary directory when archiving multiple items or items from different folders
        let stagingDir = targetDir.appendingPathComponent(".files-zip-stage-\(UUID().uuidString)", isDirectory: true)
        let tempZipURL = targetDir.appendingPathComponent(".files-zip-tmp-\(UUID().uuidString).zip")
        defer {
            try? fm.removeItem(at: stagingDir)
            try? fm.removeItem(at: tempZipURL)
        }

        if pruned.count == 1 {
            try runCommand(
                executable: "/usr/bin/ditto",
                arguments: ["-c", "-k", "--sequesterRsrc", "--keepParent", first.path, tempZipURL.path],
                cancellation: cancellation
            )
        } else {
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            for src in pruned {
                if cancellation.isCancelled { throw ArchiveError.cancelled }
                let dest = FileTreeService.uniqueURL(
                    forDesiredURL: stagingDir.appendingPathComponent(src.lastPathComponent),
                    fileManager: fm
                )
                try fm.copyItem(at: src, to: dest)
            }
            try runCommand(
                executable: "/usr/bin/ditto",
                arguments: ["-c", "-k", "--sequesterRsrc", stagingDir.path, tempZipURL.path],
                cancellation: cancellation
            )
        }

        if cancellation.isCancelled { throw ArchiveError.cancelled }
        try fm.moveItem(at: tempZipURL, to: finalZipURL)
        return finalZipURL
    }

    /// Safely inspects and extracts an archive into a new conflict-free destination directory
    /// after validating every entry path and checking extracted symlinks for escapes.
    @discardableResult
    public static func extractArchive(
        at archiveURL: URL,
        into destinationParent: URL? = nil,
        cancellation: SearchCancellationToken = SearchCancellationToken()
    ) throws -> URL {
        let stdArchive = FileEntry.standardize(archiveURL)
        guard let format = ArchiveFormat.detect(for: stdArchive) else {
            throw ArchiveError.unsupportedFormat(stdArchive.lastPathComponent)
        }

        let fm = FileManager.default
        let parent = FileEntry.standardize(destinationParent ?? stdArchive.deletingLastPathComponent())

        // 1. List and pre-validate all entries before writing anything to disk
        let entries = try listArchiveEntries(at: stdArchive, format: format, cancellation: cancellation)
        try validateEntryPaths(entries, destinationRoot: parent)

        if cancellation.isCancelled { throw ArchiveError.cancelled }

        // 2. Extract into isolated staging folder
        let stagingDir = parent.appendingPathComponent(".files-extract-stage-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        switch format {
        case .zip:
            try runCommand(
                executable: "/usr/bin/unzip",
                arguments: ["-q", "-o", stdArchive.path, "-d", stagingDir.path],
                cancellation: cancellation
            )
        case .tar, .tarGz, .tarBz2, .tarXz:
            try runCommand(
                executable: "/usr/bin/tar",
                arguments: ["-xf", stdArchive.path, "-C", stagingDir.path],
                cancellation: cancellation
            )
        }

        if cancellation.isCancelled { throw ArchiveError.cancelled }

        // 3. Verify no extracted symlinks point outside stagingDir
        try validateExtractedSymlinks(in: stagingDir, fileManager: fm)

        // 4. Derive clean conflict-free destination folder name
        var folderBase = stdArchive.lastPathComponent
        let lowerBase = folderBase.lowercased()
        for suffix in format.baseNameStripSuffixes where lowerBase.hasSuffix(suffix) {
            folderBase = String(folderBase.dropLast(suffix.count))
            break
        }
        if folderBase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            folderBase = "Extracted Archive"
        }

        // Remove macOS __MACOSX metadata sidecar if present before moving out of staging
        let macOSXSidecar = stagingDir.appendingPathComponent("__MACOSX")
        if FileTreeService.itemExistsOnDisk(atPath: macOSXSidecar.path) {
            try? fm.removeItem(at: macOSXSidecar)
        }
        let topLevel = (try? fm.contentsOfDirectory(at: stagingDir, includingPropertiesForKeys: nil, options: [])) ?? []

        let targetURL: URL
        if topLevel.count == 1, let onlyItem = topLevel.first {
            let desired = parent.appendingPathComponent(onlyItem.lastPathComponent)
            targetURL = FileEntry.standardize(FileTreeService.uniqueURL(forDesiredURL: desired, fileManager: fm))
            try fm.moveItem(at: onlyItem, to: targetURL)
        } else {
            let desired = parent.appendingPathComponent(folderBase, isDirectory: true)
            targetURL = FileEntry.standardize(FileTreeService.uniqueURL(forDesiredURL: desired, fileManager: fm))
            try fm.moveItem(at: stagingDir, to: targetURL)
        }

        return targetURL
    }

    public static func listArchiveEntries(
        at archiveURL: URL,
        format: ArchiveFormat,
        cancellation: SearchCancellationToken = SearchCancellationToken()
    ) throws -> [String] {
        let output: String
        switch format {
        case .zip:
            output = try runCommandCapturingOutput(
                executable: "/usr/bin/unzip",
                arguments: ["-Z1", archiveURL.path],
                cancellation: cancellation
            )
        case .tar, .tarGz, .tarBz2, .tarXz:
            output = try runCommandCapturingOutput(
                executable: "/usr/bin/tar",
                arguments: ["-tf", archiveURL.path],
                cancellation: cancellation
            )
        }
        return output.split(whereSeparator: \.isNewline).map(String.init)
    }

    private static func runCommand(
        executable: String,
        arguments: [String],
        cancellation: SearchCancellationToken
    ) throws {
        _ = try runCommandCapturingOutput(executable: executable, arguments: arguments, cancellation: cancellation)
    }

    private static func runCommandCapturingOutput(
        executable: String,
        arguments: [String],
        cancellation: SearchCancellationToken
    ) throws -> String {
        if cancellation.isCancelled { throw ArchiveError.cancelled }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
        } catch {
            throw ArchiveError.commandFailed(error.localizedDescription)
        }

        let watch = Task.detached(priority: .utility) {
            while process.isRunning {
                if cancellation.isCancelled {
                    process.terminate()
                    return
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watch.cancel()

        if cancellation.isCancelled {
            throw ArchiveError.cancelled
        }
        guard process.terminationStatus == 0 else {
            let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw ArchiveError.commandFailed(errStr.isEmpty ? "Archive command failed with exit status \(process.terminationStatus)." : errStr)
        }
        return String(data: outData, encoding: .utf8) ?? ""
    }
}
