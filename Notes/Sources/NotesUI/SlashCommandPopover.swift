import NotesCore
import SwiftUI

public struct SlashCommandItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let keywords: [String]
    public let semantic: DotfilesSemanticColor

    public static let all: [SlashCommandItem] = [
        SlashCommandItem(id: "paragraph", title: "Text", subtitle: "Plain paragraph", systemImage: "text.alignleft", keywords: ["text", "paragraph", "plain"], semantic: .neutral),
        SlashCommandItem(id: "h1", title: "Heading 1", subtitle: "Large section heading", systemImage: "textformat.size.larger", keywords: ["h1", "heading", "title"], semantic: .purple),
        SlashCommandItem(id: "h2", title: "Heading 2", subtitle: "Medium section heading", systemImage: "textformat.size", keywords: ["h2", "heading", "subtitle"], semantic: .purple),
        SlashCommandItem(id: "h3", title: "Heading 3", subtitle: "Compact heading", systemImage: "textformat.size.smaller", keywords: ["h3", "heading"], semantic: .purple),
        SlashCommandItem(id: "h4", title: "Heading 4", subtitle: "Sub-section heading", systemImage: "textformat", keywords: ["h4", "heading", "subheading"], semantic: .purple),
        SlashCommandItem(id: "bullet", title: "Bullet List", subtitle: "Simple unordered list", systemImage: "list.bullet", keywords: ["bullet", "list", "unordered"], semantic: .blue),
        SlashCommandItem(id: "numbered", title: "Numbered List", subtitle: "Ordered numbered list", systemImage: "list.number", keywords: ["number", "ordered", "list"], semantic: .blue),
        SlashCommandItem(id: "checklist", title: "Checklist", subtitle: "Interactive to-do item", systemImage: "checklist", keywords: ["todo", "task", "check", "list"], semantic: .green),
        SlashCommandItem(id: "quote", title: "Quote", subtitle: "Editorial quotation", systemImage: "text.quote", keywords: ["quote", "blockquote"], semantic: .yellow),
        SlashCommandItem(id: "callout", title: "Callout", subtitle: "Info / tip note card", systemImage: "info.circle", keywords: ["callout", "note", "tip", "warning"], semantic: .aqua),
        SlashCommandItem(id: "toggle", title: "Toggle", subtitle: "Collapsible disclosure section", systemImage: "chevron.right.square", keywords: ["toggle", "collapse", "details", "accordion", "fold"], semantic: .purple),
        SlashCommandItem(id: "code", title: "Code Block", subtitle: "Monospace code snippet", systemImage: "chevron.left.forwardslash.chevron.right", keywords: ["code", "snippet", "fence"], semantic: .orange),
        SlashCommandItem(id: "table", title: "Table", subtitle: "Sortable, filterable data table", systemImage: "tablecells", keywords: ["table", "sort", "filter", "grid", "spreadsheet"], semantic: .blue),
        SlashCommandItem(id: "divider", title: "Divider", subtitle: "Horizontal rule", systemImage: "minus", keywords: ["divider", "line", "rule", "hr"], semantic: .neutral),
        SlashCommandItem(id: "image", title: "Image", subtitle: "Insert image from disk", systemImage: "photo", keywords: ["image", "photo", "picture", "png", "jpg", "screenshot", "img"], semantic: .green),
        SlashCommandItem(id: "diagram", title: "Diagram", subtitle: "Inline shapes & connectors", systemImage: "point.3.connected.trianglepath.dotted", keywords: ["diagram", "chart", "flow", "draw", "shapes"], semantic: .aqua)
    ]

    public static func filtered(query: String) -> [SlashCommandItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return all }
        return all.filter { item in
            item.title.lowercased().contains(trimmed)
                || item.subtitle.lowercased().contains(trimmed)
                || item.keywords.contains(where: { $0.contains(trimmed) })
        }
    }
}

public struct SlashCommandPopover: View {
    public let query: String
    public let selectedIndex: Int
    public let theme: NotesThemePalette
    public let onSelect: (SlashCommandItem) -> Void

    public init(
        query: String,
        selectedIndex: Int,
        theme: NotesThemePalette,
        onSelect: @escaping (SlashCommandItem) -> Void
    ) {
        self.query = query
        self.selectedIndex = selectedIndex
        self.theme = theme
        self.onSelect = onSelect
    }

    public var body: some View {
        let items = SlashCommandItem.filtered(query: query)
        let clampedSelected = items.isEmpty ? 0 : min(max(0, selectedIndex), items.count - 1)

        VStack(alignment: .leading, spacing: 2) {
            if items.isEmpty {
                Text("No matching blocks")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.fgMutedColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            } else {
                HStack {
                    Text("INSERT BLOCK")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.55)
                        .foregroundStyle(theme.fgSubtleColor)
                    Spacer()
                    Text("↑↓ · ↩")
                        .font(.system(size: 10, weight: .medium).monospaced())
                        .foregroundStyle(theme.fgSubtleColor)
                }
                .padding(.horizontal, 10)
                .padding(.top, 7)
                .padding(.bottom, 3)

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                let isSelected = (idx == clampedSelected)
                                Button {
                                    onSelect(item)
                                } label: {
                                    HStack(spacing: 10) {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(isSelected ? theme.accentColor.opacity(0.18) : theme.bg2Color)
                                            .frame(width: 28, height: 28)
                                            .overlay(
                                                Image(systemName: item.systemImage)
                                                    .font(.system(size: 12.5, weight: .medium))
                                                    .foregroundStyle(
                                                        isSelected
                                                            ? theme.accentForegroundColor
                                                            : theme.statusForegroundColor(for: item.semantic)
                                                    )
                                            )
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(item.title)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(
                                                    isSelected ? theme.fgOnSelectionColor : theme.fgOnBg1Color
                                                )
                                            Text(item.subtitle)
                                                .font(.system(size: 11))
                                                .foregroundStyle(
                                                    isSelected
                                                        ? theme.fgOnSelectionColor.opacity(0.82)
                                                        : theme.fgMutedColor
                                                )
                                        }
                                        Spacer(minLength: 6)
                                        if isSelected {
                                            Image(systemName: "return")
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(theme.accentForegroundColor)
                                                .accessibilityHidden(true)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                            .fill(isSelected ? theme.selectionBgColor : .clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(
                                    DotfilesPlainFocusButtonStyle(
                                        theme: theme,
                                        cornerRadius: DotfilesDesignTokens.controlRadius,
                                        hoverTint: theme.cardRowHoverColor
                                    )
                                )
                                .accessibilityLabel("\(item.title), \(item.subtitle)")
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                                .id(item.id)
                            }
                        }
                        .padding(.horizontal, 5)
                        .padding(.bottom, 6)
                    }
                    .frame(maxHeight: 286)
                    .onChange(of: clampedSelected) { _, newIdx in
                        if items.indices.contains(newIdx) {
                            withAnimation(.easeOut(duration: 0.1)) {
                                proxy.scrollTo(items[newIdx].id, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: 284)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius + 2, style: .continuous)
                .fill(theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius + 2, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
        .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.36, lightOpacity: 0.16), radius: 18, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Insert block menu")
    }
}
