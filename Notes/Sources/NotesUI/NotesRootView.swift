import NotesCore
import SwiftUI

public struct NotesRootView: View {
    @Bindable var store: NotesWorkspaceStore
    @Bindable var themeMonitor: NotesThemeMonitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @NotesViewState private var narrowDrawerOpen: Bool = false
    @NotesViewState private var lastObservedNarrow: Bool = false
    @StateObject private var headerSearchController = NotesHeaderSearchController()
    @FocusState private var inlinePromptFocused: Bool

    public init(store: NotesWorkspaceStore, themeMonitor: NotesThemeMonitor) {
        self.store = store
        self.themeMonitor = themeMonitor
    }

    private struct SidebarToggleObservation: Equatable {
        let sidebarVisible: Bool
        let focusMode: Bool
    }

    private var isMaximizedDiagram: Bool {
        if case .maximizedDiagram = store.activeMode { return true }
        return false
    }

    public var body: some View {
        let theme: NotesThemePalette = themeMonitor.palette

        rootWorkspace(theme: theme)
            .onChange(
                of: SidebarToggleObservation(
                    sidebarVisible: store.sidebarVisible,
                    focusMode: store.focusMode
                )
            ) { old, new in
                handleSidebarToggleChange(old: old, new: new)
            }
            .onChange(of: store.inlinePrompt != nil) { _, open in
                if open {
                    Task { @MainActor in
                        inlinePromptFocused = true
                    }
                }
            }
            .animation(
                DotfilesMotion.animation(
                    .easeOut(duration: DotfilesMotion.standardDuration),
                    reduceMotion: reduceMotion
                ),
                value: store.toastMessage
            )
            .animation(
                DotfilesMotion.animation(
                    .easeOut(duration: DotfilesMotion.quickDuration),
                    reduceMotion: reduceMotion
                ),
                value: store.isSearchPopoverOpen
            )
            .animation(
                DotfilesMotion.animation(.easeInOut(duration: 0.16), reduceMotion: reduceMotion),
                value: store.focusMode
            )
            .background(theme.bgColor)
            .environment(\.dotfilesTheme, theme)
            .preferredColorScheme(theme.colorScheme)
            .tint(theme.accentColor)
            .foregroundStyle(theme.fgOnBgColor)
            .ignoresSafeArea(.container, edges: .top)
            .frame(
                minWidth: NotesChromeMetrics.minWindowWidth,
                minHeight: NotesChromeMetrics.minWindowHeight
            )
            .onKeyPress(.escape) {
                handleEscapeKey()
            }
            .sheet(isPresented: $store.historyVisible) {
                NotesHistoryView(store: store)
                    .environment(\.dotfilesTheme, theme)
            }
            .alert("Error", isPresented: errorAlertBinding) {
                Button("OK", role: .cancel) { store.alertErrorMessage = nil }
            } message: {
                Text(store.alertErrorMessage ?? "")
            }
            .confirmationDialog(
                deleteDialogTitle,
                isPresented: pendingDeleteBinding,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    store.confirmPendingDelete()
                }
                Button("Cancel", role: .cancel) {
                    store.pendingDelete = nil
                }
            } message: {
                Text(deleteDialogMessage)
            }
    }

    // MARK: - Root Workspace & Responsive Layout

    private var errorAlertBinding: Binding<Bool> {
        Binding(
            get: { store.alertErrorMessage != nil },
            set: { if !$0 { store.alertErrorMessage = nil } }
        )
    }

    private var pendingDeleteBinding: Binding<Bool> {
        Binding(
            get: { store.pendingDelete != nil },
            set: { if !$0 { store.pendingDelete = nil } }
        )
    }

    private func handleSidebarToggleChange(
        old: SidebarToggleObservation,
        new: SidebarToggleObservation
    ) {
        if new.focusMode {
            narrowDrawerOpen = false
        } else if lastObservedNarrow && !old.focusMode && old.sidebarVisible != new.sidebarVisible {
            toggleNarrowDrawer()
        }
    }

    private func toggleNarrowDrawer() {
        DotfilesMotion.withReducedMotion(
            reduceMotion,
            animation: .easeInOut(duration: 0.16)
        ) {
            narrowDrawerOpen.toggle()
        }
    }

    private func closeNarrowDrawer() {
        DotfilesMotion.withReducedMotion(
            reduceMotion,
            animation: .easeInOut(duration: 0.16)
        ) {
            narrowDrawerOpen = false
        }
    }

    private func rootWorkspace(theme: NotesThemePalette) -> some View {
        GeometryReader { geo in
            let totalWidth: CGFloat = geo.size.width
            let isNarrow: Bool = totalWidth <= NotesChromeMetrics.narrowBreakpoint
            let maxSidebarWidth: CGFloat = NotesChromeMetrics.maxDockedSidebarWidth(forTotalWindowWidth: totalWidth)
            let dockedSidebarWidth: CGFloat = NotesChromeMetrics.clampedSidebarWidth(
                store.sidebarWidth,
                maxAvailableWidth: maxSidebarWidth
            )
            let paperWidth: CGFloat = (!store.focusMode && !isNarrow && store.sidebarVisible)
                ? max(0, totalWidth - dockedSidebarWidth)
                : totalWidth
            let inFocusChrome: Bool = store.focusMode && !isMaximizedDiagram
            let useInlineHeaderSearch: Bool = !inFocusChrome && paperWidth >= NotesTopBarView.inlineSearchMinWidth
            let sidebarLeadingOffset: CGFloat = (!inFocusChrome && !isNarrow && store.sidebarVisible)
                ? dockedSidebarWidth
                : 0
            let toastTransition: AnyTransition = reduceMotion
                ? .opacity
                : .opacity.combined(with: .move(edge: .bottom))

            ZStack(alignment: .bottom) {
                responsiveLayout(
                    theme: theme,
                    totalWidth: totalWidth,
                    isNarrow: isNarrow,
                    dockedSidebarWidth: dockedSidebarWidth,
                    maxSidebarWidth: maxSidebarWidth,
                    paperWidth: paperWidth,
                    inFocusChrome: inFocusChrome
                )

                // Search results: inline dropdown below header when header search is active,
                // or modal Spotlight fallback in focus mode / very narrow widths.
                if store.isSearchPopoverOpen {
                    if useInlineHeaderSearch {
                        headerSearchDropdownOverlay(
                            theme: theme,
                            paperWidth: paperWidth,
                            sidebarLeadingOffset: sidebarLeadingOffset
                        )
                        .zIndex(30)
                        .transition(.opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
                    } else {
                        searchPopoverOverlay(
                            theme: theme,
                            totalWidth: totalWidth,
                            isNarrow: isNarrow
                        )
                        .zIndex(30)
                        .transition(.opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
                    }
                }

                // Inline create / rename modal overlay
                if store.inlinePrompt != nil {
                    inlinePromptModal(theme: theme)
                        .zIndex(40)
                }

                // Move-to picker modal overlay
                if let moveItem = store.pendingMove {
                    moveModal(item: moveItem, theme: theme)
                        .zIndex(40)
                }

                // Toast notification
                if let toast = store.toastMessage {
                    NotesToastBannerView(
                        message: toast,
                        isWarning: store.toastIsWarning,
                        theme: theme,
                        reduceTransparency: reduceTransparency
                    )
                    .zIndex(50)
                    .transition(toastTransition)
                }
            }
            .onChange(of: isNarrow) { _, nowNarrow in
                lastObservedNarrow = nowNarrow
                if nowNarrow {
                    narrowDrawerOpen = false
                }
            }
            .onAppear {
                lastObservedNarrow = isNarrow
            }
        }
    }

    @ViewBuilder
    private func responsiveLayout(
        theme: NotesThemePalette,
        totalWidth: CGFloat,
        isNarrow: Bool,
        dockedSidebarWidth: CGFloat,
        maxSidebarWidth: CGFloat,
        paperWidth: CGFloat,
        inFocusChrome: Bool
    ) -> some View {
        if inFocusChrome {
            focusLayout(theme: theme)
        } else if isNarrow {
            narrowLayout(theme: theme, totalWidth: totalWidth)
        } else {
            desktopLayout(
                theme: theme,
                dockedSidebarWidth: dockedSidebarWidth,
                maxSidebarWidth: maxSidebarWidth,
                paperWidth: paperWidth
            )
        }
    }

    private func focusLayout(theme: NotesThemePalette) -> some View {
        // Focus mode: pure paper canvas + quiet exit overlay only
        ZStack(alignment: .top) {
            mainContent(theme: theme)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.bgColor)

            focusExitOverlay(theme: theme)
        }
        .transition(.opacity)
    }

    private func narrowLayout(theme: NotesThemePalette, totalWidth: CGFloat) -> some View {
        let drawerWidth: CGFloat = min(256, max(204, totalWidth * 0.84))
        let drawerTransition: AnyTransition = reduceMotion ? .opacity : .move(edge: .leading)
        let shadowColor: Color = theme.adaptiveShadowColor(darkOpacity: 0.42, lightOpacity: 0.18)

        // Narrow layout: full-width paper with slide-over sidebar drawer
        return ZStack(alignment: .leading) {
            VStack(spacing: 0) {
                NotesTopBarView(
                    store: store,
                    theme: theme,
                    showSidebarControls: true,
                    availableWidth: totalWidth,
                    headerSearchController: headerSearchController,
                    onToggleSidebar: { toggleNarrowDrawer() }
                )

                mainContent(theme: theme)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.bgColor)
            }

            if narrowDrawerOpen {
                theme.adaptiveScrimColor(darkOpacity: 0.36, lightOpacity: 0.16)
                    .ignoresSafeArea()
                    .onTapGesture { closeNarrowDrawer() }
                    .transition(.opacity)

                NotesSidebarView(
                    store: store,
                    theme: theme,
                    width: drawerWidth,
                    onToggleSidebar: { closeNarrowDrawer() },
                    onAfterSelect: { closeNarrowDrawer() }
                )
                .shadow(color: shadowColor, radius: 22, x: 8)
                .transition(drawerTransition)
            }
        }
    }

    private func desktopLayout(
        theme: NotesThemePalette,
        dockedSidebarWidth: CGFloat,
        maxSidebarWidth: CGFloat,
        paperWidth: CGFloat
    ) -> some View {
        let sidebarTransition: AnyTransition = reduceMotion
            ? .opacity
            : .move(edge: .leading).combined(with: .opacity)
        let sidebarAnimation: Animation? = DotfilesMotion.animation(
            .easeInOut(duration: 0.16),
            reduceMotion: reduceMotion
        )

        // Standard desktop layout: full-height sidebar beside full-height paper
        return HStack(spacing: 0) {
            if store.sidebarVisible {
                NotesSidebarView(
                    store: store,
                    theme: theme,
                    width: dockedSidebarWidth,
                    resizable: true,
                    maxResizableWidth: maxSidebarWidth
                )
                .zIndex(5)
                .transition(sidebarTransition)
            }

            VStack(spacing: 0) {
                NotesTopBarView(
                    store: store,
                    theme: theme,
                    showSidebarControls: !store.sidebarVisible,
                    availableWidth: paperWidth,
                    headerSearchController: headerSearchController
                )

                mainContent(theme: theme)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.bgColor)
            }
        }
        .animation(sidebarAnimation, value: store.sidebarVisible)
    }

    private func headerSearchDropdownOverlay(
        theme: NotesThemePalette,
        paperWidth: CGFloat,
        sidebarLeadingOffset: CGFloat
    ) -> some View {
        let dropdownWidth: CGFloat = min(500, max(300, paperWidth - 36))

        return ZStack(alignment: .topLeading) {
            theme.adaptiveScrimColor(darkOpacity: 0.12, lightOpacity: 0.05)
                .contentShape(Rectangle())
                .onTapGesture {
                    dismissSearch()
                }

            HStack(spacing: 0) {
                if sidebarLeadingOffset > 0 {
                    Color.clear
                        .frame(width: sidebarLeadingOffset, height: 1)
                        .allowsHitTesting(false)
                }

                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    NotesSearchPopoverView(
                        store: store,
                        theme: theme,
                        maxWidth: dropdownWidth,
                        presentation: .dropdown,
                        headerController: headerSearchController
                    )
                    Spacer(minLength: 0)
                }
                .frame(width: paperWidth)
            }
            .padding(.top, 6)
        }
        .padding(.top, NotesChromeMetrics.headerHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func searchPopoverOverlay(
        theme: NotesThemePalette,
        totalWidth: CGFloat,
        isNarrow: Bool
    ) -> some View {
        let popoverMaxWidth: CGFloat = min(510, max(280, totalWidth - 28))
        let topPadding: CGFloat = isNarrow ? 30 : 56

        return ZStack(alignment: .top) {
            theme.adaptiveScrimColor(darkOpacity: 0.36, lightOpacity: 0.18)
                .ignoresSafeArea()
                .onTapGesture {
                    dismissSearch()
                }

            NotesSearchPopoverView(
                store: store,
                theme: theme,
                maxWidth: popoverMaxWidth
            )
            .padding(.top, topPadding)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func dismissSearch() {
        store.isSearchPopoverOpen = false
        store.searchQuery = ""
        headerSearchController.resetSelection()
        resignSpotlightSearchFirstResponderIfNeeded()
    }

    // MARK: - Focus Mode Exit Overlay

    private func focusExitOverlay(theme: NotesThemePalette) -> some View {
        ZStack {
            DotfilesWindowDragArea()

            HStack {
                Spacer()
                FocusExitPillButton(theme: theme) {
                    store.toggleFocusMode()
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(height: NotesChromeMetrics.headerHeight)
    }

    // MARK: - Escape Key Routing

    private func handleEscapeKey() -> KeyPress.Result {
        if store.isSearchPopoverOpen {
            dismissSearch()
            return .handled
        }
        if store.inlinePrompt != nil {
            store.inlinePrompt = nil
            return .handled
        }
        if store.pendingMove != nil {
            store.pendingMove = nil
            return .handled
        }
        if narrowDrawerOpen {
            narrowDrawerOpen = false
            return .handled
        }
        if store.focusMode {
            store.toggleFocusMode()
            return .handled
        }
        return .ignored
    }

    // MARK: - Main Content

    @ViewBuilder
    private func mainContent(theme: NotesThemePalette) -> some View {
        switch store.activeMode {
        case .empty:
            NotesEmptyStateView(store: store, theme: theme)
        case .page:
            if let pageURL = store.selectedEntry?.url {
                PageEditorView(store: store, pageURL: pageURL, theme: theme)
            } else {
                NotesEmptyStateView(store: store, theme: theme)
            }
        case let .maximizedDiagram(url, title, returnURL):
            DiagramMaximizedView(
                store: store,
                fileURL: url,
                title: title,
                returnToPageURL: returnURL,
                themeMonitor: themeMonitor
            )
            .id(url)
        }
    }

    // MARK: - Delete Dialog Copy

    private var deleteDialogTitle: String {
        guard let pending = store.pendingDelete else { return "Delete Item?" }
        return "Delete “\(pending.title)”?"
    }

    private var deleteDialogMessage: String {
        guard let pending = store.pendingDelete else { return "" }
        switch pending.kind {
        case .book:
            return "This permanently removes the book and its \(pending.childCount) item(s) from ~/Notes."
        case .chapter:
            return "This permanently removes the chapter and its \(pending.childCount) item(s) from disk."
        case .page:
            if pending.exclusiveAssetCount > 0 && pending.sharedAssetCount > 0 {
                return "Removes this page and \(pending.exclusiveAssetCount) exclusive asset(s) from your library, keeping a local copy in Recently Deleted (up to 30 items). \(pending.sharedAssetCount) shared asset(s) will be kept."
            } else if pending.exclusiveAssetCount > 0 {
                return "Removes this page and its \(pending.exclusiveAssetCount) exclusive asset(s) from your library, keeping a local copy in Recently Deleted (up to 30 items)."
            } else if pending.sharedAssetCount > 0 {
                return "Removes this page from your library, keeping a local copy in Recently Deleted (up to 30 items). \(pending.sharedAssetCount) shared asset(s) referenced by other pages will be kept."
            }
            return "Removes this page from your library and keeps a local copy in Recently Deleted (up to 30 items)."
        case .standaloneDiagram:
            return "Removes this diagram from your library and keeps a local copy in Recently Deleted (up to 30 items)."
        }
    }

    // MARK: - Inline Prompt Modal

    private func inlinePromptModal(theme: NotesThemePalette) -> some View {
        let promptBinding = Binding<String>(
            get: { store.inlinePrompt?.text ?? "" },
            set: { store.inlinePrompt?.text = $0 }
        )
        return ZStack {
            theme.adaptiveScrimColor(darkOpacity: 0.34, lightOpacity: 0.16)
                .ignoresSafeArea()
                .onTapGesture { store.inlinePrompt = nil }

            VStack(alignment: .leading, spacing: 14) {
                Text(store.inlinePrompt?.title ?? "")
                    .font(DotfilesTypography.pageTitle)
                    .foregroundStyle(theme.fgOnSurfaceRaisedColor)

                TextField(store.inlinePrompt?.placeholder ?? "", text: promptBinding)
                    .textFieldStyle(.roundedBorder)
                    .focused($inlinePromptFocused)
                    .onSubmit {
                        store.submitInlinePrompt()
                    }

                HStack(spacing: 8) {
                    Spacer()
                    Button("Cancel") {
                        store.inlinePrompt = nil
                    }
                    .buttonStyle(SuiteButtonStyle(.ghost, theme: theme))

                    Button(store.inlinePrompt?.confirmLabel ?? "Confirm") {
                        store.submitInlinePrompt()
                    }
                    .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                    .disabled((store.inlinePrompt?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ?? true)
                }
            }
            .padding(18)
            .frame(maxWidth: 340)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.sheetRadius, style: .continuous)
                    .fill(theme.surfaceRaisedColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.sheetRadius, style: .continuous)
                    .strokeBorder(theme.strongBorderColor, lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.4, lightOpacity: 0.18), radius: 22, y: 8)
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Move-To Modal

    private func moveModal(item: NotesPendingMove, theme: NotesThemePalette) -> some View {
        ZStack {
            theme.adaptiveScrimColor(darkOpacity: 0.34, lightOpacity: 0.16)
                .ignoresSafeArea()
                .onTapGesture { store.pendingMove = nil }

            VStack(alignment: .leading, spacing: 12) {
                Text("Move “\(NotesQuickSearchSupport.displayTitle(item.title))” to…")
                    .font(DotfilesTypography.pageTitle)
                    .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                    .lineLimit(1)
                    .truncationMode(.tail)

                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if item.kind == .chapter {
                            ForEach(store.books) { book in
                                let isCurrent = book.url == item.url.deletingLastPathComponent()
                                Button {
                                    store.pendingMove = nil
                                    store.moveEntry(url: item.url, toParent: book.url)
                                } label: {
                                    HStack(spacing: 8) {
                                        NotesBookSpineIcon(
                                            bookName: book.name,
                                            customIcon: book.icon,
                                            customColor: book.color,
                                            theme: theme,
                                            scale: 0.9
                                        )
                                        Text(book.name)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(isCurrent ? theme.fgSubtleColor : theme.fgOnBg1Color)
                                        Spacer()
                                        if isCurrent {
                                            Text("Current")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(theme.fgSubtleColor)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(
                                    DotfilesPlainFocusButtonStyle(
                                        theme: theme,
                                        cornerRadius: DotfilesDesignTokens.controlRadius,
                                        hoverTint: isCurrent ? nil : theme.cardRowHoverColor
                                    )
                                )
                                .disabled(isCurrent)
                            }
                        } else {
                            ForEach(store.books) { book in
                                HStack(spacing: 6) {
                                    NotesBookSpineIcon(
                                        bookName: book.name,
                                        customIcon: book.icon,
                                        customColor: book.color,
                                        theme: theme,
                                        scale: 0.82
                                    )
                                    Text(book.name)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(theme.fgMutedColor)
                                }
                                .padding(.horizontal, 10)
                                .padding(.top, 8)
                                .padding(.bottom, 2)

                                ForEach(book.chapters) { chapter in
                                    let isCurrent = chapter.url == item.url.deletingLastPathComponent()
                                    Button {
                                        store.pendingMove = nil
                                        store.moveEntry(url: item.url, toParent: chapter.url)
                                    } label: {
                                        HStack(spacing: 7) {
                                            Image(systemName: chapter.icon ?? "folder")
                                                .font(.system(size: 11.5, weight: .medium))
                                                .foregroundStyle(theme.fgMutedColor)
                                            Text(chapter.name)
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(isCurrent ? theme.fgSubtleColor : theme.fgOnBg1Color)
                                            Spacer()
                                            if isCurrent {
                                                Text("Current")
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(theme.fgSubtleColor)
                                            }
                                        }
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 6)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(
                                        DotfilesPlainFocusButtonStyle(
                                            theme: theme,
                                            cornerRadius: DotfilesDesignTokens.controlRadius,
                                            hoverTint: isCurrent ? nil : theme.cardRowHoverColor
                                        )
                                    )
                                    .disabled(isCurrent)
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 260)

                HStack {
                    Spacer()
                    Button("Cancel") { store.pendingMove = nil }
                        .buttonStyle(SuiteButtonStyle(.ghost, theme: theme))
                }
            }
            .padding(18)
            .frame(maxWidth: 340)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.sheetRadius, style: .continuous)
                    .fill(theme.surfaceRaisedColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.sheetRadius, style: .continuous)
                    .strokeBorder(theme.strongBorderColor, lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.4, lightOpacity: 0.18), radius: 22, y: 8)
            .padding(.horizontal, 16)
        }
    }
}

private struct NotesToastBannerView: View {
    let message: String
    let isWarning: Bool
    let theme: NotesThemePalette
    let reduceTransparency: Bool

    var body: some View {
        let dotColor: Color = theme.statusForegroundColor(for: isWarning ? .orange : .green)
        let backgroundFill: Color = theme.surfaceRaisedColor.opacity(reduceTransparency ? 1.0 : 0.96)
        let shadowColor: Color = theme.adaptiveShadowColor(darkOpacity: 0.30, lightOpacity: 0.14)

        HStack(spacing: 8) {
            Circle()
                .fill(dotColor)
                .frame(width: DotfilesDesignTokens.statusDotSize, height: DotfilesDesignTokens.statusDotSize)
                .accessibilityHidden(true)
            Text(message)
                .font(DotfilesTypography.control)
                .foregroundStyle(theme.fgOnSurfaceRaisedColor)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(backgroundFill)
        )
        .overlay(
            Capsule()
                .strokeBorder(theme.strongBorderColor, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .shadow(color: shadowColor, radius: 12, y: 4)
        .padding(.bottom, 16)
        .allowsHitTesting(false)
    }
}

private struct FocusExitPillButton: View {
    let theme: NotesThemePalette
    let action: () -> Void
    @StateObject private var hoverModel = DotfilesHoverModel()

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 11.5, weight: .medium))
                Text("Exit focus")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(hoverModel.isHovered ? theme.fgOnSurfaceRaisedColor : theme.fgMutedColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .fill(hoverModel.isHovered ? theme.surfaceRaisedColor : theme.bgColor.opacity(0.76))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .strokeBorder(
                        hoverModel.isHovered ? theme.cardBorderColor : Color.clear,
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            )
        }
        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 8))
        .onHover { hoverModel.isHovered = $0 }
        .help("Exit Focus Mode (⇧⌘F or Esc)")
        .accessibilityLabel("Exit focus mode")
    }
}
