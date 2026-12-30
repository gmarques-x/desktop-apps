import AppKit
import FilesCore
import PDFKit
import SwiftUI

@MainActor
@Observable
public final class PreviewInspectorModel {
    public private(set) var targetURLs: [URL] = []
    public private(set) var metadata: FileInspectorMetadata?
    public private(set) var previewImage: NSImage?
    public private(set) var imagePixelSize: CGSize?
    public private(set) var pdfPageCount: Int?
    public private(set) var directorySize: DirectorySizeSummary?
    public private(set) var isComputingDirectorySize: Bool = false
    public private(set) var isLoading: Bool = false

    @ObservationIgnored private var loadGeneration: Int = 0
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var dirSizeTask: Task<Void, Never>?
    @ObservationIgnored private var dirSizeCancellation: SearchCancellationToken?

    public init() {}

    public func update(urls: [URL], force: Bool = false) {
        let normalized = urls.map(FileEntry.standardize)
        if !force && normalized == targetURLs { return }
        targetURLs = normalized
        cancelTasks()

        guard normalized.count == 1, let singleURL = normalized.first else {
            metadata = nil
            previewImage = nil
            imagePixelSize = nil
            pdfPageCount = nil
            directorySize = nil
            isComputingDirectorySize = false
            isLoading = false
            return
        }

        loadGeneration += 1
        let gen = loadGeneration
        isLoading = true
        previewImage = nil
        imagePixelSize = nil
        pdfPageCount = nil
        directorySize = nil
        isComputingDirectorySize = false

        loadTask = Task { @MainActor [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) { () -> (FileInspectorMetadata?, NSImage?, CGSize?, Int?) in
                guard let meta = FileInspectorService.loadMetadata(for: singleURL) else {
                    return (nil, nil, nil, nil)
                }
                switch meta.previewKind {
                case .image:
                    if let img = NSImage(contentsOf: singleURL) {
                        var pxSize: CGSize?
                        if let rep = img.representations.first, rep.pixelsWide > 0 && rep.pixelsHigh > 0 {
                            pxSize = CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
                        } else {
                            pxSize = img.size
                        }
                        return (meta, img, pxSize, nil)
                    }
                    return (meta, nil, nil, nil)
                case .pdf:
                    if let doc = PDFDocument(url: singleURL), let page = doc.page(at: 0) {
                        let thumb = page.thumbnail(of: NSSize(width: 440, height: 560), for: .mediaBox)
                        return (meta, thumb, nil, doc.pageCount)
                    }
                    return (meta, nil, nil, nil)
                default:
                    return (meta, nil, nil, nil)
                }
            }.value

            guard !Task.isCancelled, let self, self.loadGeneration == gen else { return }
            self.isLoading = false
            self.metadata = loaded.0
            self.previewImage = loaded.1
            self.imagePixelSize = loaded.2
            self.pdfPageCount = loaded.3

            if let meta = loaded.0, meta.isDirectory && !meta.isBrokenSymlink {
                self.computeDirectorySize(for: singleURL, generation: gen)
            }
        }
    }

    private func computeDirectorySize(for url: URL, generation: Int) {
        dirSizeCancellation?.cancel()
        dirSizeTask?.cancel()
        let token = SearchCancellationToken()
        dirSizeCancellation = token
        isComputingDirectorySize = true

        dirSizeTask = Task { @MainActor [weak self] in
            let summary = await Task.detached(priority: .utility) {
                FileInspectorService.computeDirectorySize(at: url, cancellation: token)
            }.value
            guard !Task.isCancelled, !token.isCancelled, let self, self.loadGeneration == generation else { return }
            self.isComputingDirectorySize = false
            self.directorySize = summary
        }
    }

    public func refreshCurrent() {
        guard !targetURLs.isEmpty else { return }
        update(urls: targetURLs, force: true)
    }

    public func cancelTasks() {
        loadTask?.cancel()
        loadTask = nil
        dirSizeCancellation?.cancel()
        dirSizeCancellation = nil
        dirSizeTask?.cancel()
        dirSizeTask = nil
    }
}

/// Persistent optional Preview & Metadata Inspector panel sitting alongside Quick Look.
public struct PreviewInspectorView: View {
    @Bindable var store: WorkspaceStore
    @Bindable var model: PreviewInspectorModel
    let theme: DotfilesThemePalette

    public init(store: WorkspaceStore, model: PreviewInspectorModel, theme: DotfilesThemePalette) {
        self.store = store
        self.model = model
        self.theme = theme
    }

    private var activeSelectionURLs: [URL] {
        let selected = store.activePane.activeTab.selectedURLs
        if !selected.isEmpty { return selected }
        if let dir = store.activePane.activeTab.location.url { return [dir] }
        return []
    }

    public var body: some View {
        let urls = activeSelectionURLs

        VStack(spacing: 0) {
            // Header
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                Text("Inspector")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.fgOnBgDimColor)
                Spacer()
                DotfilesIconButton(
                    systemName: "eye",
                    tooltip: "Quick Look (Space)",
                    accessibilityLabel: "Quick Look",
                    size: .inline,
                    iconSize: 10.5,
                    surface: .bgDim,
                    theme: theme
                ) {
                    store.openQuickLook()
                }
                .disabled(store.activePane.activeTab.selectedURLs.isEmpty)

                DotfilesIconButton(
                    systemName: "xmark",
                    tooltip: "Hide Inspector (⌥⌘I)",
                    accessibilityLabel: "Hide Inspector",
                    size: .inline,
                    iconSize: 10,
                    surface: .bgDim,
                    theme: theme
                ) {
                    store.toggleInspector()
                }
            }
            .padding(.horizontal, 10)
            .frame(height: DotfilesDesignTokens.paneTabBarHeight)
            .background(theme.bgDimColor)
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme)
            }

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    if urls.count > 1 {
                        multiSelectionView(urls: urls)
                    } else if let meta = model.metadata {
                        singleItemView(meta: meta)
                    } else if model.isLoading {
                        HStack {
                            Spacer()
                            ProgressView().scaleEffect(0.75)
                            Spacer()
                        }
                        .padding(.vertical, 30)
                    } else {
                        Text("Select a file or folder to inspect.")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.fgMutedColor)
                            .padding(.top, 20)
                    }
                }
                .padding(12)
            }
            .background(theme.bgColor)
        }
        .frame(width: store.inspectorWidth)
        .background(theme.bgColor)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(theme.dividerColor)
                .frame(width: 1)
                .overlay {
                    Color.clear
                        .frame(width: 8)
                        .contentShape(Rectangle())
                        .background(CursorArea(.resizeLeftRight))
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    if !store.isResizingInspector {
                                        store.isResizingInspector = true
                                        store.inspectorResizeStartWidth = store.inspectorWidth
                                    }
                                    let next = store.inspectorResizeStartWidth - value.translation.width
                                    store.inspectorWidth = min(max(next, 230), 420)
                                }
                                .onEnded { _ in
                                    store.isResizingInspector = false
                                    store.persistState()
                                }
                        )
                }
        }
        .onAppear {
            model.update(urls: urls)
        }
        .onChange(of: urls) { _, newURLs in
            model.update(urls: newURLs)
        }
    }

    @ViewBuilder
    private func singleItemView(meta: FileInspectorMetadata) -> some View {
        // Preview Canvas
        previewCard(for: meta)

        // Title & Kind
        VStack(alignment: .leading, spacing: 3) {
            Text(meta.name)
                .font(DotfilesTypography.sectionTitle)
                .foregroundStyle(theme.fgOnBgColor)
                .textSelection(.enabled)
            Text(meta.kindDescription)
                .font(DotfilesTypography.secondary)
                .foregroundStyle(theme.fgMutedColor)
        }

        // Symlink Destination
        if meta.isSymlink {
            VStack(alignment: .leading, spacing: 6) {
                DotfilesSectionHeader("Symbolic Link", theme: theme)
                Text(meta.symlinkTarget ?? "(unknown target)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.statusForegroundColor(for: meta.isBrokenSymlink ? .red : .aqua))
                    .textSelection(.enabled)
                if meta.isBrokenSymlink {
                    DotfilesStatusPill("Broken Symlink", semantic: .red, theme: theme)
                } else {
                    Button("Reveal Target") {
                        let resolved = meta.url.resolvingSymlinksInPath()
                        var isDir: ObjCBool = false
                        if FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir), isDir.boolValue {
                            store.activePane.activeTab.navigate(to: .directory(resolved))
                        } else {
                            store.activePane.activeTab.navigate(to: .directory(resolved.deletingLastPathComponent()))
                            store.activePane.activeTab.selectAndReveal(id: FileEntry.standardize(resolved).path)
                        }
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous).fill(theme.surfaceRaisedColor))
            .overlay(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1).allowsHitTesting(false))
        }

        // Metadata Grid
        VStack(alignment: .leading, spacing: 7) {
            DotfilesSectionHeader("Information", theme: theme)

            if meta.isDirectory && !meta.isPackage {
                if model.isComputingDirectorySize {
                    infoRow("Folder Size", value: "Calculating…")
                } else if let dirSize = model.directorySize {
                    let prefix = dirSize.reachedCap ? "≥ " : ""
                    infoRow("Folder Size", value: "\(prefix)\(FilesFormatters.formatSize(dirSize.totalBytes)) (\(dirSize.itemCount) items)")
                } else {
                    infoRow("Folder Size", value: "—")
                }
            } else {
                infoRow("Size", value: FilesFormatters.formatSize(meta.sizeBytes))
            }

            if let px = model.imagePixelSize {
                infoRow("Dimensions", value: "\(Int(px.width)) × \(Int(px.height)) px")
            }
            if let pages = model.pdfPageCount {
                infoRow("Pages", value: "\(pages)")
            }
            infoRow("Modified", value: FilesFormatters.formatDate(meta.modifiedDate))
            infoRow("Created", value: FilesFormatters.formatDate(meta.createdDate))
            if let git = store.activePane.activeTab.gitSnapshot?.status(for: meta.url) {
                infoRow("Git Status", value: "\(git.label) (\(git.badge))")
            }
            if let uti = meta.utiIdentifier {
                infoRow("UTI", value: uti)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous).fill(theme.surfaceRaisedColor))
        .overlay(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1).allowsHitTesting(false))

        // Permissions
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                DotfilesSectionHeader("Permissions", theme: theme)
                Spacer()
                Button("Edit…") {
                    store.openBulkPermissionsForSelected(explicitURLs: [meta.url])
                }
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme))
            }
            if let perms = meta.permissions {
                infoRow("Mode", value: "\(perms.symbolicString) (\(perms.octalString))")
            }
            if let owner = meta.ownerName {
                infoRow("Owner", value: owner)
            }
            if let group = meta.groupName {
                infoRow("Group", value: group)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous).fill(theme.surfaceRaisedColor))
        .overlay(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1).allowsHitTesting(false))

        // Quick Actions
        VStack(alignment: .leading, spacing: 6) {
            DotfilesSectionHeader("Actions", theme: theme)
            DotfilesFlowLayout(spacing: 6, lineSpacing: 6) {
                if !meta.isDirectory || meta.isPackage {
                    Button("Checksums") {
                        store.openChecksumForSelected(explicitURL: meta.url)
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))

                    Button("Edit Side-by-Side") {
                        store.openExistingFileInEmbeddedEditor(url: meta.url)
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                }
                Button("Copy Rel Path") {
                    if let root = store.activePane.activeTab.location.url {
                        let rel = FileTreeService.relativePath(of: meta.url, to: root)
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(rel, forType: .string)
                        store.showToast("Copied relative path")
                    } else {
                        store.copySelectedRelativePaths()
                    }
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                if ArchiveFormat.detect(for: meta.url) != nil {
                    Button("Extract") {
                        store.extractArchive(at: meta.url)
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                }
            }
        }
    }

    @ViewBuilder
    private func previewCard(for meta: FileInspectorMetadata) -> some View {
        switch meta.previewKind {
        case .image, .pdf:
            if let img = model.previewImage {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 190)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous).fill(theme.bgDimColor))
                    .overlay(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
            } else {
                iconHero(for: meta.url)
            }
        case .text:
            if let snippet = meta.textSnippet, !snippet.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ScrollView([.vertical, .horizontal]) {
                        Text(snippet)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(theme.fgOnBgColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(8)
                    }
                    .frame(height: 170)
                    if meta.textTruncated {
                        Text("Preview truncated to 32 KB")
                            .font(.system(size: 9.5))
                            .foregroundStyle(theme.fgMutedColor)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 4)
                    }
                }
                .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous).fill(theme.bgDimColor))
                .overlay(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
            } else {
                iconHero(for: meta.url)
            }
        case .folder, .generic:
            iconHero(for: meta.url)
        }
    }

    private func iconHero(for url: URL) -> some View {
        HStack {
            Spacer()
            Image(nsImage: FileIconCache.shared.icon(for: url, size: 56))
                .resizable()
                .interpolation(.high)
                .frame(width: 56, height: 56)
            Spacer()
        }
        .padding(.vertical, 16)
        .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous).fill(theme.bgDimColor))
        .overlay(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
    }

    private func multiSelectionView(urls: [URL]) -> some View {
        let entries = store.activePane.activeTab.selectedEntries
        let totalFileBytes = entries.compactMap(\.size).reduce(0, +)
        let folderCount = entries.filter(\.isExpandable).count
        let fileCount = entries.count - folderCount

        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(urls.count) Items Selected")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.fgOnBgColor)
                Text("\(fileCount) file\(fileCount == 1 ? "" : "s"), \(folderCount) folder\(folderCount == 1 ? "" : "s")")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.fgMutedColor)
                if totalFileBytes > 0 {
                    Text("Selected files: \(FilesFormatters.formatSize(totalFileBytes))")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous).fill(theme.surfaceRaisedColor))
            .overlay(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1).allowsHitTesting(false))

            DotfilesSectionHeader("Batch Actions", theme: theme)
            DotfilesFlowLayout(spacing: 6, lineSpacing: 6) {
                Button("Batch Rename…") {
                    store.openBatchRenameForSelected()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))

                if urls.count == 2 {
                    Button("Compare Selected…") {
                        store.openCompareForSelected()
                    }
                    .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                }

                Button("Compress (.zip)") {
                    store.compressSelected()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))

                Button("Permissions…") {
                    store.openBulkPermissionsForSelected()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
            }
        }
    }

    private func infoRow(_ label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(theme.fgMutedColor)
                .frame(width: 78, alignment: .leading)
            Text(value)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
