import AppKit
import Foundation
import NotesCore
import SwiftUI

// MARK: - Book Color Update Actions

@MainActor
public enum NotesBookColorActions {
    public static func setBookColor(
        _ color: String?,
        for book: NotesBookEntry,
        in store: NotesWorkspaceStore
    ) {
        do {
            try store.library.setBookColor(color, forBookAt: book.url)
            store.reloadLibrary()
        } catch {
            store.alertErrorMessage = error.localizedDescription
        }
    }
}

// MARK: - Swatch Image Rendering for Native macOS Menus

enum NotesBookColorSwatchImage {
    static func solidCircle(fill: NSColor, isDark: Bool, diameter: CGFloat = 12) -> NSImage {
        let image = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            let insetRect = rect.insetBy(dx: 1, dy: 1)
            let path = NSBezierPath(ovalIn: insetRect)
            fill.setFill()
            path.fill()

            let border = isDark
                ? NSColor.white.withAlphaComponent(0.28)
                : NSColor.black.withAlphaComponent(0.22)
            border.setStroke()
            path.lineWidth = 1.0
            path.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }

    static func automaticCircle(defaultFill: NSColor, isDark: Bool, diameter: CGFloat = 12) -> NSImage {
        let image = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            let insetRect = rect.insetBy(dx: 1, dy: 1)
            let outer = NSBezierPath(ovalIn: insetRect)
            defaultFill.withAlphaComponent(0.85).setFill()
            outer.fill()

            let innerRect = insetRect.insetBy(dx: 2.6, dy: 2.6)
            let inner = NSBezierPath(ovalIn: innerRect)
            (isDark ? NSColor.black.withAlphaComponent(0.45) : NSColor.white.withAlphaComponent(0.85)).setFill()
            inner.fill()

            let border = isDark
                ? NSColor.white.withAlphaComponent(0.32)
                : NSColor.black.withAlphaComponent(0.24)
            border.setStroke()
            outer.lineWidth = 1.0
            outer.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }

    static func spectrumWheel(isDark: Bool, diameter: CGFloat = 12) -> NSImage {
        let image = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            let insetRect = rect.insetBy(dx: 1, dy: 1)
            let center = NSPoint(x: insetRect.midX, y: insetRect.midY)
            let radius = insetRect.width / 2
            let segments: [NSColor] = [
                NSColor(srgbRed: 0.90, green: 0.34, blue: 0.36, alpha: 1),
                NSColor(srgbRed: 0.94, green: 0.60, blue: 0.25, alpha: 1),
                NSColor(srgbRed: 0.92, green: 0.80, blue: 0.28, alpha: 1),
                NSColor(srgbRed: 0.42, green: 0.78, blue: 0.46, alpha: 1),
                NSColor(srgbRed: 0.28, green: 0.74, blue: 0.82, alpha: 1),
                NSColor(srgbRed: 0.38, green: 0.56, blue: 0.92, alpha: 1),
                NSColor(srgbRed: 0.70, green: 0.46, blue: 0.88, alpha: 1)
            ]
            let step = 360.0 / Double(segments.count)
            for (index, color) in segments.enumerated() {
                let startAngle = CGFloat(Double(index) * step)
                let endAngle = CGFloat(Double(index + 1) * step)
                let wedge = NSBezierPath()
                wedge.move(to: center)
                wedge.appendArc(withCenter: center, radius: radius, startAngle: startAngle, endAngle: endAngle)
                wedge.close()
                color.setFill()
                wedge.fill()
            }

            let outline = NSBezierPath(ovalIn: insetRect)
            let border = isDark
                ? NSColor.white.withAlphaComponent(0.32)
                : NSColor.black.withAlphaComponent(0.24)
            border.setStroke()
            outline.lineWidth = 1.0
            outline.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }
}

// MARK: - NSColorPanel Coordinator

@MainActor
final class NotesBookColorPanelController: NSObject {
    static let shared = NotesBookColorPanelController()

    private var targetBookURL: URL?
    private var onColorPicked: (@MainActor (String) -> Void)?
    private var debounceTask: Task<Void, Never>?
    private var pendingHex: String?
    private var lastEmittedHex: String?
    private var isAttachedToPanel: Bool = false
    private var closeObserver: NSObjectProtocol?

    private override init() {
        super.init()
    }

    func present(
        for bookURL: URL,
        initialColor: NSColor,
        onColorPicked: @escaping @MainActor (String) -> Void
    ) {
        flushPendingColorIfNeeded()

        targetBookURL = bookURL
        self.onColorPicked = onColorPicked
        pendingHex = nil
        lastEmittedHex = nil

        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.color = initialColor
        panel.setTarget(self)
        panel.setAction(#selector(colorDidChange(_:)))
        isAttachedToPanel = true

        if closeObserver == nil {
            closeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: panel,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.handlePanelWillClose()
                }
            }
        }

        panel.orderFront(nil)
    }

    func dismissIfActive() {
        guard isAttachedToPanel else { return }
        handlePanelWillClose()
        NSColorPanel.shared.orderOut(nil)
    }

    @objc private func colorDidChange(_ sender: NSColorPanel) {
        guard targetBookURL != nil,
              let srgb = sender.color.usingColorSpace(.sRGB) else {
            return
        }
        let hex = NotesBookColorValue.hexString(
            red: Double(srgb.redComponent),
            green: Double(srgb.greenComponent),
            blue: Double(srgb.blueComponent)
        )
        guard hex != lastEmittedHex else { return }

        pendingHex = hex
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            self?.flushPendingColorIfNeeded()
        }
    }

    private func flushPendingColorIfNeeded() {
        debounceTask?.cancel()
        debounceTask = nil
        guard let hex = pendingHex else { return }
        pendingHex = nil
        guard hex != lastEmittedHex else { return }
        lastEmittedHex = hex
        onColorPicked?(hex)
    }

    private func handlePanelWillClose() {
        flushPendingColorIfNeeded()
        if isAttachedToPanel {
            let panel = NSColorPanel.shared
            panel.setTarget(nil)
            panel.setAction(nil)
            isAttachedToPanel = false
        }
        targetBookURL = nil
        onColorPicked = nil
        lastEmittedHex = nil
    }
}

// MARK: - Book Color Menu Content

public struct NotesBookColorMenuContent: View {
    @Bindable var store: NotesWorkspaceStore
    let book: NotesBookEntry
    let theme: NotesThemePalette

    public init(store: NotesWorkspaceStore, book: NotesBookEntry, theme: NotesThemePalette) {
        self.store = store
        self.book = book
        self.theme = theme
    }

    private var selectedValue: NotesBookColorValue? {
        NotesBookColorValue(rawValue: book.color)
    }

    private var activeCustomHex: String? {
        if case let .hex(hex) = selectedValue {
            return hex
        }
        return nil
    }

    public var body: some View {
        let autoDefaultNSColor = NotesBookSpineStyle.coverSRGB(
            forBookName: book.name,
            customColor: nil,
            theme: theme
        ).nsColor

        Toggle(
            isOn: Binding(
                get: { selectedValue == nil },
                set: { _ in
                    NotesBookColorPanelController.shared.dismissIfActive()
                    NotesBookColorActions.setBookColor(nil, for: book, in: store)
                }
            )
        ) {
            Label {
                Text("Automatic")
            } icon: {
                Image(nsImage: NotesBookColorSwatchImage.automaticCircle(
                    defaultFill: autoDefaultNSColor,
                    isDark: theme.isDark
                ))
            }
        }

        Divider()

        ForEach(NotesBookPaletteColor.allCases, id: \.self) { paletteColor in
            let nsFill = NotesBookSpineStyle.coverSRGB(
                forBookName: book.name,
                customColor: paletteColor.rawValue,
                theme: theme
            ).nsColor

            Toggle(
                isOn: Binding(
                    get: { selectedValue == .preset(paletteColor) },
                    set: { _ in
                        NotesBookColorPanelController.shared.dismissIfActive()
                        NotesBookColorActions.setBookColor(paletteColor.rawValue, for: book, in: store)
                    }
                )
            ) {
                Label {
                    Text(paletteColor.displayName)
                } icon: {
                    Image(nsImage: NotesBookColorSwatchImage.solidCircle(
                        fill: nsFill,
                        isDark: theme.isDark
                    ))
                }
            }
        }

        Divider()

        if let customHex = activeCustomHex {
            let customNSColor = (SRGBColor(hex: customHex) ?? theme.accentSRGB).nsColor
            Toggle(
                isOn: Binding(
                    get: { true },
                    set: { _ in openColorPanel() }
                )
            ) {
                Label {
                    Text("Custom (\(customHex.uppercased()))…")
                } icon: {
                    Image(nsImage: NotesBookColorSwatchImage.solidCircle(
                        fill: customNSColor,
                        isDark: theme.isDark
                    ))
                }
            }
        } else {
            Button {
                openColorPanel()
            } label: {
                Label {
                    Text("Custom Color…")
                } icon: {
                    Image(nsImage: NotesBookColorSwatchImage.spectrumWheel(isDark: theme.isDark))
                }
            }
        }
    }

    private func openColorPanel() {
        let initialNSColor = NotesBookSpineStyle.coverSRGB(
            forBookName: book.name,
            customColor: book.color,
            theme: theme
        ).nsColor
        let targetBook = book
        NotesBookColorPanelController.shared.present(
            for: book.url,
            initialColor: initialNSColor
        ) { hex in
            NotesBookColorActions.setBookColor(hex, for: targetBook, in: store)
        }
    }
}

// MARK: - Inline Hover Action Button

public struct NotesBookColorHoverButton: View {
    @Bindable var store: NotesWorkspaceStore
    let book: NotesBookEntry
    let theme: NotesThemePalette
    @StateObject private var hoverModel = DotfilesHoverModel()

    public init(store: NotesWorkspaceStore, book: NotesBookEntry, theme: NotesThemePalette) {
        self.store = store
        self.book = book
        self.theme = theme
    }

    public var body: some View {
        let swatchSRGB = NotesBookSpineStyle.coverSRGB(
            forBookName: book.name,
            customColor: book.color,
            theme: theme
        )
        let borderColor = NotesBookSpineStyle.coverBorderColor(on: swatchSRGB, theme: theme)

        Menu {
            NotesBookColorMenuContent(store: store, book: book, theme: theme)
        } label: {
            Circle()
                .fill(swatchSRGB.swiftUIColor)
                .frame(width: 9, height: 9)
                .overlay(
                    Circle()
                        .strokeBorder(borderColor, lineWidth: 0.75)
                )
                .frame(width: 20, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .fill(hoverModel.isHovered ? theme.bg2Color.opacity(theme.isDark ? 0.85 : 0.72) : Color.clear)
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hoverModel.isHovered = $0 }
        .help("Book Color")
        .accessibilityLabel("Book Color for \(book.name)")
    }
}
