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
            DotfilesSectionHeader("Inspector", style: .group, theme: theme)

            if let node = controller.selectedNode {
                nodeInspector(node)
            } else if let edge = controller.selectedEdge {
                edgeInspector(edge)
            } else if controller.selectedNodeIDs.count > 1 {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(controller.selectedNodeIDs.count) items selected")
                        .font(DotfilesTypography.control)
                        .foregroundStyle(theme.fgMutedColor)
                    Button("Duplicate (⌘D)") { controller.duplicateSelection() }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme, fullWidth: true))
                    Button("Delete Selected", role: .destructive) { controller.deleteSelection() }
                        .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .compact, theme: theme, fullWidth: true))
                }
            } else {
                Text("Select a shape or connector to edit its style, colors, and arrows.")
                    .font(DotfilesTypography.secondary)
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
            section("Linked note") {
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
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                        .fill(theme.surfaceRaisedColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                        .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                        .allowsHitTesting(false)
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

            section("Card title override") {
                TextField("Use live note title", text: Binding(
                    get: { node.text },
                    set: { text in controller.updateNode(node.id) { $0.text = text } }
                ))
                .textFieldStyle(.roundedBorder)
            }

            section("Accent color") {
                colorSwatches(selected: node.strokeColor) { color in
                    controller.updateNode(node.id) {
                        $0.strokeColor = color
                        $0.fillColor = .surface
                    }
                }
            }

            section("Order") {
                HStack(spacing: 8) {
                    Button("Forward") { controller.bringForward() }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme, fullWidth: true))
                    Button("Back") { controller.sendBackward() }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme, fullWidth: true))
                }
            }

            DotfilesDivider(theme: theme, subtle: true)
            Button("Duplicate") { controller.duplicateSelection() }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme, fullWidth: true))
            Button("Remove Card", role: .destructive) { controller.deleteSelection() }
                .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .compact, theme: theme, fullWidth: true))
        }
    }

    @ViewBuilder
    private func standardNodeInspector(_ node: DiagramNode) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            section("Shape") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                    ForEach(DiagramNodeKind.shapeCases, id: \.rawValue) { kind in
                        let isSelected = node.kind == kind
                        Button {
                            controller.updateNode(node.id) { $0.kind = kind }
                        } label: {
                            Image(systemName: kind.sfSymbol)
                                .font(.system(size: 12))
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background(
                                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                        .fill(isSelected ? theme.sidebarSelectionBgColor : theme.surfaceRaisedColor)
                                )
                                .foregroundStyle(isSelected ? theme.sidebarSelectionFgColor : theme.fgMutedColor)
                        }
                        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.controlRadius))
                        .help(kind.displayName)
                    }
                }
            }

            section("Label") {
                TextField("Text", text: Binding(
                    get: { node.text },
                    set: { text in controller.updateNode(node.id) { $0.text = text } }
                ))
                .textFieldStyle(.roundedBorder)
            }

            section("Color") {
                colorSwatches(selected: node.strokeColor) { color in
                    controller.updateNode(node.id) {
                        $0.strokeColor = color
                        if $0.kind != .text && $0.kind != .frame { $0.fillColor = color }
                    }
                }
            }

            section("Stroke") {
                Slider(value: Binding(
                    get: { node.strokeWidth },
                    set: { w in controller.updateNode(node.id) { $0.strokeWidth = w } }
                ), in: 1...4, step: 0.5)
            }

            section("Order") {
                HStack(spacing: 8) {
                    Button("Forward") { controller.bringForward() }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme, fullWidth: true))
                    Button("Back") { controller.sendBackward() }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme, fullWidth: true))
                }
            }

            DotfilesDivider(theme: theme, subtle: true)
            Button("Duplicate") { controller.duplicateSelection() }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme, fullWidth: true))
            Button("Delete", role: .destructive) { controller.deleteSelection() }
                .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .compact, theme: theme, fullWidth: true))
        }
    }

    @ViewBuilder
    private func edgeInspector(_ edge: DiagramEdge) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            section("Route style") {
                HStack(spacing: 4) {
                    ForEach(DiagramEdgeStyle.allCases, id: \.rawValue) { style in
                        let isSelected = edge.style == style
                        Button {
                            controller.updateEdge(edge.id) { $0.style = style }
                        } label: {
                            Text(style.displayName)
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 5)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                        .fill(isSelected ? theme.sidebarSelectionBgColor : theme.surfaceRaisedColor)
                                )
                                .foregroundStyle(isSelected ? theme.sidebarSelectionFgColor : theme.fgMutedColor)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.controlRadius))
                    }
                }
            }

            section("Label") {
                TextField("Label", text: Binding(
                    get: { edge.label },
                    set: { text in controller.updateEdge(edge.id) { $0.label = text } }
                ))
                .textFieldStyle(.roundedBorder)
            }

            section("Color") {
                colorSwatches(selected: edge.strokeColor) { color in
                    controller.updateEdge(edge.id) { $0.strokeColor = color }
                }
            }

            section("Arrows") {
                HStack {
                    Text("End")
                        .font(DotfilesTypography.secondary)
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
                        .font(DotfilesTypography.secondary)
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
            .font(DotfilesTypography.control)

            DotfilesDivider(theme: theme, subtle: true)
            Button("Delete Connector", role: .destructive) { controller.deleteSelection() }
                .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .compact, theme: theme, fullWidth: true))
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
            DotfilesSectionHeader(title, style: .sidebar, theme: theme)
            content()
        }
    }
}
