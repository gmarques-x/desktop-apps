import CommandCenterCore
import SwiftUI

/// Unified layout tokens for Command Center delegated to `DotfilesDesignTokens`.
public enum CCDesign {
    public static let cardRadius: CGFloat = DotfilesDesignTokens.cardRadius
    public static let tileRadius: CGFloat = DotfilesDesignTokens.tileRadius
    public static let controlRadius: CGFloat = DotfilesDesignTokens.controlRadius
    public static let toolbarHeight: CGFloat = DotfilesDesignTokens.toolbarHeight
    public static let subBarHeight: CGFloat = DotfilesDesignTokens.subBarHeight
    public static let tableHeaderHeight: CGFloat = DotfilesDesignTokens.tableHeaderHeight
    public static let pagePadding: CGFloat = DotfilesDesignTokens.pagePadding
    public static let sectionSpacing: CGFloat = DotfilesDesignTokens.sectionSpacing
    public static let rowHorizontalPadding: CGFloat = DotfilesDesignTokens.rowHorizontalPadding
}

public struct CCSectionLabel: View {
    let text: String
    let style: DotfilesSectionHeader.Style
    let theme: DotfilesThemePalette

    public init(
        _ text: String,
        style: DotfilesSectionHeader.Style = .sidebar,
        theme: DotfilesThemePalette
    ) {
        self.text = text
        self.style = style
        self.theme = theme
    }

    public var body: some View {
        DotfilesSectionHeader(text, style: style, theme: theme)
    }
}

extension DotfilesThemePalette {
    /// WCAG 2.1 SC 1.4.11 (`>= 3.0:1`) chart stroke color matching the palette's accent hue.
    var accentChartStrokeColor: Color {
        if let semantic = DotfilesSemanticColor(rawValue: accent) {
            return chartStrokeColor(for: semantic)
        }
        return accentForegroundColor
    }

    /// Restrained warm copper RGB components for CPU strokes (`>= 3.0:1` across all 14 palettes).
    public var cpuCopperStrokeRGB: (r: Double, g: Double, b: Double) {
        isDark
            ? (r: 217.0 / 255.0, g: 136.0 / 255.0, b: 92.0 / 255.0)
            : (r: 162.0 / 255.0, g: 76.0 / 255.0, b: 34.0 / 255.0)
    }

    /// Restrained warm copper RGB components for CPU foreground text (`>= 4.5:1` across all 14 palettes).
    public var cpuCopperForegroundRGB: (r: Double, g: Double, b: Double) {
        isDark
            ? (r: 236.0 / 255.0, g: 168.0 / 255.0, b: 126.0 / 255.0)
            : (r: 132.0 / 255.0, g: 54.0 / 255.0, b: 18.0 / 255.0)
    }

    public var cpuCopperStrokeColor: Color {
        let c = cpuCopperStrokeRGB
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    public var cpuCopperForegroundColor: Color {
        let c = cpuCopperForegroundRGB
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    /// Unique WCAG-safe stroke color for each of the 5 Overview resource tiles.
    public func resourceStrokeColor(for metric: OverviewResourceMetric) -> Color {
        switch metric {
        case .cpu: return cpuCopperStrokeColor
        case .memory: return chartStrokeColor(for: .blue)
        case .gpu: return chartStrokeColor(for: .purple)
        case .network: return chartStrokeColor(for: .aqua)
        case .disk: return chartStrokeColor(for: .green)
        }
    }

    /// Unique WCAG-safe text/icon foreground color for each of the 5 Overview resource tiles.
    public func resourceForegroundColor(for metric: OverviewResourceMetric) -> Color {
        switch metric {
        case .cpu: return cpuCopperForegroundColor
        case .memory: return statusForegroundColor(for: .blue)
        case .gpu: return statusForegroundColor(for: .purple)
        case .network: return statusForegroundColor(for: .aqua)
        case .disk: return statusForegroundColor(for: .green)
        }
    }
}

/// Quiet inline status indicator (small semantic dot + crisp label) that avoids repeated capsule pill clutter.
public struct CCQuietStatusLabel: View {
    let text: String
    let semantic: DotfilesSemanticColor
    let monospaced: Bool
    let onSelection: Bool
    let theme: DotfilesThemePalette

    public init(
        _ text: String,
        semantic: DotfilesSemanticColor,
        monospaced: Bool = false,
        onSelection: Bool = false,
        theme: DotfilesThemePalette
    ) {
        self.text = text
        self.semantic = semantic
        self.monospaced = monospaced
        self.onSelection = onSelection
        self.theme = theme
    }

    public var body: some View {
        let dotColor = semantic == .neutral
            ? theme.fgSubtleColor
            : theme.chartStrokeColor(for: semantic)
        let textColor: Color = {
            if onSelection {
                return theme.fgOnSelectionColor
            }
            if semantic == .neutral {
                return theme.fgMutedColor
            }
            return theme.statusForegroundColor(for: semantic)
        }()

        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: DotfilesDesignTokens.statusDotSize, height: DotfilesDesignTokens.statusDotSize)
                .accessibilityHidden(true)
            Text(text)
                .font(monospaced ? DotfilesTypography.mono : DotfilesTypography.controlCompact)
                .foregroundStyle(textColor)
                .lineLimit(1)
        }
    }
}

public struct CCStatusPill: View {
    let text: String
    let semantic: DotfilesSemanticColor
    let systemImage: String?
    let monospaced: Bool
    let onSelection: Bool
    let theme: DotfilesThemePalette

    public init(
        _ text: String,
        semantic: DotfilesSemanticColor,
        systemImage: String? = nil,
        monospaced: Bool = false,
        onSelection: Bool = false,
        theme: DotfilesThemePalette
    ) {
        self.text = text
        self.semantic = semantic
        self.systemImage = systemImage
        self.monospaced = monospaced
        self.onSelection = onSelection
        self.theme = theme
    }

    public var body: some View {
        DotfilesStatusPill(
            text,
            semantic: semantic,
            systemImage: systemImage,
            monospaced: monospaced,
            theme: theme
        )
        .background {
            if onSelection {
                Capsule().fill(theme.bg1Color)
            }
        }
    }
}

public struct CCFilterChip: View {
    let title: String
    let active: Bool
    let tint: Color
    let activeForeground: Color?
    let dotColor: Color?
    let count: Int?
    let theme: DotfilesThemePalette
    let accessibilityHintText: String?
    let action: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        title: String,
        active: Bool,
        tint: Color,
        activeForeground: Color? = nil,
        dotColor: Color? = nil,
        count: Int? = nil,
        theme: DotfilesThemePalette,
        accessibilityHintText: String? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.active = active
        self.tint = tint
        self.activeForeground = activeForeground
        self.dotColor = dotColor
        self.count = count
        self.theme = theme
        self.accessibilityHintText = accessibilityHintText
        self.action = action
    }

    public var body: some View {
        let isHovered = hoverModel.isHovered
        let activeFg = activeForeground ?? theme.sidebarSelectionFgColor

        Button(action: action) {
            HStack(spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6.5, height: 6.5)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.system(size: 11, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? activeFg : theme.fgMutedColor)
                if let count {
                    Text("\(count)")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(active ? activeFg : theme.fgSubtleColor)
                }
            }
            .padding(.horizontal, 9)
            .frame(minHeight: 24)
            .background(
                Capsule().fill(
                    active
                        ? tint.opacity(isHovered ? 0.15 : 0.12)
                        : (isHovered ? theme.bg2Color.opacity(0.75) : Color.clear)
                )
            )
            .overlay(
                Capsule().strokeBorder(
                    active
                        ? tint.opacity(isHovered ? 0.76 : 0.48)
                        : theme.cardBorderColor.opacity(isHovered ? 0.9 : 0.65),
                    lineWidth: 1
                )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: 12,
                hoverTint: nil
            )
        )
        .accessibilityLabel(count.map { "\(title), \($0)" } ?? title)
        .accessibilityValue(active ? "Selected" : "Not selected")
        .accessibilityHint(accessibilityHintText ?? "")
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: isHovered
        )
        .onHover { hovering in
            hoverModel.isHovered = hovering
        }
    }
}

public enum CCButtonStyleKind {
    case primary
    case secondary
    case destructive
    case subtleAccent
}

public enum CCButtonSize {
    case compact
    case regular

    var suiteSize: SuiteButtonStyle.Size {
        switch self {
        case .compact: return .compact
        case .regular: return .regular
        }
    }
}

public struct CCActionButton: View {
    let title: String
    let style: CCButtonStyleKind
    let size: CCButtonSize
    let systemImage: String?
    let dotColor: Color?
    let isActive: Bool
    let isDisabled: Bool
    let fullWidth: Bool
    let theme: DotfilesThemePalette
    let action: () -> Void

    public init(
        title: String,
        style: CCButtonStyleKind = .secondary,
        size: CCButtonSize = .compact,
        systemImage: String? = nil,
        dotColor: Color? = nil,
        isActive: Bool = false,
        isDisabled: Bool = false,
        fullWidth: Bool = false,
        theme: DotfilesThemePalette,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.style = style
        self.size = size
        self.systemImage = systemImage
        self.dotColor = dotColor
        self.isActive = isActive
        self.isDisabled = isDisabled
        self.fullWidth = fullWidth
        self.theme = theme
        self.action = action
    }

    private var suiteKind: SuiteButtonStyle.Kind {
        switch style {
        case .primary: return .primary
        case .secondary: return .secondary
        case .destructive: return .dangerSubtle
        case .subtleAccent: return .ghost
        }
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6.5, height: 6.5)
                        .accessibilityHidden(true)
                }
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: size.suiteSize.fontSize, weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(title)
                    .lineLimit(1)
            }
        }
        .buttonStyle(
            SuiteButtonStyle(
                suiteKind,
                size: size.suiteSize,
                theme: theme,
                isActive: style == .subtleAccent ? true : isActive,
                fullWidth: fullWidth
            )
        )
        .disabled(isDisabled)
    }
}

public struct CCToolbarBar<Content: View>: View {
    let theme: DotfilesThemePalette
    let content: Content

    public init(theme: DotfilesThemePalette, @ViewBuilder content: () -> Content) {
        self.theme = theme
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: 8) {
            content
        }
        .padding(.horizontal, CCDesign.rowHorizontalPadding)
        .frame(height: DotfilesDesignTokens.subBarHeight)
        .background(theme.bgDimColor)
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme)
        }
    }
}

public struct CCTableHeaderRow<Content: View>: View {
    let theme: DotfilesThemePalette
    let insideCard: Bool
    let content: Content

    public init(
        theme: DotfilesThemePalette,
        insideCard: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.theme = theme
        self.insideCard = insideCard
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: 8) {
            content
        }
        .font(DotfilesTypography.tableHeader)
        .foregroundStyle(theme.fgMutedColor)
        .padding(.horizontal, CCDesign.rowHorizontalPadding)
        .frame(height: CCDesign.tableHeaderHeight)
        .background(insideCard ? theme.cardTableHeaderBgColor : theme.tableHeaderBgColor)
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme)
                .allowsHitTesting(false)
        }
    }
}

public struct CCEmptyState: View {
    let systemImage: String
    let title: String
    let subtitle: String?
    let theme: DotfilesThemePalette
    let actionTitle: String?
    let action: (() -> Void)?

    public init(
        systemImage: String,
        title: String,
        subtitle: String? = nil,
        theme: DotfilesThemePalette,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        self.systemImage = systemImage
        self.title = title
        self.subtitle = subtitle
        self.theme = theme
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(theme.fgSubtleColor)
                .accessibilityHidden(true)
            Text(title)
                .font(DotfilesTypography.bodyMedium)
                .foregroundStyle(theme.fgOnBg1Color)
            if let subtitle {
                Text(subtitle)
                    .font(DotfilesTypography.secondary)
                    .foregroundStyle(theme.fgMutedColor)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 16)
    }
}
