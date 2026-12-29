import Foundation

public enum GitFileStatus: String, Codable, Equatable, Sendable {
    case modified
    case added
    case untracked
    case renamed
    case deleted
    case conflict
    case ignored

    public var badge: String {
        switch self {
        case .modified: return "M"
        case .added: return "A"
        case .untracked: return "?"
        case .renamed: return "R"
        case .deleted: return "D"
        case .conflict: return "U"
        case .ignored: return "!"
        }
    }

    public var label: String {
        switch self {
        case .modified: return "Modified"
        case .added: return "Added"
        case .untracked: return "Untracked"
        case .renamed: return "Renamed"
        case .deleted: return "Deleted"
        case .conflict: return "Conflict"
        case .ignored: return "Ignored"
        }
    }
}

public struct GitDirectorySnapshot: Equatable, Sendable {
    public let repositoryRoot: URL
    public let branchName: String?
    public let statusByPath: [String: GitFileStatus]
    public let dirtyFolderPaths: Set<String>

    public init(
        repositoryRoot: URL,
        branchName: String?,
        statusByPath: [String: GitFileStatus],
        dirtyFolderPaths: Set<String>
    ) {
        self.repositoryRoot = FileEntry.standardize(repositoryRoot)
        self.branchName = branchName
        self.statusByPath = statusByPath
        self.dirtyFolderPaths = dirtyFolderPaths
    }

    public func status(for url: URL) -> GitFileStatus? {
        let stdPath = FileEntry.standardize(url).path
        if let direct = statusByPath[stdPath] {
            return direct
        }
        let resolvedPath = FileEntry.standardize(url.resolvingSymlinksInPath()).path
        if let resolved = statusByPath[resolvedPath] {
            return resolved
        }
        if dirtyFolderPaths.contains(stdPath) || dirtyFolderPaths.contains(resolvedPath) {
            return .modified
        }
        return nil
    }
}

public enum GitStatusService {
    public static func findRepositoryRoot(for directory: URL, fileManager fm: FileManager = .default) -> URL? {
        var current = FileEntry.standardize(directory.resolvingSymlinksInPath())
        var depth = 0
        while depth < 64 {
            depth += 1
            let gitEntry = current.appendingPathComponent(".git")
            if fm.fileExists(atPath: gitEntry.path) {
                return current
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        return nil
    }

    public static func inspect(
        directory: URL,
        cancellation: SearchCancellationToken = SearchCancellationToken()
    ) -> GitDirectorySnapshot? {
        guard !cancellation.isCancelled,
              let repoRoot = findRepositoryRoot(for: directory) else {
            return nil
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = [
            "-C", repoRoot.path,
            "--no-optional-locks",
            "status",
            "--porcelain=v1",
            "-z",
            "-b",
            "--untracked-files=normal"
        ]
        var env = ProcessInfo.processInfo.environment
        env["GIT_CONFIG_NOSYSTEM"] = "1"
        env["GIT_CONFIG_GLOBAL"] = "/dev/null"
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let watchTask = Task.detached(priority: .utility) {
            let deadline = Date().addingTimeInterval(3.0)
            while process.isRunning {
                if cancellation.isCancelled || Date() > deadline {
                    process.terminate()
                    return
                }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchTask.cancel()

        guard !cancellation.isCancelled, process.terminationStatus == 0 else {
            return nil
        }

        return parsePorcelainZ(data: data, repoRoot: repoRoot)
    }

    public static func parsePorcelainZ(data: Data, repoRoot: URL) -> GitDirectorySnapshot {
        let stdRoot = FileEntry.standardize(repoRoot)
        let records = data.split(separator: 0, omittingEmptySubsequences: false)
        var branchName: String?
        var statusByPath: [String: GitFileStatus] = [:]
        var dirtyFolders = Set<String>()

        var i = 0
        while i < records.count {
            guard let record = String(data: records[i], encoding: .utf8), !record.isEmpty else {
                i += 1
                continue
            }

            if record.hasPrefix("## ") {
                let rawBranch = String(record.dropFirst(3))
                if let dots = rawBranch.range(of: "...") {
                    branchName = String(rawBranch[..<dots.lowerBound])
                } else if rawBranch.hasPrefix("No commits yet on ") {
                    branchName = String(rawBranch.dropFirst("No commits yet on ".count))
                } else if rawBranch.hasPrefix("HEAD (no branch)") {
                    branchName = "HEAD (detached)"
                } else {
                    branchName = rawBranch.split(separator: " ").first.map(String.init) ?? rawBranch
                }
                i += 1
                continue
            }

            guard record.count >= 4 else {
                i += 1
                continue
            }

            let idxChar = record[record.startIndex]
            let wtChar = record[record.index(after: record.startIndex)]
            let relPathStart = record.index(record.startIndex, offsetBy: 3)
            var relPath = String(record[relPathStart...])
            while relPath.hasSuffix("/") { relPath.removeLast() }

            // Renamed/copied records carry the original path in the next NUL-separated token
            if idxChar == "R" || idxChar == "C" || wtChar == "R" || wtChar == "C" {
                i += 2
            } else {
                i += 1
            }

            guard !relPath.isEmpty else { continue }
            let status = classifyStatus(indexChar: idxChar, worktreeChar: wtChar)
            let fullURL = FileEntry.standardize(stdRoot.appendingPathComponent(relPath))
            statusByPath[fullURL.path] = status

            // Mark ancestor directories inside repoRoot as dirty
            var ancestor = fullURL.deletingLastPathComponent()
            while ancestor.path.count > stdRoot.path.count {
                dirtyFolders.insert(ancestor.path)
                let parent = ancestor.deletingLastPathComponent()
                if parent.path == ancestor.path { break }
                ancestor = parent
            }
        }

        return GitDirectorySnapshot(
            repositoryRoot: stdRoot,
            branchName: branchName,
            statusByPath: statusByPath,
            dirtyFolderPaths: dirtyFolders
        )
    }

    private static func classifyStatus(indexChar: Character, worktreeChar: Character) -> GitFileStatus {
        if indexChar == "U" || worktreeChar == "U" || (indexChar == "A" && worktreeChar == "A") || (indexChar == "D" && worktreeChar == "D") {
            return .conflict
        }
        if indexChar == "?" && worktreeChar == "?" { return .untracked }
        if indexChar == "!" && worktreeChar == "!" { return .ignored }
        if indexChar == "R" || worktreeChar == "R" { return .renamed }
        if indexChar == "A" || worktreeChar == "A" { return .added }
        if indexChar == "D" || worktreeChar == "D" { return .deleted }
        return .modified
    }
}
