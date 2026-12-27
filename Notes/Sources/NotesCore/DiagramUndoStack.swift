import Foundation

public final class DiagramUndoStack {
    private var undoHistory: [DiagramDocument] = []
    private var redoHistory: [DiagramDocument] = []
    private var lastCommitted: DiagramDocument
    public let limit: Int

    public init(initial: DiagramDocument, limit: Int = 100) {
        self.lastCommitted = initial
        self.limit = max(1, limit)
    }

    public var canUndo: Bool { !undoHistory.isEmpty }
    public var canRedo: Bool { !redoHistory.isEmpty }

    public func record(_ document: DiagramDocument) {
        guard document != lastCommitted else { return }
        undoHistory.append(lastCommitted)
        if undoHistory.count > limit {
            undoHistory.removeFirst(undoHistory.count - limit)
        }
        redoHistory.removeAll()
        lastCommitted = document
    }

    public func undo(current: DiagramDocument) -> DiagramDocument? {
        guard let prev = undoHistory.popLast() else { return nil }
        redoHistory.append(current)
        if redoHistory.count > limit {
            redoHistory.removeFirst(redoHistory.count - limit)
        }
        lastCommitted = prev
        return prev
    }

    public func redo(current: DiagramDocument) -> DiagramDocument? {
        guard let next = redoHistory.popLast() else { return nil }
        undoHistory.append(current)
        if undoHistory.count > limit {
            undoHistory.removeFirst(undoHistory.count - limit)
        }
        lastCommitted = next
        return next
    }

    public func reset(to document: DiagramDocument) {
        undoHistory.removeAll()
        redoHistory.removeAll()
        lastCommitted = document
    }
}
