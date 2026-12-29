import Foundation

public enum FileConflictResolution: String, Codable, Equatable, Sendable {
    case skip
    case replace
    case keepBoth
    case cancel
}

public struct FileConflictDecision: Equatable, Sendable {
    public let resolution: FileConflictResolution
    public let applyToAll: Bool

    public init(resolution: FileConflictResolution, applyToAll: Bool = false) {
        self.resolution = resolution
        self.applyToAll = applyToAll
    }
}

public struct FileConflictInfo: Equatable, Sendable {
    public let sourceURL: URL
    public let destinationURL: URL
    public let sourceSize: Int64?
    public let sourceModifiedDate: Date?
    public let destinationSize: Int64?
    public let destinationModifiedDate: Date?
    public let isDirectory: Bool
    public let remainingConflictsCount: Int

    public init(
        sourceURL: URL,
        destinationURL: URL,
        sourceSize: Int64?,
        sourceModifiedDate: Date?,
        destinationSize: Int64?,
        destinationModifiedDate: Date?,
        isDirectory: Bool,
        remainingConflictsCount: Int
    ) {
        self.sourceURL = FileEntry.standardize(sourceURL)
        self.destinationURL = FileEntry.standardize(destinationURL)
        self.sourceSize = sourceSize
        self.sourceModifiedDate = sourceModifiedDate
        self.destinationSize = destinationSize
        self.destinationModifiedDate = destinationModifiedDate
        self.isDirectory = isDirectory
        self.remainingConflictsCount = remainingConflictsCount
    }
}

public enum FileOperationKind: String, Codable, Equatable, Sendable {
    case copy
    case move
    case duplicate
    case trash
    case rename
    case batchRename
    case createFolder
    case createSymlink
    case archive
    case extract
    case permissions
    case undo
    case redo

    public var verbLabel: String {
        switch self {
        case .copy: return "Copying"
        case .move: return "Moving"
        case .duplicate: return "Duplicating"
        case .trash: return "Moving to Trash"
        case .rename: return "Renaming"
        case .batchRename: return "Batch Renaming"
        case .createFolder: return "Creating Folder"
        case .createSymlink: return "Creating Symlink"
        case .archive: return "Compressing"
        case .extract: return "Extracting"
        case .permissions: return "Updating Permissions"
        case .undo: return "Undoing"
        case .redo: return "Redoing"
        }
    }
}

public enum FileOperationItemStatus: Equatable, Sendable {
    case succeeded
    case skipped
    case cancelled
    case failed(String)

    public var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}

public struct FileOperationItemOutcome: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let sourceURL: URL
    public let destinationURL: URL?
    public let status: FileOperationItemStatus

    public init(
        id: UUID = UUID(),
        sourceURL: URL,
        destinationURL: URL? = nil,
        status: FileOperationItemStatus
    ) {
        self.id = id
        self.sourceURL = FileEntry.standardize(sourceURL)
        self.destinationURL = destinationURL.map(FileEntry.standardize)
        self.status = status
    }
}

public struct FileTransferProgress: Equatable, Sendable {
    public let totalItems: Int
    public let completedItems: Int
    public let totalBytes: Int64
    public let completedBytes: Int64
    public let currentItemName: String
    public let bytesPerSecond: Double
    public let estimatedSecondsRemaining: Double?

    public init(
        totalItems: Int,
        completedItems: Int,
        totalBytes: Int64,
        completedBytes: Int64,
        currentItemName: String,
        bytesPerSecond: Double,
        estimatedSecondsRemaining: Double?
    ) {
        self.totalItems = totalItems
        self.completedItems = completedItems
        self.totalBytes = totalBytes
        self.completedBytes = completedBytes
        self.currentItemName = currentItemName
        self.bytesPerSecond = bytesPerSecond
        self.estimatedSecondsRemaining = estimatedSecondsRemaining
    }

    public var fractionCompleted: Double {
        if totalBytes > 0 {
            return min(1.0, max(0.0, Double(completedBytes) / Double(totalBytes)))
        }
        guard totalItems > 0 else { return 0 }
        return min(1.0, max(0.0, Double(completedItems) / Double(totalItems)))
    }
}

public struct FileOperationBatchResult: Equatable, Sendable {
    public let kind: FileOperationKind
    public let destinationDirectory: URL?
    public let outcomes: [FileOperationItemOutcome]
    public let affectedDirectories: Set<String>
    public let undoRecord: UndoableFileOperation?
    public let wasCancelled: Bool

    public init(
        kind: FileOperationKind,
        destinationDirectory: URL?,
        outcomes: [FileOperationItemOutcome],
        affectedDirectories: Set<String>,
        undoRecord: UndoableFileOperation?,
        wasCancelled: Bool
    ) {
        self.kind = kind
        self.destinationDirectory = destinationDirectory.map(FileEntry.standardize)
        self.outcomes = outcomes
        self.affectedDirectories = affectedDirectories
        self.undoRecord = undoRecord
        self.wasCancelled = wasCancelled
    }

    public var succeededURLs: [URL] {
        outcomes.compactMap { $0.status == .succeeded ? ($0.destinationURL ?? $0.sourceURL) : nil }
    }

    public var failedOutcomes: [FileOperationItemOutcome] {
        outcomes.filter { $0.status.isFailure }
    }

    public var retryableSourceURLs: [URL] {
        outcomes.compactMap { outcome in
            switch outcome.status {
            case .failed, .cancelled:
                return outcome.sourceURL
            case .succeeded, .skipped:
                return nil
            }
        }
    }

    public var skippedCount: Int {
        outcomes.filter { $0.status == .skipped }.count
    }

    public var succeededCount: Int {
        outcomes.filter { $0.status == .succeeded }.count
    }

    public var firstErrorMessage: String? {
        for outcome in outcomes {
            if case let .failed(msg) = outcome.status {
                return msg
            }
        }
        return nil
    }
}

public protocol TrashHandling: Sendable {
    func trashItem(at url: URL) throws -> URL?
    func emptyTrash() throws
    func trashItemCount() -> Int
}

public struct SystemTrashHandler: TrashHandling, Sendable {
    public init() {}

    public func trashItem(at url: URL) throws -> URL? {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return (resulting as URL?).map(FileEntry.standardize)
    }

    public func emptyTrash() throws {
        try FileTreeService.emptyTrash()
    }

    public func trashItemCount() -> Int {
        FileTreeService.trashItemCount()
    }
}

/// Isolated temporary-folder trash handler for automated tests so tests NEVER touch real `~/.Trash`.
public struct IsolatedTrashHandler: TrashHandling, Sendable {
    public let trashDirectory: URL
    public let failForPaths: Set<String>

    public init(trashDirectory: URL, failForPaths: Set<String> = []) {
        self.trashDirectory = FileEntry.standardize(trashDirectory)
        self.failForPaths = failForPaths
    }

    public func trashItem(at url: URL) throws -> URL? {
        let std = FileEntry.standardize(url)
        if failForPaths.contains(std.path) {
            throw FileOperationError.operationFailed("Permission denied trashing “\(std.lastPathComponent)”.")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: trashDirectory, withIntermediateDirectories: true)
        guard FileTreeService.itemExistsOnDisk(atPath: std.path) else {
            throw FileOperationError.sourceMissing(std.lastPathComponent)
        }
        let dest = FileTreeService.uniqueURL(
            forDesiredURL: trashDirectory.appendingPathComponent(std.lastPathComponent),
            fileManager: fm
        )
        try fm.moveItem(at: std, to: dest)
        return FileEntry.standardize(dest)
    }

    public func emptyTrash() throws {
        try FileTreeService.emptyTrash(trashURL: trashDirectory)
    }

    public func trashItemCount() -> Int {
        FileTreeService.trashItemCount(trashURL: trashDirectory)
    }
}

public struct FileBatchPreflightPlan: Equatable, Sendable {
    public struct PlannedItem: Equatable, Sendable {
        public let sourceURL: URL
        public let desiredDestinationURL: URL
        public let isNoOpSameParent: Bool
        public let hasExistingDestinationConflict: Bool
        public let estimatedBytes: Int64
    }

    public let items: [PlannedItem]
    public let fatalErrors: [FileOperationItemOutcome]
    public let totalBytes: Int64

    public var conflictCount: Int {
        items.filter(\.hasExistingDestinationConflict).count
    }
}

public enum FileOperationEngine {
    /// Preflights an entire copy or move batch before any mutation occurs.
    /// Prunes redundant descendants of selected ancestors, validates self/descendant targets
    /// (including symlinks and Finder aliases), checks source presence, and flags collisions.
    public static func preflightTransfer(
        kind: FileOperationKind,
        sources: [URL],
        to destinationDir: URL,
        fileManager fm: FileManager = .default
    ) -> FileBatchPreflightPlan {
        let stdDestDir = FileEntry.standardize(destinationDir)
        let canonicalDestDir = FileTreeService.resolveCanonicalTargetURL(stdDestDir)
        let pruned = FileTreeService.pruneDescendantURLs(sources)

        var planned: [FileBatchPreflightPlan.PlannedItem] = []
        var fatal: [FileOperationItemOutcome] = []
        var claimedNames = Set<String>()
        var totalBytes: Int64 = 0

        var destIsDir: ObjCBool = false
        let destExists = fm.fileExists(atPath: stdDestDir.path, isDirectory: &destIsDir)
        if !destExists || !destIsDir.boolValue {
            for src in pruned {
                fatal.append(FileOperationItemOutcome(
                    sourceURL: src,
                    destinationURL: nil,
                    status: .failed("Destination folder “\(stdDestDir.lastPathComponent)” does not exist.")
                ))
            }
            return FileBatchPreflightPlan(items: [], fatalErrors: fatal, totalBytes: 0)
        }

        for src in pruned {
            guard FileTreeService.itemExistsOnDisk(atPath: src.path) else {
                fatal.append(FileOperationItemOutcome(
                    sourceURL: src,
                    destinationURL: nil,
                    status: .failed(FileOperationError.sourceMissing(src.lastPathComponent).localizedDescription)
                ))
                continue
            }

            if FileTreeService.isSelfOrDescendantDestination(source: src, destinationDir: stdDestDir) {
                fatal.append(FileOperationItemOutcome(
                    sourceURL: src,
                    destinationURL: nil,
                    status: .failed(FileOperationError.selfOrDescendantDestination(src.lastPathComponent).localizedDescription)
                ))
                continue
            }

            let srcParentCanonical = FileTreeService.resolveCanonicalTargetURL(src.deletingLastPathComponent()).path
            let isSameParent = (src.deletingLastPathComponent().path == stdDestDir.path)
                || (srcParentCanonical == canonicalDestDir.path)

            if kind == .move && isSameParent {
                planned.append(.init(
                    sourceURL: src,
                    desiredDestinationURL: src,
                    isNoOpSameParent: true,
                    hasExistingDestinationConflict: false,
                    estimatedBytes: 0
                ))
                continue
            }

            let desired = FileEntry.standardize(stdDestDir.appendingPathComponent(src.lastPathComponent))
            let nameKey = src.lastPathComponent.lowercased()
            let intraBatchDup = !claimedNames.insert(nameKey).inserted
            let existsOnDisk = FileTreeService.itemExistsOnDisk(atPath: desired.path)
            let bytes = estimateItemSize(at: src, fileManager: fm)
            totalBytes += bytes

            planned.append(.init(
                sourceURL: src,
                desiredDestinationURL: desired,
                isNoOpSameParent: false,
                hasExistingDestinationConflict: existsOnDisk || intraBatchDup,
                estimatedBytes: bytes
            ))
        }

        return FileBatchPreflightPlan(items: planned, fatalErrors: fatal, totalBytes: totalBytes)
    }

    public static func executeTransfer(
        kind: FileOperationKind,
        sources: [URL],
        to destinationDir: URL,
        cancellation: SearchCancellationToken = SearchCancellationToken(),
        resolveConflict: @Sendable (FileConflictInfo) async -> FileConflictDecision,
        onProgress: @Sendable (FileTransferProgress) -> Void = { _ in }
    ) async -> FileOperationBatchResult {
        precondition(kind == .copy || kind == .move, "executeTransfer only handles .copy and .move")

        let fm = FileManager.default
        let stdDestDir = FileEntry.standardize(destinationDir)
        let plan = preflightTransfer(kind: kind, sources: sources, to: stdDestDir, fileManager: fm)

        // Preflight gate 1: Abort BEFORE any filesystem mutation when fatal preflight issues exist
        // (e.g. destination missing, source missing, or self/descendant destination on any item in the batch).
        if !plan.fatalErrors.isEmpty {
            var outcomes = plan.fatalErrors
            for validItem in plan.items {
                outcomes.append(FileOperationItemOutcome(
                    sourceURL: validItem.sourceURL,
                    destinationURL: validItem.desiredDestinationURL,
                    status: .cancelled
                ))
            }
            return FileOperationBatchResult(
                kind: kind,
                destinationDirectory: stdDestDir,
                outcomes: outcomes,
                affectedDirectories: [],
                undoRecord: nil,
                wasCancelled: false
            )
        }

        var outcomes: [FileOperationItemOutcome] = []
        var affectedDirs: Set<String> = [stdDestDir.path]
        var undoPairs: [(from: URL, to: URL)] = []
        var createdCopies: [URL] = []
        var wasCancelled = false

        var applyAllResolution: FileConflictResolution?
        var remainingConflicts = plan.conflictCount

        // Preflight gate 2: Resolve all known destination conflicts BEFORE mutating item 0 so
        // cancelling on item N leaves items 0..<N completely untouched on disk.
        var preflightDecisions: [Int: FileConflictResolution] = [:]
        for (index, item) in plan.items.enumerated() {
            guard !item.isNoOpSameParent, item.hasExistingDestinationConflict else { continue }
            if cancellation.isCancelled {
                wasCancelled = true
                break
            }
            let decision: FileConflictDecision
            if let remembered = applyAllResolution {
                decision = FileConflictDecision(resolution: remembered, applyToAll: true)
            } else {
                let info = makeConflictInfo(
                    source: item.sourceURL,
                    destination: item.desiredDestinationURL,
                    remainingConflicts: max(0, remainingConflicts - 1),
                    fileManager: fm
                )
                decision = await resolveConflict(info)
                if decision.applyToAll && decision.resolution != .cancel {
                    applyAllResolution = decision.resolution
                }
            }
            remainingConflicts = max(0, remainingConflicts - 1)
            if decision.resolution == .cancel {
                wasCancelled = true
                break
            }
            preflightDecisions[index] = decision.resolution
        }

        if wasCancelled {
            let cancelledOutcomes = plan.items.map { item in
                FileOperationItemOutcome(
                    sourceURL: item.sourceURL,
                    destinationURL: item.desiredDestinationURL,
                    status: .cancelled
                )
            }
            return FileOperationBatchResult(
                kind: kind,
                destinationDirectory: stdDestDir,
                outcomes: cancelledOutcomes,
                affectedDirectories: [],
                undoRecord: nil,
                wasCancelled: true
            )
        }

        let startTime = Date()
        var completedItems = 0
        var completedBytes: Int64 = 0
        let totalItems = plan.items.count
        let totalBytes = plan.totalBytes

        func emitProgress(itemName: String) {
            let elapsed = max(0.05, Date().timeIntervalSince(startTime))
            let speed = Double(completedBytes) / elapsed
            let eta: Double? = (speed > 1 && totalBytes > completedBytes)
                ? Double(totalBytes - completedBytes) / speed
                : nil
            onProgress(FileTransferProgress(
                totalItems: totalItems,
                completedItems: completedItems,
                totalBytes: totalBytes,
                completedBytes: completedBytes,
                currentItemName: itemName,
                bytesPerSecond: speed,
                estimatedSecondsRemaining: eta
            ))
        }

        for (index, item) in plan.items.enumerated() {
            if cancellation.isCancelled {
                wasCancelled = true
                for remaining in plan.items[index...] {
                    outcomes.append(FileOperationItemOutcome(
                        sourceURL: remaining.sourceURL,
                        destinationURL: remaining.desiredDestinationURL,
                        status: .cancelled
                    ))
                }
                break
            }

            if item.isNoOpSameParent {
                completedItems += 1
                outcomes.append(FileOperationItemOutcome(
                    sourceURL: item.sourceURL,
                    destinationURL: item.sourceURL,
                    status: .skipped
                ))
                emitProgress(itemName: item.sourceURL.lastPathComponent)
                continue
            }

            affectedDirs.insert(item.sourceURL.deletingLastPathComponent().path)
            emitProgress(itemName: item.sourceURL.lastPathComponent)

            var targetURL = item.desiredDestinationURL
            var shouldReplaceExisting = false

            if let preflightResolution = preflightDecisions[index] {
                switch preflightResolution {
                case .cancel:
                    wasCancelled = true
                    for remaining in plan.items[index...] {
                        outcomes.append(FileOperationItemOutcome(
                            sourceURL: remaining.sourceURL,
                            destinationURL: remaining.desiredDestinationURL,
                            status: .cancelled
                        ))
                    }
                    break
                case .skip:
                    completedItems += 1
                    completedBytes += item.estimatedBytes
                    outcomes.append(FileOperationItemOutcome(
                        sourceURL: item.sourceURL,
                        destinationURL: targetURL,
                        status: .skipped
                    ))
                    emitProgress(itemName: item.sourceURL.lastPathComponent)
                    continue
                case .keepBoth:
                    targetURL = FileEntry.standardize(FileTreeService.uniqueURL(forDesiredURL: targetURL, fileManager: fm))
                case .replace:
                    shouldReplaceExisting = true
                }
            } else if FileTreeService.itemExistsOnDisk(atPath: targetURL.path) {
                // Race-condition guard: an external process created targetURL after preflight
                let decision: FileConflictDecision
                if let remembered = applyAllResolution {
                    decision = FileConflictDecision(resolution: remembered, applyToAll: true)
                } else {
                    let info = makeConflictInfo(
                        source: item.sourceURL,
                        destination: targetURL,
                        remainingConflicts: 0,
                        fileManager: fm
                    )
                    decision = await resolveConflict(info)
                    if decision.applyToAll && decision.resolution != .cancel {
                        applyAllResolution = decision.resolution
                    }
                }

                switch decision.resolution {
                case .cancel:
                    wasCancelled = true
                    for remaining in plan.items[index...] {
                        outcomes.append(FileOperationItemOutcome(
                            sourceURL: remaining.sourceURL,
                            destinationURL: remaining.desiredDestinationURL,
                            status: .cancelled
                        ))
                    }
                    break
                case .skip:
                    completedItems += 1
                    completedBytes += item.estimatedBytes
                    outcomes.append(FileOperationItemOutcome(
                        sourceURL: item.sourceURL,
                        destinationURL: targetURL,
                        status: .skipped
                    ))
                    emitProgress(itemName: item.sourceURL.lastPathComponent)
                    continue
                case .keepBoth:
                    targetURL = FileEntry.standardize(FileTreeService.uniqueURL(forDesiredURL: targetURL, fileManager: fm))
                case .replace:
                    shouldReplaceExisting = true
                }
            }

            if wasCancelled { break }

            do {
                let itemBaseBytes = completedBytes
                let progressBlock: (Int64) -> Void = { delta in
                    completedBytes = itemBaseBytes + delta
                    emitProgress(itemName: item.sourceURL.lastPathComponent)
                }

                if kind == .move {
                    try performMoveItem(
                        from: item.sourceURL,
                        to: targetURL,
                        replaceExisting: shouldReplaceExisting,
                        cancellation: cancellation,
                        onBytesWritten: progressBlock,
                        fileManager: fm
                    )
                    undoPairs.append((from: item.sourceURL, to: targetURL))
                } else {
                    try performCopyItem(
                        from: item.sourceURL,
                        to: targetURL,
                        replaceExisting: shouldReplaceExisting,
                        cancellation: cancellation,
                        onBytesWritten: progressBlock,
                        fileManager: fm
                    )
                    createdCopies.append(targetURL)
                }

                completedItems += 1
                completedBytes = max(completedBytes, itemBaseBytes + item.estimatedBytes)
                outcomes.append(FileOperationItemOutcome(
                    sourceURL: item.sourceURL,
                    destinationURL: targetURL,
                    status: .succeeded
                ))
                emitProgress(itemName: item.sourceURL.lastPathComponent)
            } catch is CancellationError {
                wasCancelled = true
                for remaining in plan.items[index...] {
                    outcomes.append(FileOperationItemOutcome(
                        sourceURL: remaining.sourceURL,
                        destinationURL: remaining.desiredDestinationURL,
                        status: .cancelled
                    ))
                }
                break
            } catch {
                completedItems += 1
                outcomes.append(FileOperationItemOutcome(
                    sourceURL: item.sourceURL,
                    destinationURL: targetURL,
                    status: .failed(error.localizedDescription)
                ))
                emitProgress(itemName: item.sourceURL.lastPathComponent)
            }
        }

        let undoRecord: UndoableFileOperation?
        if kind == .move && !undoPairs.isEmpty {
            undoRecord = .move(pairs: undoPairs.map { UndoMovePair(originalURL: $0.from, currentURL: $0.to) })
        } else if kind == .copy && !createdCopies.isEmpty {
            undoRecord = .copy(createdURLs: createdCopies)
        } else {
            undoRecord = nil
        }

        return FileOperationBatchResult(
            kind: kind,
            destinationDirectory: stdDestDir,
            outcomes: outcomes,
            affectedDirectories: affectedDirs,
            undoRecord: undoRecord,
            wasCancelled: wasCancelled
        )
    }

    public static func executeTrash(
        sources: [URL],
        trashHandler: any TrashHandling = SystemTrashHandler(),
        cancellation: SearchCancellationToken = SearchCancellationToken()
    ) -> FileOperationBatchResult {
        let pruned = FileTreeService.pruneDescendantURLs(sources)
        var outcomes: [FileOperationItemOutcome] = []
        var affectedDirs = Set<String>()
        var trashedPairs: [UndoTrashPair] = []
        var wasCancelled = false

        for (index, src) in pruned.enumerated() {
            if cancellation.isCancelled {
                wasCancelled = true
                for remaining in pruned[index...] {
                    outcomes.append(FileOperationItemOutcome(sourceURL: remaining, status: .cancelled))
                }
                break
            }
            affectedDirs.insert(src.deletingLastPathComponent().path)
            do {
                let trashedURL = try trashHandler.trashItem(at: src)
                outcomes.append(FileOperationItemOutcome(
                    sourceURL: src,
                    destinationURL: trashedURL,
                    status: .succeeded
                ))
                if let trashedURL {
                    trashedPairs.append(UndoTrashPair(originalURL: src, trashedURL: trashedURL))
                }
            } catch {
                outcomes.append(FileOperationItemOutcome(
                    sourceURL: src,
                    destinationURL: nil,
                    status: .failed(error.localizedDescription)
                ))
            }
        }

        let undoRecord: UndoableFileOperation? = trashedPairs.isEmpty ? nil : .trash(pairs: trashedPairs)
        return FileOperationBatchResult(
            kind: .trash,
            destinationDirectory: nil,
            outcomes: outcomes,
            affectedDirectories: affectedDirs,
            undoRecord: undoRecord,
            wasCancelled: wasCancelled
        )
    }

    public static func executeDuplicate(
        sources: [URL],
        cancellation: SearchCancellationToken = SearchCancellationToken(),
        onProgress: @Sendable (FileTransferProgress) -> Void = { _ in }
    ) -> FileOperationBatchResult {
        let fm = FileManager.default
        let pruned = FileTreeService.pruneDescendantURLs(sources)
        var outcomes: [FileOperationItemOutcome] = []
        var affectedDirs = Set<String>()
        var created: [URL] = []
        var wasCancelled = false

        let totalBytes = pruned.reduce(Int64(0)) { $0 + estimateItemSize(at: $1, fileManager: fm) }
        var completedBytes: Int64 = 0
        var completedItems = 0
        let startTime = Date()

        func emit(name: String) {
            let elapsed = max(0.05, Date().timeIntervalSince(startTime))
            let speed = Double(completedBytes) / elapsed
            let eta = (speed > 1 && totalBytes > completedBytes) ? Double(totalBytes - completedBytes) / speed : nil
            onProgress(FileTransferProgress(
                totalItems: pruned.count,
                completedItems: completedItems,
                totalBytes: totalBytes,
                completedBytes: completedBytes,
                currentItemName: name,
                bytesPerSecond: speed,
                estimatedSecondsRemaining: eta
            ))
        }

        for (index, src) in pruned.enumerated() {
            if cancellation.isCancelled {
                wasCancelled = true
                for remaining in pruned[index...] {
                    outcomes.append(FileOperationItemOutcome(sourceURL: remaining, status: .cancelled))
                }
                break
            }
            let parent = src.deletingLastPathComponent()
            affectedDirs.insert(parent.path)
            let ext = src.pathExtension
            let stem = ext.isEmpty ? src.lastPathComponent : src.deletingPathExtension().lastPathComponent
            let baseCopyName = ext.isEmpty ? "\(stem) copy" : "\(stem) copy.\(ext)"
            let dest = FileEntry.standardize(FileTreeService.uniqueURL(
                forDesiredURL: parent.appendingPathComponent(baseCopyName),
                fileManager: fm
            ))
            let itemBytes = estimateItemSize(at: src, fileManager: fm)
            let baseBytes = completedBytes
            emit(name: src.lastPathComponent)

            do {
                try performCopyItem(
                    from: src,
                    to: dest,
                    replaceExisting: false,
                    cancellation: cancellation,
                    onBytesWritten: { delta in
                        completedBytes = baseBytes + delta
                        emit(name: src.lastPathComponent)
                    },
                    fileManager: fm
                )
                created.append(dest)
                completedItems += 1
                completedBytes = max(completedBytes, baseBytes + itemBytes)
                outcomes.append(FileOperationItemOutcome(sourceURL: src, destinationURL: dest, status: .succeeded))
                emit(name: src.lastPathComponent)
            } catch is CancellationError {
                wasCancelled = true
                for remaining in pruned[index...] {
                    outcomes.append(FileOperationItemOutcome(sourceURL: remaining, status: .cancelled))
                }
                break
            } catch {
                completedItems += 1
                outcomes.append(FileOperationItemOutcome(sourceURL: src, destinationURL: dest, status: .failed(error.localizedDescription)))
            }
        }

        return FileOperationBatchResult(
            kind: .duplicate,
            destinationDirectory: nil,
            outcomes: outcomes,
            affectedDirectories: affectedDirs,
            undoRecord: created.isEmpty ? nil : .duplicate(createdURLs: created),
            wasCancelled: wasCancelled
        )
    }

    // MARK: - Low-level Safe Copy / Move

    private static func makeConflictInfo(
        source: URL,
        destination: URL,
        remainingConflicts: Int,
        fileManager fm: FileManager
    ) -> FileConflictInfo {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]
        let srcVals = try? source.resourceValues(forKeys: keys)
        let dstVals = try? destination.resourceValues(forKeys: keys)
        return FileConflictInfo(
            sourceURL: source,
            destinationURL: destination,
            sourceSize: srcVals?.fileSize.map(Int64.init),
            sourceModifiedDate: srcVals?.contentModificationDate,
            destinationSize: dstVals?.fileSize.map(Int64.init),
            destinationModifiedDate: dstVals?.contentModificationDate,
            isDirectory: (srcVals?.isDirectory ?? false) || (dstVals?.isDirectory ?? false),
            remainingConflictsCount: remainingConflicts
        )
    }

    private static func estimateItemSize(at url: URL, fileManager fm: FileManager) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
        if values?.isSymbolicLink == true {
            return Int64(values?.fileSize ?? 0)
        }
        if values?.isDirectory != true {
            return Int64(values?.fileSize ?? 0)
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return 0
        }
        var total: Int64 = 0
        var count = 0
        for case let child as URL in enumerator {
            count += 1
            if count > 50_000 { break }
            if let v = try? child.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey]), v.isDirectory != true {
                total += Int64(v.fileSize ?? 0)
            }
        }
        return total
    }

    /// Safely moves `source` to `destination`.
    /// When `replaceExisting` is true, stages the replacement safely so a failed cross-volume copy
    /// never destroys the existing destination.
    private static func performMoveItem(
        from source: URL,
        to destination: URL,
        replaceExisting: Bool,
        cancellation: SearchCancellationToken,
        onBytesWritten: (Int64) -> Void,
        fileManager fm: FileManager
    ) throws {
        if cancellation.isCancelled { throw CancellationError() }

        let sameVolume = FileTreeService.areOnSameVolume(source, destination.deletingLastPathComponent())
        if sameVolume {
            if replaceExisting && FileTreeService.itemExistsOnDisk(atPath: destination.path) {
                // Atomic replaceItemAt preserves original on failure
                _ = try fm.replaceItemAt(destination, withItemAt: source, backupItemName: nil, options: [])
            } else {
                try fm.moveItem(at: source, to: destination)
            }
            return
        }

        // Cross-volume move: copy safely to staging target first, swap into place, then remove source
        try performCopyItem(
            from: source,
            to: destination,
            replaceExisting: replaceExisting,
            cancellation: cancellation,
            onBytesWritten: onBytesWritten,
            fileManager: fm
        )
        try fm.removeItem(at: source)
    }

    /// Safely copies `source` to `destination` with chunked byte progress and immediate cancellation cleanup.
    private static func performCopyItem(
        from source: URL,
        to destination: URL,
        replaceExisting: Bool,
        cancellation: SearchCancellationToken,
        onBytesWritten: (Int64) -> Void,
        fileManager fm: FileManager
    ) throws {
        if cancellation.isCancelled { throw CancellationError() }

        let parent = destination.deletingLastPathComponent()
        let stageURL: URL
        if replaceExisting && FileTreeService.itemExistsOnDisk(atPath: destination.path) {
            stageURL = parent.appendingPathComponent(".files-stage-\(UUID().uuidString)-\(destination.lastPathComponent)")
        } else {
            stageURL = destination
        }

        do {
            try copyTreeWithProgress(
                from: source,
                to: stageURL,
                cancellation: cancellation,
                onBytesWritten: onBytesWritten,
                fileManager: fm
            )
            if stageURL.path != destination.path {
                _ = try fm.replaceItemAt(destination, withItemAt: stageURL, backupItemName: nil, options: [])
            }
        } catch {
            if FileTreeService.itemExistsOnDisk(atPath: stageURL.path) {
                try? fm.removeItem(at: stageURL)
            }
            throw error
        }
    }

    private static func copyTreeWithProgress(
        from source: URL,
        to destination: URL,
        cancellation: SearchCancellationToken,
        onBytesWritten: (Int64) -> Void,
        fileManager fm: FileManager
    ) throws {
        var writtenTotal: Int64 = 0

        func copyNode(src: URL, dst: URL) throws {
            if cancellation.isCancelled { throw CancellationError() }
            let vals = try src.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isPackageKey])
            if vals.isSymbolicLink == true {
                let target = try fm.destinationOfSymbolicLink(atPath: src.path)
                try fm.createSymbolicLink(atPath: dst.path, withDestinationPath: target)
                return
            }
            if vals.isDirectory == true {
                let attrs = try? fm.attributesOfItem(atPath: src.path)
                try fm.createDirectory(at: dst, withIntermediateDirectories: false, attributes: nil)
                let children = try fm.contentsOfDirectory(at: src, includingPropertiesForKeys: nil, options: [])
                for child in children {
                    try copyNode(src: child, dst: dst.appendingPathComponent(child.lastPathComponent))
                }
                if let perms = attrs?[.posixPermissions] {
                    try? fm.setAttributes([.posixPermissions: perms], ofItemAtPath: dst.path)
                }
                return
            }
            // Stream regular file in 256 KB chunks for responsive progress and instant cancellation
            try copyRegularFileChunked(
                from: src,
                to: dst,
                cancellation: cancellation,
                onChunk: { chunkCount in
                    writtenTotal += chunkCount
                    onBytesWritten(writtenTotal)
                },
                fileManager: fm
            )
        }

        try copyNode(src: source, dst: destination)
    }

    private static func copyRegularFileChunked(
        from source: URL,
        to destination: URL,
        cancellation: SearchCancellationToken,
        onChunk: (Int64) -> Void,
        fileManager fm: FileManager
    ) throws {
        let reader = try FileHandle(forReadingFrom: source)
        defer { try? reader.close() }

        guard fm.createFile(atPath: destination.path, contents: nil, attributes: nil) else {
            throw FileOperationError.operationFailed("Could not create destination file “\(destination.lastPathComponent)”.")
        }
        let writer = try FileHandle(forWritingTo: destination)
        defer { try? writer.close() }

        let chunkSize = 256 * 1024
        while true {
            if cancellation.isCancelled {
                throw CancellationError()
            }
            let chunk = try reader.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            try writer.write(contentsOf: chunk)
            onChunk(Int64(chunk.count))
        }

        // Preserve modification date and POSIX permissions
        if let attrs = try? fm.attributesOfItem(atPath: source.path) {
            var copyAttrs: [FileAttributeKey: Any] = [:]
            if let perms = attrs[.posixPermissions] { copyAttrs[.posixPermissions] = perms }
            if let mtime = attrs[.modificationDate] { copyAttrs[.modificationDate] = mtime }
            if !copyAttrs.isEmpty {
                try? fm.setAttributes(copyAttrs, ofItemAtPath: destination.path)
            }
        }
    }
}
