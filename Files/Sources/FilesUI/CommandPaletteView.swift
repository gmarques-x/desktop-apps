import AppKit
import FilesCore
import SwiftUI

/// ⌘P Command Palette overlay searching folders, favorites, recent locations, open tabs,
/// workspaces, saved searches, and file actions with full keyboard navigation.
public struct CommandPaletteOverlayView: View {
    @Bindable var store: WorkspaceStore
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: WorkspaceStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    private var palette: CommandPaletteModel { store.commandPalette }

    public var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture {
                    palette.close()
                }

            VStack(spacing: 0) {
                // Search input
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.accentForegroundColor)

                    CommandPaletteTextField(
                        text: Binding(
                            get: { palette.query },
                            set: { palette.query = $0 }
                        ),
                        theme: theme,
                        onMoveUp: { palette.moveSelection(delta: -1) },
                        onMoveDown: { palette.moveSelection(delta: 1) },
                        onSubmit: {
                            if let item = palette.selectedItem {
                                store.executeCommandPaletteItem(item)
                            }
                        },
                        onCancel: { palette.close() }
                    )
                    .frame(height: 24)

                    Text("ESC")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(theme.fgMutedColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(theme.bg2Color))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(theme.bgDimColor)
                .overlay(alignment: .bottom) {
                    DotfilesDivider(theme: theme)
                }

                // Results list
                if palette.filteredItems.isEmpty {
                    VStack(spacing: 6) {
                        Text("No matching folders, tabs, or actions")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.fgMutedColor)
                    }
                    .frame(maxWidth: .infinity, minHeight: 90)
                    .background(theme.bgColor)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 2) {
                                ForEach(Array(palette.filteredItems.enumerated()), id: \.element.id) { index, item in
                                    paletteRow(item: item, index: index, isSelected: index == palette.selectedIndex)
                                        .id(item.id)
                                }
                            }
                            .padding(6)
                        }
                        .frame(maxHeight: 340)
                        .background(theme.bgColor)
                        .onChange(of: palette.selectedIndex) { _, newIdx in
                            if palette.filteredItems.indices.contains(newIdx) {
                                proxy.scrollTo(palette.filteredItems[newIdx].id)
                            }
                        }
                    }
                }
            }
            .frame(width: 540)
            .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.accentColor.opacity(0.45), lineWidth: 1)
            )
            .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.45, lightOpacity: 0.22), radius: 22, y: 10)
            .padding(.top, 56)
        }
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
    }

    private func paletteRow(item: CommandPaletteItem, index: Int, isSelected: Bool) -> some View {
        Button {
            store.executeCommandPaletteItem(item)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: item.symbolName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.accentForegroundColor)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgOnBgColor)
                        .lineLimit(1)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(isSelected ? theme.fgOnSelectionColor.opacity(0.85) : theme.fgMutedColor)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 8)

                Text(item.category.rawValue)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(isSelected ? theme.accentColor.opacity(0.32) : theme.bg2Color.opacity(0.7))
                    )

                if let shortcut = item.shortcutHint {
                    Text(shortcut)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                        .frame(minWidth: 38, alignment: .trailing)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .fill(isSelected ? theme.selectionBgColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                palette.selectedIndex = index
            }
        }
        .accessibilityLabel("\(item.category.rawValue): \(item.title)")
    }
}

private struct CommandPaletteTextField: NSViewRepresentable {
    @Binding var text: String
    let theme: DotfilesThemePalette
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        field.textColor = theme.nsFgOnBgDimColor
        field.placeholderAttributedString = NSAttributedString(
            string: "Jump to folder, favorite, recent, open tab, or run action…",
            attributes: [
                .foregroundColor: theme.nsFgMutedColor,
                .font: NSFont.systemFont(ofSize: 13, weight: .regular)
            ]
        )
        field.stringValue = text
        field.delegate = context.coordinator
        DispatchQueue.main.async { [weak field] in
            guard let field, let window = field.window else { return }
            window.makeFirstResponder(field)
        }
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.textColor = theme.nsFgOnBgDimColor
        if nsView.stringValue != text && nsView.currentEditor() == nil {
            nsView.stringValue = text
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CommandPaletteTextField
        init(parent: CommandPaletteTextField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.moveUp(_:)) {
                parent.onMoveUp()
                return true
            }
            if commandSelector == #selector(NSResponder.moveDown(_:)) {
                parent.onMoveDown()
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onCancel()
                return true
            }
            return false
        }
    }
}
