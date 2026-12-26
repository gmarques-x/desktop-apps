import AppKit
import SwiftUI

public final class EditorCancelableTextField: NSTextField {
    var onCancel: (() -> Void)?
    var onOutsideMouseDown: (() -> Void)?
    var onFocusChange: ((Bool) -> Void)?
    nonisolated(unsafe) private var outsideClickMonitor: Any?

    public override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    public override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocusChange?(true)
        }
        return accepted
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            startMonitoring()
        } else {
            stopMonitoring()
        }
    }

    private func startMonitoring() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, let win = self.window, event.window === win, !self.isHidden else { return event }
            let local = self.convert(event.locationInWindow, from: nil)
            if !self.bounds.contains(local) {
                win.makeFirstResponder(nil)
                self.onOutsideMouseDown?()
            }
            return event
        }
    }

    func stopMonitoring() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
    }

    deinit {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
    }
}

public struct InlineFilenameTextField: NSViewRepresentable {
    @Binding var text: String
    var theme: EditorThemePalette
    var autoFocus: Bool
    var selectStemOnly: Bool
    var onCommit: () -> Void
    var onCancel: () -> Void

    public init(
        text: Binding<String>,
        theme: EditorThemePalette,
        autoFocus: Bool = true,
        selectStemOnly: Bool = true,
        onCommit: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self._text = text
        self.theme = theme
        self.autoFocus = autoFocus
        self.selectStemOnly = selectStemOnly
        self.onCommit = onCommit
        self.onCancel = onCancel
    }

    public func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    public func makeNSView(context: Context) -> EditorCancelableTextField {
        let field = EditorCancelableTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .medium)
        field.textColor = theme.nsFgOnBgDimColor
        field.placeholderAttributedString = NSAttributedString(
            string: "filename.ext",
            attributes: [
                .foregroundColor: theme.nsFgMutedColor,
                .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .medium)
            ]
        )
        field.stringValue = text
        field.delegate = context.coordinator
        field.onCancel = {
            context.coordinator.didFinish = true
            context.coordinator.parent.onCancel()
        }
        field.onOutsideMouseDown = {
            guard !context.coordinator.didFinish else { return }
            context.coordinator.didFinish = true
            context.coordinator.parent.onCancel()
        }
        if autoFocus {
            DispatchQueue.main.async { [weak field, weak coord = context.coordinator] in
                guard let field, let win = field.window else { return }
                win.makeFirstResponder(field)
                if let ed = field.currentEditor() {
                    let ns = field.stringValue as NSString
                    let dot = selectStemOnly ? ns.range(of: ".", options: .backwards) : NSRange(location: NSNotFound, length: 0)
                    if dot.location > 0 && dot.location != NSNotFound {
                        ed.selectedRange = NSRange(location: 0, length: dot.location)
                    } else {
                        ed.selectedRange = NSRange(location: 0, length: ns.length)
                    }
                }
                coord?.isReady = true
            }
        } else {
            context.coordinator.isReady = true
        }
        return field
    }

    public func updateNSView(_ nsView: EditorCancelableTextField, context: Context) {
        context.coordinator.parent = self
        nsView.textColor = theme.nsFgOnBgDimColor
        nsView.placeholderAttributedString = NSAttributedString(
            string: "filename.ext",
            attributes: [
                .foregroundColor: theme.nsFgMutedColor,
                .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .medium)
            ]
        )
        if nsView.stringValue != text && nsView.currentEditor() == nil {
            nsView.stringValue = text
        }
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: InlineFilenameTextField
        var didFinish = false
        var isReady = false

        init(parent: InlineFilenameTextField) { self.parent = parent }

        public func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        public func controlTextDidEndEditing(_ obj: Notification) {
            guard isReady, !didFinish else { return }
            didFinish = true
            parent.onCancel()
        }

        public func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.insertNewline(_:)) {
                didFinish = true
                parent.text = control.stringValue
                parent.onCommit()
                return true
            }
            if sel == #selector(NSResponder.cancelOperation(_:)) {
                didFinish = true
                parent.onCancel()
                return true
            }
            return false
        }
    }
}

public struct EditorCursorArea: NSViewRepresentable {
    let cursor: NSCursor
    public init(_ cursor: NSCursor) { self.cursor = cursor }
    public func makeNSView(context: Context) -> CursorView {
        let v = CursorView(); v.cursor = cursor; return v
    }
    public func updateNSView(_ nsView: CursorView, context: Context) {
        nsView.cursor = cursor; nsView.window?.invalidateCursorRects(for: nsView)
    }
    public final class CursorView: NSView {
        var cursor: NSCursor = .arrow
        public override func hitTest(_ point: NSPoint) -> NSView? { nil }
        public override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }
    }
}

public struct EditorPaneActivationOverlay: NSViewRepresentable {
    var isEnabled: Bool
    var onActivate: () -> Void
    public init(isEnabled: Bool, onActivate: @escaping () -> Void) {
        self.isEnabled = isEnabled; self.onActivate = onActivate
    }
    public func makeNSView(context: Context) -> ActivationView {
        let v = ActivationView(); v.isActive = isEnabled; v.onActivate = onActivate; return v
    }
    public func updateNSView(_ nsView: ActivationView, context: Context) {
        nsView.isActive = isEnabled; nsView.onActivate = onActivate
    }
    public static func dismantleNSView(_ nsView: ActivationView, coordinator: ()) {
        nsView.stopMonitoring()
    }
    public final class ActivationView: NSView {
        var isActive = true
        var onActivate: (() -> Void)?
        nonisolated(unsafe) private var monitor: Any?
        public override func hitTest(_ point: NSPoint) -> NSView? { nil }
        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { startMonitoring() } else { stopMonitoring() }
        }
        private func startMonitoring() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] ev in
                guard let self, self.isActive, let win = self.window, ev.window === win, !self.isHidden else { return ev }
                if self.bounds.contains(self.convert(ev.locationInWindow, from: nil)) { self.onActivate?() }
                return ev
            }
        }
        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

public struct EditorWorkspaceFrameReporter: NSViewRepresentable {
    var onProviderReady: (@escaping @MainActor () -> CGRect) -> Void
    public init(onProviderReady: @escaping (@escaping @MainActor () -> CGRect) -> Void) {
        self.onProviderReady = onProviderReady
    }
    public func makeNSView(context: Context) -> ReporterView {
        let v = ReporterView()
        let p: @MainActor () -> CGRect = { [weak v] in
            guard let v, v.window != nil else { return .zero }
            return v.convert(v.bounds, to: nil)
        }
        DispatchQueue.main.async { onProviderReady(p) }
        return v
    }
    public func updateNSView(_ nsView: ReporterView, context: Context) {
        let p: @MainActor () -> CGRect = { [weak nsView] in
            guard let nsView, nsView.window != nil else { return .zero }
            return nsView.convert(nsView.bounds, to: nil)
        }
        onProviderReady(p)
    }
    public final class ReporterView: NSView {
        public override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

public struct EditorTabBarPaneDragSensor: NSViewRepresentable {
    var isEnabled: Bool
    var excludedTrailingWidth: CGFloat
    var workspaceWindowFrame: () -> CGRect
    var onDragStart: () -> Void
    var onDragMove: (CGPoint, CGSize) -> Void
    var onDragEnd: () -> Void

    public init(
        isEnabled: Bool, excludedTrailingWidth: CGFloat,
        workspaceWindowFrame: @escaping () -> CGRect,
        onDragStart: @escaping () -> Void,
        onDragMove: @escaping (CGPoint, CGSize) -> Void,
        onDragEnd: @escaping () -> Void
    ) {
        self.isEnabled = isEnabled; self.excludedTrailingWidth = excludedTrailingWidth
        self.workspaceWindowFrame = workspaceWindowFrame
        self.onDragStart = onDragStart; self.onDragMove = onDragMove; self.onDragEnd = onDragEnd
    }

    public func makeNSView(context: Context) -> SensorView {
        let v = SensorView(); apply(v); return v
    }
    public func updateNSView(_ nsView: SensorView, context: Context) { apply(nsView) }
    public static func dismantleNSView(_ nsView: SensorView, coordinator: ()) { nsView.stopMonitoring() }
    private func apply(_ v: SensorView) {
        v.isEnabled = isEnabled; v.excludedTrailingWidth = excludedTrailingWidth
        v.workspaceWindowFrame = workspaceWindowFrame
        v.onDragStart = onDragStart; v.onDragMove = onDragMove; v.onDragEnd = onDragEnd
    }

    public final class SensorView: NSView {
        var isEnabled = false
        var excludedTrailingWidth: CGFloat = 0
        var workspaceWindowFrame: (() -> CGRect)?
        var onDragStart: (() -> Void)?
        var onDragMove: ((CGPoint, CGSize) -> Void)?
        var onDragEnd: (() -> Void)?
        nonisolated(unsafe) private var monitor: Any?
        private var isArmed = false
        private var isDragging = false
        private var startPt: CGPoint = .zero
        private var holdTimer: DispatchWorkItem?

        public override func hitTest(_ point: NSPoint) -> NSView? { nil }
        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { startMonitoring() } else { stopMonitoring() }
        }
        private func startMonitoring() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] ev in
                self?.handle(ev) ?? ev
            }
        }
        private func handle(_ ev: NSEvent) -> NSEvent? {
            guard isEnabled, let win = window, ev.window === win, !isHidden else { return ev }
            switch ev.type {
            case .leftMouseDown:
                let local = convert(ev.locationInWindow, from: nil)
                let rect = CGRect(x: bounds.minX, y: bounds.minY, width: max(0, bounds.width - excludedTrailingWidth), height: bounds.height)
                guard rect.contains(local) else { return ev }
                startPt = ev.locationInWindow; isArmed = true; isDragging = false
                holdTimer?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.isArmed, !self.isDragging else { return }
                        self.isDragging = true; self.onDragStart?()
                    }
                }
                holdTimer = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
                return ev
            case .leftMouseDragged:
                guard isArmed else { return ev }
                let pt = ev.locationInWindow
                if !isDragging {
                    guard hypot(pt.x - startPt.x, pt.y - startPt.y) >= 6 else { return ev }
                    holdTimer?.cancel(); holdTimer = nil
                    isDragging = true; onDragStart?()
                }
                let ws = workspaceWindowFrame?() ?? .zero
                let cursor = CGPoint(x: pt.x - ws.minX, y: ws.maxY - pt.y)
                let startWs = CGPoint(x: startPt.x - ws.minX, y: ws.maxY - startPt.y)
                onDragMove?(cursor, CGSize(width: cursor.x - startWs.x, height: cursor.y - startWs.y))
                return nil
            case .leftMouseUp:
                guard isArmed else { return ev }
                holdTimer?.cancel(); holdTimer = nil; isArmed = false
                if isDragging { isDragging = false; onDragEnd?(); return nil }
                return ev
            default:
                return ev
            }
        }
        func stopMonitoring() {
            holdTimer?.cancel(); holdTimer = nil; isArmed = false
            if isDragging { isDragging = false; onDragEnd?() }
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

/// Tracks the live AppKit views of mounted sidebar rows so a single sidebar-level mouse bridge
/// can distinguish single-click selection from double-click open without SwiftUI Button conflicts.
@MainActor
public final class EditorSidebarRowRegistry {
    public struct HitResult: Equatable {
        public let rowID: String
        public let isOnDisclosureChevron: Bool

        public init(rowID: String, isOnDisclosureChevron: Bool) {
            self.rowID = rowID
            self.isOnDisclosureChevron = isOnDisclosureChevron
        }
    }

    private struct RowBox {
        weak var view: NSView?
        var depth: Int
        var isExpandable: Bool
    }

    private var entries: [String: RowBox] = [:]

    public init() {}

    public func register(id: String, view: NSView, depth: Int, isExpandable: Bool) {
        entries[id] = RowBox(view: view, depth: depth, isExpandable: isExpandable)
    }

    public func unregister(id: String, view: NSView) {
        if let existing = entries[id], existing.view === view || existing.view == nil {
            entries.removeValue(forKey: id)
        }
    }

    public func hitTest(windowPoint: NSPoint) -> HitResult? {
        var staleKeys: [String] = []
        var match: HitResult?

        for (id, box) in entries {
            guard let view = box.view else {
                staleKeys.append(id)
                continue
            }
            guard view.window != nil, !view.isHiddenOrHasHiddenAncestor else {
                continue
            }
            let localPt = view.convert(windowPoint, from: nil)
            guard view.bounds.contains(localPt) else {
                continue
            }
            let isOnChevron: Bool
            if box.isExpandable {
                let chevronStartX = 6.0 + CGFloat(box.depth) * 12.0
                let chevronEndX = chevronStartX + 16.0
                isOnChevron = localPt.x >= (chevronStartX - 2.0) && localPt.x <= (chevronEndX + 1.0)
            } else {
                isOnChevron = false
            }
            match = HitResult(rowID: id, isOnDisclosureChevron: isOnChevron)
            break
        }

        for key in staleKeys {
            entries.removeValue(forKey: key)
        }
        return match
    }
}

/// Passive, hit-test-transparent NSView placed in each sidebar row's background to register its live bounds.
public struct EditorSidebarRowFrameAnchor: NSViewRepresentable {
    let rowID: String
    let depth: Int
    let isExpandable: Bool
    let registry: EditorSidebarRowRegistry

    public init(rowID: String, depth: Int, isExpandable: Bool, registry: EditorSidebarRowRegistry) {
        self.rowID = rowID
        self.depth = depth
        self.isExpandable = isExpandable
        self.registry = registry
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(registry: registry)
    }

    public func makeNSView(context: Context) -> PassiveNSView {
        let view = PassiveNSView()
        context.coordinator.registeredID = rowID
        registry.register(id: rowID, view: view, depth: depth, isExpandable: isExpandable)
        return view
    }

    public func updateNSView(_ nsView: PassiveNSView, context: Context) {
        if let oldID = context.coordinator.registeredID, oldID != rowID {
            context.coordinator.registry.unregister(id: oldID, view: nsView)
        }
        context.coordinator.registry = registry
        context.coordinator.registeredID = rowID
        registry.register(id: rowID, view: nsView, depth: depth, isExpandable: isExpandable)
    }

    public static func dismantleNSView(_ nsView: PassiveNSView, coordinator: Coordinator) {
        if let oldID = coordinator.registeredID {
            coordinator.registry.unregister(id: oldID, view: nsView)
            coordinator.registeredID = nil
        }
    }

    @MainActor
    public final class Coordinator {
        var registry: EditorSidebarRowRegistry
        var registeredID: String?

        init(registry: EditorSidebarRowRegistry) {
            self.registry = registry
        }
    }

    public final class PassiveNSView: NSView {
        public override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Sidebar-level AppKit click bridge reading `NSEvent.clickCount` directly at `leftMouseDown`.
public struct EditorSidebarMouseBridge: NSViewRepresentable {
    var isEnabled: Bool
    var rowRegistry: EditorSidebarRowRegistry
    var onRowSingleClick: (String) -> Void
    var onRowDoubleClick: (String) -> Void

    public init(
        isEnabled: Bool,
        rowRegistry: EditorSidebarRowRegistry,
        onRowSingleClick: @escaping (String) -> Void,
        onRowDoubleClick: @escaping (String) -> Void
    ) {
        self.isEnabled = isEnabled
        self.rowRegistry = rowRegistry
        self.onRowSingleClick = onRowSingleClick
        self.onRowDoubleClick = onRowDoubleClick
    }

    public func makeNSView(context: Context) -> BridgeNSView {
        let view = BridgeNSView()
        apply(to: view)
        return view
    }

    public func updateNSView(_ nsView: BridgeNSView, context: Context) {
        apply(to: nsView)
    }

    public static func dismantleNSView(_ nsView: BridgeNSView, coordinator: ()) {
        nsView.stopMonitoring()
    }

    private func apply(to view: BridgeNSView) {
        view.isEnabled = isEnabled
        view.rowRegistry = rowRegistry
        view.onRowSingleClick = onRowSingleClick
        view.onRowDoubleClick = onRowDoubleClick
    }

    public final class BridgeNSView: NSView {
        var isEnabled = true
        var rowRegistry: EditorSidebarRowRegistry?
        var onRowSingleClick: ((String) -> Void)?
        var onRowDoubleClick: ((String) -> Void)?
        nonisolated(unsafe) private var monitor: Any?

        public override func hitTest(_ point: NSPoint) -> NSView? { nil }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { startMonitoring() } else { stopMonitoring() }
        }

        private func startMonitoring() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }

        private func isInteractiveAppKitControl(_ view: NSView?) -> Bool {
            var current = view
            while let v = current {
                if v is NSScroller || v is NSTextView || v is NSTextField || v is NSButton {
                    return true
                }
                current = v.superview
            }
            return false
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard isEnabled, let win = window, event.window === win, !isHiddenOrHasHiddenAncestor else {
                return event
            }
            if let sheet = win.attachedSheet, sheet.isVisible {
                return event
            }
            let localPt = convert(event.locationInWindow, from: nil)
            guard bounds.contains(localPt) else {
                return event
            }
            if isInteractiveAppKitControl(win.contentView?.hitTest(event.locationInWindow)) {
                return event
            }
            let flags = event.modifierFlags
            if flags.contains(.control) {
                return event
            }
            guard let hit = rowRegistry?.hitTest(windowPoint: event.locationInWindow) else {
                return event
            }
            if hit.isOnDisclosureChevron {
                return event
            }
            if let responder = win.firstResponder, responder is NSTextView {
                win.makeFirstResponder(nil)
            }
            if event.clickCount == 2 && !flags.contains(.command) && !flags.contains(.shift) {
                onRowDoubleClick?(hit.rowID)
                return nil
            }
            if event.clickCount > 2 && !flags.contains(.command) && !flags.contains(.shift) {
                return nil
            }
            if event.clickCount == 1 {
                onRowSingleClick?(hit.rowID)
            }
            return event
        }

        func stopMonitoring() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }
}
