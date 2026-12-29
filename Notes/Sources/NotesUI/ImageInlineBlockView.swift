import AppKit
import ImageIO
import NotesCore
import SwiftUI

public struct ImageInlineBlockView: View {
    public let fileURL: URL
    public let alt: String
    public let relativePath: String
    public let theme: NotesThemePalette
    public let onZoom: () -> Void
    public let onCopy: () -> Void
    public let onReveal: () -> Void
    public let onDelete: () -> Void

    @StateObject private var loader = ImageLoaderHolder()
    @StateObject private var hoverModel = DotfilesHoverModel()

    public init(
        fileURL: URL,
        alt: String,
        relativePath: String,
        theme: NotesThemePalette,
        onZoom: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onReveal: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.fileURL = fileURL
        self.alt = alt
        self.relativePath = relativePath
        self.theme = theme
        self.onZoom = onZoom
        self.onCopy = onCopy
        self.onReveal = onReveal
        self.onDelete = onDelete
    }

    public var body: some View {
        Group {
            if let nsImage = loader.image {
                ZStack(alignment: .topTrailing) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 520, alignment: .leading)
                        .background(theme.bg1Color)
                        .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
                        .onTapGesture {
                            onZoom()
                        }
                        .help("Click to view full size")

                    if hoverModel.isHovered {
                        HStack(spacing: 4) {
                            DotfilesIconButton(
                                systemName: "doc.on.doc",
                                tooltip: "Copy Image",
                                accessibilityLabel: "Copy Image",
                                size: .inline,
                                iconSize: 11,
                                surface: .bg1,
                                theme: theme,
                                action: onCopy
                            )
                            DotfilesIconButton(
                                systemName: "folder",
                                tooltip: "Reveal in Finder",
                                accessibilityLabel: "Reveal in Finder",
                                size: .inline,
                                iconSize: 11,
                                surface: .bg1,
                                theme: theme,
                                action: onReveal
                            )
                            DotfilesIconButton(
                                systemName: "trash",
                                tooltip: "Delete Image",
                                accessibilityLabel: "Delete Image",
                                size: .inline,
                                iconSize: 11,
                                surface: .bg1,
                                theme: theme,
                                action: onDelete
                            )
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                .fill(theme.bg1Color.opacity(0.94))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                        )
                        .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.30, lightOpacity: 0.14), radius: 8, y: 2)
                        .padding(10)
                    }
                }
                .onHover { hoverModel.isHovered = $0 }
            } else {
                missingCard
            }
        }
        .onAppear {
            loader.loadIfNeeded(url: fileURL)
        }
        .onChange(of: fileURL) { _, newURL in
            loader.loadIfNeeded(url: newURL)
        }
    }

    private var missingCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.system(size: 20))
                .foregroundStyle(theme.statusForegroundColor(for: .orange))
            Text("Image not found: \(relativePath)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.fgOnBg1Color)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("Reveal Assets Folder") {
                    let assetsDir = fileURL.deletingLastPathComponent()
                    if FileManager.default.fileExists(atPath: assetsDir.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([assetsDir])
                    } else {
                        NSWorkspace.shared.activateFileViewerSelecting([assetsDir.deletingLastPathComponent()])
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(theme.accentForegroundColor)

                Button("Remove Block") {
                    onDelete()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.statusForegroundColor(for: .red))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 108)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .fill(theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
    }
}

public struct ImageLightboxView: View {
    public let fileURL: URL
    public let alt: String
    public let theme: NotesThemePalette
    public let onCopy: () -> Void
    public let onReveal: () -> Void
    public let onDismiss: () -> Void

    @StateObject private var loader = ImageLoaderHolder()
    @StateObject private var escapeMonitor = EscapeKeyMonitorHolder()

    public init(
        fileURL: URL,
        alt: String,
        theme: NotesThemePalette,
        onCopy: @escaping () -> Void,
        onReveal: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.fileURL = fileURL
        self.alt = alt
        self.theme = theme
        self.onCopy = onCopy
        self.onReveal = onReveal
        self.onDismiss = onDismiss
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.76)
                .ignoresSafeArea()
                .onTapGesture {
                    onDismiss()
                }

            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(captionText)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.fgOnBg1Color)
                            .lineLimit(1)
                        if let size = loader.pixelSize {
                            Text("\(Int(size.width)) × \(Int(size.height)) px")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(theme.fgMutedColor)
                        }
                    }

                    Spacer()

                    DotfilesIconButton(
                        systemName: "doc.on.doc",
                        tooltip: "Copy Image",
                        accessibilityLabel: "Copy Image",
                        size: .inline,
                        iconSize: 12,
                        surface: .bg1,
                        theme: theme,
                        action: onCopy
                    )
                    DotfilesIconButton(
                        systemName: "folder",
                        tooltip: "Reveal in Finder",
                        accessibilityLabel: "Reveal in Finder",
                        size: .inline,
                        iconSize: 12,
                        surface: .bg1,
                        theme: theme,
                        action: onReveal
                    )
                    DotfilesIconButton(
                        systemName: "xmark",
                        tooltip: "Close (Esc)",
                        accessibilityLabel: "Close",
                        size: .inline,
                        iconSize: 12,
                        surface: .bg1,
                        theme: theme,
                        action: onDismiss
                    )
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                        .fill(theme.bg1Color)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                        .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                )

                if let nsImage = loader.image {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.bg1Color.opacity(0.95))
                        .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                        )
                        .shadow(color: Color.black.opacity(0.45), radius: 24, y: 10)
                } else {
                    Text("Unable to load image.")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                        .padding(24)
                        .background(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                                .fill(theme.bg1Color)
                        )
                }
            }
            .padding(28)
        }
        .onAppear {
            loader.loadIfNeeded(url: fileURL)
            escapeMonitor.start {
                onDismiss()
            }
        }
        .onChange(of: fileURL) { _, newURL in
            loader.loadIfNeeded(url: newURL)
        }
        .onDisappear {
            escapeMonitor.stop()
        }
    }

    private var captionText: String {
        let trimmed = alt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fileURL.lastPathComponent : trimmed
    }
}

@MainActor
private final class ImageLoaderHolder: ObservableObject {
    @Published var image: NSImage?
    @Published var pixelSize: CGSize?

    private var loadedURL: URL?
    private var loadedModDate: Date?

    func loadIfNeeded(url: URL) {
        let modDate = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        if loadedURL == url && loadedModDate == modDate && image != nil {
            return
        }
        loadedURL = url
        loadedModDate = modDate

        guard FileManager.default.fileExists(atPath: url.path),
              let loaded = NSImage(contentsOf: url) else {
            image = nil
            pixelSize = nil
            return
        }
        image = loaded
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? CGFloat,
           let h = props[kCGImagePropertyPixelHeight] as? CGFloat {
            pixelSize = CGSize(width: w, height: h)
        } else {
            pixelSize = loaded.size
        }
    }
}

@MainActor
private final class EscapeKeyMonitorHolder: ObservableObject {
    private nonisolated(unsafe) var monitor: Any?

    func start(onEscape: @escaping @MainActor () -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                MainActor.assumeIsolated {
                    onEscape()
                }
                return nil
            }
            return event
        }
    }

    func stop() {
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
