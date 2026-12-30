import CoreGraphics
import SwiftUI

/// Shared layout, spacing, radius, and hit-target tokens across all Dotfiles desktop apps.
public enum DotfilesDesignTokens {
    public static let toolbarHeight: CGFloat = 40
    public static let subBarHeight: CGFloat = 32
    public static let paneTabBarHeight: CGFloat = 30
    public static let tableHeaderHeight: CGFloat = 28
    public static let paneStatusBarHeight: CGFloat = 24

    public static let cardRadius: CGFloat = 11
    public static let paneRadius: CGFloat = 8
    public static let tileRadius: CGFloat = 7
    public static let controlRadius: CGFloat = 7
    public static let sheetRadius: CGFloat = 13
    public static let segmentedRadius: CGFloat = 8
    public static let segmentedItemRadius: CGFloat = 5
    public static let keycapRadius: CGFloat = 5

    public static let pagePadding: CGFloat = 16
    public static let detailPagePadding: CGFloat = 20
    public static let sectionSpacing: CGFloat = 14
    public static let detailSectionSpacing: CGFloat = 18
    public static let rowHorizontalPadding: CGFloat = 14
    public static let sidebarDefaultWidth: CGFloat = 220
    public static let sidebarCompactWidth: CGFloat = 204
    public static let sidebarRowMinHeight: CGFloat = 30
    public static let settingsRowMinHeight: CGFloat = 40
    public static let statusDotSize: CGFloat = 7

    public static let toolbarIconHitSize: CGSize = CGSize(width: 28, height: 28)
    public static let inlineIconHitSize: CGSize = CGSize(width: 24, height: 24)
    public static let focusRingWidth: CGFloat = 2
}

/// Shared typography scale aligned with the desktop suite visual language.
public enum DotfilesTypography {
    public static var heroTitle: Font { .system(size: 21, weight: .semibold) }
    public static var pageTitle: Font { .system(size: 15, weight: .semibold) }
    public static var windowTitle: Font { .system(size: 13.5, weight: .semibold) }
    public static var sectionTitle: Font { .system(size: 13, weight: .semibold) }
    public static var sidebarSectionLabel: Font { .system(size: 11.5, weight: .semibold) }
    public static var sidebarItem: Font { .system(size: 13, weight: .medium) }
    public static var sidebarItemSelected: Font { .system(size: 13, weight: .semibold) }
    public static var body: Font { .system(size: 13, weight: .regular) }
    public static var bodyMedium: Font { .system(size: 13, weight: .medium) }
    public static var secondary: Font { .system(size: 11.5, weight: .regular) }
    public static var control: Font { .system(size: 12, weight: .medium) }
    public static var controlStrong: Font { .system(size: 12, weight: .semibold) }
    public static var controlCompact: Font { .system(size: 11, weight: .medium) }
    public static var tableHeader: Font { .system(size: 11.5, weight: .medium) }
    public static var statusBar: Font { .system(size: 11.5, weight: .regular) }
    public static var mono: Font { .system(size: 11.5, weight: .regular, design: .monospaced) }
    public static var statValue: Font { .system(size: 19, weight: .semibold).monospacedDigit() }
}
