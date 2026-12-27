import SwiftUI

public struct NotesEmptyStateView: View {
    @Bindable var store: NotesWorkspaceStore
    let theme: NotesThemePalette

    public init(store: NotesWorkspaceStore, theme: NotesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(theme.bg1Color)
                    .frame(width: 64, height: 64)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                    )
                Image(systemName: store.books.isEmpty ? "books.vertical" : "doc.richtext")
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(theme.accentForegroundColor)
            }

            VStack(spacing: 6) {
                Text(store.books.isEmpty ? "Welcome to Notes" : "Select or Create a Page")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(theme.fgOnBgColor)
                Text(
                    store.books.isEmpty
                        ? "Your local library lives in ~/Notes as Books → Chapters → Pages.\nWrite cleanly without raw Markdown, and sketch diagrams inline."
                        : "Pick a page from the sidebar, search with ⌘P, or start something new."
                )
                .font(.system(size: 13))
                .foregroundStyle(theme.fgMutedColor)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            }

            HStack(spacing: 10) {
                if store.books.isEmpty {
                    Button {
                        store.createStarterBook()
                    } label: {
                        Label("Create Starter Book", systemImage: "sparkles")
                            .font(.system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                    .fill(theme.accentColor)
                            )
                            .foregroundStyle(theme.onAccentColor)
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.promptNewBook()
                    } label: {
                        Label("New Empty Book", systemImage: "plus")
                            .font(.system(size: 12.5, weight: .medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                    .fill(theme.bg1Color)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                            )
                            .foregroundStyle(theme.fgOnBg1Color)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        store.createPageInActiveContext()
                    } label: {
                        Label("New Page", systemImage: "square.and.pencil")
                            .font(.system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                    .fill(theme.accentColor)
                            )
                            .foregroundStyle(theme.onAccentColor)
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.createDiagramInActiveContext()
                    } label: {
                        Label("New Diagram", systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 12.5, weight: .medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                    .fill(theme.bg1Color)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                            )
                            .foregroundStyle(theme.fgOnBg1Color)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bgColor)
    }
}
