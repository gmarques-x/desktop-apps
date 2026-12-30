import AppKit
import SwiftUI

// MARK: - Zero-@State Interaction State Holder

/// Lightweight `ObservableObject` for per-control hover and focus state without SwiftUI `@State` macros.
@MainActor
public final class DotfilesHoverModel: ObservableObject {
    @Published public var isHovered: Bool = false
    @Published public var isFocused: Bool = false

    public init() {}
}

// MARK: - Window Drag Area

/// Transparent AppKit drag surface for custom full-bleed titlebars.
/// Double-click zooms the window; mouse drag moves the window.
public struct DotfilesWindowDragArea: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> DraggableWindowView {
        DraggableWindowView()
    }

    public func updateNSView(_ nsView: DraggableWindowView, context: Context) {}

    public final class DraggableWindowView: NSView {
        public override var mouseDownCanMoveWindow: Bool { true }

        public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        public override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

// MARK: - 40pt Full-Bleed Top Bar

public enum DotfilesTopBarSurface: Equatable, Sendable {
    /// Sidebar / chrome surface (`theme.bgDimColor`).
    case chrome
    /// Main work canvas surface (`theme.bgColor`).
    case canvas
}

public struct DotfilesTopBar<Leading: View, Center: View, Trailing: View>: View {
    private let theme: DotfilesThemePalette
    private let leadingTrafficLightInset: CGFloat
    private let surface: DotfilesTopBarSurface
    private let leading: Leading
    private let center: Center
    private let trailing: Trailing

    public init(
        theme: DotfilesThemePalette,
        leadingTrafficLightInset: CGFloat = 68,
        surface: DotfilesTopBarSurface = .chrome,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder center: () -> Center,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.theme = theme
        self.leadingTrafficLightInset = leadingTrafficLightInset
        self.surface = surface
        self.leading = leading()
        self.center = center()
        self.trailing = trailing()
    }

    public var body: some View {
        ZStack {
            DotfilesWindowDragArea()

            HStack(spacing: 8) {
                if leadingTrafficLightInset > 0 {
                    Color.clear
                        .frame(width: leadingTrafficLightInset, height: 1)
                }

                leading

                Spacer(minLength: 8)

                center

                Spacer(minLength: 8)

                trailing
            }
            .padding(.trailing, 12)
        }
        .frame(height: DotfilesDesignTokens.toolbarHeight)
        .background(surface == .chrome ? theme.bgDimColor : theme.bgColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.dividerColor)
                .frame(height: 1)
        }
    }
}

public extension DotfilesTopBar where Center == EmptyView {
    init(
        theme: DotfilesThemePalette,
        leadingTrafficLightInset: CGFloat = 68,
        surface: DotfilesTopBarSurface = .chrome,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.init(
            theme: theme,
            leadingTrafficLightInset: leadingTrafficLightInset,
            surface: surface,
            leading: leading,
            center: { EmptyView() },
            trailing: trailing
        )
    }
}

public extension DotfilesTopBar where Center == EmptyView, Trailing == EmptyView {
    init(
        theme: DotfilesThemePalette,
        leadingTrafficLightInset: CGFloat = 68,
        surface: DotfilesTopBarSurface = .chrome,
        @ViewBuilder leading: () -> Leading
    ) {
        self.init(
            theme: theme,
            leadingTrafficLightInset: leadingTrafficLightInset,
            surface: surface,
            leading: leading,
            center: { EmptyView() },
            trailing: { EmptyView() }
        )
    }
}

// MARK: - Card Surface & Section Header

public struct DotfilesCardSurface<Content: View>: View {
    private let theme: DotfilesThemePalette
    private let padding: CGFloat
    private let cornerRadius: CGFloat
    private let content: Content

    public init(
        theme: DotfilesThemePalette,
        padding: CGFloat = 14,
        cornerRadius: CGFloat = DotfilesDesignTokens.cardRadius,
        @ViewBuilder content: () -> Content
    ) {
        self.theme = theme
        self.padding = padding
        self.cornerRadius = cornerRadius
        self.content = content()
    }

    public var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(theme.surfaceRaisedColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )
    }
}

public struct DotfilesSectionHeader: View {
    public enum Style: Equatable, Sendable {
        /// Quiet sentence-case sidebar/caption section label (`11.5pt` semibold, muted).
        case sidebar
        /// Content group heading (`13pt` semibold, primary foreground).
        case group
    }

    public let title: String
    public let style: Style
    private let theme: DotfilesThemePalette

    public init(_ title: String, style: Style = .sidebar, theme: DotfilesThemePalette) {
        self.title = title
        self.style = style
        self.theme = theme
    }

    /// Sentence-case title rendered without forced uppercasing.
    public var displayTitle: String { title }

    public var body: some View {
        switch style {
        case .sidebar:
            Text(displayTitle)
                .font(DotfilesTypography.sidebarSectionLabel)
                .foregroundStyle(theme.fgMutedColor)
        case .group:
            Text(displayTitle)
                .font(DotfilesTypography.sectionTitle)
                .tracking(-0.1)
                .foregroundStyle(theme.fgOnBgColor)
        }
    }
}

// MARK: - Wrapping Flow Layout

/// Wrapping horizontal layout for footer target chips, tags, and filter pills.
public struct DotfilesFlowLayout: Layout {
    public let spacing: CGFloat
    public let lineSpacing: CGFloat
    public let alignment: HorizontalAlignment

    public init(spacing: CGFloat = 6, lineSpacing: CGFloat = 6, alignment: HorizontalAlignment = .leading) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing
        self.alignment = alignment
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = arrangeRows(maxWidth: maxWidth, subviews: subviews)
        guard !rows.isEmpty else { return .zero }

        var totalHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0
        for (index, row) in rows.enumerated() {
            totalHeight += row.height
            if index > 0 {
                totalHeight += lineSpacing
            }
            maxRowWidth = max(maxRowWidth, row.width)
        }
        return CGSize(width: proposal.width ?? maxRowWidth, height: totalHeight)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrangeRows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            let startX: CGFloat
            switch alignment {
            case .center:
                startX = bounds.minX + max(0, (bounds.width - row.width) * 0.5)
            case .trailing:
                startX = bounds.maxX - row.width
            default:
                startX = bounds.minX
            }
            var x = startX
            for item in row.items {
                let size = item.size
                let yOffset = y + (row.height - size.height) * 0.5
                item.subview.place(
                    at: CGPoint(x: x, y: yOffset),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct RowItem {
        let subview: LayoutSubview
        let size: CGSize
    }

    private struct Row {
        var items: [RowItem] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrangeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let neededWidth = current.items.isEmpty ? size.width : (current.width + spacing + size.width)
            if !current.items.isEmpty && neededWidth > maxWidth {
                rows.append(current)
                current = Row(items: [RowItem(subview: subview, size: size)], width: size.width, height: size.height)
            } else {
                current.items.append(RowItem(subview: subview, size: size))
                current.width = neededWidth
                current.height = max(current.height, size.height)
            }
        }

        if !current.items.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

// MARK: - Suite Button Style

public struct SuiteButtonStyle: ButtonStyle {
    public enum Kind: Equatable, Sendable {
        case primary
        case secondary
        case danger
        case dangerSubtle
        case ghost
    }

    public enum Size: Equatable, Sendable {
        case compact
        case regular

        public var minHeight: CGFloat {
            switch self {
            case .compact: return 24
            case .regular: return 28
            }
        }

        public var horizontalPadding: CGFloat {
            switch self {
            case .compact: return 9
            case .regular: return 12
            }
        }

        public var fontSize: CGFloat {
            switch self {
            case .compact: return 11
            case .regular: return 12
            }
        }
    }

    public let kind: Kind
    public let size: Size
    public let theme: DotfilesThemePalette
    public let isActive: Bool
    public let fullWidth: Bool

    public init(
        _ kind: Kind = .secondary,
        size: Size = .regular,
        theme: DotfilesThemePalette,
        isActive: Bool = false,
        fullWidth: Bool = false
    ) {
        self.kind = kind
        self.size = size
        self.theme = theme
        self.isActive = isActive
        self.fullWidth = fullWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        SuiteButtonBody(
            configuration: configuration,
            kind: kind,
            size: size,
            theme: theme,
            isActive: isActive,
            fullWidth: fullWidth
        )
    }
}

private struct SuiteButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let kind: SuiteButtonStyle.Kind
    let size: SuiteButtonStyle.Size
    let theme: DotfilesThemePalette
    let isActive: Bool
    let fullWidth: Bool

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hovered = hoverModel.isHovered && isEnabled
        let pressed = configuration.isPressed && isEnabled
        let state: DotfilesButtonState = pressed ? .pressed : (hovered ? .hovered : .idle)

        configuration.label
            .font(.system(size: size.fontSize, weight: labelWeight))
            .foregroundStyle(foregroundColor(state: state))
            .padding(.horizontal, size.horizontalPadding)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(minHeight: size.minHeight)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .fill(backgroundColor(state: state))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .strokeBorder(borderColor(hovered: hovered), lineWidth: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .strokeBorder(
                        isFocused && isEnabled ? theme.focusRingColor : Color.clear,
                        lineWidth: DotfilesDesignTokens.focusRingWidth
                    )
                    .allowsHitTesting(false)
            )
            .shadow(
                color: showsSubtleShadow(pressed: pressed)
                    ? theme.adaptiveShadowColor(darkOpacity: 0.16, lightOpacity: 0.06)
                    : .clear,
                radius: 1.5,
                x: 0,
                y: 1
            )
            .contentShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous))
            .opacity(isEnabled ? 1.0 : 0.45)
            .animation(
                DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
                value: hovered
            )
            .animation(
                DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
                value: pressed
            )
            .onHover { hovering in
                hoverModel.isHovered = hovering
            }
    }

    private func showsSubtleShadow(pressed: Bool) -> Bool {
        kind == .secondary && !isActive && !pressed && isEnabled
    }

    private var labelWeight: Font.Weight {
        switch kind {
        case .primary, .danger, .dangerSubtle:
            return .semibold
        case .secondary, .ghost:
            return isActive ? .semibold : .medium
        }
    }

    private func foregroundColor(state: DotfilesButtonState) -> Color {
        switch kind {
        case .primary:
            return theme.primaryButtonForegroundColor(state: state)
        case .secondary:
            return theme.secondaryButtonForegroundColor(isActive: isActive)
        case .danger:
            return theme.dangerButtonForegroundColor(state: state)
        case .dangerSubtle:
            return theme.dangerSubtleForegroundColor
        case .ghost:
            return theme.ghostButtonForegroundColor(isActive: isActive)
        }
    }

    private func backgroundColor(state: DotfilesButtonState) -> Color {
        switch kind {
        case .primary:
            return theme.primaryButtonFillColor(state: state)
        case .secondary:
            return theme.secondaryButtonFillColor(state: state, isActive: isActive)
        case .danger:
            return theme.dangerButtonFillColor(state: state)
        case .dangerSubtle:
            return theme.dangerSubtleFillColor(state: state)
        case .ghost:
            return theme.ghostButtonFillColor(state: state, isActive: isActive)
        }
    }

    private func borderColor(hovered: Bool) -> Color {
        switch kind {
        case .primary, .danger:
            return Color.clear
        case .secondary:
            if isActive {
                return theme.accentColor.opacity(0.36)
            }
            return theme.cardBorderColor
        case .dangerSubtle:
            return theme.redColor.opacity(hovered ? 0.50 : 0.32)
        case .ghost:
            return Color.clear
        }
    }
}

// MARK: - Focus Ring Helpers for Plain & Custom Interactive Controls

/// Drop-in replacement for `.buttonStyle(.plain)` on custom card, row, and toolbar buttons
/// that paints a `2pt` `theme.accentColor` keyboard focus ring when focused.
public struct DotfilesPlainFocusButtonStyle: ButtonStyle {
    public let theme: DotfilesThemePalette
    public let cornerRadius: CGFloat
    public let hoverTint: Color?

    public init(
        theme: DotfilesThemePalette,
        cornerRadius: CGFloat = DotfilesDesignTokens.controlRadius,
        hoverTint: Color? = nil
    ) {
        self.theme = theme
        self.cornerRadius = cornerRadius
        self.hoverTint = hoverTint
    }

    public func makeBody(configuration: Configuration) -> some View {
        DotfilesPlainFocusButtonBody(
            configuration: configuration,
            theme: theme,
            cornerRadius: cornerRadius,
            hoverTint: hoverTint
        )
    }
}

private struct DotfilesPlainFocusButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let theme: DotfilesThemePalette
    let cornerRadius: CGFloat
    let hoverTint: Color?

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hovered = hoverModel.isHovered && isEnabled

        configuration.label
            .background {
                if let hoverTint, hovered {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(hoverTint)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isFocused && isEnabled ? theme.focusRingColor : Color.clear,
                        lineWidth: DotfilesDesignTokens.focusRingWidth
                    )
                    .allowsHitTesting(false)
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .opacity(configuration.isPressed && isEnabled ? 0.82 : 1.0)
            .animation(
                DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
                value: hovered
            )
            .onHover { hovering in
                hoverModel.isHovered = hovering
            }
    }
}

/// Focus ring modifier for custom `.focusable()` controls or views with explicit focus state.
public struct DotfilesFocusRingModifier: ViewModifier {
    private let theme: DotfilesThemePalette
    private let cornerRadius: CGFloat
    private let isFocusedOverride: Bool?

    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var isEnabled

    public init(
        theme: DotfilesThemePalette,
        cornerRadius: CGFloat = DotfilesDesignTokens.controlRadius,
        isFocused: Bool? = nil
    ) {
        self.theme = theme
        self.cornerRadius = cornerRadius
        self.isFocusedOverride = isFocused
    }

    public func body(content: Content) -> some View {
        let active = (isFocusedOverride ?? isFocused) && isEnabled
        if isFocusedOverride == nil {
            content
                .focused($isFocused)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            active ? theme.focusRingColor : Color.clear,
                            lineWidth: DotfilesDesignTokens.focusRingWidth
                        )
                        .allowsHitTesting(false)
                )
        } else {
            content
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            active ? theme.focusRingColor : Color.clear,
                            lineWidth: DotfilesDesignTokens.focusRingWidth
                        )
                        .allowsHitTesting(false)
                )
        }
    }
}

public extension View {
    func dotfilesFocusRing(
        theme: DotfilesThemePalette,
        cornerRadius: CGFloat = DotfilesDesignTokens.controlRadius,
        isFocused: Bool? = nil
    ) -> some View {
        modifier(DotfilesFocusRingModifier(theme: theme, cornerRadius: cornerRadius, isFocused: isFocused))
    }
}

// MARK: - Status Pill

public struct DotfilesStatusPill: View {
    private let text: String
    private let semantic: DotfilesSemanticColor
    private let systemImage: String?
    private let monospaced: Bool
    private let theme: DotfilesThemePalette

    public init(
        _ text: String,
        semantic: DotfilesSemanticColor,
        systemImage: String? = nil,
        monospaced: Bool = false,
        theme: DotfilesThemePalette
    ) {
        self.text = text
        self.semantic = semantic
        self.systemImage = systemImage
        self.monospaced = monospaced
        self.theme = theme
    }

    public var body: some View {
        let base = theme.semanticColor(for: semantic)
        let fg = theme.statusForegroundColor(for: semantic)
        let fill: Color = semantic == .neutral
            ? theme.fgColor.opacity(theme.isDark ? 0.07 : 0.06)
            : base.opacity(0.12)
        let stroke: Color = semantic == .neutral
            ? theme.cardBorderColor
            : base.opacity(0.24)

        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 9.5, weight: .semibold))
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(.system(size: 10.5, weight: .semibold, design: monospaced ? .monospaced : .default))
                .monospacedDigit()
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(fill))
        .overlay(Capsule().strokeBorder(stroke, lineWidth: 1))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - Divider, Icon Buttons, Banner Card & Cursor Area

/// Theme-aware 1pt rule replacing SwiftUI's un-themed `Divider()`.
public struct DotfilesDivider: View {
    public enum Axis: Sendable {
        case horizontal
        case vertical
    }

    private let theme: DotfilesThemePalette
    private let axis: Axis
    private let subtle: Bool

    public init(theme: DotfilesThemePalette, axis: Axis = .horizontal, subtle: Bool = false) {
        self.theme = theme
        self.axis = axis
        self.subtle = subtle
    }

    public var body: some View {
        let color = subtle ? theme.subtleDividerColor : theme.dividerColor
        switch axis {
        case .horizontal:
            Rectangle().fill(color).frame(height: 1)
        case .vertical:
            Rectangle().fill(color).frame(width: 1)
        }
    }
}

/// Square icon button with proper `28×28` (toolbar) or `24×24` (inline) hit target,
/// hover/press/active states, and a `2pt` `theme.accentColor` keyboard focus ring.
public struct DotfilesIconButton: View {
    public enum Surface: Sendable {
        case bgDim
        case bg
        case bg1
    }

    public enum Size: Sendable {
        case toolbar
        case inline

        var hitSize: CGSize {
            switch self {
            case .toolbar: return DotfilesDesignTokens.toolbarIconHitSize
            case .inline: return DotfilesDesignTokens.inlineIconHitSize
            }
        }

        var defaultIconSize: CGFloat {
            switch self {
            case .toolbar: return 12.5
            case .inline: return 11.5
            }
        }
    }

    private let systemName: String
    private let tooltip: String
    private let accessibilityText: String
    private let isActive: Bool
    private let isDestructive: Bool
    private let size: Size
    private let iconSize: CGFloat?
    private let surface: Surface
    private let theme: DotfilesThemePalette
    private let action: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        systemName: String,
        tooltip: String,
        accessibilityLabel: String? = nil,
        isActive: Bool = false,
        isDestructive: Bool = false,
        size: Size = .toolbar,
        iconSize: CGFloat? = nil,
        surface: Surface = .bgDim,
        theme: DotfilesThemePalette,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.tooltip = tooltip
        self.accessibilityText = accessibilityLabel ?? tooltip
        self.isActive = isActive
        self.isDestructive = isDestructive
        self.size = size
        self.iconSize = iconSize
        self.surface = surface
        self.theme = theme
        self.action = action
    }

    public var body: some View {
        let hovered = hoverModel.isHovered && isEnabled
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize ?? size.defaultIconSize, weight: .medium))
                .foregroundStyle(foregroundColor(hovered: hovered))
                .frame(width: size.hitSize.width, height: size.hitSize.height)
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .fill(backgroundColor(hovered: hovered))
                )
        }
        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.controlRadius))
        .opacity(isEnabled ? 1.0 : 0.42)
        .onHover { hovering in
            hoverModel.isHovered = hovering
        }
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: hovered
        )
        .accessibilityLabel(accessibilityText)
        .help(tooltip)
    }

    private func foregroundColor(hovered: Bool) -> Color {
        if isDestructive {
            return hovered ? theme.dangerSubtleForegroundColor : theme.fgMutedColor
        }
        if isActive {
            return theme.accentForegroundColor
        }
        switch surface {
        case .bgDim:
            return hovered ? theme.fgOnBgDimColor : theme.fgMutedColor
        case .bg:
            return hovered ? theme.fgOnBgColor : theme.fgMutedColor
        case .bg1:
            return hovered ? theme.fgOnBg1Color : theme.fgMutedColor
        }
    }

    private func backgroundColor(hovered: Bool) -> Color {
        if isDestructive && hovered {
            return theme.dangerSubtleFillColor(state: .hovered)
        }
        if isActive {
            return theme.accentColor.opacity(hovered ? 0.22 : 0.16)
        }
        if hovered {
            switch surface {
            case .bgDim: return theme.sidebarHoverColor
            case .bg: return theme.rowHoverColor
            case .bg1: return theme.cardRowHoverColor
            }
        }
        return Color.clear
    }
}

/// Square-tile focus button style with zero horizontal padding bloat (for icon grids, pickers, and compact icon buttons).
public struct DotfilesIconTileButtonStyle: ButtonStyle {
    public let theme: DotfilesThemePalette
    public let isActive: Bool
    public let cornerRadius: CGFloat
    public let surface: DotfilesIconButton.Surface

    public init(
        theme: DotfilesThemePalette,
        isActive: Bool = false,
        cornerRadius: CGFloat = DotfilesDesignTokens.controlRadius,
        surface: DotfilesIconButton.Surface = .bg1
    ) {
        self.theme = theme
        self.isActive = isActive
        self.cornerRadius = cornerRadius
        self.surface = surface
    }

    public func makeBody(configuration: Configuration) -> some View {
        DotfilesIconTileButtonBody(
            configuration: configuration,
            theme: theme,
            isActive: isActive,
            cornerRadius: cornerRadius,
            surface: surface
        )
    }
}

private struct DotfilesIconTileButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let theme: DotfilesThemePalette
    let isActive: Bool
    let cornerRadius: CGFloat
    let surface: DotfilesIconButton.Surface

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let hovered = hoverModel.isHovered && isEnabled
        let pressed = configuration.isPressed && isEnabled

        configuration.label
            .foregroundStyle(isActive ? theme.accentForegroundColor : theme.fgOnBg1Color)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(backgroundColor(hovered: hovered, pressed: pressed))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isActive ? theme.accentColor.opacity(0.38) : Color.clear,
                        lineWidth: 1
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isFocused && isEnabled ? theme.focusRingColor : Color.clear,
                        lineWidth: DotfilesDesignTokens.focusRingWidth
                    )
                    .allowsHitTesting(false)
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .opacity(isEnabled ? 1.0 : 0.45)
            .animation(
                DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
                value: hovered
            )
            .onHover { hovering in
                hoverModel.isHovered = hovering
            }
    }

    private func backgroundColor(hovered: Bool, pressed: Bool) -> Color {
        if isActive {
            return theme.accentColor.opacity(pressed ? 0.28 : (hovered ? 0.22 : 0.16))
        }
        if pressed {
            return theme.bg2Color.opacity(0.92)
        }
        if hovered {
            switch surface {
            case .bgDim: return theme.sidebarHoverColor
            case .bg: return theme.rowHoverColor
            case .bg1: return theme.cardRowHoverColor
            }
        }
        return Color.clear
    }
}

/// Unified single-border tinted alert/notice/error banner across all Dotfiles desktop apps.
public struct DotfilesBannerCard<Trailing: View>: View {
    private let title: String?
    private let message: String
    private let systemImage: String
    private let semantic: DotfilesSemanticColor
    private let theme: DotfilesThemePalette
    private let onDismiss: (() -> Void)?
    private let trailing: Trailing

    public init(
        title: String? = nil,
        message: String,
        systemImage: String,
        semantic: DotfilesSemanticColor,
        theme: DotfilesThemePalette,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.semantic = semantic
        self.theme = theme
        self.onDismiss = onDismiss
        self.trailing = trailing()
    }

    public var body: some View {
        let base = theme.semanticColor(for: semantic)
        let fg = theme.statusForegroundColor(for: semantic)

        HStack(alignment: title == nil ? .center : .top, spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(fg)
                .padding(.top, title == nil ? 0 : 1)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(fg)
                }
                Text(message)
                    .font(.callout)
                    .foregroundStyle(theme.fgOnBgColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 8)

            trailing

            if let onDismiss {
                DotfilesIconButton(
                    systemName: "xmark",
                    tooltip: "Dismiss",
                    size: .inline,
                    iconSize: 10.5,
                    surface: .bg1,
                    theme: theme,
                    action: onDismiss
                )
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .fill(base.opacity(theme.isDark ? 0.11 : 0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .strokeBorder(base.opacity(0.32), lineWidth: 1)
        )
    }
}

public extension DotfilesBannerCard where Trailing == EmptyView {
    init(
        title: String? = nil,
        message: String,
        systemImage: String,
        semantic: DotfilesSemanticColor,
        theme: DotfilesThemePalette,
        onDismiss: (() -> Void)? = nil
    ) {
        self.init(
            title: title,
            message: message,
            systemImage: systemImage,
            semantic: semantic,
            theme: theme,
            onDismiss: onDismiss,
            trailing: { EmptyView() }
        )
    }
}

/// Transparent AppKit view that sets the hover pointer cursor (e.g. `.resizeLeftRight`) over split/sidebar handles.
public struct DotfilesCursorArea: NSViewRepresentable {
    private let cursor: NSCursor

    public init(_ cursor: NSCursor) {
        self.cursor = cursor
    }

    public func makeNSView(context: Context) -> CursorNSView {
        let view = CursorNSView()
        view.cursor = cursor
        return view
    }

    public func updateNSView(_ nsView: CursorNSView, context: Context) {
        nsView.cursor = cursor
        nsView.window?.invalidateCursorRects(for: nsView)
    }

    public final class CursorNSView: NSView {
        public var cursor: NSCursor = .arrow

        public override func resetCursorRects() {
            addCursorRect(bounds, cursor: cursor)
        }
    }
}

/// Shared navigation sidebar row with consistent `30pt` minimum height, `tileRadius`, soft accent wash,
/// WCAG-safe active/hover contrast, keyboard focus ring, and `.isSelected` accessibility trait.
public struct DotfilesSidebarRow<Trailing: View>: View {
    private let title: String
    private let systemImage: String
    private let isSelected: Bool
    private let iconColor: Color?
    private let theme: DotfilesThemePalette
    private let action: () -> Void
    private let trailing: Trailing

    public init(
        title: String,
        systemImage: String,
        isSelected: Bool,
        iconColor: Color? = nil,
        theme: DotfilesThemePalette,
        action: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.systemImage = systemImage
        self.isSelected = isSelected
        self.iconColor = iconColor
        self.theme = theme
        self.action = action
        self.trailing = trailing()
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(iconColor ?? (isSelected ? theme.sidebarSelectionFgColor : theme.fgMutedColor))
                    .frame(width: 16)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? theme.sidebarSelectionFgColor : theme.fgOnBgDimColor)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                trailing
            }
            .padding(.horizontal, 10)
            .frame(minHeight: DotfilesDesignTokens.sidebarRowMinHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                    .fill(isSelected ? theme.sidebarSelectionBgColor : Color.clear)
            )
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: DotfilesDesignTokens.tileRadius,
                hoverTint: isSelected ? nil : theme.sidebarHoverColor
            )
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

public extension DotfilesSidebarRow where Trailing == EmptyView {
    init(
        title: String,
        systemImage: String,
        isSelected: Bool,
        iconColor: Color? = nil,
        theme: DotfilesThemePalette,
        action: @escaping () -> Void
    ) {
        self.init(
            title: title,
            systemImage: systemImage,
            isSelected: isSelected,
            iconColor: iconColor,
            theme: theme,
            action: action,
            trailing: { EmptyView() }
        )
    }
}

// MARK: - Search Field & Container

public final class DotfilesSearchNSTextField: NSTextField {
    public var onCancel: (() -> Void)?
    public var onFocusChange: ((Bool) -> Void)?
    public var shouldFocusOnWindowAttach: Bool = false

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard shouldFocusOnWindowAttach, let window else { return }
        shouldFocusOnWindowAttach = false
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window else { return }
            window.makeFirstResponder(self)
            self.currentEditor()?.selectAll(nil)
        }
    }

    public override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    public override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocusChange?(true)
        }
        return accepted
    }
}

public struct DotfilesSearchField: NSViewRepresentable {
    @Binding private var text: String
    private let placeholder: String
    private let theme: DotfilesThemePalette
    private let focusTrigger: Int
    private let focusOnAppear: Bool
    private let onFocusChange: ((Bool) -> Void)?
    private let onSubmit: (() -> Void)?
    private let onCancel: (() -> Void)?

    public init(
        text: Binding<String>,
        placeholder: String = "Search",
        theme: DotfilesThemePalette,
        focusTrigger: Int = 0,
        focusOnAppear: Bool = false,
        onFocusChange: ((Bool) -> Void)? = nil,
        onSubmit: (() -> Void)? = nil,
        onCancel: (() -> Void)? = nil
    ) {
        self._text = text
        self.placeholder = placeholder
        self.theme = theme
        self.focusTrigger = focusTrigger
        self.focusOnAppear = focusOnAppear
        self.onFocusChange = onFocusChange
        self.onSubmit = onSubmit
        self.onCancel = onCancel
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> DotfilesSearchNSTextField {
        let field = DotfilesSearchNSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        field.textColor = theme.nsFgOnSurfaceRaisedColor
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderAttributedString = placeholderString()
        field.stringValue = text
        field.shouldFocusOnWindowAttach = focusOnAppear
        field.delegate = context.coordinator
        field.onFocusChange = { focused in
            context.coordinator.parent.onFocusChange?(focused)
        }
        field.onCancel = {
            let coord = context.coordinator
            if !coord.parent.text.isEmpty {
                coord.parent.text = ""
                field.stringValue = ""
            } else {
                coord.parent.onCancel?()
                field.window?.makeFirstResponder(nil)
            }
        }
        return field
    }

    public func updateNSView(_ nsView: DotfilesSearchNSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.textColor = theme.nsFgOnSurfaceRaisedColor
        nsView.placeholderAttributedString = placeholderString()
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        if context.coordinator.lastFocusTrigger != focusTrigger {
            context.coordinator.lastFocusTrigger = focusTrigger
            DispatchQueue.main.async { [weak nsView] in
                guard let nsView, let window = nsView.window else { return }
                window.makeFirstResponder(nsView)
                nsView.currentEditor()?.selectAll(nil)
            }
        }
    }

    private func placeholderString() -> NSAttributedString {
        NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: theme.nsFgMutedColor,
                .font: NSFont.systemFont(ofSize: 12, weight: .regular)
            ]
        )
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: DotfilesSearchField
        var lastFocusTrigger: Int

        init(parent: DotfilesSearchField) {
            self.parent = parent
            self.lastFocusTrigger = parent.focusTrigger
        }

        public func controlTextDidBeginEditing(_ obj: Notification) {
            parent.onFocusChange?(true)
        }

        public func controlTextDidEndEditing(_ obj: Notification) {
            parent.onFocusChange?(false)
        }

        public func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                if !parent.text.isEmpty {
                    parent.text = ""
                    control.stringValue = ""
                } else {
                    parent.onCancel?()
                    control.window?.makeFirstResponder(nil)
                }
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if let onSubmit = parent.onSubmit {
                    onSubmit()
                    return true
                }
            }
            return false
        }
    }
}

public struct DotfilesSearchContainer: View {
    @Binding private var text: String
    private let placeholder: String
    private let leadingSystemImage: String?
    private let theme: DotfilesThemePalette
    private let focusTrigger: Int
    private let focusOnAppear: Bool
    private let onSubmit: (() -> Void)?
    private let onCancel: (() -> Void)?

    @StateObject private var focusModel = DotfilesHoverModel()

    public init(
        text: Binding<String>,
        placeholder: String = "Search",
        leadingSystemImage: String? = "magnifyingglass",
        theme: DotfilesThemePalette,
        focusTrigger: Int = 0,
        focusOnAppear: Bool = false,
        onSubmit: (() -> Void)? = nil,
        onCancel: (() -> Void)? = nil
    ) {
        self._text = text
        self.placeholder = placeholder
        self.leadingSystemImage = leadingSystemImage
        self.theme = theme
        self.focusTrigger = focusTrigger
        self.focusOnAppear = focusOnAppear
        self.onSubmit = onSubmit
        self.onCancel = onCancel
    }

    public var body: some View {
        HStack(spacing: 6) {
            if let leadingSystemImage {
                Image(systemName: leadingSystemImage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.fgMutedColor)
                    .accessibilityHidden(true)
            }

            DotfilesSearchField(
                text: $text,
                placeholder: placeholder,
                theme: theme,
                focusTrigger: focusTrigger,
                focusOnAppear: focusOnAppear,
                onFocusChange: { focused in
                    focusModel.isFocused = focused
                },
                onSubmit: onSubmit,
                onCancel: onCancel
            )
            .frame(height: 18)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
                        .frame(
                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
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
                .accessibilityLabel("Clear search")
                .help("Clear search")
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, text.isEmpty ? 9 : 4)
        .frame(minHeight: 26)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .fill(theme.surfaceRaisedColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .strokeBorder(
                    focusModel.isFocused ? theme.focusRingColor : theme.cardBorderColor,
                    lineWidth: focusModel.isFocused ? DotfilesDesignTokens.focusRingWidth : 1
                )
        )
    }
}

// MARK: - Quiet Status Indicator, Keycap, Grouped Sections & Segmented Control

/// Quiet dot + text status indicator (e.g. sidebar footer or inline active/idle readout).
public struct DotfilesStatusIndicator: View {
    public let text: String
    public let semantic: DotfilesSemanticColor
    public let isMuted: Bool
    private let textColor: Color?
    private let theme: DotfilesThemePalette

    public init(
        _ text: String,
        semantic: DotfilesSemanticColor = .green,
        isMuted: Bool = false,
        textColor: Color? = nil,
        theme: DotfilesThemePalette
    ) {
        self.text = text
        self.semantic = semantic
        self.isMuted = isMuted
        self.textColor = textColor
        self.theme = theme
    }

    public var body: some View {
        let dotColor = isMuted ? theme.fgMutedColor : theme.statusForegroundColor(for: semantic)
        HStack(spacing: 7) {
            Circle()
                .fill(dotColor)
                .frame(width: DotfilesDesignTokens.statusDotSize, height: DotfilesDesignTokens.statusDotSize)
                .accessibilityHidden(true)

            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(textColor ?? (isMuted ? theme.fgMutedColor : theme.fgOnBgDimColor))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Monospaced keyboard shortcut cap with restrained border and subtle bottom edge.
public struct DotfilesKeycap: View {
    public let text: String
    private let theme: DotfilesThemePalette

    public init(_ text: String, theme: DotfilesThemePalette) {
        self.text = text
        self.theme = theme
    }

    public var body: some View {
        Text(text)
            .font(DotfilesTypography.mono)
            .foregroundStyle(theme.fgMutedColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.keycapRadius, style: .continuous)
                    .fill(theme.bgColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.keycapRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )
            .shadow(color: theme.strongBorderColor.opacity(0.65), radius: 0, x: 0, y: 1)
            .lineLimit(1)
            .fixedSize()
    }
}

/// Sentence-case group heading paired with a restrained elevated surface container.
public struct DotfilesGroupedSection<HeaderTrailing: View, Content: View>: View {
    public let title: String
    private let theme: DotfilesThemePalette
    private let contentHorizontalPadding: CGFloat
    private let contentVerticalPadding: CGFloat
    private let headerSpacing: CGFloat
    private let headerTrailing: HeaderTrailing
    private let content: Content

    public init(
        _ title: String,
        theme: DotfilesThemePalette,
        contentHorizontalPadding: CGFloat = 14,
        contentVerticalPadding: CGFloat = 2,
        headerSpacing: CGFloat = 8,
        @ViewBuilder headerTrailing: () -> HeaderTrailing,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.theme = theme
        self.contentHorizontalPadding = contentHorizontalPadding
        self.contentVerticalPadding = contentVerticalPadding
        self.headerSpacing = headerSpacing
        self.headerTrailing = headerTrailing()
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: headerSpacing) {
            HStack(alignment: .center, spacing: 8) {
                DotfilesSectionHeader(title, style: .group, theme: theme)
                Spacer(minLength: 8)
                headerTrailing
            }
            .padding(.horizontal, 1)

            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .padding(.horizontal, contentHorizontalPadding)
            .padding(.vertical, contentVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(theme.surfaceRaisedColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )
        }
    }
}

public extension DotfilesGroupedSection where HeaderTrailing == EmptyView {
    init(
        _ title: String,
        theme: DotfilesThemePalette,
        contentHorizontalPadding: CGFloat = 14,
        contentVerticalPadding: CGFloat = 2,
        headerSpacing: CGFloat = 8,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title,
            theme: theme,
            contentHorizontalPadding: contentHorizontalPadding,
            contentVerticalPadding: contentVerticalPadding,
            headerSpacing: headerSpacing,
            headerTrailing: { EmptyView() },
            content: content
        )
    }
}

/// Standard grouped settings/detail row with optional leading icon, title/subtitle stack, and trailing accessory.
public struct DotfilesSettingRow<Accessory: View>: View {
    public let title: String
    public let subtitle: String?
    public let systemImage: String?
    private let showsTopDivider: Bool
    private let minHeight: CGFloat
    private let theme: DotfilesThemePalette
    private let accessory: Accessory

    @Environment(\.isEnabled) private var isEnabled

    public init(
        _ title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        showsTopDivider: Bool = false,
        minHeight: CGFloat = DotfilesDesignTokens.settingsRowMinHeight,
        theme: DotfilesThemePalette,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.showsTopDivider = showsTopDivider
        self.minHeight = minHeight
        self.theme = theme
        self.accessory = accessory()
    }

    public var body: some View {
        VStack(spacing: 0) {
            if showsTopDivider {
                DotfilesDivider(theme: theme, subtle: true)
            }

            HStack(alignment: .center, spacing: 12) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(DotfilesTypography.bodyMedium)
                        .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(DotfilesTypography.secondary)
                            .foregroundStyle(theme.fgMutedColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .opacity(isEnabled ? 1.0 : 0.5)

                Spacer(minLength: 12)

                accessory
            }
            .padding(.vertical, 8)
            .frame(minHeight: minHeight, alignment: .center)
        }
    }
}

public extension DotfilesSettingRow where Accessory == EmptyView {
    init(
        _ title: String,
        subtitle: String? = nil,
        systemImage: String? = nil,
        showsTopDivider: Bool = false,
        minHeight: CGFloat = DotfilesDesignTokens.settingsRowMinHeight,
        theme: DotfilesThemePalette
    ) {
        self.init(
            title,
            subtitle: subtitle,
            systemImage: systemImage,
            showsTopDivider: showsTopDivider,
            minHeight: minHeight,
            theme: theme,
            accessory: { EmptyView() }
        )
    }
}

/// Option descriptor for `DotfilesSegmentedControl`.
public struct DotfilesSegmentedOption<Value: Hashable & Sendable>: Identifiable, Equatable, Sendable {
    public let value: Value
    public let title: String
    public let accessibilityLabel: String?

    public var id: Value { value }

    public init(value: Value, title: String, accessibilityLabel: String? = nil) {
        self.value = value
        self.title = title
        self.accessibilityLabel = accessibilityLabel
    }
}

/// Restrained theme-aware segmented control with raised active segment and visible keyboard focus.
public struct DotfilesSegmentedControl<Value: Hashable & Sendable>: View {
    public let options: [DotfilesSegmentedOption<Value>]
    @Binding private var selection: Value
    private let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        options: [DotfilesSegmentedOption<Value>],
        selection: Binding<Value>,
        theme: DotfilesThemePalette
    ) {
        self.options = options
        self._selection = selection
        self.theme = theme
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = selection == option.value
                Button {
                    DotfilesMotion.withReducedMotion(
                        reduceMotion,
                        animation: .easeOut(duration: DotfilesMotion.quickDuration)
                    ) {
                        selection = option.value
                    }
                } label: {
                    Text(option.title)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? theme.fgOnSurfaceRaisedColor : theme.fgMutedColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.segmentedItemRadius, style: .continuous)
                                .fill(isSelected ? theme.surfaceRaisedColor : Color.clear)
                        )
                        .shadow(
                            color: isSelected ? theme.adaptiveShadowColor(darkOpacity: 0.22, lightOpacity: 0.08) : .clear,
                            radius: 2,
                            x: 0,
                            y: 1
                        )
                        .lineLimit(1)
                }
                .buttonStyle(
                    DotfilesPlainFocusButtonStyle(
                        theme: theme,
                        cornerRadius: DotfilesDesignTokens.segmentedItemRadius,
                        hoverTint: isSelected ? nil : theme.sidebarHoverColor
                    )
                )
                .accessibilityLabel(option.accessibilityLabel ?? option.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.segmentedRadius, style: .continuous)
                .fill(theme.bgDimColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.segmentedRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
    }
}

/// Quiet bottom status bar with hairline top divider and tabular numeral typography.
public struct DotfilesBottomStatusBar<Leading: View, Trailing: View>: View {
    private let theme: DotfilesThemePalette
    private let surface: DotfilesTopBarSurface
    private let leading: Leading
    private let trailing: Trailing

    public init(
        theme: DotfilesThemePalette,
        surface: DotfilesTopBarSurface = .canvas,
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.theme = theme
        self.surface = surface
        self.leading = leading()
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: 12) {
            leading
            Spacer(minLength: 8)
            trailing
        }
        .font(DotfilesTypography.statusBar)
        .monospacedDigit()
        .foregroundStyle(theme.fgMutedColor)
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .frame(minHeight: DotfilesDesignTokens.paneStatusBarHeight)
        .background(surface == .chrome ? theme.bgDimColor : theme.bgColor)
        .overlay(alignment: .top) {
            DotfilesDivider(theme: theme)
        }
    }
}

public extension DotfilesBottomStatusBar where Trailing == EmptyView {
    init(
        theme: DotfilesThemePalette,
        surface: DotfilesTopBarSurface = .canvas,
        @ViewBuilder leading: () -> Leading
    ) {
        self.init(
            theme: theme,
            surface: surface,
            leading: leading,
            trailing: { EmptyView() }
        )
    }
}

/// Quiet metric summary column (muted label above prominent tabular-numeral readout).
public struct DotfilesMetricColumn: View {
    public let label: String
    public let value: String
    public let subtitle: String?
    private let theme: DotfilesThemePalette

    public init(
        label: String,
        value: String,
        subtitle: String? = nil,
        theme: DotfilesThemePalette
    ) {
        self.label = label
        self.value = value
        self.subtitle = subtitle
        self.theme = theme
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(DotfilesTypography.secondary)
                .foregroundStyle(theme.fgMutedColor)
                .lineLimit(1)

            Text(value)
                .font(DotfilesTypography.statValue)
                .tracking(-0.3)
                .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(DotfilesTypography.secondary)
                    .foregroundStyle(theme.fgSubtleColor)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Compact sidebar brand header pairing a rounded accent mark with the app or workspace title.
public struct DotfilesSidebarBrandHeader<Trailing: View>: View {
    public let title: String
    public let systemImage: String
    private let theme: DotfilesThemePalette
    private let trailing: Trailing

    public init(
        title: String,
        systemImage: String,
        theme: DotfilesThemePalette,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.systemImage = systemImage
        self.theme = theme
        self.trailing = trailing()
    }

    public var body: some View {
        let baseFill = theme.primaryButtonFillSRGB(state: .idle)
        let topFill = baseFill.blended(toward: .white, fraction: 0.16)

        HStack(spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    topFill.swiftUIColor,
                                    baseFill.swiftUIColor
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.white.opacity(theme.isDark ? 0.20 : 0.30), lineWidth: 1)
                        )
                        .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.24, lightOpacity: 0.12), radius: 2, x: 0, y: 1)

                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.primaryButtonForegroundColor(state: .idle))
                        .accessibilityHidden(true)
                }
                .frame(width: 30, height: 30)

                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .tracking(-0.3)
                    .foregroundStyle(theme.fgOnBgDimColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 4)

            trailing
        }
    }
}

public extension DotfilesSidebarBrandHeader where Trailing == EmptyView {
    init(
        title: String,
        systemImage: String,
        theme: DotfilesThemePalette
    ) {
        self.init(
            title: title,
            systemImage: systemImage,
            theme: theme,
            trailing: { EmptyView() }
        )
    }
}
