import NotesCore
import SwiftUI

public struct DiagramInspectorView: View {
    @Bindable var controller: DiagramEditorController
    let theme: NotesThemePalette
    let onOpenLinkedNote: ((DiagramNode) -> Void)?
    let onRelinkNote: ((DiagramNode) -> Void)?

    public init(
        controller: DiagramEditorController,
        theme: NotesThemePalette,
        onOpenLinkedNote: ((DiagramNode) -> Void)? = nil,
        onRelinkNote: ((DiagramNode) -> Void)? = nil
    ) {
        self.controller = controller
        self.theme = theme
        self.onOpenLinkedNote = onOpenLinkedNote
        self.onRelinkNote = onRelinkNote
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DotfilesSectionHeader("INSPECTOR", theme: theme)

            if let node = controller.selectedNode {
                nodeInspector(node)
            } else if let edge = controller.selectedEdge {
                edgeInspector(edge)
            } else if controller.selectedNodeIDs.count > 1 {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(controller.selectedNodeIDs.count) items selected")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                    Button("Duplicate (⌘D)") { controller.duplicateSelection() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.accentForegroundColor)
                    Button("Delete Selected", role: .destructive) { controller.deleteSelection() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                }
            } else {
                Text("Select a shape or connector to edit its style, colors, and arrows.")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.fgMutedColor)
            }

            Spacer()
        }
        .padding(14)
        .frame(width: DotfilesDesignTokens.sidebarDefaultWidth, alignment: .leading)
        .background(theme.bgDimColor)
        .overlay(alignment: .leading) {
            DotfilesDivider(theme: theme, axis: .vertical)
        }
    }

    @ViewBuilder
    private func nodeInspector(_ node: DiagramNode) -> some View {
        if node.kind == .linkedNote {
            linkedNoteInspector(node)
        } else {
            standardNodeInspector(node)
        }
    }

    @ViewBuilder
    private func linkedNoteInspector(_ node: DiagramNode) -> some View {
        let preview = controller.preview(for: node)
        let isResolved = preview?.status == .resolved

        VStack(alignment: .leading, spacing: 12) {
            section("LINKED NOTE") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: isResolved ? "doc.text.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(isResolved ? theme.accentForegroundColor : theme.statusForegroundColor(for: .orange))
                        Text(preview?.title ?? "Linked Note")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(theme.fgOnBg1Color)
                            .lineLimit(2)
                    }

                    if let loc = preview?.locationSummary {
                        Text(loc)
                            .font(.system(size: 11))
                            .foregroundStyle(theme.fgMutedColor)
                    }

                    if let path = node.linkedNotePath {
                        Text(path)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(theme.fgSubtleColor)
                            .lineLimit(2)
                    }

                    if let preview, preview.status == .resolved, preview.checklistTotal > 0 {
                        Text("Tasks: \(preview.checklistCompleted) of \(preview.checklistTotal) done")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(theme.fgMutedColor)
                    } else if preview?.status == .missing {
                        Text("This note could not be found in the library.")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.statusForegroundColor(for: .orange))
                    } else if preview?.status == .invalidLink {
                        Text("Blocked unsafe path outside library.")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.statusForegroundColor(for: .red))
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(theme.bg1Color)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                )

                HStack(spacing: 6) {
                    if let onOpenLinkedNote, isResolved {
                        Button("Open Page") {
                            onOpenLinkedNote(node)
                        }
                        .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme, fullWidth: true))
                    }
                    if let onRelinkNote {
                        Button("Relink…") {
                            onRelinkNote(node)
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme, fullWidth: !isResolved))
                    }
                }
            }

            section("CARD TITLE OVERRIDE") {
                TextField("Use live note title", text: Binding(
                    get: { node.text },
                    set: { text in controller.updateNode(node.id) { $0.text = text } }
                ))
                .textFieldStyle(.roundedBorder)
            }

            section("ACCENT COLOR") {
                colorSwatches(selected: node.strokeColor) { color in
                    controller.updateNode(node.id) {
                        $0.strokeColor = color
                        $0.fillColor = .surface
                    }
                }
            }

            section("ORDER") {
                HStack(spacing: 8) {
                    Button("Forward") { controller.bringForward() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 5).fill(theme.bg1Color))
                    Button("Back") { controller.sendBackward() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 5).fill(theme.bg1Color))
                }
            }

            DotfilesDivider(theme: theme, subtle: true)
            Button("Duplicate") { controller.duplicateSelection() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.accentForegroundColor)
            Button("Remove Card", role: .destructive) { controller.deleteSelection() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.statusForegroundColor(for: .red))
        }
    }

    @ViewBuilder
    private func standardNodeInspector(_ node: DiagramNode) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            section("SHAPE") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                    ForEach(DiagramNodeKind.shapeCases, id: \.rawValue) { kind in
                        Button {
                            controller.updateNode(node.id) { $0.kind = kind }
                        } label: {
                            Image(systemName: kind.sfSymbol)
                                .font(.system(size: 12))
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(node.kind == kind ? theme.selectionBgColor : theme.bg1Color)
                                )
                                .foregroundStyle(node.kind == kind ? theme.accentForegroundColor : theme.fgMutedColor)
                        }
                        .buttonStyle(.plain)
                        .help(kind.displayName)
                    }
                }
            }

            section("LABEL") {
                TextField("Text", text: Binding(
                    get: { node.text },
                    set: { text in controller.updateNode(node.id) { $0.text = text } }
                ))
                .textFieldStyle(.roundedBorder)
            }

            section("COLOR") {
                colorSwatches(selected: node.strokeColor) { color in
                    controller.updateNode(node.id) {
                        $0.strokeColor = color
                        if $0.kind != .text && $0.kind != .frame { $0.fillColor = color }
                    }
                }
            }

            section("STROKE") {
                Slider(value: Binding(
                    get: { node.strokeWidth },
                    set: { w in controller.updateNode(node.id) { $0.strokeWidth = w } }
                ), in: 1...4, step: 0.5)
            }

            section("ORDER") {
                HStack(spacing: 8) {
                    Button("Forward") { controller.bringForward() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 5).fill(theme.bg1Color))
                    Button("Back") { controller.sendBackward() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 5).fill(theme.bg1Color))
                }
            }

            Divider()
            Button("Duplicate") { controller.duplicateSelection() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.accentForegroundColor)
            Button("Delete", role: .destructive) { controller.deleteSelection() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.statusForegroundColor(for: .red))
        }
    }

    @ViewBuilder
    private func edgeInspector(_ edge: DiagramEdge) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            section("ROUTE STYLE") {
                HStack(spacing: 4) {
                    ForEach(DiagramEdgeStyle.allCases, id: \.rawValue) { style in
                        Button(style.displayName) {
                            controller.updateEdge(edge.id) { $0.style = style }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(edge.style == style ? theme.selectionBgColor : theme.bg1Color)
                        )
                        .foregroundStyle(edge.style == style ? theme.accentForegroundColor : theme.fgMutedColor)
                    }
                }
            }

            section("LABEL") {
                TextField("Label", text: Binding(
                    get: { edge.label },
                    set: { text in controller.updateEdge(edge.id) { $0.label = text } }
                ))
                .textFieldStyle(.roundedBorder)
            }

            section("COLOR") {
                colorSwatches(selected: edge.strokeColor) { color in
                    controller.updateEdge(edge.id) { $0.strokeColor = color }
                }
            }

            section("ARROWS") {
                HStack {
                    Text("End")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.fgMutedColor)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { edge.endArrow },
                        set: { h in controller.updateEdge(edge.id) { $0.endArrow = h } }
                    )) {
                        ForEach(DiagramArrowHead.allCases, id: \.rawValue) { h in
                            Text(h.displayName).tag(h)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 100)
                }
                HStack {
                    Text("Start")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.fgMutedColor)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { edge.startArrow },
                        set: { h in controller.updateEdge(edge.id) { $0.startArrow = h } }
                    )) {
                        ForEach(DiagramArrowHead.allCases, id: \.rawValue) { h in
                            Text(h.displayName).tag(h)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 100)
                }
            }

            Toggle("Dashed Line", isOn: Binding(
                get: { edge.dashed },
                set: { d in controller.updateEdge(edge.id) { $0.dashed = d } }
            ))
            .font(.system(size: 12))

            Divider()
            Button("Delete Connector", role: .destructive) { controller.deleteSelection() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.statusForegroundColor(for: .red))
        }
    }

    private func colorSwatches(selected: NotesDiagramColor, onPick: @escaping (NotesDiagramColor) -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 6) {
            ForEach(NotesDiagramColor.allCases, id: \.rawValue) { color in
                Button {
                    onPick(color)
                } label: {
                    Circle()
                        .fill(color.strokeColor(in: theme))
                        .frame(width: 20, height: 20)
                        .overlay(
                            Circle()
                                .strokeBorder(selected == color ? theme.fgOnBgColor : theme.cardBorderColor, lineWidth: selected == color ? 2 : 1)
                        )
                }
                .buttonStyle(.plain)
                .help(color.displayName)
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(theme.fgSubtleColor)
            content()
        }
    }
}
