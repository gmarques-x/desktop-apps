import NotesCore
import SwiftUI

public struct NotesRootView: View {
    @Bindable var store: NotesWorkspaceStore
    @Bindable var themeMonitor: NotesThemeMonitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(store: NotesWorkspaceStore, themeMonitor: NotesThemeMonitor) {
        self.store = store
        self.themeMonitor = themeMonitor
    }

    public var body: some View {
        let theme = themeMonitor.palette

        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                NotesTopBarView(store: store, theme: theme)

                HStack(spacing: 0) {
                    if store.sidebarVisible {
                        NotesSidebarView(store: store, theme: theme)
                            .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                    }

                    mainContent(theme: theme)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.bgColor)
                }
                .animation(
                    DotfilesMotion.animation(.easeInOut(duration: 0.16), reduceMotion: reduceMotion),
                    value: store.sidebarVisible
                )
            }

            // Quick Search results popover anchored beneath center of top bar
            if store.isSearchPopoverOpen && !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack {
                    NotesSearchPopoverView(store: store, theme: theme)
                        .padding(.top, DotfilesDesignTokens.toolbarHeight + 4)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }

            // Inline create / rename sheet overlay
            if store.inlinePrompt != nil {
                inlinePromptModal(theme: theme)
            }

            // Move-to picker overlay
            if let moveItem = store.pendingMove {
                moveModal(item: moveItem, theme: theme)
            }

            // Toast notification (matching CommandCenterRootView)
            if let toast = store.toastMessage {
                let dotColor = theme.statusForegroundColor(for: store.toastIsWarning ? .orange : .green)
                HStack(spacing: 8) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(toast)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.bg1Color.opacity(reduceTransparency ? 1.0 : 0.96))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                )
                .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.30, lightOpacity: 0.14), radius: 12, y: 4)
                .padding(.bottom, 16)
                .allowsHitTesting(false)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.standardDuration), reduceMotion: reduceMotion),
            value: store.toastMessage
        )
        .background(theme.bgDimColor)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgOnBgColor)
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 780, minHeight: 500)
        .alert(
            "Error",
            isPresented: Binding(
                get: { store.alertErrorMessage != nil },
                set: { if !$0 { store.alertErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { store.alertErrorMessage = nil }
        } message: {
            Text(store.alertErrorMessage ?? "")
        }
        .confirmationDialog(
            deleteDialogTitle,
            isPresented: Binding(
                get: { store.pendingDelete != nil },
                set: { if !$0 { store.pendingDelete = nil } }
            ),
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

    @ViewBuilder
    private func mainContent(theme: NotesThemePalette) -> some View {
        switch store.activeMode {
        case .empty:
            NotesEmptyStateView(store: store, theme: theme)
        case .page:
            // Replaced with PageEditorView in Task 6
            VStack(spacing: 8) {
                Text(store.activeDocument?.title ?? "Page")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(theme.fgOnBgColor)
                Text("Editor canvas")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.fgMutedColor)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .maximizedDiagram(_, title, returnURL):
            // Replaced with DiagramMaximizedView in Task 7
            VStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                if returnURL != nil {
                    Button("Back to Page") { store.exitMaximizedDiagram() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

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
                return "Removes this page and \(pending.exclusiveAssetCount) exclusive diagram(s). \(pending.sharedAssetCount) shared diagram(s) will be kept."
            } else if pending.exclusiveAssetCount > 0 {
                return "Removes this page and its \(pending.exclusiveAssetCount) embedded diagram(s)."
            } else if pending.sharedAssetCount > 0 {
                return "Removes this page. \(pending.sharedAssetCount) shared diagram(s) referenced by other pages will be kept."
            }
            return "This permanently deletes the page from disk."
        case .standaloneDiagram:
            return "This permanently deletes the diagram file from disk."
        }
    }

    private func inlinePromptModal(theme: NotesThemePalette) -> some View {
        let promptBinding = Binding<String>(
            get: { store.inlinePrompt?.text ?? "" },
            set: { store.inlinePrompt?.text = $0 }
        )
        return ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { store.inlinePrompt = nil }

            VStack(alignment: .leading, spacing: 14) {
                Text(store.inlinePrompt?.title ?? "")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.fgOnBg1Color)

                TextField(store.inlinePrompt?.placeholder ?? "", text: promptBinding)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        store.submitInlinePrompt()
                    }

                HStack {
                    Spacer()
                    Button("Cancel") {
                        store.inlinePrompt = nil
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.fgMutedColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)

                    Button(store.inlinePrompt?.confirmLabel ?? "Confirm") {
                        store.submitInlinePrompt()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.onAccentColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                            .fill(theme.accentColor)
                    )
                    .disabled((store.inlinePrompt?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ?? true)
                }
            }
            .padding(18)
            .frame(width: 340)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(theme.bg1Color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )
            .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.4, lightOpacity: 0.18), radius: 22, y: 8)
        }
    }

    private func moveModal(item: NotesPendingMove, theme: NotesThemePalette) -> some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { store.pendingMove = nil }

            VStack(alignment: .leading, spacing: 12) {
                Text("Move “\(item.title)” to…")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.fgOnBg1Color)

                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if item.kind == .chapter {
                            ForEach(store.books) { book in
                                let isCurrent = book.url == item.url.deletingLastPathComponent()
                                Button {
                                    store.pendingMove = nil
                                    store.moveEntry(url: item.url, toParent: book.url)
                                } label: {
                                    HStack {
                                        Image(systemName: book.icon ?? "book.closed")
                                            .foregroundStyle(theme.statusForegroundColor(for: .green))
                                        Text(book.name)
                                            .foregroundStyle(isCurrent ? theme.fgSubtleColor : theme.fgOnBg1Color)
                                        Spacer()
                                        if isCurrent {
                                            Text("Current").font(.system(size: 10.5)).foregroundStyle(theme.fgSubtleColor)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(isCurrent)
                            }
                        } else {
                            ForEach(store.books) { book in
                                Text(book.name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(theme.fgSubtleColor)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 6)
                                ForEach(book.chapters) { chapter in
                                    let isCurrent = chapter.url == item.url.deletingLastPathComponent()
                                    Button {
                                        store.pendingMove = nil
                                        store.moveEntry(url: item.url, toParent: chapter.url)
                                    } label: {
                                        HStack {
                                            Image(systemName: chapter.icon ?? "folder")
                                                .foregroundStyle(theme.statusForegroundColor(for: .blue))
                                            Text(chapter.name)
                                                .foregroundStyle(isCurrent ? theme.fgSubtleColor : theme.fgOnBg1Color)
                                            Spacer()
                                            if isCurrent {
                                                Text("Current").font(.system(size: 10.5)).foregroundStyle(theme.fgSubtleColor)
                                            }
                                        }
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 5)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(isCurrent)
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 240)

                HStack {
                    Spacer()
                    Button("Cancel") { store.pendingMove = nil }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                }
            }
            .padding(18)
            .frame(width: 340)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(theme.bg1Color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )
            .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.4, lightOpacity: 0.18), radius: 22, y: 8)
        }
    }
}
