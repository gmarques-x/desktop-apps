import AppKit
import FilesCore
import SwiftUI
import UniformTypeIdentifiers

public struct TreeBrowserView: View {
    @Bindable var store: WorkspaceStore
    @Bindable var pane: PaneModel
    @Bindable var tab: TabModel
    let theme: DotfilesThemePalette
    let paneWidth: CGFloat
    let isInteractionEnabled: Bool
    var isCompactQuad: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        store: WorkspaceStore,
        pane: PaneModel,
        tab: TabModel,
        theme: DotfilesThemePalette,
        paneWidth: CGFloat,
        isInteractionEnabled: Bool = true,
        isCompactQuad: Bool = false
    ) {
        self.store = store
        self.pane = pane
        self.tab = tab
        self.theme = theme
        self.paneWidth = paneWidth
        self.isInteractionEnabled = isInteractionEnabled
        self.isCompactQuad = isCompactQuad
    }

    private var visibleColumns: [FileColumnConfig] {
        pane.columnLayout.effectiveVisibleColumns(
            forPaneWidth: Double(paneWidth),
            isCompactQuad: isCompactQuad
        )
    }

    private var density: FileRowDensity { store.rowDensity }

    public var body: some View {
        let columns = visibleColumns

        VStack(spacing: 0) {
            columnHeader(columns: columns)

            if tab.isSearchActive {
                searchSummaryStrip
            }

            Group {
                if (tab.isLoadingRoot || tab.isSearching) && tab.visibleRows.isEmpty {
                    VStack(spacing: 8) {
                        Spacer()
                        ProgressView()
                            .scaleEffect(0.75)
                        if tab.isSearching {
                            Text(tab.filterQuery.isEmpty ? "Searching…" : "Searching “\(tab.filterQuery)”…")
                                .font(.system(size: 12))
                                .foregroundStyle(theme.fgMutedColor)
                        }
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let missing = tab.missingLocationInfo {
                    missingLocationView(info: missing)
                } else if let errorMessage = tab.errorMessage {
                    genericErrorView(errorMessage: errorMessage)
                } else if tab.visibleRows.isEmpty {
                    VStack(spacing: 6) {
                        Spacer()
                        Image(systemName: tab.isSearchActive ? "magnifyingglass" : "folder")
                            .font(.system(size: 22))
                            .foregroundStyle(theme.fgSubtleColor)
                        Text(tab.isSearchActive ? "No items match current search filters" : "Folder is empty")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.fgMutedColor)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 0) {
                                ForEach(tab.visibleRows) { row in
                                    VStack(spacing: 0) {
                                        treeRow(row, columns: columns)
                                            .id(row.id)

                                        if let inlineErr = row.inlineError {
                                            inlineFolderErrorRow(path: row.id, depth: row.depth + 1, message: inlineErr)
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, isCompactQuad ? 2 : 3)
                        }
                        .onChange(of: tab.scrollTargetToken) { _, _ in
                            guard let targetID = tab.scrollTargetID else { return }
                            DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeInOut(duration: 0.14)) {
                                proxy.scrollTo(targetID, anchor: tab.scrollAnchor)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                TreeBrowserMouseBridge(
                    isEnabled: isInteractionEnabled && tab.errorMessage == nil && !tab.isLoadingRoot && !tab.isTransitioning,
                    rowRegistry: pane.rowRegistry,
                    onRowMouseDown: { rowID, flags in
                        store.focusFilesPane(id: pane.id)
                        guard !tab.isTransitioning, !tab.isLoadingRoot,
                              tab.visibleRows.contains(where: { $0.id == rowID }) else { return false }
                        let isCmd = flags.contains(.command)
                        let isShift = flags.contains(.shift)
                        if !isCmd && !isShift && tab.selectedIDs.contains(rowID) && tab.selectedIDs.count > 1 {
                            return true
                        }
                        tab.select(id: rowID, extending: isCmd, range: isShift)
                        return false
                    },
                    onRowDeferredPlainClick: { rowID in
                        store.focusFilesPane(id: pane.id)
                        guard !tab.isTransitioning, !tab.isLoadingRoot,
                              tab.visibleRows.contains(where: { $0.id == rowID }) else { return }
                        tab.select(id: rowID, extending: false, range: false)
                    },
                    onRowDoubleClick: { rowID in
                        store.focusFilesPane(id: pane.id)
                        guard !tab.isTransitioning, !tab.isLoadingRoot,
                              let row = tab.visibleRows.first(where: { $0.id == rowID }) else { return }
                        if row.entry.isExpandable {
                            tab.navigate(to: .directory(row.entry.url))
                        } else {
                            NSWorkspace.shared.open(row.entry.url)
                        }
                    },
                    onEmptySpaceClick: {
                        store.focusFilesPane(id: pane.id)
                        tab.clearSelection()
                    },
                    onBeginMultiFileDrag: { rowID in
                        guard !tab.isTransitioning, !tab.isLoadingRoot else { return [] }
                        if !tab.selectedIDs.contains(rowID) {
                            tab.select(id: rowID, extending: false, range: false)
                        }
                        return WorkspaceStore.draggedURLs(for: rowID, in: tab)
                    },
                    onContextMenu: { hitRowID in
                        store.focusFilesPane(id: pane.id)
                        guard !tab.isTransitioning, !tab.isLoadingRoot else { return nil }
                        if let hitRowID, let row = tab.visibleRows.first(where: { $0.id == hitRowID }) {
                            if !tab.selectedIDs.contains(row.id) {
                                tab.select(id: row.id, extending: false, range: false)
                            }
                            return TreeContextMenuFactory.makeRowMenu(
                                entry: row.entry,
                                store: store,
                                pane: pane,
                                tab: tab
                            )
                        }
                        if case let .directory(dirURL) = tab.location {
                            return TreeContextMenuFactory.makeBackgroundMenu(
                                directoryURL: dirURL,
                                store: store,
                                pane: pane,
                                tab: tab
                            )
                        }
                        return nil
                    }
                )
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            pane.isDropTargetedOnPaneBackground
                ? theme.accentColor.opacity(0.08)
                : Color.clear
        )
        .overlay(
            Rectangle()
                .strokeBorder(pane.isDropTargetedOnPaneBackground ? theme.accentColor : Color.clear, lineWidth: 1.5)
                .allowsHitTesting(false)
        )
        .contentShape(Rectangle())
        .onDrop(
            of: [.fileURL],
            isTargeted: Binding(
                get: { pane.isDropTargetedOnPaneBackground },
                set: { targeted in
                    pane.isDropTargetedOnPaneBackground = targeted && isInteractionEnabled && !tab.isTransitioning && !tab.isLoadingRoot
                }
            )
        ) { providers in
            guard isInteractionEnabled, !tab.isTransitioning, !tab.isLoadingRoot,
                  case let .directory(destURL) = tab.location else { return false }
            let optionAtDrop = NSEvent.modifierFlags.contains(.option)
            extractDroppedFileURLs(from: providers) { urls in
                _ = store.handleFileDrop(urls, into: destURL, forceCopy: optionAtDrop)
            }
            return true
        }
    }

    // MARK: - Missing Location / Error States

    private func missingLocationView(info: MissingLocationInfo) -> some View {
        let icon: String
        let semantic: DotfilesSemanticColor
        switch info.reason {
        case .missingVolume:
            icon = "externaldrive.badge.xmark"
            semantic = .orange
        case .permissionDenied:
            icon = "lock.shield"
            semantic = .orange
        case .missingDirectory:
            icon = "folder.badge.questionmark"
            semantic = .yellow
        }

        return VStack(spacing: 10) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 24))
                .foregroundStyle(theme.statusForegroundColor(for: semantic))
            Text(info.headline)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.fgOnBgColor)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
            Text(info.detail)
                .font(.system(size: 11))
                .foregroundStyle(theme.fgMutedColor)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            HStack(spacing: 8) {
                if info.reason == .permissionDenied {
                    Button("Grant Access…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.allowsMultipleSelection = false
                        panel.directoryURL = info.requestedURL
                        panel.prompt = "Allow Access"
                        if panel.runModal() == .OK {
                            tab.reload()
                        }
                    }
                    .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                }
                Button("Retry") {
                    tab.reload()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                if let fallback = info.fallbackAncestorURL {
                    Button("Go to Parent") {
                        tab.navigate(to: .directory(fallback))
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                }
                Button("Go Home") {
                    tab.navigate(to: .directory(FileManager.default.homeDirectoryForCurrentUser))
                }
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme))
                if pane.tabs.count > 1 {
                    Button("Close Tab") {
                        pane.closeTab(id: tab.id)
                    }
                    .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .compact, theme: theme))
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func genericErrorView(errorMessage: String) -> some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 24))
                .foregroundStyle(theme.statusForegroundColor(for: .yellow))
            Text(errorMessage)
                .font(.system(size: 12))
                .foregroundStyle(theme.fgMutedColor)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button("Retry") {
                tab.reload()
            }
            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func inlineFolderErrorRow(path: String, depth: Int, message: String) -> some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: CGFloat(depth) * 16 + 16, height: 1)
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10))
                .foregroundStyle(theme.statusForegroundColor(for: .orange))
            Text(message)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.statusForegroundColor(for: .orange))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Button("Retry") {
                tab.retryExpand(path: path)
            }
            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(theme.orangeColor.opacity(0.08))
    }

    // MARK: - Configurable, Resizable, Reorderable Column Header

    private func columnHeader(columns: [FileColumnConfig]) -> some View {
        let headerHeight: CGFloat = isCompactQuad ? 23 : DotfilesDesignTokens.tableHeaderHeight

        return HStack(spacing: 0) {
            ForEach(Array(columns.enumerated()), id: \.element.id) { idx, col in
                columnHeaderCell(col: col, index: idx, totalCount: columns.count)
            }

            // Column configuration & density menu
            Menu {
                Section("Columns in This Pane") {
                    ForEach(FileColumnID.allCases.filter { $0 != .name }) { colID in
                        let isOn = pane.columnLayout.columns.first(where: { $0.id == colID })?.isVisible ?? false
                        Button {
                            pane.toggleColumn(colID)
                        } label: {
                            Label(colID.label, systemImage: isOn ? "checkmark" : "")
                        }
                    }
                    Divider()
                    Button("Reset Columns") {
                        pane.resetColumns()
                    }
                }
                Section("Sorting") {
                    Toggle("Folders First", isOn: Binding(
                        get: { pane.foldersFirst },
                        set: { _ in store.toggleFoldersFirst(in: pane) }
                    ))
                }
                Section("Row Density") {
                    ForEach(FileRowDensity.allCases) { d in
                        Button {
                            store.setRowDensity(d)
                        } label: {
                            Label(d.label, systemImage: store.rowDensity == d ? "checkmark" : "")
                        }
                    }
                }
            } label: {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(width: 20, height: 20)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Configure columns and row density")
            .help("Configure columns, sorting, and row density")
        }
        .padding(.horizontal, isCompactQuad ? 6 : 10)
        .frame(height: headerHeight)
        .background(reduceTransparency ? (theme.isDark ? theme.bg1Color : theme.bgDimColor) : theme.tableHeaderBgColor)
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme)
        }
    }

    @ViewBuilder
    private func columnHeaderCell(col: FileColumnConfig, index: Int, totalCount: Int) -> some View {
        let isLeading = (col.id == .name || col.id == .kind)
        let alignment: Alignment = isLeading ? .leading : .trailing
        let isColumnDropTarget = (pane.dropTargetColumnID == col.id && pane.draggingColumnID != col.id)

        HStack(spacing: 0) {
            Group {
                if let sortKey = col.id.sortKey {
                    sortHeaderButton(key: sortKey, label: col.id.label, alignment: alignment)
                } else {
                    Text(col.id.label)
                        .font(isCompactQuad ? .system(size: 10.5, weight: .medium) : DotfilesTypography.tableHeader)
                        .foregroundStyle(theme.fgMutedColor)
                        .padding(.horizontal, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: alignment)
            .onDrag {
                pane.draggingColumnID = col.id
                return NSItemProvider(object: col.id.rawValue as NSString)
            }
            .contextMenu {
                if index > 0 {
                    Button("Move Column Left") { pane.moveColumn(id: col.id, direction: -1) }
                }
                if index + 1 < totalCount {
                    Button("Move Column Right") { pane.moveColumn(id: col.id, direction: 1) }
                }
                if col.id != .name {
                    Divider()
                    Button("Hide “\(col.id.label)”") { pane.toggleColumn(col.id) }
                }
                Divider()
                Button("Reset Columns") { pane.resetColumns() }
            }

            // Column width resize handle kept strictly outside `.onDrag` so resizing never triggers reorder drag
            if col.id != .name {
                ColumnResizeHandle(
                    pane: pane,
                    columnID: col.id,
                    currentWidth: col.width,
                    theme: theme
                )
            }
        }
        .frame(
            minWidth: col.id == .name ? 110 : CGFloat(col.width),
            maxWidth: col.id == .name ? .infinity : CGFloat(col.width),
            alignment: alignment
        )
        .overlay(alignment: .leading) {
            if isColumnDropTarget {
                Rectangle()
                    .fill(theme.accentColor)
                    .frame(width: 2)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(
            of: [.plainText],
            isTargeted: Binding(
                get: { pane.dropTargetColumnID == col.id },
                set: { targeted in
                    if targeted {
                        pane.dropTargetColumnID = col.id
                    } else if pane.dropTargetColumnID == col.id {
                        pane.dropTargetColumnID = nil
                    }
                }
            )
        ) { _ in
            pane.dropTargetColumnID = nil
            guard let dragged = pane.draggingColumnID else { return false }
            pane.moveColumn(id: dragged, before: col.id)
            pane.draggingColumnID = nil
            return true
        }
    }

    private func sortHeaderButton(key: FileSortKey, label: String, alignment: Alignment) -> some View {
        Button {
            store.focusFilesPane(id: pane.id)
            store.setSort(key: key, in: pane)
        } label: {
            HStack(spacing: 3) {
                Text(label)
                    .font(isCompactQuad ? .system(size: 10.5, weight: .medium) : DotfilesTypography.tableHeader)
                    .foregroundStyle(pane.sortKey == key ? theme.fgOnBgColor : theme.fgMutedColor)
                if pane.sortKey == key {
                    Image(systemName: pane.sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(theme.accentForegroundColor)
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: 4,
                hoverTint: theme.cardRowHoverColor
            )
        )
        .accessibilityLabel("Sort by \(label)\(pane.sortKey == key ? (pane.sortAscending ? ", ascending" : ", descending") : "")")
    }

    private var searchSummaryStrip: some View {
        HStack(spacing: 6) {
            if tab.isSearching {
                ProgressView()
                    .scaleEffect(0.45)
                    .frame(width: 12, height: 12)
                Text("Searching (\(tab.searchCriteria.scope.label))…")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(theme.fgMutedColor)
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                let count = tab.searchResults.count
                Text(tab.searchReachedLimit ? "\(count)+ results" : "\(count) result\(count == 1 ? "" : "s")")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.fgOnBgColor)
                DotfilesStatusPill(tab.searchCriteria.scope.label, semantic: .neutral, theme: theme)
                if !tab.searchCriteria.extensions.isEmpty {
                    DotfilesStatusPill(".\(tab.searchCriteria.extensions.joined(separator: ", ."))", semantic: .blue, theme: theme)
                }
                if !tab.searchCriteria.contentQuery.isEmpty {
                    DotfilesStatusPill("text: “\(tab.searchCriteria.contentQuery)”", semantic: .purple, theme: theme)
                }
            }

            Spacer()

            Button("Save…") {
                store.searchCoordinator.saveSearchNameDraft = tab.filterQuery.isEmpty ? "Filtered Search" : tab.filterQuery
                store.searchCoordinator.saveSearchSheetOpen = true
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(theme.fgMutedColor)
            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.controlRadius, hoverTint: theme.rowHoverColor))

            Button("Clear") {
                tab.clearSearch()
            }
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(theme.accentForegroundColor)
            .padding(.horizontal, 6)
            .frame(minHeight: DotfilesDesignTokens.inlineIconHitSize.height)
            .contentShape(Rectangle())
            .buttonStyle(
                DotfilesPlainFocusButtonStyle(
                    theme: theme,
                    cornerRadius: DotfilesDesignTokens.controlRadius,
                    hoverTint: theme.rowHoverColor
                )
            )
            .accessibilityLabel("Clear search filter")
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(theme.accentColor.opacity(0.08))
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme, subtle: true)
        }
    }

    // MARK: - Tree Row

    private func treeRow(_ row: VisibleTreeRow, columns: [FileColumnConfig]) -> some View {
        let entry = row.entry
        let isSearchMode = tab.isSearchActive
        let isSelected = tab.selectedIDs.contains(row.id)
        let isHovered = (pane.hoveredRowID == row.id)
        let isDropFolder = (pane.dropTargetFolderPath == row.id)
        let isRenaming = (pane.renamingItemPath == row.id)
        let gitStatus = tab.gitSnapshot?.status(for: entry.url)
        let hasDedicatedGitColumn = columns.contains { $0.id == .gitStatus }
        let rowHeight: CGFloat = CGFloat(isSearchMode ? density.searchRowHeight : density.rowHeight)

        return HStack(spacing: 0) {
            ForEach(columns) { col in
                switch col.id {
                case .name:
                    nameCell(
                        row: row,
                        entry: entry,
                        isSearchMode: isSearchMode,
                        isSelected: isSelected,
                        isRenaming: isRenaming,
                        gitStatus: hasDedicatedGitColumn ? nil : gitStatus,
                        rowHeight: rowHeight
                    )
                    .frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)

                case .modifiedDate:
                    Text(FilesFormatters.formatDate(entry.modifiedDate))
                        .font(.system(size: density.metadataFontSize))
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                        .monospacedDigit()
                        .lineLimit(1)
                        .frame(width: CGFloat(col.width), alignment: .trailing)

                case .size:
                    Text(entry.isExpandable ? "—" : FilesFormatters.formatSize(entry.size))
                        .font(.system(size: density.metadataFontSize))
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                        .monospacedDigit()
                        .lineLimit(1)
                        .frame(width: CGFloat(col.width), alignment: .trailing)

                case .kind:
                    Text(entry.contentTypeDescription)
                        .font(.system(size: density.metadataFontSize))
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.leading, 6)
                        .frame(width: CGFloat(col.width), alignment: .leading)

                case .permissions:
                    Text(entry.symbolicPermissions)
                        .font(.system(size: max(10, density.metadataFontSize - 0.5), design: .monospaced))
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                        .lineLimit(1)
                        .frame(width: CGFloat(col.width), alignment: .trailing)

                case .gitStatus:
                    Group {
                        if let gitStatus {
                            gitBadge(gitStatus, isSelected: isSelected)
                        } else {
                            Text("")
                        }
                    }
                    .frame(width: CGFloat(col.width), alignment: .trailing)
                }
            }

            // Spacer matching column header's config icon width
            Color.clear.frame(width: 20, height: 1)
        }
        .padding(.horizontal, isCompactQuad ? 6 : 8)
        .frame(height: rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(
                    isDropFolder
                        ? theme.accentColor.opacity(0.24)
                        : (isSelected
                            ? (reduceTransparency ? theme.selectionBgColor : theme.selectionBgColor.opacity(0.95))
                            : (isHovered ? theme.rowHoverColor : Color.clear))
                )
                .padding(.horizontal, 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(isDropFolder ? theme.accentColor : Color.clear, lineWidth: 1.5)
                .padding(.horizontal, 4)
                .allowsHitTesting(false)
        )
        .background(
            TreeRowFrameAnchor(
                rowID: row.id,
                depth: row.depth,
                isExpandable: entry.isExpandable,
                isSearchMode: isSearchMode,
                registry: pane.rowRegistry
            )
        )
        .opacity((FilesClipboard.shared.isCut && FilesClipboard.shared.itemPaths.contains(row.id)) ? 0.45 : 1.0)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                pane.hoveredRowID = row.id
            } else if pane.hoveredRowID == row.id {
                pane.hoveredRowID = nil
            }
        }
        .onDrop(
            of: [.fileURL],
            isTargeted: Binding(
                get: { pane.dropTargetFolderPath == row.id },
                set: { targeted in
                    if targeted && entry.isExpandable && isInteractionEnabled && !tab.isTransitioning && !tab.isLoadingRoot {
                        pane.dropTargetFolderPath = row.id
                    } else if !targeted && pane.dropTargetFolderPath == row.id {
                        pane.dropTargetFolderPath = nil
                    }
                }
            )
        ) { providers in
            guard isInteractionEnabled, !tab.isTransitioning, !tab.isLoadingRoot,
                  entry.isExpandable else { return false }
            pane.dropTargetFolderPath = nil
            let optionAtDrop = NSEvent.modifierFlags.contains(.option)
            extractDroppedFileURLs(from: providers) { urls in
                _ = store.handleFileDrop(urls, into: entry.url, forceCopy: optionAtDrop)
            }
            return true
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.isExpandable ? "Folder" : "File"): \(entry.name)")
        .accessibilityValue(isSelected ? "Selected" : "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityAction(named: "Open") {
            store.focusFilesPane(id: pane.id)
            if entry.isExpandable {
                tab.navigate(to: .directory(entry.url))
            } else {
                NSWorkspace.shared.open(entry.url)
            }
        }
    }

    private func nameCell(
        row: VisibleTreeRow,
        entry: FileEntry,
        isSearchMode: Bool,
        isSelected: Bool,
        isRenaming: Bool,
        gitStatus: GitFileStatus?,
        rowHeight: CGFloat
    ) -> some View {
        let iconSize: CGFloat = CGFloat(isSearchMode ? density.iconSize + 1.5 : density.iconSize)

        return HStack(spacing: 0) {
            if !isSearchMode {
                if row.depth > 0 {
                    HStack(spacing: 0) {
                        ForEach(0..<row.depth, id: \.self) { level in
                            ZStack {
                                Color.clear
                                if level < row.ancestorHasMoreSiblings.count && row.ancestorHasMoreSiblings[level] {
                                    Rectangle()
                                        .fill(theme.subtleDividerColor)
                                        .frame(width: 1)
                                        .offset(x: 0.5)
                                }
                            }
                            .frame(width: 16, height: rowHeight)
                        }
                    }
                }

                Group {
                    if entry.isExpandable {
                        if row.isLoading {
                            ProgressView()
                                .scaleEffect(0.42)
                                .frame(width: 16, height: 16)
                        } else {
                            Button {
                                store.focusFilesPane(id: pane.id)
                                tab.toggleExpand(path: entry.id)
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                                    .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
                                    .animation(
                                        DotfilesMotion.animation(DotfilesMotion.springQuick, reduceMotion: reduceMotion),
                                        value: row.isExpanded
                                    )
                                    .frame(width: 16, height: max(18, rowHeight - 2))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4))
                            .accessibilityLabel(row.isExpanded ? "Collapse \(entry.name)" : "Expand \(entry.name)")
                        }
                    } else {
                        Color.clear.frame(width: 16, height: max(18, rowHeight - 2))
                    }
                }
            }

            ZStack(alignment: .bottomTrailing) {
                Image(nsImage: FileIconCache.shared.icon(for: entry.url, size: iconSize))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: iconSize, height: iconSize)
                    .opacity(entry.isHidden ? 0.55 : 1.0)

                if entry.isSymlink {
                    Image(systemName: "arrowshape.turn.up.right.fill")
                        .font(.system(size: 6.5, weight: .bold))
                        .foregroundStyle(theme.statusForegroundColor(for: entry.isBrokenSymlink ? .red : .aqua))
                        .padding(1.5)
                        .background(RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(theme.bgDimColor))
                        .offset(x: 2, y: 2)
                }
            }
            .padding(.trailing, isSearchMode ? 8 : 6)

            if isRenaming {
                InlineRenameField(
                    text: $pane.renameDraft,
                    theme: theme,
                    onCommit: { pane.commitRename() },
                    onCancel: { pane.cancelRename() }
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 19)
                .padding(.horizontal, 3)
                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(theme.accentColor, lineWidth: 1))
            } else if isSearchMode {
                VStack(alignment: .leading, spacing: 1) {
                    nameLineContent(entry: entry, isSelected: isSelected, gitStatus: gitStatus)
                    Text(entry.url.path)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .help(entry.url.path)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                nameLineContent(entry: entry, isSelected: isSelected, gitStatus: gitStatus)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func nameLineContent(entry: FileEntry, isSelected: Bool, gitStatus: GitFileStatus?) -> some View {
        HStack(spacing: 5) {
            Text(entry.name)
                .font(.system(size: density.fontSize, weight: entry.isExpandable ? .medium : .regular))
                .foregroundStyle(
                    isSelected
                        ? theme.fgOnSelectionColor
                        : (entry.isBrokenSymlink
                            ? theme.statusForegroundColor(for: .red)
                            : (entry.isSymlink
                                ? theme.statusForegroundColor(for: .aqua)
                                : (entry.isHidden ? theme.fgMutedColor : theme.fgOnBgColor)))
                )
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
                .help(entry.name)

            if let gitStatus {
                gitBadge(gitStatus, isSelected: isSelected)
            }

            if FilesClipboard.shared.isCut && FilesClipboard.shared.itemPaths.contains(entry.id) {
                Image(systemName: "scissors")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.statusForegroundColor(for: .orange))
                    .help("Cut — press ⌘V to move, Esc to cancel")
            }

            if entry.isSymlink, !isCompactQuad, let targetDisplay = entry.displaySymlinkTarget() {
                Text("→ \(targetDisplay)\(entry.isBrokenSymlink ? " (broken)" : "")")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.statusForegroundColor(for: entry.isBrokenSymlink ? .red : .aqua))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help("\(entry.name) → \(entry.symlinkTarget ?? targetDisplay)")
            }
        }
    }

    private func gitBadge(_ status: GitFileStatus, isSelected: Bool) -> some View {
        let semantic: DotfilesSemanticColor
        switch status {
        case .modified: semantic = .orange
        case .added: semantic = .green
        case .untracked: semantic = .aqua
        case .renamed: semantic = .blue
        case .deleted, .conflict: semantic = .red
        case .ignored: semantic = .neutral
        }
        return Text(status.badge)
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.statusForegroundColor(for: semantic))
            .padding(.horizontal, 4)
            .padding(.vertical, 0.5)
            .background(
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(isSelected ? theme.accentColor.opacity(0.25) : theme.semanticColor(for: semantic).opacity(0.16))
            )
            .help("Git: \(status.label)")
    }
}

private struct ColumnResizeHandle: View {
    @Bindable var pane: PaneModel
    let columnID: FileColumnID
    let currentWidth: Double
    let theme: DotfilesThemePalette

    var body: some View {
        Rectangle()
            .fill(theme.subtleDividerColor)
            .frame(width: 1, height: 14)
            .overlay {
                Color.clear
                    .frame(width: 7, height: 22)
                    .contentShape(Rectangle())
                    .background(CursorArea(.resizeLeftRight))
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                if pane.resizingColumnID != columnID {
                                    pane.resizingColumnID = columnID
                                    pane.resizingColumnStartWidth = currentWidth
                                }
                                let next = pane.resizingColumnStartWidth + Double(value.translation.width)
                                pane.setColumnWidth(next, for: columnID)
                            }
                            .onEnded { _ in
                                if pane.resizingColumnID == columnID {
                                    pane.resizingColumnID = nil
                                }
                            }
                    )
            }
    }
}
