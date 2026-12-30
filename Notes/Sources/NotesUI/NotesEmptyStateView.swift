import NotesCore
import SwiftUI

public struct NotesEmptyStateView: View {
    @Bindable var store: NotesWorkspaceStore
    let theme: NotesThemePalette

    public init(store: NotesWorkspaceStore, theme: NotesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 22) {
                    headerIllustration

                    VStack(spacing: 8) {
                        Text(store.books.isEmpty ? "Welcome to Notes" : "Select or create a page")
                            .font(.system(size: 26, weight: .semibold, design: .serif))
                            .foregroundStyle(theme.fgOnBgColor)
                            .multilineTextAlignment(.center)

                        Text(
                            store.books.isEmpty
                                ? "Your local library lives in ~/Notes as Books → Chapters → Pages.\nWrite cleanly without raw Markdown, and sketch diagrams inline."
                                : "Pick a page from the sidebar, open Spotlight search with ⌘P, or start writing right away."
                        )
                        .font(.system(size: 13))
                        .foregroundStyle(theme.fgMutedColor)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .frame(maxWidth: 420)
                    }

                    actionButtons

                    if !store.books.isEmpty && !store.recentEntries.isEmpty {
                        recentJumpList
                            .padding(.top, 8)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 36)
                .frame(maxWidth: 520)
                .frame(minWidth: geo.size.width, minHeight: geo.size.height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bgColor)
    }

    @ViewBuilder
    private var headerIllustration: some View {
        if store.books.isEmpty {
            HStack(spacing: -4) {
                NotesBookSpineIcon(bookName: "alpha", theme: theme, scale: 1.75)
                    .rotationEffect(.degrees(-8))
                    .offset(y: 3)
                NotesBookSpineIcon(bookName: "beta", theme: theme, scale: 1.95)
                    .zIndex(2)
                NotesBookSpineIcon(bookName: "gamma", theme: theme, scale: 1.75)
                    .rotationEffect(.degrees(8))
                    .offset(y: 3)
            }
            .padding(.bottom, 2)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.sheetRadius, style: .continuous)
                    .fill(theme.surfaceRaisedColor)
                    .frame(width: 56, height: 56)
                    .overlay(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.sheetRadius, style: .continuous)
                            .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                            .allowsHitTesting(false)
                    )
                Image(systemName: "doc.richtext")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(theme.accentForegroundColor)
            }
        }
    }

    private var actionButtons: some View {
        DotfilesFlowLayout(spacing: 10, lineSpacing: 8, alignment: .center) {
            if store.books.isEmpty {
                Button {
                    store.createStarterBook()
                } label: {
                    Label("Create Starter Book", systemImage: "sparkles")
                }
                .buttonStyle(SuiteButtonStyle(.primary, theme: theme))

                Button {
                    store.promptNewBook()
                } label: {
                    Label("New Empty Book", systemImage: "plus")
                }
                .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
            } else {
                Button {
                    store.createPageInActiveContext()
                } label: {
                    Label("New Page", systemImage: "square.and.pencil")
                }
                .buttonStyle(SuiteButtonStyle(.primary, theme: theme))

                Button {
                    store.openDailyNote()
                } label: {
                    Label("Daily Note", systemImage: "calendar")
                }
                .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))

                Button {
                    store.focusQuickSearch()
                } label: {
                    Label("Search Notes", systemImage: "magnifyingglass")
                }
                .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))

                Button {
                    store.createDiagramInActiveContext()
                } label: {
                    Label("New Diagram", systemImage: "point.3.connected.trianglepath.dotted")
                }
                .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
            }
        }
    }

    private var recentJumpList: some View {
        VStack(alignment: .leading, spacing: 6) {
            DotfilesSectionHeader("Recently opened", style: .sidebar, theme: theme)
                .padding(.horizontal, 8)

            VStack(spacing: 2) {
                ForEach(Array(store.recentEntries.prefix(4))) { entry in
                    let loc = NotesQuickSearchSupport.locateBookAndChapter(for: entry.url, in: store.books)
                    Button {
                        store.selectEntry(entry)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: entry.isStandaloneDiagram ? "point.3.connected.trianglepath.dotted" : "clock")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(
                                    entry.isStandaloneDiagram
                                        ? theme.statusForegroundColor(for: .aqua)
                                        : theme.fgMutedColor
                                )
                                .frame(width: 16)

                            Text(NotesQuickSearchSupport.displayTitle(entry.title))
                                .font(DotfilesTypography.bodyMedium)
                                .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            Spacer(minLength: 8)

                            if let loc {
                                Text("\(loc.book.name) / \(loc.chapter.name)")
                                    .font(DotfilesTypography.secondary)
                                    .foregroundStyle(theme.fgSubtleColor)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(
                        DotfilesPlainFocusButtonStyle(
                            theme: theme,
                            cornerRadius: DotfilesDesignTokens.tileRadius,
                            hoverTint: theme.cardRowHoverColor
                        )
                    )
                }
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(theme.surfaceRaisedColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                    .allowsHitTesting(false)
            )
        }
        .frame(maxWidth: 420)
    }
}
