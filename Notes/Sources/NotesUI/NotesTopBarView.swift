import NotesCore
import SwiftUI

public struct NotesTopBarView: View {
    @Bindable var store: NotesWorkspaceStore
    let theme: NotesThemePalette

    public init(store: NotesWorkspaceStore, theme: NotesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        DotfilesTopBar(theme: theme) {
            HStack(spacing: 8) {
                DotfilesIconButton(
                    systemName: "sidebar.left",
                    tooltip: "Toggle Sidebar (⌥⌘S)",
                    accessibilityLabel: "Toggle Sidebar",
                    isActive: store.sidebarVisible,
                    size: .toolbar,
                    iconSize: 12,
                    surface: .bgDim,
                    theme: theme
                ) {
                    store.toggleSidebar()
                }

                if let crumb = store.activeBreadcrumb {
                    HStack(spacing: 5) {
                        Text(crumb.bookName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.fgMutedColor)
                            .lineLimit(1)
                        if let chapter = crumb.chapterName {
                            Text("/")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.fgSubtleColor)
                            Text(chapter)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(theme.fgMutedColor)
                                .lineLimit(1)
                        }
                        if let title = crumb.itemTitle {
                            Text("/")
                                .font(.system(size: 11.5))
                                .foregroundStyle(theme.fgSubtleColor)
                            Text(title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(theme.fgOnBgDimColor)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        if store.isPageDirty {
                            Circle()
                                .fill(theme.statusForegroundColor(for: .orange))
                                .frame(width: 6, height: 6)
                                .accessibilityLabel("Saving changes")
                        }
                    }
                    .padding(.horizontal, 4)
                    .allowsHitTesting(false)
                } else {
                    Text("Notes")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgDimColor)
                        .padding(.horizontal, 4)
                        .allowsHitTesting(false)
                }
            }
        } center: {
            DotfilesSearchContainer(
                text: Binding(
                    get: { store.searchQuery },
                    set: { value in
                        store.searchQuery = value
                        store.isSearchPopoverOpen = !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    }
                ),
                placeholder: "Search notes",
                theme: theme,
                focusTrigger: store.searchFocusTrigger,
                onSubmit: {
                    if let first = store.searchResults.first,
                       let entry = findEntry(url: first.url) {
                        store.selectEntry(entry)
                    }
                },
                onCancel: {
                    store.searchQuery = ""
                    store.isSearchPopoverOpen = false
                }
            )
            .frame(minWidth: 160, idealWidth: 230, maxWidth: 280)
        } trailing: {
            HStack(spacing: 4) {
                DotfilesIconButton(
                    systemName: "square.and.pencil",
                    tooltip: "New Page (⌘N)",
                    accessibilityLabel: "New Page",
                    size: .toolbar,
                    iconSize: 12,
                    surface: .bg1,
                    theme: theme
                ) {
                    store.createPageInActiveContext()
                }

                DotfilesIconButton(
                    systemName: "point.3.connected.trianglepath.dotted",
                    tooltip: "New Diagram",
                    accessibilityLabel: "New Diagram",
                    size: .toolbar,
                    iconSize: 12,
                    surface: .bg1,
                    theme: theme
                ) {
                    store.createDiagramInActiveContext()
                }

                DotfilesDivider(theme: theme, axis: .vertical)
                    .frame(height: 14)
                    .padding(.horizontal, 3)

                let isMaximizedDiagram: Bool = {
                    if case .maximizedDiagram = store.activeMode { return true }
                    return false
                }()

                DotfilesIconButton(
                    systemName: store.focusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                    tooltip: isMaximizedDiagram ? "Exit Diagram (⇧⌘M)" : "Focus Mode (⇧⌘F)",
                    accessibilityLabel: isMaximizedDiagram ? "Exit Diagram" : "Focus Mode",
                    isActive: store.focusMode || isMaximizedDiagram,
                    size: .toolbar,
                    iconSize: 11.5,
                    surface: .bg1,
                    theme: theme
                ) {
                    if isMaximizedDiagram {
                        store.exitMaximizedDiagram()
                    } else {
                        store.toggleFocusMode()
                    }
                }
            }
        }
    }

    private func findEntry(url: URL) -> NotesPageEntry? {
        for book in store.books {
            for chapter in book.chapters {
                if let match = chapter.items.first(where: { $0.url == url }) {
                    return match
                }
            }
        }
        return nil
    }
}
