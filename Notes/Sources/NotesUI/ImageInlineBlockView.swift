import AppKit
import ImageIO
import NotesCore
import SwiftUI

public enum ImageInlineMetadata {
    public static func orientedPixelSize(
        pixelWidth: CGFloat,
        pixelHeight: CGFloat,
        exifOrientation: Int?
    ) -> CGSize {
        if let orientation = exifOrientation, (5...8).contains(orientation) {
            return CGSize(width: pixelHeight, height: pixelWidth)
        }
        return CGSize(width: pixelWidth, height: pixelHeight)
    }

    public static func inlineDisplayBounds(
        pixelSize: CGSize,
        backingScale: CGFloat = 2.0,
        maxHeight: CGFloat = 520
    ) -> CGSize {
        let scale = max(1.0, backingScale)
        let naturalW = max(1, pixelSize.width / scale)
        let naturalH = max(1, pixelSize.height / scale)
        if naturalH > maxHeight {
            let ratio = maxHeight / naturalH
            return CGSize(width: max(1, naturalW * ratio), height: maxHeight)
        }
        return CGSize(width: naturalW, height: naturalH)
    }
}

public struct ImageInlineBlockView: View {
    public let fileURL: URL
    public let alt: String
    public let relativePath: String
    public let reloadToken: Int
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
        reloadToken: Int = 0,
        theme: NotesThemePalette,
        onZoom: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onReveal: @escaping () -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.fileURL = fileURL
        self.alt = alt
        self.relativePath = relativePath
        self.reloadToken = reloadToken
        self.theme = theme
        self.onZoom = onZoom
        self.onCopy = onCopy
        self.onReveal = onReveal
        self.onDelete = onDelete
    }

    public var body: some View {
        Group {
            switch loader.state {
            case .loading:
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(theme.bg1Color)
                    .frame(maxWidth: 320, minHeight: 96, maxHeight: 96)
                    .overlay(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                            .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)

            case let .loaded(nsImage, pixelSize):
                let scale = NSScreen.main?.backingScaleFactor ?? 2.0
                let bounds = ImageInlineMetadata.inlineDisplayBounds(
                    pixelSize: pixelSize,
                    backingScale: scale,
                    maxHeight: 520
                )
                ZStack(alignment: .topTrailing) {
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: bounds.width, maxHeight: bounds.height)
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
                        .padding(8)
                    }
                }
                .onHover { hoverModel.isHovered = $0 }
                .frame(maxWidth: .infinity, alignment: .leading)

            case .missing:
                failureCard(message: "Image not found: \(relativePath)")

            case .unreadable:
                failureCard(message: "Unable to decode image: \(relativePath)")
            }
        }
        .onAppear {
            loader.loadIfNeeded(url: fileURL, maxPixelDimension: 1600)
        }
        .onChange(of: fileURL) { _, newURL in
            loader.loadIfNeeded(url: newURL, maxPixelDimension: 1600)
        }
        .onChange(of: reloadToken) { _, _ in
            loader.loadIfNeeded(url: fileURL, maxPixelDimension: 1600)
        }
    }

    private func failureCard(message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "photo.badge.exclamationmark")
                .font(.system(size: 20))
                .foregroundStyle(theme.statusForegroundColor(for: .orange))
            Text(message)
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
                        if case let .loaded(_, size) = loader.state {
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

                Spacer(minLength: 0)

                switch loader.state {
                case .loading:
                    ProgressView()
                        .controlSize(.regular)

                case let .loaded(nsImage, pixelSize):
                    let scale = NSScreen.main?.backingScaleFactor ?? 2.0
                    let naturalW = max(1, pixelSize.width / max(1, scale))
                    let naturalH = max(1, pixelSize.height / max(1, scale))
                    Image(nsImage: nsImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: naturalW, maxHeight: naturalH)
                        .background(theme.bg1Color.opacity(0.95))
                        .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                        )
                        .shadow(color: Color.black.opacity(0.45), radius: 24, y: 10)

                case .missing, .unreadable:
                    Text("Unable to load image.")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                        .padding(24)
                        .background(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                                .fill(theme.bg1Color)
                        )
                }

                Spacer(minLength: 0)
            }
            .padding(28)
        }
        .onAppear {
            NSApp.keyWindow?.makeFirstResponder(nil)
            loader.loadIfNeeded(url: fileURL, maxPixelDimension: nil)
            escapeMonitor.start {
                onDismiss()
            }
        }
        .onChange(of: fileURL) { _, newURL in
            loader.loadIfNeeded(url: newURL, maxPixelDimension: nil)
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

private enum LoadedImageState {
    case loading
    case loaded(NSImage, CGSize)
    case missing
    case unreadable
}

private struct DecodedImagePayload: @unchecked Sendable {
    let image: NSImage?
    let pixelSize: CGSize?
    let fileExists: Bool
}

@MainActor
private final class ImageLoaderHolder: ObservableObject {
    @Published var state: LoadedImageState = .loading

    private var loadedKey: (url: URL, modDate: Date?, fileSize: UInt64?)?
    private var loadTask: Task<Void, Never>?

    func loadIfNeeded(url: URL, maxPixelDimension: Int?) {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let modDate = attrs?[.modificationDate] as? Date
        let fileSize = attrs?[.size] as? UInt64

        if let prev = loadedKey,
           prev.url == url,
           prev.modDate == modDate,
           prev.fileSize == fileSize {
            if case .loaded = state { return }
        }
        loadedKey = (url, modDate, fileSize)
        loadTask?.cancel()

        guard FileManager.default.fileExists(atPath: url.path) else {
            state = .missing
            return
        }

        loadTask = Task.detached(priority: .userInitiated) {
            let payload = Self.decodeImage(at: url, maxPixelDimension: maxPixelDimension)
            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled else { return }
                if let image = payload.image, let pixelSize = payload.pixelSize {
                    self.state = .loaded(image, pixelSize)
                } else {
                    self.state = payload.fileExists ? .unreadable : .missing
                }
            }
        }
    }

    deinit {
        loadTask?.cancel()
    }

    private nonisolated static func decodeImage(at url: URL, maxPixelDimension: Int?) -> DecodedImagePayload {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return DecodedImagePayload(image: nil, pixelSize: nil, fileExists: false)
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            return DecodedImagePayload(image: nil, pixelSize: nil, fileExists: true)
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawW = (props?[kCGImagePropertyPixelWidth] as? CGFloat) ?? 0
        let rawH = (props?[kCGImagePropertyPixelHeight] as? CGFloat) ?? 0
        let orientation = props?[kCGImagePropertyOrientation] as? Int
        let orientedSize = ImageInlineMetadata.orientedPixelSize(
            pixelWidth: rawW,
            pixelHeight: rawH,
            exifOrientation: orientation
        )

        let cgImage: CGImage?
        if let maxDim = maxPixelDimension, max(orientedSize.width, orientedSize.height) > CGFloat(maxDim) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDim,
                kCGImageSourceShouldCacheImmediately: true
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        } else {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(max(1, max(orientedSize.width, orientedSize.height))),
                kCGImageSourceShouldCacheImmediately: true
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
        }

        guard let cgImage else {
            return DecodedImagePayload(image: nil, pixelSize: nil, fileExists: true)
        }
        let finalPixelSize = (orientedSize.width > 0 && orientedSize.height > 0)
            ? orientedSize
            : CGSize(width: CGFloat(cgImage.width), height: CGFloat(cgImage.height))
        let nsImage = NSImage(cgImage: cgImage, size: finalPixelSize)
        return DecodedImagePayload(image: nsImage, pixelSize: finalPixelSize, fileExists: true)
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
