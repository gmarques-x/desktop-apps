import FilesCore
import Foundation

public enum TransferJobState: Equatable, Sendable {
    case running
    case waitingForConflict
    case completed
    case completedWithIssues
    case cancelled
    case failed(String)

    public var isActive: Bool {
        self == .running || self == .waitingForConflict
    }
}

@MainActor
@Observable
public final class TransferJob: Identifiable {
    public let id: UUID
    public let kind: FileOperationKind
    public let title: String
    public let destinationDirectory: URL?
    public let createdAt: Date
    public var state: TransferJobState
    public var progress: FileTransferProgress
    public var outcomes: [FileOperationItemOutcome] = []
    public var retryableSourceURLs: [URL] = []
    @ObservationIgnored public let cancellationToken = SearchCancellationToken()

    public init(
        id: UUID = UUID(),
        kind: FileOperationKind,
        title: String,
        destinationDirectory: URL?,
        totalItems: Int
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.destinationDirectory = destinationDirectory
        self.createdAt = Date()
        self.state = .running
        self.progress = FileTransferProgress(
            totalItems: totalItems,
            completedItems: 0,
            totalBytes: 0,
            completedBytes: 0,
            currentItemName: "",
            bytesPerSecond: 0,
            estimatedSecondsRemaining: nil
        )
    }

    public func cancel() {
        cancellationToken.cancel()
        if state.isActive {
            state = .cancelled
        }
    }
}

@MainActor
public final class ActiveConflictPrompt: Identifiable {
    public let id = UUID()
    public let jobID: UUID
    public let info: FileConflictInfo
    public var applyToAll: Bool = false
    private var continuation: CheckedContinuation<FileConflictDecision, Never>?

    public init(
        jobID: UUID,
        info: FileConflictInfo,
        continuation: CheckedContinuation<FileConflictDecision, Never>
    ) {
        self.jobID = jobID
        self.info = info
        self.continuation = continuation
    }

    public func resolve(_ resolution: FileConflictResolution, applyToAll: Bool) {
        guard let cont = continuation else { return }
        continuation = nil
        cont.resume(returning: FileConflictDecision(resolution: resolution, applyToAll: applyToAll))
    }

    public func cancelIfPending() {
        resolve(.cancel, applyToAll: false)
    }
}

/// Centralized file operation coordinator handling transfer progress, conflict resolution,
/// undo/redo, batch rename, symlinks, archives, permissions, and scoped directory refreshes.
@MainActor
@Observable
public final class FileOperationsCoordinator {
    public var jobs: [TransferJob] = []
    public var isTransferPopoverOpen: Bool = false
    public var activeConflict: ActiveConflictPrompt?
    public var conflictApplyToAllDraft: Bool = false

    public private(set) var canUndo: Bool = false
    public private(set) var canRedo: Bool = false
    public private(set) var undoActionTitle: String?
    public private(set) var redoActionTitle: String?

    @ObservationIgnored public let undoStack = FileUndoStack()
    @ObservationIgnored public var trashHandler: any TrashHandling
    @ObservationIgnored public var conflictResolverOverride: (@Sendable (FileConflictInfo) async -> FileConflictDecision)?
    @ObservationIgnored public var onDirectoriesMutated: ((Set<String>, [URL]?) -> Void)?
    @ObservationIgnored public var onError: ((String) -> Void)?
    @ObservationIgnored public var onClipboardCleared: (() -> Void)?
    @ObservationIgnored private var pendingConflictQueue: [ActiveConflictPrompt] = []

    public init(trashHandler: any TrashHandling = SystemTrashHandler()) {
        self.trashHandler = trashHandler
        syncUndoState()
    }

    public var activeJobs: [TransferJob] {
        jobs.filter { $0.state.isActive }
    }

    public var primaryActiveJob: TransferJob? {
        activeJobs.first
    }

    public var hasRecentIssues: Bool {
        jobs.contains { job in
            switch job.state {
            case .completedWithIssues, .failed:
                return true
            default:
                return false
            }
        }
    }

    public func syncUndoState() {
        canUndo = undoStack.canUndo
        canRedo = undoStack.canRedo
        undoActionTitle = undoStack.undoActionTitle
        redoActionTitle = undoStack.redoActionTitle
    }

    // MARK: - Conflict Queue Handling

    public func resolveActiveConflict(_ resolution: FileConflictResolution) {
        guard let current = activeConflict else { return }
        let applyAll = conflictApplyToAllDraft
        activeConflict = nil
        conflictApplyToAllDraft = false
        current.resolve(resolution, applyToAll: applyAll)
        if activeConflict == nil, !pendingConflictQueue.isEmpty {
            activeConflict = pendingConflictQueue.removeFirst()
        }
    }

    private func requestConflictDecisionIfAlive(job: TransferJob?, info: FileConflictInfo) async -> FileConflictDecision {
        guard let job else {
            return FileConflictDecision(resolution: .cancel, applyToAll: false)
        }
        return await requestConflictDecision(for: job, info: info)
    }

    private func requestConflictDecision(for job: TransferJob, info: FileConflictInfo) async -> FileConflictDecision {
        if let override = conflictResolverOverride {
            return await override(info)
        }
        job.state = .waitingForConflict
        let decision = await withCheckedContinuation { (continuation: CheckedContinuation<FileConflictDecision, Never>) in
            let prompt = ActiveConflictPrompt(jobID: job.id, info: info, continuation: continuation)
            if self.activeConflict == nil {
                self.conflictApplyToAllDraft = false
                self.activeConflict = prompt
            } else {
                self.pendingConflictQueue.append(prompt)
            }
        }
        if !job.cancellationToken.isCancelled {
            job.state = .running
        }
        return decision
    }

    // MARK: - Transfer Operations (Copy / Move / Drop)

    public static func shouldCopyOnDrop(
        urls: [URL],
        destinationDir: URL,
        optionPressedAtDrop: Bool
    ) -> Bool {
        if optionPressedAtDrop { return true }
        return urls.contains { !FileTreeService.areOnSameVolume($0, destinationDir) }
    }

    @discardableResult
    public func runTransfer(
        kind: FileOperationKind,
        sources: [URL],
        to destinationDir: URL,
        clearCutClipboardOnSuccess: Bool = false
    ) -> Task<FileOperationBatchResult, Never> {
        let stdDest = FileEntry.standardize(destinationDir)
        let title: String
        if sources.count == 1 {
            title = "\(kind.verbLabel) “\(sources[0].lastPathComponent)”"
        } else {
            title = "\(kind.verbLabel) \(sources.count) items"
        }
        let job = TransferJob(
            kind: kind,
            title: title,
            destinationDirectory: stdDest,
            totalItems: sources.count
        )
        appendJob(job)

        return Task { @MainActor [weak self, job] in
            guard let self else {
                return FileOperationBatchResult(
                    kind: kind,
                    destinationDirectory: stdDest,
                    outcomes: [],
                    affectedDirectories: [],
                    undoRecord: nil,
                    wasCancelled: true
                )
            }

            let token = job.cancellationToken
            let resolveConflict: @Sendable (FileConflictInfo) async -> FileConflictDecision = { [weak self, weak job] info in
                await self?.requestConflictDecisionIfAlive(job: job, info: info)
                    ?? FileConflictDecision(resolution: .cancel, applyToAll: false)
            }
            let reportProgress: @Sendable (FileTransferProgress) -> Void = { [weak job] progress in
                Task { @MainActor [weak job] in
                    job?.progress = progress
                }
            }

            let result = await Task.detached(priority: .userInitiated) {
                await FileOperationEngine.executeTransfer(
                    kind: kind,
                    sources: sources,
                    to: stdDest,
                    cancellation: token,
                    resolveConflict: resolveConflict,
                    onProgress: reportProgress
                )
            }.value

            self.finalize(job: job, result: result, clearCutClipboard: clearCutClipboardOnSuccess)
            return result
        }
    }

    @discardableResult
    public func handleFileDrop(
        _ urls: [URL],
        into destinationDir: URL,
        optionPressedAtDrop: Bool
    ) -> Task<FileOperationBatchResult, Never>? {
        guard !urls.isEmpty else { return nil }
        let shouldCopy = Self.shouldCopyOnDrop(
            urls: urls,
            destinationDir: destinationDir,
            optionPressedAtDrop: optionPressedAtDrop
        )
        return runTransfer(kind: shouldCopy ? .copy : .move, sources: urls, to: destinationDir)
    }

    @discardableResult
    public func runDuplicate(_ sources: [URL]) -> Task<FileOperationBatchResult, Never> {
        let title = sources.count == 1
            ? "Duplicating “\(sources[0].lastPathComponent)”"
            : "Duplicating \(sources.count) items"
        let job = TransferJob(kind: .duplicate, title: title, destinationDirectory: nil, totalItems: sources.count)
        appendJob(job)

        return Task { @MainActor [weak self, job] in
            guard let self else {
                return FileOperationBatchResult(kind: .duplicate, destinationDirectory: nil, outcomes: [], affectedDirectories: [], undoRecord: nil, wasCancelled: true)
            }
            let token = job.cancellationToken
            let reportProgress: @Sendable (FileTransferProgress) -> Void = { [weak job] progress in
                Task { @MainActor [weak job] in
                    job?.progress = progress
                }
            }
            let result = await Task.detached(priority: .userInitiated) {
                FileOperationEngine.executeDuplicate(
                    sources: sources,
                    cancellation: token,
                    onProgress: reportProgress
                )
            }.value
            self.finalize(job: job, result: result, clearCutClipboard: false)
            return result
        }
    }

    @discardableResult
    public func runTrash(_ sources: [URL]) -> Task<FileOperationBatchResult, Never> {
        let title = sources.count == 1
            ? "Moving “\(sources[0].lastPathComponent)” to Trash"
            : "Moving \(sources.count) items to Trash"
        let job = TransferJob(kind: .trash, title: title, destinationDirectory: nil, totalItems: sources.count)
        appendJob(job)

        return Task { @MainActor [weak self] in
            guard let self else {
                return FileOperationBatchResult(kind: .trash, destinationDirectory: nil, outcomes: [], affectedDirectories: [], undoRecord: nil, wasCancelled: true)
            }
            let handler = self.trashHandler
            let token = job.cancellationToken
            let result = await Task.detached(priority: .userInitiated) {
                FileOperationEngine.executeTrash(sources: sources, trashHandler: handler, cancellation: token)
            }.value
            self.finalize(job: job, result: result, clearCutClipboard: false)
            return result
        }
    }

    @discardableResult
    public func runEmptyTrash() -> Task<Bool, Never> {
        let handler = trashHandler
        return Task { @MainActor [weak self] in
            let res = await Task.detached(priority: .userInitiated) {
                Result { try handler.emptyTrash() }
            }.value
            guard let self else { return false }
            switch res {
            case .success:
                let trashPath = FileEntry.standardize(
                    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
                ).path
                self.onDirectoriesMutated?([trashPath], nil)
                return true
            case let .failure(error):
                self.onError?(error.localizedDescription)
                return false
            }
        }
    }

    // MARK: - Single / Batch Structural Operations

    @discardableResult
    public func createFolder(in parent: URL, name: String) -> Result<URL, Error> {
        do {
            let created = try FileTreeService.createFolder(in: parent, name: name)
            undoStack.record(.createFolder(url: created))
            syncUndoState()
            onDirectoriesMutated?([FileEntry.standardize(parent).path], [created])
            return .success(created)
        } catch {
            onError?(error.localizedDescription)
            return .failure(error)
        }
    }

    @discardableResult
    public func renameItem(at url: URL, to newName: String) -> Result<URL, Error> {
        let stdOld = FileEntry.standardize(url)
        do {
            let renamed = try FileTreeService.renameItem(at: stdOld, to: newName)
            if renamed.path != stdOld.path {
                undoStack.record(.rename(pairs: [UndoMovePair(originalURL: stdOld, currentURL: renamed)]))
                syncUndoState()
                onDirectoriesMutated?([stdOld.deletingLastPathComponent().path], [renamed])
            }
            return .success(renamed)
        } catch {
            onError?(error.localizedDescription)
            return .failure(error)
        }
    }

    @discardableResult
    public func executeBatchRename(plan: BatchRenamePlan) -> Result<[URL], Error> {
        do {
            let outcome = try BatchRenameService.execute(plan: plan)
            if !outcome.renamedURLs.isEmpty {
                undoStack.record(outcome.undoOperation)
                syncUndoState()
                onDirectoriesMutated?(outcome.affectedDirectories, outcome.renamedURLs)
            }
            return .success(outcome.renamedURLs)
        } catch {
            onError?(error.localizedDescription)
            return .failure(error)
        }
    }

    @discardableResult
    public func createSymbolicLink(
        to target: URL,
        in destinationDir: URL,
        name: String? = nil,
        useRelativeTarget: Bool = false
    ) -> Result<URL, Error> {
        do {
            let linkURL = try FileTreeService.createSymbolicLink(
                to: target,
                in: destinationDir,
                name: name,
                useRelativeTarget: useRelativeTarget
            )
            let destPath = (try? FileManager.default.destinationOfSymbolicLink(atPath: linkURL.path)) ?? target.path
            undoStack.record(.createSymlink(url: linkURL, targetPath: destPath))
            syncUndoState()
            onDirectoriesMutated?([FileEntry.standardize(destinationDir).path], [linkURL])
            return .success(linkURL)
        } catch {
            onError?(error.localizedDescription)
            return .failure(error)
        }
    }

    // MARK: - Archives & Permissions

    @discardableResult
    public func createArchive(from sources: [URL], in destinationDir: URL? = nil, name: String? = nil) -> Task<URL?, Never> {
        let title = sources.count == 1 ? "Compressing “\(sources[0].lastPathComponent)”" : "Compressing \(sources.count) items"
        let job = TransferJob(kind: .archive, title: title, destinationDirectory: destinationDir, totalItems: sources.count)
        appendJob(job)

        return Task { @MainActor [weak self] in
            let token = job.cancellationToken
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ArchiveService.createZip(sources: sources, in: destinationDir, archiveName: name, cancellation: token) }
            }.value
            guard let self else { return nil }
            switch result {
            case let .success(zipURL):
                job.state = .completed
                job.progress = FileTransferProgress(
                    totalItems: sources.count,
                    completedItems: sources.count,
                    totalBytes: 0,
                    completedBytes: 0,
                    currentItemName: zipURL.lastPathComponent,
                    bytesPerSecond: 0,
                    estimatedSecondsRemaining: nil
                )
                self.onDirectoriesMutated?([zipURL.deletingLastPathComponent().path], [zipURL])
                return zipURL
            case let .failure(error):
                if token.isCancelled {
                    job.state = .cancelled
                } else {
                    job.state = .failed(error.localizedDescription)
                    self.onError?(error.localizedDescription)
                }
                return nil
            }
        }
    }

    @discardableResult
    public func extractArchive(at archiveURL: URL, into destinationDir: URL? = nil) -> Task<URL?, Never> {
        let job = TransferJob(
            kind: .extract,
            title: "Extracting “\(archiveURL.lastPathComponent)”",
            destinationDirectory: destinationDir ?? archiveURL.deletingLastPathComponent(),
            totalItems: 1
        )
        appendJob(job)

        return Task { @MainActor [weak self] in
            let token = job.cancellationToken
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ArchiveService.extractArchive(at: archiveURL, into: destinationDir, cancellation: token) }
            }.value
            guard let self else { return nil }
            switch result {
            case let .success(extractedURL):
                job.state = .completed
                job.progress = FileTransferProgress(
                    totalItems: 1,
                    completedItems: 1,
                    totalBytes: 0,
                    completedBytes: 0,
                    currentItemName: extractedURL.lastPathComponent,
                    bytesPerSecond: 0,
                    estimatedSecondsRemaining: nil
                )
                self.onDirectoriesMutated?([extractedURL.deletingLastPathComponent().path], [extractedURL])
                return extractedURL
            case let .failure(error):
                if token.isCancelled {
                    job.state = .cancelled
                } else {
                    job.state = .failed(error.localizedDescription)
                    self.onError?(error.localizedDescription)
                }
                return nil
            }
        }
    }

    @discardableResult
    public func applyPermissions(plan: PermissionReviewPlan) -> Task<PermissionApplyOutcome, Never> {
        let job = TransferJob(
            kind: .permissions,
            title: "Updating permissions (\(plan.proposedBits.octalString))",
            destinationDirectory: nil,
            totalItems: plan.totalAffectedItems
        )
        appendJob(job)

        return Task { @MainActor [weak self] in
            let token = job.cancellationToken
            let outcome = await Task.detached(priority: .userInitiated) {
                PermissionsService.apply(plan: plan, cancellation: token)
            }.value
            guard let self else { return outcome }
            if outcome.failedItems.isEmpty {
                job.state = .completed
            } else {
                job.state = .completedWithIssues
                let firstErr = outcome.failedItems[0]
                self.onError?("Updated \(outcome.succeededCount) items; \(outcome.failedItems.count) failed (\(firstErr.url.lastPathComponent): \(firstErr.reason)).")
            }
            self.onDirectoriesMutated?(outcome.affectedDirectories, nil)
            return outcome
        }
    }

    // MARK: - Undo / Redo

    @discardableResult
    public func undo() -> Task<Bool, Never> {
        let handler = trashHandler
        let stack = undoStack
        return Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try stack.undo(trashHandler: handler) }
            }.value
            guard let self else { return false }
            self.syncUndoState()
            switch result {
            case let .success(exec):
                self.onDirectoriesMutated?(exec.affectedDirectories, exec.restoredOrAffectedURLs.isEmpty ? nil : exec.restoredOrAffectedURLs)
                return true
            case let .failure(error):
                self.onError?(error.localizedDescription)
                return false
            }
        }
    }

    @discardableResult
    public func redo() -> Task<Bool, Never> {
        let handler = trashHandler
        let stack = undoStack
        return Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try stack.redo(trashHandler: handler) }
            }.value
            guard let self else { return false }
            self.syncUndoState()
            switch result {
            case let .success(exec):
                self.onDirectoriesMutated?(exec.affectedDirectories, exec.restoredOrAffectedURLs.isEmpty ? nil : exec.restoredOrAffectedURLs)
                return true
            case let .failure(error):
                self.onError?(error.localizedDescription)
                return false
            }
        }
    }

    // MARK: - Job Management & Retry

    public func cancelJob(id: UUID) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        job.cancel()
        if activeConflict?.jobID == id {
            resolveActiveConflict(.cancel)
        }
        pendingConflictQueue.removeAll { prompt in
            if prompt.jobID == id {
                prompt.cancelIfPending()
                return true
            }
            return false
        }
    }

    public func retryFailedItems(forJobID jobID: UUID) {
        guard let job = jobs.first(where: { $0.id == jobID }), !job.retryableSourceURLs.isEmpty else { return }
        let sources = job.retryableSourceURLs
        switch job.kind {
        case .copy, .move:
            if let dest = job.destinationDirectory {
                _ = runTransfer(kind: job.kind, sources: sources, to: dest)
            }
        case .duplicate:
            _ = runDuplicate(sources)
        case .trash:
            _ = runTrash(sources)
        default:
            break
        }
    }

    public func clearCompletedJobs() {
        jobs.removeAll { !$0.state.isActive }
    }

    public func cancelAllActiveJobs() {
        for job in activeJobs {
            job.cancel()
        }
        activeConflict?.cancelIfPending()
        activeConflict = nil
        for prompt in pendingConflictQueue {
            prompt.cancelIfPending()
        }
        pendingConflictQueue.removeAll()
    }

    // MARK: - Private Helpers

    private func appendJob(_ job: TransferJob) {
        jobs.insert(job, at: 0)
        if jobs.count > 25 {
            let excess = jobs.suffix(from: 25).filter { !$0.state.isActive }
            let removeIDs = Set(excess.map(\.id))
            jobs.removeAll { removeIDs.contains($0.id) }
        }
    }

    private func finalize(
        job: TransferJob,
        result: FileOperationBatchResult,
        clearCutClipboard: Bool
    ) {
        job.outcomes = result.outcomes
        job.retryableSourceURLs = result.retryableSourceURLs

        if let undoRecord = result.undoRecord {
            undoStack.record(undoRecord)
            syncUndoState()
        }

        if clearCutClipboard && result.succeededCount > 0 && result.failedOutcomes.isEmpty && !result.wasCancelled {
            FilesClipboard.shared.clear()
            onClipboardCleared?()
        }

        if result.wasCancelled {
            job.state = .cancelled
        } else if !result.failedOutcomes.isEmpty {
            job.state = result.succeededCount > 0
                ? .completedWithIssues
                : .failed(result.firstErrorMessage ?? "Operation failed.")
            if let msg = result.firstErrorMessage {
                let prefix = result.failedOutcomes.count > 1
                    ? "\(result.failedOutcomes.count) items failed. First error: "
                    : ""
                onError?("\(prefix)\(msg)")
            }
        } else {
            job.state = .completed
        }

        if !result.affectedDirectories.isEmpty {
            let revealURLs = result.succeededURLs.isEmpty ? nil : result.succeededURLs
            onDirectoriesMutated?(result.affectedDirectories, revealURLs)
        }
    }
}
