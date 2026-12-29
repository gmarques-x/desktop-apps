import AppKit
import NotesCore
import SwiftUI

/// Native AppKit drag-and-options handle replacing SwiftUI `Menu` + `.onDrag`.
/// Click without movement opens the block options `NSMenu` on release; dragging past
/// a small threshold immediately starts an in-editor block reorder without any OS text drag.
public struct BlockDragHandleView: NSViewRepresentable {
    public let theme: NotesThemePalette
    public let isDraggingThisBlock: Bool
    public let canMoveUp: Bool
    public let canMoveDown: Bool
    public let onTurnInto: (String) -> Void
    public let onDuplicate: () -> Void
    public let onMoveUp: () -> Void
    public let onMoveDown: () -> Void
    public let onDelete: () -> Void
    public let onDragStart: (NSPoint) -> Bool
    public let onDragMove: (NSPoint) -> Void
    public let onDragEnd: (NSPoint) -> Void
    public let onDragCancel: () -> Void

    public init(
        theme: NotesThemePalette,
        isDraggingThisBlock: Bool,
        canMoveUp: Bool,
        canMoveDown: Bool,
        onTurnInto: @escaping (String) -> Void,
        onDuplicate: @escaping () -> Void,
        onMoveUp: @escaping () -> Void,
        onMoveDown: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onDragStart: @escaping (NSPoint) -> Bool,
        onDragMove: @escaping (NSPoint) -> Void,
        onDragEnd: @escaping (NSPoint) -> Void,
        onDragCancel: @escaping () -> Void
    ) {
        self.theme = theme
        self.isDraggingThisBlock = isDraggingThisBlock
        self.canMoveUp = canMoveUp
        self.canMoveDown = canMoveDown
        self.onTurnInto = onTurnInto
        self.onDuplicate = onDuplicate
        self.onMoveUp = onMoveUp
        self.onMoveDown = onMoveDown
        self.onDelete = onDelete
        self.onDragStart = onDragStart
        self.onDragMove = onDragMove
        self.onDragEnd = onDragEnd
        self.onDragCancel = onDragCancel
    }

    public func makeNSView(context: Context) -> BlockDragHandleNSView {
        let view = BlockDragHandleNSView()
        apply(to: view)
        return view
    }

    public func updateNSView(_ nsView: BlockDragHandleNSView, context: Context) {
        apply(to: nsView)
    }

    public static func dismantleNSView(_ nsView: BlockDragHandleNSView, coordinator: ()) {
        nsView.cancelTrackingIfNeeded()
    }

    private func apply(to view: BlockDragHandleNSView) {
        view.theme = theme
        view.isDraggingThisBlock = isDraggingThisBlock
        view.canMoveUp = canMoveUp
        view.canMoveDown = canMoveDown
        view.onTurnInto = onTurnInto
        view.onDuplicate = onDuplicate
        view.onMoveUp = onMoveUp
        view.onMoveDown = onMoveDown
        view.onDelete = onDelete
        view.onDragStart = onDragStart
        view.onDragMove = onDragMove
        view.onDragEnd = onDragEnd
        view.onDragCancel = onDragCancel
        view.needsDisplay = true
    }
}

/// AppKit control rendering `line.3.horizontal` and routing pointer gestures cleanly
/// between click-to-open `NSMenu` and immediate drag reordering.
@MainActor
public final class BlockDragHandleNSView: NSView {
    public static let dragThreshold: CGFloat = 3.5

    public static let turnIntoOptions: [(title: String, commandID: String)] = [
        ("Text", "paragraph"),
        ("Heading 1", "h1"),
        ("Heading 2", "h2"),
        ("Heading 3", "h3"),
        ("Heading 4", "h4"),
        ("Bullet List", "bullet"),
        ("Numbered List", "numbered"),
        ("Checklist", "checklist"),
        ("Quote", "quote"),
        ("Callout", "callout"),
        ("Toggle", "toggle"),
        ("Code Block", "code")
    ]

    public var theme: NotesThemePalette = .everforestDark
    public var isDraggingThisBlock: Bool = false
    public var canMoveUp: Bool = true
    public var canMoveDown: Bool = true
    public var onTurnInto: (String) -> Void = { _ in }
    public var onDuplicate: () -> Void = {}
    public var onMoveUp: () -> Void = {}
    public var onMoveDown: () -> Void = {}
    public var onDelete: () -> Void = {}
    public var onDragStart: (NSPoint) -> Bool = { _ in false }
    public var onDragMove: (NSPoint) -> Void = { _ in }
    public var onDragEnd: (NSPoint) -> Void = { _ in }
    public var onDragCancel: () -> Void = {}

    /// Hook allowing tests to observe click-to-menu invocation without blocking on a modal popup loop.
    var onPresentMenuOverride: ((NSMenu) -> Void)?

    private var trackingArea: NSTrackingArea?
    private var isHovered: Bool = false
    private var isPointerDown: Bool = false
    private var hasStartedDrag: Bool = false
    private var mouseDownScreenPoint: NSPoint?
    private var activeMenuActions: [MenuActionProxy] = []

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        toolTip = "Drag to reorder or click for options"
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        toolTip = "Drag to reorder or click for options"
    }

    public override var isFlipped: Bool { true }
    public override var mouseDownCanMoveWindow: Bool { false }
    public override var acceptsFirstResponder: Bool { false }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    public override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: isDraggingThisBlock ? .closedHand : .openHand)
    }

    public override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    public override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            cancelTrackingIfNeeded()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        if isHovered || isPointerDown || isDraggingThisBlock {
            let pillRect = bounds.insetBy(dx: 0.5, dy: 2)
            let path = NSBezierPath(roundedRect: pillRect, xRadius: 4, yRadius: 4)
            let fill = isDraggingThisBlock
                ? theme.nsAccentColor.withAlphaComponent(0.18)
                : theme.nsBg2Color.withAlphaComponent(isPointerDown ? 0.80 : 0.55)
            fill.setFill()
            path.fill()
        }

        let tint: NSColor
        if isDraggingThisBlock {
            tint = theme.nsAccentForegroundColor
        } else if isHovered || isPointerDown {
            tint = theme.nsFgOnBgColor
        } else {
            tint = theme.nsFgSubtleColor
        }

        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
        guard let symbol = NSImage(
            systemSymbolName: "line.3.horizontal",
            accessibilityDescription: "Block options"
        )?.withSymbolConfiguration(config) else {
            return
        }

        let imageSize = symbol.size
        let drawRect = NSRect(
            x: round((bounds.width - imageSize.width) * 0.5),
            y: round((bounds.height - imageSize.height) * 0.5),
            width: imageSize.width,
            height: imageSize.height
        )
        symbol.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
    }

    // MARK: - Pointer Handling

    public override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            presentOptionsMenu()
            return
        }
        isPointerDown = true
        hasStartedDrag = false
        mouseDownScreenPoint = screenPoint(for: event)
        needsDisplay = true
    }

    public override func mouseDragged(with event: NSEvent) {
        guard isPointerDown, let downPoint = mouseDownScreenPoint else { return }
        let currentPoint = screenPoint(for: event)

        if !hasStartedDrag {
            let distance = hypot(currentPoint.x - downPoint.x, currentPoint.y - downPoint.y)
            guard distance >= Self.dragThreshold else { return }
            if onDragStart(downPoint) {
                hasStartedDrag = true
                onDragMove(currentPoint)
                needsDisplay = true
            } else {
                // Single-block or unreorderable page: stay clean without starting an OS drag.
                hasStartedDrag = true
                needsDisplay = true
            }
        } else {
            onDragMove(currentPoint)
        }
    }

    public override func mouseUp(with event: NSEvent) {
        guard isPointerDown else { return }
        let currentPoint = screenPoint(for: event)
        let localPoint = convert(event.locationInWindow, from: nil)
        let wasDragging = hasStartedDrag

        isPointerDown = false
        hasStartedDrag = false
        mouseDownScreenPoint = nil
        isHovered = bounds.contains(localPoint)
        needsDisplay = true

        if wasDragging {
            onDragEnd(currentPoint)
        } else if bounds.insetBy(dx: -8, dy: -8).contains(localPoint) {
            presentOptionsMenu()
        }
    }

    public override func rightMouseDown(with event: NSEvent) {
        guard !hasStartedDrag else { return }
        presentOptionsMenu()
    }

    public func cancelTrackingIfNeeded() {
        let wasDragging = hasStartedDrag
        isPointerDown = false
        hasStartedDrag = false
        mouseDownScreenPoint = nil
        isHovered = false
        if wasDragging {
            onDragCancel()
        }
        needsDisplay = true
    }

    // MARK: - Native NSMenu

    public func buildOptionsMenu() -> NSMenu {
        activeMenuActions.removeAll(keepingCapacity: true)

        let menu = NSMenu(title: "Block options")
        menu.autoenablesItems = false
        menu.appearance = theme.nsAppearance

        let turnIntoItem = NSMenuItem(title: "Turn Into", action: nil, keyEquivalent: "")
        let turnIntoSubmenu = NSMenu(title: "Turn Into")
        turnIntoSubmenu.autoenablesItems = false
        turnIntoSubmenu.appearance = theme.nsAppearance
        for option in Self.turnIntoOptions {
            let item = makeMenuItem(title: option.title) { [weak self] in
                self?.onTurnInto(option.commandID)
            }
            turnIntoSubmenu.addItem(item)
        }
        turnIntoItem.submenu = turnIntoSubmenu
        menu.addItem(turnIntoItem)

        menu.addItem(.separator())

        menu.addItem(makeMenuItem(title: "Duplicate") { [weak self] in
            self?.onDuplicate()
        })

        let moveUpItem = makeMenuItem(title: "Move Up") { [weak self] in
            self?.onMoveUp()
        }
        moveUpItem.isEnabled = canMoveUp
        menu.addItem(moveUpItem)

        let moveDownItem = makeMenuItem(title: "Move Down") { [weak self] in
            self?.onMoveDown()
        }
        moveDownItem.isEnabled = canMoveDown
        menu.addItem(moveDownItem)

        menu.addItem(.separator())

        let deleteItem = makeMenuItem(title: "Delete") { [weak self] in
            self?.onDelete()
        }
        deleteItem.attributedTitle = NSAttributedString(
            string: "Delete",
            attributes: [
                .foregroundColor: theme.nsStatusForegroundColor(for: .red),
                .font: NSFont.menuFont(ofSize: 0)
            ]
        )
        menu.addItem(deleteItem)

        return menu
    }

    public func presentOptionsMenu() {
        let menu = buildOptionsMenu()
        if let override = onPresentMenuOverride {
            override(menu)
            return
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 2), in: self)
    }

    private func makeMenuItem(title: String, action: @escaping @MainActor () -> Void) -> NSMenuItem {
        let proxy = MenuActionProxy(action: action)
        activeMenuActions.append(proxy)
        let item = NSMenuItem(title: title, action: #selector(MenuActionProxy.invoke(_:)), keyEquivalent: "")
        item.target = proxy
        item.isEnabled = true
        return item
    }

    // MARK: - Accessibility

    public override func isAccessibilityElement() -> Bool { true }
    public override func accessibilityRole() -> NSAccessibility.Role? { .button }
    public override func accessibilityLabel() -> String? { "Block options" }
    public override func accessibilityHelp() -> String? { "Drag to reorder or click for options" }

    public override func accessibilityPerformPress() -> Bool {
        presentOptionsMenu()
        return true
    }

    // MARK: - Helpers

    private func screenPoint(for event: NSEvent) -> NSPoint {
        if let window {
            return window.convertPoint(toScreen: event.locationInWindow)
        }
        return NSEvent.mouseLocation
    }
}

@MainActor
private final class MenuActionProxy: NSObject {
    private let action: @MainActor () -> Void

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    @objc func invoke(_ sender: Any?) {
        action()
    }
}
