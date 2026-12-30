import AppKit
import EditorCore
import SwiftUI

public struct EditorSidebarFileIcon: Equatable, Sendable {
    public let symbolName: String
    public let semanticColor: DotfilesSemanticColor?

    public init(symbolName: String, semanticColor: DotfilesSemanticColor?) {
        self.symbolName = symbolName
        self.semanticColor = semanticColor
    }

    public func color(in theme: EditorThemePalette) -> Color {
        if let semanticColor {
            return theme.statusForegroundColor(for: semanticColor)
        }
        return theme.fgMutedColor
    }

    public static func resolve(filename: String) -> EditorSidebarFileIcon {
        let lowerName = filename.lowercased()
        let ext = URL(fileURLWithPath: "/tmp/\(filename)").pathExtension.lowercased()

        switch lowerName {
        case ".zshrc", ".zshenv", ".zprofile", ".zlogin", ".zlogout",
             ".bashrc", ".bash_profile", ".profile":
            return EditorSidebarFileIcon(symbolName: "terminal", semanticColor: .green)
        case "dockerfile", "containerfile":
            return EditorSidebarFileIcon(symbolName: "shippingbox", semanticColor: .blue)
        case "makefile", "gnumakefile":
            return EditorSidebarFileIcon(symbolName: "hammer", semanticColor: .orange)
        case "brewfile", "gemfile", "rakefile", "podfile", "vagrantfile":
            return EditorSidebarFileIcon(symbolName: "chevron.left.forwardslash.chevron.right", semanticColor: .blue)
        default:
            break
        }
        if lowerName.hasPrefix("dockerfile.") {
            return EditorSidebarFileIcon(symbolName: "shippingbox", semanticColor: .blue)
        }

        switch ext {
        case "swift":
            return EditorSidebarFileIcon(symbolName: "swift", semanticColor: .orange)
        case "py", "pyi", "pyw", "rb", "erb", "rake", "js", "jsx", "mjs", "cjs",
             "ts", "tsx", "mts", "cts", "rs", "go", "c", "h", "m",
             "cpp", "cc", "cxx", "hpp", "hh", "hxx", "mm",
             "java", "kt", "kts", "cs", "php", "phtml", "lua", "sql",
             "html", "htm", "xhtml", "xml", "css", "scss", "sass", "less",
             "graphql", "gql", "proto", "tf", "tfvars", "hcl":
            return EditorSidebarFileIcon(symbolName: "chevron.left.forwardslash.chevron.right", semanticColor: .blue)
        case "sh", "bash", "zsh", "ksh", "fish":
            return EditorSidebarFileIcon(symbolName: "terminal", semanticColor: .green)
        case "json", "jsonc", "jsonl", "toml", "yaml", "yml", "plist", "webmanifest":
            return EditorSidebarFileIcon(symbolName: "curlybraces", semanticColor: .yellow)
        case "md", "markdown", "mdx", "txt", "rst":
            return EditorSidebarFileIcon(symbolName: "doc.richtext", semanticColor: .purple)
        case "png", "jpg", "jpeg", "gif", "svg", "webp", "heic", "tiff", "tif", "bmp", "ico", "icns":
            return EditorSidebarFileIcon(symbolName: "photo", semanticColor: .aqua)
        case "conf", "cfg", "ini", "env", "properties", "xcconfig", "entitlements", "lock":
            return EditorSidebarFileIcon(symbolName: "gearshape", semanticColor: nil)
        default:
            break
        }

        if lowerName.hasPrefix(".") {
            return EditorSidebarFileIcon(symbolName: "gearshape", semanticColor: nil)
        }

        return EditorSidebarFileIcon(symbolName: "doc.text", semanticColor: nil)
    }
}

public enum EditorSidebarAccessibility {
    public static func value(isExpandable: Bool, isExpanded: Bool) -> String {
        guard isExpandable else { return "" }
        return isExpanded ? "Expanded" : "Collapsed"
    }
}

public struct EditorSidebarView: View {
    @Bindable var store: EditorWorkspaceStore
    let theme: EditorThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(store: EditorWorkspaceStore, theme: EditorThemePalette) {
        self.store = store
        self.theme = theme
    }

    private var sidebar: EditorSidebarModel { store.sidebar }

    public var body: some View {
        let rootLabel = sidebar.rootURL.path == FileManager.default.homeDirectoryForCurrentUser.path
            ? "~"
            : sidebar.rootURL.lastPathComponent

        VStack(spacing: 0) {
            DotfilesSidebarBrandHeader(
                title: "Editor",
                systemImage: "chevron.left.forwardslash.chevron.right",
                theme: theme
            )
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            // Workspace folder header
            HStack(spacing: 6) {
                DotfilesSectionHeader(rootLabel, theme: theme)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(sidebar.rootURL.path)
                Spacer()
                DotfilesIconButton(
                    systemName: sidebar.showHiddenFiles ? "eye" : "eye.slash",
                    tooltip: "Toggle Hidden Files in Sidebar",
                    accessibilityLabel: sidebar.showHiddenFiles ? "Hide Hidden Files" : "Show Hidden Files",
                    isActive: sidebar.showHiddenFiles,
                    size: .inline,
                    iconSize: 10.5,
                    surface: .bgDim,
                    theme: theme
                ) {
                    sidebar.toggleHiddenFiles()
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 26)
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme, subtle: true)
                    .allowsHitTesting(false)
            }

            if let errorMessage = sidebar.loadErrorMessage {
                let isPermissionDenied = errorMessage.localizedCaseInsensitiveContains("permission")
                    || errorMessage.localizedCaseInsensitiveContains("not permitted")
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: isPermissionDenied ? "lock.shield" : "exclamationmark.triangle")
                        .font(.system(size: 20))
                        .foregroundStyle(theme.statusForegroundColor(for: isPermissionDenied ? .orange : .yellow))
                    Text(isPermissionDenied ? "macOS privacy settings blocked access to this folder." : errorMessage)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.fgOnBgDimColor)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)

                    VStack(spacing: 6) {
                        if isPermissionDenied {
                            Button("Grant Folder Access…") {
                                let panel = NSOpenPanel()
                                panel.canChooseDirectories = true
                                panel.canChooseFiles = false
                                panel.allowsMultipleSelection = false
                                panel.directoryURL = sidebar.rootURL
                                panel.prompt = "Allow Access"
                                if panel.runModal() == .OK {
                                    sidebar.reloadRoot()
                                }
                            }
                            .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))

                            Button("Open Privacy Settings") {
                                if let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                                    NSWorkspace.shared.open(settingsURL)
                                }
                            }
                            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                        }
                        Button("Retry") {
                            sidebar.reloadRoot()
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                }
                Spacer()
            } else if sidebar.visibleRows.isEmpty {
                Spacer()
                VStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 20))
                        .foregroundStyle(theme.fgSubtleColor)
                    Text("Folder is empty")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.fgMutedColor)
                }
                Spacer()
            } else {
                // Tree list with auto-reveal ScrollViewReader
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            ForEach(sidebar.visibleRows) { row in
                                sidebarRow(row)
                                    .id(row.id)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .onChange(of: sidebar.scrollToPath) { _, target in
                        guard let target else { return }
                        DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeInOut(duration: 0.20)) {
                            proxy.scrollTo(target, anchor: .center)
                        }
                    }
                    .background(
                        EditorSidebarMouseBridge(
                            isEnabled: sidebar.loadErrorMessage == nil && !sidebar.visibleRows.isEmpty,
                            rowRegistry: sidebar.rowRegistry,
                            onRowSingleClick: { rowID in
                                guard let row = sidebar.visibleRows.first(where: { $0.id == rowID }) else { return }
                                sidebar.handleSingleClick(on: row)
                            },
                            onRowDoubleClick: { rowID in
                                guard let row = sidebar.visibleRows.first(where: { $0.id == rowID }) else { return }
                                sidebar.handleDoubleClick(on: row)
                            }
                        )
                    )
                }
            }

            HStack(spacing: 7) {
                Image(systemName: "folder")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.fgMutedColor)
                    .accessibilityHidden(true)
                Text(rootLabel)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 10)
            .help(sidebar.rootURL.path)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Workspace folder: \(rootLabel)")
        }
        .frame(width: store.sidebarWidth)
        .background(theme.bgDimColor)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(theme.dividerColor)
                .frame(width: 1)
                .overlay {
                    Color.clear
                        .frame(width: 8)
                        .contentShape(Rectangle())
                        .background(EditorCursorArea(.resizeLeftRight))
                        .gesture(
                            DragGesture(minimumDistance: 1)
                                .onChanged { value in
                                    if !store.isResizingSidebar {
                                        store.isResizingSidebar = true
                                        store.sidebarResizeStartWidth = store.sidebarWidth
                                    }
                                    store.sidebarWidth = min(max(store.sidebarResizeStartWidth + value.translation.width, 180), 360)
                                }
                                .onEnded { _ in
                                    store.isResizingSidebar = false
                                    store.persistState()
                                }
                        )
                }
        }
    }

    private func sidebarRow(_ row: EditorVisibleTreeRow) -> some View {
        let node = row.node
        let isActiveFile = (sidebar.selectedFilePath == node.id)
        let isSelectedFolder = (node.isExpandable && sidebar.selectedFolderPath == node.id)
        let isKeyboardSelected = (sidebar.selectedRowID == row.id)
        let isHovered = (sidebar.hoveredRowID == row.id)

        return HStack(spacing: 0) {
            if row.depth > 0 {
                HStack(spacing: 0) {
                    ForEach(0..<row.depth, id: \.self) { level in
                        ZStack {
                            Color.clear
                            if level < row.ancestorHasMoreSiblings.count && row.ancestorHasMoreSiblings[level] {
                                Rectangle()
                                    .fill(theme.subtleDividerColor)
                                    .frame(width: 1)
                            }
                        }
                        .frame(width: 12, height: 22)
                    }
                }
            }

            if node.isExpandable {
                if row.isLoading {
                    ProgressView().scaleEffect(0.4).frame(width: 16, height: 16)
                } else {
                    Button {
                        sidebar.selectedRowID = row.id
                        sidebar.toggleExpand(path: node.id)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle((isSelectedFolder || isKeyboardSelected) && !isActiveFile ? theme.fgOnBg2Color : theme.fgMutedColor)
                            .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
                            .animation(
                                DotfilesMotion.animation(DotfilesMotion.springQuick, reduceMotion: reduceMotion),
                                value: row.isExpanded
                            )
                            .frame(width: 16, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4))
                    .accessibilityLabel(row.isExpanded ? "Collapse \(node.name)" : "Expand \(node.name)")
                }
            } else {
                Color.clear.frame(width: 16, height: 22)
            }

            let fileIcon = node.isExpandable ? nil : EditorSidebarFileIcon.resolve(filename: node.name)
            let symbolName = node.isExpandable
                ? (row.isExpanded ? "folder.fill" : "folder")
                : (fileIcon?.symbolName ?? "doc.text")
            let iconColor: Color = {
                if isActiveFile { return theme.accentForegroundColor }
                if isSelectedFolder || isKeyboardSelected { return theme.fgOnBg2Color }
                if node.isSymlink {
                    return theme.statusForegroundColor(for: node.isBrokenSymlink ? .red : .aqua)
                }
                if node.isExpandable { return theme.statusForegroundColor(for: .blue) }
                return fileIcon?.color(in: theme) ?? theme.fgMutedColor
            }()

            HStack(spacing: 0) {
                Image(systemName: symbolName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(iconColor)
                    .frame(width: 16)
                    .padding(.trailing, 4)

                Text(node.name)
                    .font(.system(size: 12.5, weight: isActiveFile || isSelectedFolder ? .semibold : .medium))
                    .foregroundStyle(
                        isActiveFile
                            ? theme.sidebarSelectionFgColor
                            : ((isSelectedFolder || isKeyboardSelected)
                                ? theme.fgOnBg2Color
                                : (node.isHidden ? theme.fgMutedColor : theme.fgOnBgDimColor))
                    )
                    .lineLimit(1)
                    .truncationMode(.middle)

                if node.isSymlink, let target = node.displaySymlinkTarget() {
                    Text(" → \(target)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(
                            (isSelectedFolder || isKeyboardSelected) && !isActiveFile
                                ? theme.fgOnBg2Color
                                : theme.statusForegroundColor(for: node.isBrokenSymlink ? .red : .aqua)
                        )
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 2)
            }
            .frame(height: 22)
            .contentShape(Rectangle())
            .help(node.url.path)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(node.isExpandable ? "Folder" : "File"): \(node.name)")
            .accessibilityValue(EditorSidebarAccessibility.value(isExpandable: node.isExpandable, isExpanded: row.isExpanded))
            .accessibilityAddTraits((isActiveFile || isSelectedFolder || isKeyboardSelected) ? [.isButton, .isSelected] : [.isButton])
            .accessibilityAction(named: "Open") {
                if node.isExpandable {
                    sidebar.handleSingleClick(on: row)
                } else {
                    sidebar.handleDoubleClick(on: row)
                }
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 22)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(
                    isActiveFile
                        ? theme.sidebarSelectionBgColor
                        : (isSelectedFolder || isKeyboardSelected
                            ? (reduceTransparency ? theme.bg2Color : theme.bg2Color.opacity(0.75))
                            : (isHovered ? theme.sidebarHoverColor : Color.clear))
                )
                .padding(.horizontal, 4)
        )
        .background(
            EditorSidebarRowFrameAnchor(
                rowID: row.id,
                depth: row.depth,
                isExpandable: node.isExpandable,
                registry: sidebar.rowRegistry
            )
        )
        .contentShape(Rectangle())
        .onHover { h in
            if h { sidebar.hoveredRowID = row.id } else if sidebar.hoveredRowID == row.id { sidebar.hoveredRowID = nil }
        }
        .contextMenu {
            Button("Open") {
                openRowInPlace(row)
            }
            if !node.isExpandable {
                Button("Open in Split Pane") {
                    sidebar.selectRow(row)
                    store.openFileInNewPane(at: node.url, focusNewPane: true, allowDuplicateActivePane: true)
                }
            }
            Divider()
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([node.url])
            }
            Button("Copy Path") {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(node.url.path, forType: .string)
            }
        }
    }

    private func openRowInPlace(_ row: EditorVisibleTreeRow) {
        let node = row.node
        sidebar.selectRow(row)
        if node.isExpandable {
            sidebar.toggleExpand(path: node.id)
        } else if store.openFilesInPanes {
            store.openFileInActivePane(at: node.url)
        } else {
            store.openFile(at: node.url)
        }
    }
}
