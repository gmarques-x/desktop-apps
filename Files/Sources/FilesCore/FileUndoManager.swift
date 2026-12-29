import Foundation

public struct UndoMovePair: Equatable, Sendable {
    public let originalURL: URL
    public let currentURL: URL

    public init(originalURL: URL, currentURL: URL) {
        self.originalURL = FileEntry.standardize(originalURL)
        self.currentURL = FileEntry.standardize(currentURL)
    }
}

public struct UndoTrashPair: Equatable, Sendable {
    public let originalURL: URL
    public let trashedURL: URL

    public init(originalURL: URL, trashedURL: URL) {
        self.originalURL = FileEntry.standardize(originalURL)
        self.trashedURL = FileEntry.standardize(trashedURL)
    }
}

public enum UndoableFileOperation: Equatable, Sendable {
    case move(pairs: [UndoMovePair])
    case rename(pairs: [UndoMovePair])
    case copy(createdURLs: [URL])
    case restoreTrashedCopy(pairs: [UndoTrashPair])
    case duplicate(createdURLs: [URL])
    case restoreTrashedDuplicate(pairs: [UndoTrashPair])
    case createFolder(url: URL)
    case recreateFolder(url: URL)
    case createSymlink(url: URL, targetPath: String)
    case recreateSymlink(url: URL, targetPath: String)
    case trash(pairs: [UndoTrashPair])
    case retrash(urls: [URL])

    public var actionTitle: String {
        switch self {
        case let .move(pairs):
            return pairs.count == 1 ? "Move “\(pairs[0].originalURL.lastPathComponent)”" : "Move \(pairs.count) Items"
        case let .rename(pairs):
            return pairs.count == 1 ? "Rename “\(pairs[0].originalURL.lastPathComponent)”" : "Batch Rename \(pairs.count) Items"
        case let .copy(urls):
            return urls.count == 1 ? "Copy “\(urls[0].lastPathComponent)”" : "Copy \(urls.count) Items"
        case let .restoreTrashedCopy(pairs):
            return pairs.count == 1 ? "Copy “\(pairs[0].originalURL.lastPathComponent)”" : "Copy \(pairs.count) Items"
        case let .duplicate(urls):
            return urls.count == 1 ? "Duplicate “\(urls[0].lastPathComponent)”" : "Duplicate \(urls.count) Items"
        case let .restoreTrashedDuplicate(pairs):
            return pairs.count == 1 ? "Duplicate “\(pairs[0].originalURL.lastPathComponent)”" : "Duplicate \(pairs.count) Items"
        case let .createFolder(url), let .recreateFolder(url):
            return "Create Folder “\(url.lastPathComponent)”"
        case let .createSymlink(url, _), let .recreateSymlink(url, _):
            return "Create Symlink “\(url.lastPathComponent)”"
        case let .trash(pairs):
            return pairs.count == 1 ? "Trash “\(pairs[0].originalURL.lastPathComponent)”" : "Trash \(pairs.count) Items"
        case let .retrash(urls):
            return urls.count == 1 ? "Trash “\(urls[0].lastPathComponent)”" : "Trash \(urls.count) Items"
        }
    }
}

public enum FileUndoError: LocalizedError, Equatable, Sendable {
    case nothingToUndo
    case nothingToRedo
    case sourceMissing(String)
    case destinationConflict(String)
    case folderNotEmpty(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .nothingToUndo:
            return "There is no file operation to undo."
        case .nothingToRedo:
            return "There is no file operation to redo."
        case let .sourceMissing(name):
            return "Cannot undo/redo because “\(name)” no longer exists at its expected location."
        case let .destinationConflict(name):
            return "Cannot undo/redo safely because another item named “\(name)” already exists at the destination."
        case let .folderNotEmpty(name):
            return "Cannot undo creating “\(name)” because the folder is no longer empty."
        case let .failed(msg):
            return msg
        }
    }
}

public struct FileUndoExecutionResult: Equatable, Sendable {
    public let affectedDirectories: Set<String>
    public let restoredOrAffectedURLs: [URL]
    public let inverseOperation: UndoableFileOperation

    public init(
        affectedDirectories: Set<String>,
        restoredOrAffectedURLs: [URL],
        inverseOperation: UndoableFileOperation
    ) {
        self.affectedDirectories = affectedDirectories
        self.restoredOrAffectedURLs = restoredOrAffectedURLs
        self.inverseOperation = inverseOperation
    }
}

/// Manages a bounded undo/redo stack of reversible filesystem operations with strict
/// conflict preflight checks so undo/redo never silently overwrites newer user data.
public final class FileUndoStack: @unchecked Sendable {
    private let lock = NSLock()
    private var undoEntries: [UndoableFileOperation] = []
    private var redoEntries: [UndoableFileOperation] = []
    private let maxDepth: Int

    public init(maxDepth: Int = 50) {
        self.maxDepth = max(1, maxDepth)
    }

    public var canUndo: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !undoEntries.isEmpty
    }

    public var canRedo: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !redoEntries.isEmpty
    }

    public var undoActionTitle: String? {
        lock.lock()
        defer { lock.unlock() }
        return undoEntries.last?.actionTitle
    }

    public var redoActionTitle: String? {
        lock.lock()
        defer { lock.unlock() }
        return redoEntries.last?.actionTitle
    }

    public func record(_ operation: UndoableFileOperation) {
        lock.lock()
        undoEntries.append(operation)
        if undoEntries.count > maxDepth {
            undoEntries.removeFirst(undoEntries.count - maxDepth)
        }
        redoEntries.removeAll()
        lock.unlock()
    }

    public func clear() {
        lock.lock()
        undoEntries.removeAll()
        redoEntries.removeAll()
        lock.unlock()
    }

    public func undo(
        trashHandler: any TrashHandling = SystemTrashHandler(),
        fileManager fm: FileManager = .default
    ) throws -> FileUndoExecutionResult {
        lock.lock()
        guard let op = undoEntries.last else {
            lock.unlock()
            throw FileUndoError.nothingToUndo
        }
        lock.unlock()

        let result = try Self.executeReverse(of: op, isUndo: true, trashHandler: trashHandler, fileManager: fm)

        lock.lock()
        if !undoEntries.isEmpty {
            undoEntries.removeLast()
        }
        redoEntries.append(result.inverseOperation)
        lock.unlock()
        return result
    }

    public func redo(
        trashHandler: any TrashHandling = SystemTrashHandler(),
        fileManager fm: FileManager = .default
    ) throws -> FileUndoExecutionResult {
        lock.lock()
        guard let op = redoEntries.last else {
            lock.unlock()
            throw FileUndoError.nothingToRedo
        }
        lock.unlock()

        let result = try Self.executeReverse(of: op, isUndo: false, trashHandler: trashHandler, fileManager: fm)

        lock.lock()
        if !redoEntries.isEmpty {
            redoEntries.removeLast()
        }
        undoEntries.append(result.inverseOperation)
        lock.unlock()
        return result
    }

    // MARK: - Conflict-Safe Reversible Execution

    private static func executeReverse(
        of operation: UndoableFileOperation,
        isUndo: Bool,
        trashHandler: any TrashHandling,
        fileManager fm: FileManager
    ) throws -> FileUndoExecutionResult {
        var affectedDirs = Set<String>()

        switch operation {
        case let .move(pairs):
            let mapping = pairs.map { (from: $0.currentURL, to: $0.originalURL) }
            try executeSafeBatchMove(mapping, fileManager: fm)
            for pair in mapping {
                affectedDirs.insert(pair.from.deletingLastPathComponent().path)
                affectedDirs.insert(pair.to.deletingLastPathComponent().path)
            }
            let inversePairs = pairs.map { UndoMovePair(originalURL: $0.currentURL, currentURL: $0.originalURL) }
            return FileUndoExecutionResult(
                affectedDirectories: affectedDirs,
                restoredOrAffectedURLs: mapping.map(\.to),
                inverseOperation: .move(pairs: inversePairs)
            )

        case let .rename(pairs):
            let mapping = pairs.map { (from: $0.currentURL, to: $0.originalURL) }
            try executeSafeBatchMove(mapping, fileManager: fm)
            for pair in mapping {
                affectedDirs.insert(pair.from.deletingLastPathComponent().path)
                affectedDirs.insert(pair.to.deletingLastPathComponent().path)
            }
            let inversePairs = pairs.map { UndoMovePair(originalURL: $0.currentURL, currentURL: $0.originalURL) }
            return FileUndoExecutionResult(
                affectedDirectories: affectedDirs,
                restoredOrAffectedURLs: mapping.map(\.to),
                inverseOperation: .rename(pairs: inversePairs)
            )

        case let .copy(createdURLs), let .duplicate(createdURLs):
            let isCopyOp: Bool = {
                if case .copy = operation { return true }
                return false
            }()
            var trashedPairs: [UndoTrashPair] = []
            for url in createdURLs {
                guard FileTreeService.itemExistsOnDisk(atPath: url.path) else {
                    throw FileUndoError.sourceMissing(url.lastPathComponent)
                }
            }
            do {
                for url in createdURLs {
                    affectedDirs.insert(url.deletingLastPathComponent().path)
                    guard let trashed = try trashHandler.trashItem(at: url) else {
                        throw FileUndoError.failed("Could not move item “\(url.lastPathComponent)” to Trash.")
                    }
                    affectedDirs.insert(trashed.deletingLastPathComponent().path)
                    trashedPairs.append(UndoTrashPair(originalURL: url, trashedURL: trashed))
                }
            } catch {
                // Roll back already trashed items on partial failure
                for pair in trashedPairs.reversed() {
                    try? fm.moveItem(at: pair.trashedURL, to: pair.originalURL)
                }
                throw error
            }
            return FileUndoExecutionResult(
                affectedDirectories: affectedDirs,
                restoredOrAffectedURLs: [],
                inverseOperation: isCopyOp ? .restoreTrashedCopy(pairs: trashedPairs) : .restoreTrashedDuplicate(pairs: trashedPairs)
            )

        case let .restoreTrashedCopy(pairs), let .restoreTrashedDuplicate(pairs):
            let isCopyOp: Bool = {
                if case .restoreTrashedCopy = operation { return true }
                return false
            }()
            for pair in pairs {
                guard FileTreeService.itemExistsOnDisk(atPath: pair.trashedURL.path) else {
                    throw FileUndoError.sourceMissing(pair.originalURL.lastPathComponent)
                }
                guard !FileTreeService.itemExistsOnDisk(atPath: pair.originalURL.path) else {
                    throw FileUndoError.destinationConflict(pair.originalURL.lastPathComponent)
                }
            }
            var restored: [UndoTrashPair] = []
            do {
                for pair in pairs {
                    try fm.moveItem(at: pair.trashedURL, to: pair.originalURL)
                    affectedDirs.insert(pair.originalURL.deletingLastPathComponent().path)
                    affectedDirs.insert(pair.trashedURL.deletingLastPathComponent().path)
                    restored.append(pair)
                }
            } catch {
                for pair in restored.reversed() {
                    try? fm.moveItem(at: pair.originalURL, to: pair.trashedURL)
                }
                throw error
            }
            let restoredURLs = restored.map(\.originalURL)
            return FileUndoExecutionResult(
                affectedDirectories: affectedDirs,
                restoredOrAffectedURLs: restoredURLs,
                inverseOperation: isCopyOp ? .copy(createdURLs: restoredURLs) : .duplicate(createdURLs: restoredURLs)
            )

        case let .createFolder(url):
            affectedDirs.insert(url.deletingLastPathComponent().path)
            guard FileTreeService.itemExistsOnDisk(atPath: url.path) else {
                throw FileUndoError.sourceMissing(url.lastPathComponent)
            }
            let contents = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
            guard contents.isEmpty else {
                throw FileUndoError.folderNotEmpty(url.lastPathComponent)
            }
            try fm.removeItem(at: url)
            return FileUndoExecutionResult(
                affectedDirectories: affectedDirs,
                restoredOrAffectedURLs: [],
                inverseOperation: .recreateFolder(url: url)
            )

        case let .recreateFolder(url):
            affectedDirs.insert(url.deletingLastPathComponent().path)
            guard !FileTreeService.itemExistsOnDisk(atPath: url.path) else {
                throw FileUndoError.destinationConflict(url.lastPathComponent)
            }
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            return FileUndoExecutionResult(
                affectedDirectories: affectedDirs,
                restoredOrAffectedURLs: [url],
                inverseOperation: .createFolder(url: url)
            )

        case let .createSymlink(url, targetPath):
            affectedDirs.insert(url.deletingLastPathComponent().path)
            guard (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil else {
                throw FileUndoError.sourceMissing(url.lastPathComponent)
            }
            try fm.removeItem(at: url)
            return FileUndoExecutionResult(
                affectedDirectories: affectedDirs,
                restoredOrAffectedURLs: [],
                inverseOperation: .recreateSymlink(url: url, targetPath: targetPath)
            )

        case let .recreateSymlink(url, targetPath):
            affectedDirs.insert(url.deletingLastPathComponent().path)
            guard !FileTreeService.itemExistsOnDisk(atPath: url.path) else {
                throw FileUndoError.destinationConflict(url.lastPathComponent)
            }
            try fm.createSymbolicLink(atPath: url.path, withDestinationPath: targetPath)
            return FileUndoExecutionResult(
                affectedDirectories: affectedDirs,
                restoredOrAffectedURLs: [url],
                inverseOperation: .createSymlink(url: url, targetPath: targetPath)
            )

        case let .trash(pairs):
            // Undo trash -> restore trashed items back to originalURL after verifying zero conflicts
            for pair in pairs {
                guard FileTreeService.itemExistsOnDisk(atPath: pair.trashedURL.path) else {
                    throw FileUndoError.sourceMissing(pair.originalURL.lastPathComponent)
                }
                guard !FileTreeService.itemExistsOnDisk(atPath: pair.originalURL.path) else {
                    throw FileUndoError.destinationConflict(pair.originalURL.lastPathComponent)
                }
                let parent = pair.originalURL.deletingLastPathComponent()
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: parent.path, isDirectory: &isDir), isDir.boolValue else {
                    throw FileUndoError.failed("Original folder “\(parent.lastPathComponent)” no longer exists.")
                }
            }
            var restoredPairs: [UndoTrashPair] = []
            do {
                for pair in pairs {
                    try fm.moveItem(at: pair.trashedURL, to: pair.originalURL)
                    affectedDirs.insert(pair.originalURL.deletingLastPathComponent().path)
                    affectedDirs.insert(pair.trashedURL.deletingLastPathComponent().path)
                    restoredPairs.append(pair)
                }
            } catch {
                for pair in restoredPairs.reversed() {
                    try? fm.moveItem(at: pair.originalURL, to: pair.trashedURL)
                }
                throw error
            }
            let restoredURLs = restoredPairs.map(\.originalURL)
            return FileUndoExecutionResult(
                affectedDirectories: affectedDirs,
                restoredOrAffectedURLs: restoredURLs,
                inverseOperation: .retrash(urls: restoredURLs)
            )

        case let .retrash(urls):
            // Redo trash -> re-trash originalURLs
            for url in urls {
                guard FileTreeService.itemExistsOnDisk(atPath: url.path) else {
                    throw FileUndoError.sourceMissing(url.lastPathComponent)
                }
            }
            var newTrashedPairs: [UndoTrashPair] = []
            do {
                for url in urls {
                    affectedDirs.insert(url.deletingLastPathComponent().path)
                    guard let newTrashURL = try trashHandler.trashItem(at: url) else {
                        throw FileUndoError.failed("Could not re-trash “\(url.lastPathComponent)”.")
                    }
                    affectedDirs.insert(newTrashURL.deletingLastPathComponent().path)
                    newTrashedPairs.append(UndoTrashPair(originalURL: url, trashedURL: newTrashURL))
                }
            } catch {
                for pair in newTrashedPairs.reversed() {
                    try? fm.moveItem(at: pair.trashedURL, to: pair.originalURL)
                }
                throw error
            }
            return FileUndoExecutionResult(
                affectedDirectories: affectedDirs,
                restoredOrAffectedURLs: [],
                inverseOperation: .trash(pairs: newTrashedPairs)
            )
        }
    }

    /// Executes a batch of `(from, to)` moves/renames with full preflight conflict validation
    /// and two-phase temporary staging to handle cyclic/chained renames cleanly.
    internal static func executeSafeBatchMove(
        _ pairs: [(from: URL, to: URL)],
        fileManager fm: FileManager = .default
    ) throws {
        let sourcePathsLower = Set(pairs.map { $0.from.path.lowercased() })
        var destPathsLower = Set<String>()

        // Preflight every pair before mutating anything
        for pair in pairs {
            guard FileTreeService.itemExistsOnDisk(atPath: pair.from.path) else {
                throw FileUndoError.sourceMissing(pair.from.lastPathComponent)
            }
            let destLower = pair.to.path.lowercased()
            if !destPathsLower.insert(destLower).inserted {
                throw FileUndoError.destinationConflict(pair.to.lastPathComponent)
            }
            let parent = pair.to.deletingLastPathComponent()
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: parent.path, isDirectory: &isDir), isDir.boolValue else {
                throw FileUndoError.failed("Destination folder “\(parent.lastPathComponent)” no longer exists.")
            }
            if pair.from.path != pair.to.path {
                // Allow overwriting a destination ONLY if that destination is itself one of the sources being moved in this batch
                if !sourcePathsLower.contains(destLower) && FileTreeService.itemExistsOnDisk(atPath: pair.to.path) {
                    throw FileUndoError.destinationConflict(pair.to.lastPathComponent)
                }
            }
        }

        // Phase 1: Stage to unique temporary names in each source's parent directory
        var staged: [(originalFrom: URL, tempURL: URL, finalTo: URL)] = []
        do {
            for pair in pairs where pair.from.path != pair.to.path {
                let tempURL = pair.from.deletingLastPathComponent()
                    .appendingPathComponent(".files-rename-stage-\(UUID().uuidString)")
                try fm.moveItem(at: pair.from, to: tempURL)
                staged.append((pair.from, tempURL, pair.to))
            }
        } catch {
            // Roll back phase 1
            for item in staged.reversed() {
                try? fm.moveItem(at: item.tempURL, to: item.originalFrom)
            }
            throw error
        }

        // Phase 2: Move from temporary names to final destinations
        var committed: [(originalFrom: URL, tempURL: URL, finalTo: URL)] = []
        do {
            for item in staged {
                try fm.moveItem(at: item.tempURL, to: item.finalTo)
                committed.append(item)
            }
        } catch {
            // Best-effort rollback of both phases
            for item in committed.reversed() {
                try? fm.moveItem(at: item.finalTo, to: item.tempURL)
            }
            for item in staged.reversed() {
                try? fm.moveItem(at: item.tempURL, to: item.originalFrom)
            }
            throw error
        }
    }
}
