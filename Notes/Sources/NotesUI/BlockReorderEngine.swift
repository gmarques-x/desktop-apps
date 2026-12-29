import AppKit
import NotesCore
import Observation
import SwiftUI

// MARK: - Pure Reorder Geometry & Algorithms

/// Measured row geometry in top-down container coordinates (`minY` increases downward).
public struct BlockRowFrame: Equatable, Sendable {
    public let id: UUID
    public let minY: CGFloat
    public let height: CGFloat

    public init(id: UUID, minY: CGFloat, height: CGFloat) {
        self.id = id
        self.minY = minY
        self.height = max(0, height)
    }

    public var maxY: CGFloat { minY + height }
    public var midY: CGFloat { minY + height * 0.5 }
}

/// Deterministic, UI-independent calculations for variable-height block drag reordering.
public enum BlockReorderMath {
    /// Computes the target destination index (in `0 ..< frames.count`) for the dragged row
    /// using the natural un-displaced midpoints of all non-dragged rows plus optional hysteresis
    /// to prevent oscillation when hovering near a row boundary.
    public static func targetDestinationIndex(
        pointerY: CGFloat,
        frames: [BlockRowFrame],
        sourceIndex: Int,
        currentTargetIndex: Int? = nil,
        hysteresis: CGFloat = 4
    ) -> Int {
        guard frames.count > 1, frames.indices.contains(sourceIndex) else {
            return max(0, min(sourceIndex, max(0, frames.count - 1)))
        }

        let otherFrames = frames.enumerated().compactMap { idx, frame in
            idx == sourceIndex ? nil : frame
        }
        guard !otherFrames.isEmpty else { return 0 }

        var destination = 0
        for (otherPos, frame) in otherFrames.enumerated() {
            let deadband = max(0, min(hysteresis, frame.height * 0.2))
            let threshold: CGFloat
            if let currentTargetIndex {
                if currentTargetIndex <= otherPos {
                    // Currently positioned above this row; require moving slightly past midY to cross down.
                    threshold = frame.midY + deadband
                } else {
                    // Currently positioned below this row; require moving slightly above midY to cross up.
                    threshold = frame.midY - deadband
                }
            } else {
                threshold = frame.midY
            }

            if pointerY >= threshold {
                destination = otherPos + 1
            } else {
                break
            }
        }

        return max(0, min(destination, frames.count - 1))
    }

    /// Vertical visual displacement for a non-dragged row at `index` to open an exact
    /// `draggedHeight`-tall gap at `targetIndex`.
    public static func neighborDisplacement(
        forIndex index: Int,
        sourceIndex: Int,
        targetIndex: Int,
        draggedHeight: CGFloat
    ) -> CGFloat {
        guard index != sourceIndex, sourceIndex != targetIndex, draggedHeight > 0 else {
            return 0
        }
        if targetIndex > sourceIndex {
            // Dragging downward: rows between source+1...target shift upward.
            if index > sourceIndex && index <= targetIndex {
                return -draggedHeight
            }
        } else {
            // Dragging upward: rows between target..<source shift downward.
            if index >= targetIndex && index < sourceIndex {
                return draggedHeight
            }
        }
        return 0
    }

    /// Top Y coordinate (in top-down container coordinates) of the open target drop slot.
    public static func dropSlotMinY(
        frames: [BlockRowFrame],
        sourceIndex: Int,
        targetIndex: Int,
        draggedHeight: CGFloat
    ) -> CGFloat {
        guard frames.indices.contains(sourceIndex),
              frames.indices.contains(targetIndex) else {
            return 0
        }
        if targetIndex < sourceIndex {
            return frames[targetIndex].minY
        }
        if targetIndex == sourceIndex {
            return frames[sourceIndex].minY
        }
        return max(0, frames[targetIndex].maxY - draggedHeight)
    }

    /// Produces a reordered block list preserving UUIDs and contents.
    /// Returns `nil` for invalid inputs or no-op moves (`sourceIndex == targetIndex`).
    public static func reorderedBlocks(
        _ blocks: [MarkdownBlock],
        movingID: UUID,
        to targetIndex: Int
    ) -> [MarkdownBlock]? {
        guard blocks.count > 1,
              blocks.indices.contains(targetIndex),
              let sourceIndex = blocks.firstIndex(where: { $0.id == movingID }),
              sourceIndex != targetIndex else {
            return nil
        }
        var updated = blocks
        let moved = updated.remove(at: sourceIndex)
        updated.insert(moved, at: targetIndex)
        return updated
    }

    /// Computes vertical scroll delta per tick (negative scrolls up, positive scrolls down)
    /// when the pointer enters the top or bottom edge zones of the editor viewport.
    public static func autoScrollDelta(
        pointerYInViewport: CGFloat,
        viewportHeight: CGFloat,
        edgeZone: CGFloat = 56,
        maxStep: CGFloat = 14
    ) -> CGFloat {
        guard viewportHeight > 0, edgeZone > 0, maxStep > 0 else { return 0 }
        let effectiveEdge = min(edgeZone, viewportHeight * 0.35)
        guard effectiveEdge > 0 else { return 0 }

        if pointerYInViewport < effectiveEdge {
            let normalized = min(1.5, max(0, (effectiveEdge - pointerYInViewport) / effectiveEdge))
            let curved = min(1.5, normalized * normalized)
            return -(maxStep * curved)
        }
        let bottomThreshold = viewportHeight - effectiveEdge
        if pointerYInViewport > bottomThreshold {
            let normalized = min(1.5, max(0, (pointerYInViewport - bottomThreshold) / effectiveEdge))
            let curved = min(1.5, normalized * normalized)
            return maxStep * curved
        }
        return 0
    }
}

// MARK: - Lightweight AppKit Row & Viewport Anchor Registry

/// Holds weak AppKit `NSView` anchors for the editor viewport, blocks container, and each row.
/// Deliberately non-`@Observable` so normal layout, typing, and scrolling trigger zero SwiftUI invalidation.
@MainActor
public final class BlockReorderFrameRegistry {
    private final class WeakViewBox {
        weak var view: NSView?
        init(_ view: NSView) { self.view = view }
    }

    private weak var viewportView: NSView?
    private weak var containerView: NSView?
    private var rowViews: [UUID: WeakViewBox] = [:]

    public init() {}

    public func registerViewportView(_ view: NSView) {
        viewportView = view
    }

    public func unregisterViewportView(_ view: NSView) {
        if viewportView === view {
            viewportView = nil
        }
    }

    public func registerContainerView(_ view: NSView) {
        containerView = view
    }

    public func unregisterContainerView(_ view: NSView) {
        if containerView === view {
            containerView = nil
        }
    }

    public func registerRowView(_ view: NSView, for blockID: UUID) {
        rowViews[blockID] = WeakViewBox(view)
    }

    public func unregisterRowView(_ view: NSView, for blockID: UUID) {
        if rowViews[blockID]?.view === view {
            rowViews.removeValue(forKey: blockID)
        }
    }

    public func pruneDeadRows(keeping validIDs: Set<UUID>) {
        rowViews = rowViews.filter { validIDs.contains($0.key) && $0.value.view != nil }
    }

    public func screenRect(for view: NSView?) -> NSRect? {
        guard let view, let window = view.window, view.bounds.width > 0 || view.bounds.height > 0 else {
            return nil
        }
        let windowRect = view.convert(view.bounds, to: nil)
        return window.convertToScreen(windowRect)
    }

    public func viewportScreenRect() -> NSRect? {
        screenRect(for: viewportView)
    }

    public func containerScreenRect() -> NSRect? {
        screenRect(for: containerView)
    }

    public func rowScreenRect(for blockID: UUID) -> NSRect? {
        screenRect(for: rowViews[blockID]?.view)
    }

    public func enclosingScrollView(preferredBlockID: UUID? = nil) -> NSScrollView? {
        if let preferredBlockID, let sv = rowViews[preferredBlockID]?.view?.enclosingScrollView {
            return sv
        }
        if let sv = containerView?.enclosingScrollView {
            return sv
        }
        for box in rowViews.values {
            if let sv = box.view?.enclosingScrollView {
                return sv
            }
        }
        return nil
    }

    /// Measures real top-down frames (relative to the blocks container top edge) for all currently rendered rows.
    public func measureRowFrames(for blocks: [MarkdownBlock]) -> [BlockRowFrame]? {
        guard let containerRect = containerScreenRect() else { return nil }
        var frames: [BlockRowFrame] = []
        frames.reserveCapacity(blocks.count)

        var fallbackY: CGFloat = 0
        for block in blocks {
            if let rowRect = rowScreenRect(for: block.id), rowRect.height > 0 {
                let minY = containerRect.maxY - rowRect.maxY
                frames.append(BlockRowFrame(id: block.id, minY: minY, height: rowRect.height))
                fallbackY = minY + rowRect.height
            } else {
                // Keep index alignment even if a row hasn't finished initial layout.
                frames.append(BlockRowFrame(id: block.id, minY: fallbackY, height: 32))
                fallbackY += 32
            }
        }
        return frames
    }
}

/// Transparent, non-hit-testing AppKit anchor view used to read live screen rects without GeometryReader churn.
public struct BlockReorderAnchorView: NSViewRepresentable {
    public enum Role {
        case viewport
        case container
        case row(UUID)
    }

    private let registry: BlockReorderFrameRegistry
    private let role: Role

    public init(registry: BlockReorderFrameRegistry, role: Role) {
        self.registry = registry
        self.role = role
    }

    public func makeNSView(context: Context) -> PassthroughAnchorNSView {
        let view = PassthroughAnchorNSView()
        register(view)
        return view
    }

    public func updateNSView(_ nsView: PassthroughAnchorNSView, context: Context) {
        register(nsView)
    }

    public static func dismantleNSView(_ nsView: PassthroughAnchorNSView, coordinator: ()) {
        nsView.onDismantle?()
        nsView.onDismantle = nil
    }

    private func register(_ view: PassthroughAnchorNSView) {
        view.onDismantle?()
        switch role {
        case .viewport:
            registry.registerViewportView(view)
            view.onDismantle = { [weak registry, weak view] in
                guard let view else { return }
                registry?.unregisterViewportView(view)
            }
        case .container:
            registry.registerContainerView(view)
            view.onDismantle = { [weak registry, weak view] in
                guard let view else { return }
                registry?.unregisterContainerView(view)
            }
        case let .row(blockID):
            registry.registerRowView(view, for: blockID)
            view.onDismantle = { [weak registry, weak view] in
                guard let view else { return }
                registry?.unregisterRowView(view, for: blockID)
            }
        }
    }

    public final class PassthroughAnchorNSView: NSView {
        var onDismantle: (() -> Void)?

        public override func hitTest(_ point: NSPoint) -> NSView? { nil }
        public override var isOpaque: Bool { false }
        public override var mouseDownCanMoveWindow: Bool { false }
    }
}

// MARK: - Active Reorder Session & Controller

public struct BlockReorderSession: Equatable {
    public let blockID: UUID
    public let block: MarkdownBlock
    public let pageURL: URL
    public let numberedIndex: Int
    public let sourceIndex: Int
    public var targetIndex: Int
    public let draggedHeight: CGFloat
    public var slotMinY: CGFloat
    public let floatingX: CGFloat
    public var floatingTopY: CGFloat
    public let floatingWidth: CGFloat
    public let grabOffsetY: CGFloat
}

private final class UncheckedCleanupBox<Value>: @unchecked Sendable {
    var value: Value?
    init(_ value: Value? = nil) { self.value = value }
}

@MainActor
@Observable
public final class BlockReorderController {
    public private(set) var activeSession: BlockReorderSession?

    @ObservationIgnored public let registry = BlockReorderFrameRegistry()
    @ObservationIgnored public var onDraggingBlockIDChange: ((UUID?) -> Void)?
    @ObservationIgnored public var currentBlocksProvider: (() -> [MarkdownBlock])?

    @ObservationIgnored private let autoScrollTimerBox = UncheckedCleanupBox<Timer>()
    @ObservationIgnored private let keyMonitorBox = UncheckedCleanupBox<Any>()
    @ObservationIgnored private let observersBox = UncheckedCleanupBox<[NSObjectProtocol]>()
    @ObservationIgnored private var didPushClosedHandCursor: Bool = false

    public init() {}

    deinit {
        let timerBox = autoScrollTimerBox
        let keyBox = keyMonitorBox
        let obsBox = observersBox
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                timerBox.value?.invalidate()
                timerBox.value = nil
                if let monitor = keyBox.value {
                    NSEvent.removeMonitor(monitor)
                    keyBox.value = nil
                }
                for observer in obsBox.value ?? [] {
                    NotificationCenter.default.removeObserver(observer)
                }
                obsBox.value = nil
            }
        }
    }

    public var isDragging: Bool { activeSession != nil }

    public func isDraggingBlock(_ blockID: UUID) -> Bool {
        activeSession?.blockID == blockID
    }

    public func displacement(forIndex index: Int) -> CGFloat {
        guard let session = activeSession else { return 0 }
        return BlockReorderMath.neighborDisplacement(
            forIndex: index,
            sourceIndex: session.sourceIndex,
            targetIndex: session.targetIndex,
            draggedHeight: session.draggedHeight
        )
    }

    /// Starts a drag session using live AppKit anchor frames (or injected frames for testing).
    @discardableResult
    public func beginDrag(
        blockID: UUID,
        pageURL: URL,
        blocks: [MarkdownBlock],
        numberedIndex: Int,
        downScreenPoint: NSPoint,
        overrideFrames: [BlockRowFrame]? = nil,
        overrideViewportRect: NSRect? = nil,
        overrideRowRect: NSRect? = nil,
        installEventMonitors: Bool = true
    ) -> Bool {
        cancelDrag()

        guard blocks.count > 1,
              let sourceIndex = blocks.firstIndex(where: { $0.id == blockID }) else {
            return false
        }

        let frames = overrideFrames ?? registry.measureRowFrames(for: blocks)
        guard let frames, frames.indices.contains(sourceIndex) else {
            return false
        }

        let viewportRect = overrideViewportRect ?? registry.viewportScreenRect()
        let rowRect = overrideRowRect ?? registry.rowScreenRect(for: blockID)

        let draggedHeight = max(24, frames[sourceIndex].height)
        let floatingX: CGFloat
        let floatingWidth: CGFloat
        let grabOffsetY: CGFloat
        let floatingTopY: CGFloat

        if let viewportRect, let rowRect {
            floatingX = rowRect.minX - viewportRect.minX
            floatingWidth = max(120, rowRect.width)
            let rawGrabY = rowRect.maxY - downScreenPoint.y
            grabOffsetY = max(4, min(rawGrabY, min(draggedHeight, 44)))
            let pointerYInViewport = viewportRect.maxY - downScreenPoint.y
            floatingTopY = pointerYInViewport - grabOffsetY
        } else {
            floatingX = 0
            floatingWidth = 600
            grabOffsetY = 16
            floatingTopY = frames[sourceIndex].minY
        }

        let slotMinY = BlockReorderMath.dropSlotMinY(
            frames: frames,
            sourceIndex: sourceIndex,
            targetIndex: sourceIndex,
            draggedHeight: draggedHeight
        )

        activeSession = BlockReorderSession(
            blockID: blockID,
            block: blocks[sourceIndex],
            pageURL: pageURL,
            numberedIndex: numberedIndex,
            sourceIndex: sourceIndex,
            targetIndex: sourceIndex,
            draggedHeight: draggedHeight,
            slotMinY: slotMinY,
            floatingX: floatingX,
            floatingTopY: floatingTopY,
            floatingWidth: floatingWidth,
            grabOffsetY: grabOffsetY
        )
        onDraggingBlockIDChange?(blockID)

        if installEventMonitors {
            NSCursor.closedHand.push()
            didPushClosedHandCursor = true
            installActiveDragMonitors()
            startAutoScrollTimer()
        }
        return true
    }

    public func updateDrag(
        screenPoint: NSPoint,
        blocks: [MarkdownBlock],
        overrideFrames: [BlockRowFrame]? = nil,
        overrideContainerTopScreenY: CGFloat? = nil,
        overrideViewportTopScreenY: CGFloat? = nil
    ) {
        guard var session = activeSession else { return }

        guard let liveSourceIndex = blocks.firstIndex(where: { $0.id == session.blockID }) else {
            cancelDrag()
            return
        }

        let frames = overrideFrames ?? registry.measureRowFrames(for: blocks)
        guard let frames, frames.indices.contains(liveSourceIndex) else {
            return
        }

        let viewportTopY = overrideViewportTopScreenY ?? registry.viewportScreenRect()?.maxY
        let containerTopY = overrideContainerTopScreenY ?? registry.containerScreenRect()?.maxY

        if let viewportTopY {
            let pointerYInViewport = viewportTopY - screenPoint.y
            session.floatingTopY = pointerYInViewport - session.grabOffsetY
        }

        if let containerTopY {
            let pointerYInContainer = containerTopY - screenPoint.y
            let newTarget = BlockReorderMath.targetDestinationIndex(
                pointerY: pointerYInContainer,
                frames: frames,
                sourceIndex: liveSourceIndex,
                currentTargetIndex: session.targetIndex
            )
            session.targetIndex = newTarget
            session.slotMinY = BlockReorderMath.dropSlotMinY(
                frames: frames,
                sourceIndex: liveSourceIndex,
                targetIndex: newTarget,
                draggedHeight: session.draggedHeight
            )
        }

        if activeSession != session {
            activeSession = session
        }
    }

    /// Commits a valid drag reorder with a single callback invocation, or cancels cleanly on no-op/stale page.
    @discardableResult
    public func finishDrag(
        screenPoint: NSPoint,
        currentPageURL: URL?,
        blocks: [MarkdownBlock],
        overrideFrames: [BlockRowFrame]? = nil,
        overrideContainerTopScreenY: CGFloat? = nil,
        overrideViewportTopScreenY: CGFloat? = nil,
        commit: ([MarkdownBlock]) -> Void
    ) -> Bool {
        guard activeSession != nil else { return false }

        updateDrag(
            screenPoint: screenPoint,
            blocks: blocks,
            overrideFrames: overrideFrames,
            overrideContainerTopScreenY: overrideContainerTopScreenY,
            overrideViewportTopScreenY: overrideViewportTopScreenY
        )

        guard let finalSession = activeSession else {
            teardownActiveDragState()
            return false
        }

        teardownActiveDragState()

        guard currentPageURL == finalSession.pageURL,
              let reordered = BlockReorderMath.reorderedBlocks(
                  blocks,
                  movingID: finalSession.blockID,
                  to: finalSession.targetIndex
              ) else {
            return false
        }

        commit(reordered)
        return true
    }

    public func cancelDrag() {
        guard activeSession != nil || didPushClosedHandCursor || autoScrollTimerBox.value != nil || keyMonitorBox.value != nil else {
            return
        }
        teardownActiveDragState()
    }

    private func teardownActiveDragState() {
        stopAutoScrollTimer()
        removeActiveDragMonitors()
        if didPushClosedHandCursor {
            NSCursor.pop()
            didPushClosedHandCursor = false
        }
        if activeSession != nil {
            activeSession = nil
            onDraggingBlockIDChange?(nil)
        }
    }

    // MARK: - Escape Key, Window Deactivation & Auto-Scroll

    private func installActiveDragMonitors() {
        removeActiveDragMonitors()

        let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let isEscape = event.keyCode == 53 // Escape
            let swallow = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.activeSession != nil, isEscape else { return false }
                self.cancelDrag()
                return true
            }
            return swallow ? nil : event
        }
        keyMonitorBox.value = monitor

        let center = NotificationCenter.default
        let resignKey = center.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancelDrag()
            }
        }
        let resignApp = center.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancelDrag()
            }
        }
        observersBox.value = [resignKey, resignApp]
    }

    private func removeActiveDragMonitors() {
        if let monitor = keyMonitorBox.value {
            NSEvent.removeMonitor(monitor)
            keyMonitorBox.value = nil
        }
        for observer in observersBox.value ?? [] {
            NotificationCenter.default.removeObserver(observer)
        }
        observersBox.value = nil
    }

    private func startAutoScrollTimer() {
        stopAutoScrollTimer()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleAutoScrollTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        autoScrollTimerBox.value = timer
    }

    private func stopAutoScrollTimer() {
        autoScrollTimerBox.value?.invalidate()
        autoScrollTimerBox.value = nil
    }

    private func handleAutoScrollTick() {
        guard let session = activeSession,
              let viewportRect = registry.viewportScreenRect(),
              let scrollView = registry.enclosingScrollView(preferredBlockID: session.blockID),
              let docView = scrollView.documentView else {
            return
        }

        let mouseScreen = NSEvent.mouseLocation
        let pointerYInViewport = viewportRect.maxY - mouseScreen.y
        let delta = BlockReorderMath.autoScrollDelta(
            pointerYInViewport: pointerYInViewport,
            viewportHeight: viewportRect.height
        )
        guard abs(delta) > 0.1 else { return }

        let clipView = scrollView.contentView
        let maxOriginY = max(0, docView.bounds.height - clipView.bounds.height)
        guard maxOriginY > 0 else { return }

        let currentOrigin = clipView.bounds.origin
        let proposedY = docView.isFlipped ? (currentOrigin.y + delta) : (currentOrigin.y - delta)
        let clampedY = max(0, min(maxOriginY, proposedY))
        guard abs(clampedY - currentOrigin.y) > 0.1 else { return }

        clipView.scroll(to: NSPoint(x: currentOrigin.x, y: clampedY))
        scrollView.reflectScrolledClipView(clipView)

        if let blocks = currentBlocksProvider?() {
            updateDrag(screenPoint: mouseScreen, blocks: blocks)
        }
    }
}

// MARK: - Lightweight Floating Drag Preview

/// Non-interactive floating representation of the block being dragged, avoiding duplicate NSTextViews.
public struct BlockDragPreviewView: View {
    public let block: MarkdownBlock
    public let numberedIndex: Int
    public let bodyFontSize: Double
    public let theme: NotesThemePalette

    public init(
        block: MarkdownBlock,
        numberedIndex: Int,
        bodyFontSize: Double,
        theme: NotesThemePalette
    ) {
        self.block = block
        self.numberedIndex = numberedIndex
        self.bodyFontSize = bodyFontSize
        self.theme = theme
    }

    private var typography: NotesEditorTypography {
        NotesEditorTypography(editorFontSize: bodyFontSize)
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 6) {
            HStack(spacing: 2) {
                Color.clear.frame(width: 18, height: 22)
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                    .frame(width: 16, height: 22)
            }
            .frame(width: NotesEditorMetrics.gutterWidth, alignment: .trailing)
            .padding(.top, topHandleOffset)

            previewContent
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, verticalPadding)
        .padding(.horizontal, 6)
        .frame(maxHeight: 220, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .clipped()
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius + 1, style: .continuous)
                .fill(theme.bg1Color.opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius + 1, style: .continuous)
                .strokeBorder(theme.accentColor.opacity(0.55), lineWidth: 1)
        )
        .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.34, lightOpacity: 0.16), radius: 12, y: 5)
        .allowsHitTesting(false)
    }

    private var topHandleOffset: CGFloat {
        switch block.kind {
        case .heading(1, _): return 6
        case .heading(2, _): return 4
        case .heading(3, _), .heading(4, _): return 2
        case .diagram, .image: return 10
        case .callout, .codeBlock, .toggle: return 8
        case .quote: return 4
        default: return 2
        }
    }

    private var verticalPadding: CGFloat {
        switch block.kind {
        case .heading(1, _): return 8
        case .heading(2, _): return 6
        case .heading(3, _), .heading(4, _): return 4
        case .diagram, .image, .codeBlock, .callout, .toggle: return 8
        case .quote: return 6
        case .checklistItem: return 2.5
        default: return 3.5
        }
    }

    @ViewBuilder
    private var previewContent: some View {
        let typo = typography
        switch block.kind {
        case let .paragraph(spans):
            styledText(spans: spans, fontSize: typo.bodySize, weight: .regular, placeholder: "Paragraph")

        case let .heading(level, spans):
            let size: CGFloat = switch level {
            case 1: typo.h1Size
            case 2: typo.h2Size
            case 3: typo.h3Size
            default: typo.h4Size
            }
            let weight: NSFont.Weight = (level == 1 || level == 4) ? .bold : .semibold
            styledText(spans: spans, fontSize: size, weight: weight, placeholder: "Heading \(level)")
                .padding(.top, level == 1 ? 8 : (level == 2 ? 6 : 4))

        case let .bulletItem(indent, spans):
            HStack(alignment: .top, spacing: 8) {
                Text(indent == 0 ? "•" : (indent == 1 ? "◦" : "▪"))
                    .font(.system(size: indent == 0 ? typo.bodySize + 1 : typo.bodySize - 1, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                    .frame(width: 14, height: ceil(typo.bodySize * 1.48), alignment: .center)
                styledText(spans: spans, fontSize: typo.bodySize, weight: .regular, placeholder: "List item")
            }
            .padding(.leading, CGFloat(indent) * 20)

        case let .numberedItem(indent, spans):
            HStack(alignment: .top, spacing: 8) {
                Text("\(numberedIndex).")
                    .font(.system(size: max(12, typo.bodySize - 0.5), weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(minWidth: 18, minHeight: ceil(typo.bodySize * 1.48), alignment: .trailing)
                styledText(spans: spans, fontSize: typo.bodySize, weight: .regular, placeholder: "List item")
            }
            .padding(.leading, CGFloat(indent) * 20)

        case let .checklistItem(indent, checked, spans):
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .fill(checked ? theme.accentColor : Color.clear)
                        .frame(width: 16, height: 16)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                .strokeBorder(checked ? theme.accentColor : theme.fgSubtleColor.opacity(0.8), lineWidth: 1.3)
                        )
                    if checked {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(theme.onAccentColor)
                    }
                }
                .frame(width: 18, height: ceil(typo.checklistSize * 1.48), alignment: .center)

                styledText(
                    spans: spans,
                    fontSize: typo.checklistSize,
                    weight: .regular,
                    placeholder: "To-do",
                    strikethroughAll: checked
                )
            }
            .padding(.leading, CGFloat(indent) * 20)

        case let .quote(spans):
            HStack(alignment: .top, spacing: 14) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(theme.accentColor.opacity(0.85))
                    .frame(width: 3)
                styledText(
                    spans: spans,
                    fontSize: typo.quoteSize,
                    weight: .regular,
                    placeholder: "Quotation",
                    useSerifFont: true,
                    italicBase: true
                )
            }
            .padding(.vertical, 4)

        case let .callout(kind, title, bodySpans):
            let semantic: DotfilesSemanticColor = {
                switch kind {
                case .note: return .blue
                case .tip: return .green
                case .important: return .purple
                case .warning: return .orange
                case .caution: return .red
                }
            }()
            let accent = theme.statusForegroundColor(for: semantic)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: kind.sfSymbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(title ?? kind.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(accent)
                }
                styledText(spans: bodySpans, fontSize: typo.calloutBodySize, weight: .regular, placeholder: "Callout")
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(accent.opacity(theme.isDark ? 0.11 : 0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(accent.opacity(0.28), lineWidth: 1)
            )

        case let .toggle(summarySpans, bodySpans):
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.accentForegroundColor)
                    styledText(spans: summarySpans, fontSize: typo.bodySize, weight: .semibold, placeholder: "Toggle")
                }
                if !bodySpans.isEmpty {
                    styledText(spans: bodySpans, fontSize: typo.calloutBodySize, weight: .regular, placeholder: "")
                        .padding(.leading, 18)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(theme.bg1Color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )

        case let .codeBlock(language, code):
            VStack(alignment: .leading, spacing: 6) {
                Text(language.isEmpty ? "Code" : language)
                    .font(.system(size: 11, weight: .medium).monospaced())
                    .foregroundStyle(theme.fgMutedColor)
                Text(code.isEmpty ? " " : code)
                    .font(.system(size: typo.codeSize).monospaced())
                    .foregroundStyle(theme.fgOnBg1Color)
                    .lineLimit(5)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(theme.bg2Color.opacity(0.45))
            )

        case .divider:
            DotfilesDivider(theme: theme)
                .padding(.vertical, 12)

        case let .diagram(title, _):
            HStack(spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.accentForegroundColor)
                Text(title.isEmpty ? "Diagram" : title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.fgOnBg1Color)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                    .fill(theme.bg2Color.opacity(0.45))
            )

        case let .image(alt, relativePath):
            HStack(spacing: 8) {
                Image(systemName: "photo")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.accentForegroundColor)
                Text(alt.isEmpty ? URL(fileURLWithPath: relativePath).lastPathComponent : alt)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.fgOnBg1Color)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                    .fill(theme.bg2Color.opacity(0.45))
            )

        case let .rawMarkdown(raw):
            HStack(spacing: 6) {
                Image(systemName: "doc.plaintext")
                    .font(.system(size: 11.5))
                Text(raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Preserved Markdown block" : raw)
                    .font(.system(size: 12).monospaced())
                    .lineLimit(2)
            }
            .foregroundStyle(theme.fgMutedColor)
            .padding(8)
        }
    }

    @ViewBuilder
    private func styledText(
        spans: [InlineSpan],
        fontSize: CGFloat,
        weight: NSFont.Weight,
        placeholder: String,
        strikethroughAll: Bool = false,
        useSerifFont: Bool = false,
        italicBase: Bool = false
    ) -> some View {
        let plain = spans.map(\.text).joined()
        if plain.isEmpty {
            Text(placeholder)
                .font(.system(size: fontSize))
                .foregroundStyle(theme.fgSubtleColor)
                .lineLimit(1)
        } else {
            Text(
                PageEditorPrefixHelper.attributedString(
                    from: spans,
                    fontSize: fontSize,
                    weight: weight,
                    theme: theme,
                    strikethroughAll: strikethroughAll,
                    useSerifFont: useSerifFont,
                    italicBase: italicBase
                )
            )
            .lineLimit(6)
        }
    }
}
