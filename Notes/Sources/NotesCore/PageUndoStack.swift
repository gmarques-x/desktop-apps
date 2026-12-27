import Foundation

/// Document-level undo/redo stack for the block editor, coalescing rapid typing runs.
public final class PageUndoStack {
    private var undoHistory: [MarkdownDocument] = []
    private var redoHistory: [MarkdownDocument] = []
    private var lastCommitted: MarkdownDocument
    private var lastCoalesceKey: String?
    private var lastRecordTime: Date = .distantPast
    public let limit: Int
    public let coalesceWindow: TimeInterval

    public init(initial: MarkdownDocument, limit: Int = 100, coalesceWindow: TimeInterval = 0.6) {
        self.lastCommitted = initial
        self.limit = max(1, limit)
        self.coalesceWindow = coalesceWindow
    }

    public var canUndo: Bool { !undoHistory.isEmpty }
    public var canRedo: Bool { !redoHistory.isEmpty }

    public func record(_ document: MarkdownDocument, coalesceKey: String? = nil, now: Date = Date()) {
        guard document != lastCommitted else { return }

        let shouldCoalesce = coalesceKey != nil
            && coalesceKey == lastCoalesceKey
            && now.timeIntervalSince(lastRecordTime) <= coalesceWindow
            && !undoHistory.isEmpty

        if !shouldCoalesce {
            undoHistory.append(lastCommitted)
            if undoHistory.count > limit {
                undoHistory.removeFirst(undoHistory.count - limit)
            }
        }

        redoHistory.removeAll()
        lastCommitted = document
        lastCoalesceKey = coalesceKey
        lastRecordTime = now
    }

    public func undo(current: MarkdownDocument) -> MarkdownDocument? {
        guard let previous = undoHistory.popLast() else { return nil }
        redoHistory.append(current)
        if redoHistory.count > limit {
            redoHistory.removeFirst(redoHistory.count - limit)
        }
        lastCommitted = previous
        lastCoalesceKey = nil
        lastRecordTime = .distantPast
        return previous
    }

    public func redo(current: MarkdownDocument) -> MarkdownDocument? {
        guard let next = redoHistory.popLast() else { return nil }
        undoHistory.append(current)
        if undoHistory.count > limit {
            undoHistory.removeFirst(undoHistory.count - limit)
        }
        lastCommitted = next
        lastCoalesceKey = nil
        lastRecordTime = .distantPast
        return next
    }

    public func reset(to document: MarkdownDocument) {
        undoHistory.removeAll()
        redoHistory.removeAll()
        lastCommitted = document
        lastCoalesceKey = nil
        lastRecordTime = .distantPast
    }
}
