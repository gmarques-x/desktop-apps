import AppKit
import Carbon.HIToolbox
import Foundation
import NotesCore
import SwiftUI

// MARK: - Global HotKey Types

public struct GlobalHotKeyBinding: Equatable, Sendable {
    public let keyCode: UInt32
    public let carbonModifiers: UInt32
    public let displayShortcut: String

    public init(keyCode: UInt32, carbonModifiers: UInt32, displayShortcut: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.displayShortcut = displayShortcut
    }

    /// Default system-wide Quick Capture shortcut: Control + Option + Command + N.
    public static let defaultQuickCapture = GlobalHotKeyBinding(
        keyCode: UInt32(kVK_ANSI_N),
        carbonModifiers: UInt32(controlKey | optionKey | cmdKey),
        displayShortcut: "⌃⌥⌘N"
    )
}

public enum GlobalHotKeyRegistrationState: Equatable, Sendable {
    case unregistered
    case registered(shortcut: String)
    case conflict(shortcut: String, status: OSStatus)
    case failed(shortcut: String, status: OSStatus)

    public var isRegistered: Bool {
        if case .registered = self { return true }
        return false
    }
}

public protocol GlobalHotKeyRegistrationHandle: AnyObject, Sendable {
    func unregister()
}

public protocol GlobalHotKeyBackend: Sendable {
    func register(
        binding: GlobalHotKeyBinding,
        onPress: @escaping @MainActor () -> Void
    ) -> Result<any GlobalHotKeyRegistrationHandle, GlobalHotKeyRegistrationError>
}

public enum GlobalHotKeyRegistrationError: Error, Equatable, Sendable {
    case conflict(OSStatus)
    case systemError(OSStatus)
}

// MARK: - Real Carbon HIToolbox Backend

private final class CarbonHotKeyCallbackBox: @unchecked Sendable {
    let signature: OSType
    let hotKeyID: UInt32
    private let lock = NSLock()
    private var handler: (@MainActor () -> Void)?

    init(signature: OSType, hotKeyID: UInt32, handler: @escaping @MainActor () -> Void) {
        self.signature = signature
        self.hotKeyID = hotKeyID
        self.handler = handler
    }

    func fire() {
        let callback = lock.withLock { handler }
        guard let callback else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                callback()
            }
        }
    }

    func invalidate() {
        lock.withLock {
            handler = nil
        }
    }
}

private func notesCarbonHotKeyEventHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else {
        return OSStatus(eventNotHandledErr)
    }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    guard status == noErr else { return status }

    let box = Unmanaged<CarbonHotKeyCallbackBox>.fromOpaque(userData).takeUnretainedValue()
    guard hotKeyID.signature == box.signature, hotKeyID.id == box.hotKeyID else {
        return OSStatus(eventNotHandledErr)
    }
    box.fire()
    return noErr
}

private final class CarbonHotKeyHandle: GlobalHotKeyRegistrationHandle, @unchecked Sendable {
    private let lock = NSLock()
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var callbackBox: CarbonHotKeyCallbackBox?

    init(hotKeyRef: EventHotKeyRef, handlerRef: EventHandlerRef, callbackBox: CarbonHotKeyCallbackBox) {
        self.hotKeyRef = hotKeyRef
        self.handlerRef = handlerRef
        self.callbackBox = callbackBox
    }

    func unregister() {
        let (hk, handler, box) = lock.withLock { () -> (EventHotKeyRef?, EventHandlerRef?, CarbonHotKeyCallbackBox?) in
            let r = (hotKeyRef, handlerRef, callbackBox)
            hotKeyRef = nil
            handlerRef = nil
            callbackBox = nil
            return r
        }
        box?.invalidate()
        if let hk {
            UnregisterEventHotKey(hk)
        }
        if let handler {
            RemoveEventHandler(handler)
        }
    }

    deinit {
        unregister()
    }
}

public struct CarbonGlobalHotKeyBackend: GlobalHotKeyBackend {
    /// Four-character signature `'NTSC'` (Notes Capture).
    private static let signature: OSType = 0x4E54_5343
    private static let hotKeyIdentifier: UInt32 = 1

    public init() {}

    public func register(
        binding: GlobalHotKeyBinding,
        onPress: @escaping @MainActor () -> Void
    ) -> Result<any GlobalHotKeyRegistrationHandle, GlobalHotKeyRegistrationError> {
        let callbackBox = CarbonHotKeyCallbackBox(
            signature: Self.signature,
            hotKeyID: Self.hotKeyIdentifier,
            handler: onPress
        )

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var handlerRef: EventHandlerRef?
        let userData = Unmanaged.passUnretained(callbackBox).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            notesCarbonHotKeyEventHandler,
            1,
            &eventType,
            userData,
            &handlerRef
        )
        guard installStatus == noErr, let installedHandler = handlerRef else {
            callbackBox.invalidate()
            return .failure(.systemError(installStatus))
        }

        var hotKeyRef: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.hotKeyIdentifier)
        let registerStatus = RegisterEventHotKey(
            binding.keyCode,
            binding.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        guard registerStatus == noErr, let registeredHotKey = hotKeyRef else {
            RemoveEventHandler(installedHandler)
            callbackBox.invalidate()
            if registerStatus == OSStatus(eventHotKeyExistsErr) {
                return .failure(.conflict(registerStatus))
            }
            return .failure(.systemError(registerStatus))
        }

        return .success(CarbonHotKeyHandle(
            hotKeyRef: registeredHotKey,
            handlerRef: installedHandler,
            callbackBox: callbackBox
        ))
    }
}

// MARK: - Global HotKey Controller

@MainActor
public final class NotesGlobalHotKeyController {
    private let backend: any GlobalHotKeyBackend
    private var activeHandle: (any GlobalHotKeyRegistrationHandle)?
    public private(set) var state: GlobalHotKeyRegistrationState = .unregistered

    public init(backend: any GlobalHotKeyBackend = CarbonGlobalHotKeyBackend()) {
        self.backend = backend
    }

    @discardableResult
    public func register(
        binding: GlobalHotKeyBinding = .defaultQuickCapture,
        onTrigger: @escaping @MainActor () -> Void
    ) -> GlobalHotKeyRegistrationState {
        unregister()

        switch backend.register(binding: binding, onPress: onTrigger) {
        case let .success(handle):
            activeHandle = handle
            state = .registered(shortcut: binding.displayShortcut)
        case let .failure(.conflict(status)):
            activeHandle = nil
            state = .conflict(shortcut: binding.displayShortcut, status: status)
        case let .failure(.systemError(status)):
            activeHandle = nil
            state = .failed(shortcut: binding.displayShortcut, status: status)
        }
        return state
    }

    public func unregister() {
        activeHandle?.unregister()
        activeHandle = nil
        state = .unregistered
    }
}

// MARK: - Native Quick Capture Floating Panel

@MainActor
public final class NotesQuickCapturePanelController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private let draftModel = QuickCaptureDraftModel()
    private var theme: NotesThemePalette
    private let onSave: @MainActor (String) -> Bool
    private var shortcutLabel: String

    public var hasUnsavedDraft: Bool {
        NotesQuickCaptureValidator.normalizedCaptureText(draftModel.text) != nil
    }

    public init(
        theme: NotesThemePalette,
        shortcutLabel: String = GlobalHotKeyBinding.defaultQuickCapture.displayShortcut,
        onSave: @escaping @MainActor (String) -> Bool
    ) {
        self.theme = theme
        self.shortcutLabel = shortcutLabel
        self.onSave = onSave
        super.init()
    }

    public func applyTheme(_ palette: NotesThemePalette) {
        theme = palette
        draftModel.theme = palette
        panel?.appearance = palette.nsAppearance
        panel?.backgroundColor = palette.nsBg1Color
    }

    public func updateShortcutLabel(_ label: String) {
        shortcutLabel = label
        draftModel.shortcutLabel = label
    }

    public func showPanel() {
        let targetPanel = ensurePanel()
        draftModel.theme = theme
        draftModel.shortcutLabel = shortcutLabel
        draftModel.focusToken &+= 1
        positionPanel(targetPanel)
        targetPanel.appearance = theme.nsAppearance
        targetPanel.backgroundColor = theme.nsBg1Color
        NSApp.activate(ignoringOtherApps: true)
        targetPanel.makeKeyAndOrderFront(nil)
    }

    public func closePanel() {
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }

        draftModel.theme = theme
        draftModel.shortcutLabel = shortcutLabel

        let rootView = QuickCapturePanelView(
            model: draftModel,
            onSave: { [weak self] in
                self?.submitCapture()
            },
            onCancel: { [weak self] in
                self?.closePanel()
            }
        )
        let hosting = NSHostingController(rootView: rootView)
        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 224),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.title = "Quick Capture"
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isMovableByWindowBackground = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.minSize = NSSize(width: 400, height: 196)
        newPanel.contentViewController = hosting
        newPanel.delegate = self
        newPanel.appearance = theme.nsAppearance
        newPanel.backgroundColor = theme.nsBg1Color
        self.panel = newPanel
        return newPanel
    }

    private func positionPanel(_ panel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else {
            panel.center()
            return
        }
        let size = panel.frame.size
        let x = visible.midX - size.width * 0.5
        let y = visible.minY + visible.height * 0.62 - size.height * 0.5
        panel.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
    }

    private func submitCapture() {
        guard let normalized = NotesQuickCaptureValidator.normalizedCaptureText(draftModel.text) else {
            return
        }
        if onSave(normalized) {
            draftModel.errorMessage = nil
            draftModel.text = ""
            closePanel()
        } else {
            draftModel.errorMessage = "Could not save note. Your draft is preserved — try again."
            NSSound.beep()
            if let panel {
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
            }
            draftModel.focusToken &+= 1
        }
    }
}

@MainActor
private final class QuickCaptureDraftModel: ObservableObject {
    @Published var text: String = "" {
        didSet {
            if text != oldValue, errorMessage != nil {
                errorMessage = nil
            }
        }
    }
    @Published var errorMessage: String?
    @Published var theme: NotesThemePalette = .everforestDark
    @Published var shortcutLabel: String = GlobalHotKeyBinding.defaultQuickCapture.displayShortcut
    @Published var focusToken: UInt64 = 0
}

private struct QuickCapturePanelView: View {
    @ObservedObject var model: QuickCaptureDraftModel
    let onSave: () -> Void
    let onCancel: () -> Void

    private var canSave: Bool {
        NotesQuickCaptureValidator.normalizedCaptureText(model.text) != nil
    }

    var body: some View {
        let theme = model.theme
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                    .accessibilityHidden(true)
                Text("Quick Capture")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.fgOnBg1Color)
                Spacer()
                Text(model.shortcutLabel)
                    .font(.system(size: 10.5, weight: .medium).monospaced())
                    .foregroundStyle(theme.fgSubtleColor)
            }
            .padding(.leading, 36)
            .padding(.trailing, 14)
            .padding(.top, 10)
            .padding(.bottom, 10)

            DotfilesDivider(theme: theme, subtle: true)

            QuickCaptureNativeTextView(
                text: $model.text,
                theme: theme,
                focusToken: model.focusToken,
                placeholder: "Capture a quick note…",
                onSubmit: onSave,
                onCancel: onCancel
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if let errorMessage = model.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                        .accessibilityHidden(true)
                    Text(errorMessage)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }

            DotfilesDivider(theme: theme, subtle: true)

            HStack(spacing: 10) {
                Text("⌘↩ Save  ·  Esc Dismiss")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.fgSubtleColor)
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme))
                Button("Save Note", action: onSave)
                    .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                    .disabled(!canSave)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(theme.bg1Color)
        .preferredColorScheme(theme.colorScheme)
    }
}

private struct QuickCaptureNativeTextView: NSViewRepresentable {
    @Binding var text: String
    let theme: NotesThemePalette
    let focusToken: UInt64
    let placeholder: String
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        let textView = QuickCaptureNSTextView()
        textView.delegate = context.coordinator
        textView.onSubmit = { context.coordinator.parent.onSubmit() }
        textView.onCancel = { context.coordinator.parent.onCancel() }
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainerInset = NSSize(width: 2, height: 4)
        textView.font = NSFont.systemFont(ofSize: 14, weight: .regular)
        textView.textColor = theme.nsFgOnBg1Color
        textView.insertionPointColor = theme.nsAccentForegroundColor
        textView.placeholderText = placeholder
        textView.placeholderColor = theme.nsFgSubtleColor
        textView.string = text

        scrollView.documentView = textView
        context.coordinator.textView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = context.coordinator.textView else { return }
        textView.textColor = theme.nsFgOnBg1Color
        textView.insertionPointColor = theme.nsAccentForegroundColor
        textView.placeholderText = placeholder
        textView.placeholderColor = theme.nsFgSubtleColor

        if !textView.hasMarkedText() && textView.string != text {
            textView.string = text
            textView.needsDisplay = true
        }

        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async { [weak textView] in
                guard let textView, let window = textView.window else { return }
                window.makeFirstResponder(textView)
                let end = (textView.string as NSString).length
                textView.setSelectedRange(NSRange(location: end, length: 0))
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: QuickCaptureNativeTextView
        weak var textView: QuickCaptureNSTextView?
        var lastFocusToken: UInt64 = 0

        init(_ parent: QuickCaptureNativeTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? QuickCaptureNSTextView else { return }
            if tv.hasMarkedText() { return }
            if parent.text != tv.string {
                parent.text = tv.string
            }
            tv.needsDisplay = true
        }
    }
}

private final class QuickCaptureNSTextView: NSTextView {
    var placeholderText: String = ""
    var placeholderColor: NSColor = .secondaryLabelColor
    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderText.isEmpty {
            let font = self.font ?? NSFont.systemFont(ofSize: 14)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: placeholderColor
            ]
            let inset = textContainerInset
            NSAttributedString(string: placeholderText, attributes: attrs)
                .draw(at: NSPoint(x: inset.width, y: inset.height))
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !hasMarkedText() {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags == [.command], event.keyCode == 36 || event.keyCode == 76 {
                onSubmit?()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if !hasMarkedText() {
            onCancel?()
        }
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            // Command + Return submits quick capture
            if flags.contains(.command), event.keyCode == 36 || event.keyCode == 76 {
                onSubmit?()
                return
            }
            // Escape closes quick capture
            if event.keyCode == 53 {
                onCancel?()
                return
            }
        }
        super.keyDown(with: event)
    }
}
