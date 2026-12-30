import AppKit
import CoreConfig
import CoreWindows
import DotfilesUI
import SwiftUI

extension SettingsView {
    // MARK: - Windows

    var windowsTab: some View {
        let theme = model.theme
        let windowsEnabled = model.config.windows.enabled
        let query = model.actionSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let needsMoveWindowConfig = model.needsMoveWindowSpaceConfig
        let windowConflicts = model.conflicts.filter { conflict in
            conflict.owners.contains { $0.hasPrefix("Window:") }
        }

        let filteredCategories = WindowActionCategory.allCases.compactMap { category -> (WindowActionCategory, [WindowAction])? in
            let actions = category.actions.filter { action in
                query.isEmpty
                    || action.displayName.localizedCaseInsensitiveContains(query)
                    || category.displayName.localizedCaseInsensitiveContains(query)
            }
            return actions.isEmpty ? nil : (category, actions)
        }

        return VStack(alignment: .leading, spacing: DotfilesDesignTokens.detailSectionSpacing) {
            configErrorSection

            cardSection("Behavior") {
                toggleRow(
                    "Enable Window Manager",
                    systemImage: "macwindow.on.rectangle",
                    isOn: Binding(
                        get: { model.config.windows.enabled },
                        set: { model.config.windows.enabled = $0; model.commit() }
                    )
                )

                toggleRow(
                    "Drag-to-Snap at Screen Edges",
                    systemImage: "arrow.up.and.down.and.arrow.left.and.right",
                    showsTopDivider: true,
                    isOn: Binding(
                        get: { model.config.windows.dragSnapEnabled },
                        set: { model.config.windows.dragSnapEnabled = $0; model.commit() }
                    )
                )
                .disabled(!windowsEnabled)

                DotfilesSettingRow(
                    "Window Gap",
                    systemImage: "rectangle.split.2x1",
                    showsTopDivider: true,
                    theme: theme
                ) {
                    HStack(spacing: 10) {
                        Text("\(model.config.windows.gapPx) px")
                            .font(DotfilesTypography.mono)
                            .monospacedDigit()
                            .foregroundStyle(theme.fgMutedColor)
                            .frame(minWidth: 46, alignment: .trailing)
                        Stepper(
                            "",
                            value: Binding(
                                get: { model.config.windows.gapPx },
                                set: { newVal in
                                    let clamped = WindowsConfig.clampGapPx(newVal)
                                    if model.config.windows.gapPx != clamped {
                                        model.config.windows.gapPx = clamped
                                        model.commit()
                                    }
                                }
                            ),
                            in: 0...64,
                            step: 2
                        )
                        .labelsHidden()
                        .accessibilityLabel("Window Gap pixels")
                    }
                }
                .disabled(!windowsEnabled)
            }

            cardSection("macOS Desktops") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: needsMoveWindowConfig ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(
                                needsMoveWindowConfig
                                    ? theme.statusForegroundColor(for: .orange)
                                    : theme.statusForegroundColor(for: .green)
                            )
                            .padding(.top, 1)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(
                                needsMoveWindowConfig
                                    ? "Move Window to Previous / Next Desktop needs macOS Space shortcuts enabled."
                                    : "Move Window to Previous / Next Desktop is ready."
                            )
                            .font(DotfilesTypography.bodyMedium)
                            .foregroundStyle(theme.fgOnSurfaceRaisedColor)

                            Text("Uses macOS Space shortcuts directly, or a background helper if Move Left / Right a Space is unassigned.")
                                .font(DotfilesTypography.secondary)
                                .foregroundStyle(theme.fgMutedColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HStack(spacing: 8) {
                        if needsMoveWindowConfig {
                            Button("Configure Automatically") {
                                model.onEnableMissionControlSpaceShortcuts?()
                            }
                            .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                        }

                        Button("Open Keyboard Shortcuts") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))

                        Button("Refresh") {
                            model.refreshMissionControlStatus()
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                }
                .padding(.vertical, 8)
            }

            conflictSection(for: windowConflicts)
            macOSConflictSection(for: model.windowMacOSConflicts)

            cardSection("Filter & layout") {
                DotfilesSearchContainer(
                    text: $model.actionSearchText,
                    placeholder: "Filter window actions…",
                    theme: theme
                )
                .accessibilityLabel("Filter window actions")
                .padding(.vertical, 8)

                DotfilesSettingRow(
                    "Keyboard Layout",
                    systemImage: "keyboard",
                    showsTopDivider: true,
                    theme: theme
                ) {
                    Text(model.keyboardLayoutName)
                        .font(DotfilesTypography.secondary)
                        .foregroundStyle(theme.fgMutedColor)
                }
            }

            if filteredCategories.isEmpty {
                DotfilesCardSurface(theme: theme, padding: 20) {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .font(.title2)
                            .foregroundStyle(theme.fgMutedColor)
                            .accessibilityHidden(true)
                        Text("No Matching Actions")
                            .font(DotfilesTypography.pageTitle)
                            .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                        Text("No window or desktop actions match \"\(query)\".")
                            .font(DotfilesTypography.body)
                            .foregroundStyle(theme.fgMutedColor)
                        Button("Clear Filter") {
                            model.actionSearchText = ""
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                ForEach(filteredCategories, id: \.0.id) { category, actions in
                    let isCollapsed = query.isEmpty && model.collapsedCategories.contains(category)

                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            guard query.isEmpty else { return }
                            DotfilesMotion.withReducedMotion(
                                reduceMotion,
                                animation: .easeOut(duration: DotfilesMotion.quickDuration)
                            ) {
                                if model.collapsedCategories.contains(category) {
                                    model.collapsedCategories.remove(category)
                                } else {
                                    model.collapsedCategories.insert(category)
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if query.isEmpty {
                                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(theme.fgMutedColor)
                                        .frame(width: 10)
                                        .accessibilityHidden(true)
                                }
                                DotfilesSectionHeader(category.displayName, style: .group, theme: theme)
                                Spacer(minLength: 8)
                                Text("\(actions.count)")
                                    .font(DotfilesTypography.secondary)
                                    .monospacedDigit()
                                    .foregroundStyle(theme.fgSubtleColor)
                            }
                            .padding(.horizontal, 2)
                            .frame(minHeight: 24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(
                            DotfilesPlainFocusButtonStyle(
                                theme: theme,
                                cornerRadius: DotfilesDesignTokens.controlRadius,
                                hoverTint: theme.rowHoverColor
                            )
                        )
                        .disabled(!query.isEmpty)
                        .accessibilityLabel("\(category.displayName), \(actions.count) actions")
                        .accessibilityHint(query.isEmpty ? (isCollapsed ? "Expand category" : "Collapse category") : "")

                        if !isCollapsed {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(actions.enumerated()), id: \.element) { idx, action in
                                    if idx > 0 { cardDivider }
                                    windowActionRow(action)
                                        .padding(.vertical, 8)
                                        .disabled(!windowsEnabled)
                                }
                            }
                            .padding(.horizontal, DotfilesDesignTokens.rowHorizontalPadding)
                            .padding(.vertical, 2)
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
            }
        }
    }

    private func windowActionRow(_ action: WindowAction) -> some View {
        let theme = model.theme
        let assignedShortcut = model.config.windows.shortcuts[action]
        let ownerLabel = "Window: \(action.displayName)"
        let conflict = model.conflict(for: assignedShortcut)
        let macOSConflict = model.coreOwnerMacOSConflictDescription(owner: ownerLabel, shortcut: assignedShortcut)
        let missingMissionControl = model.config.windows.enabled
            && (action == .previousDesktop || action == .nextDesktop)
            && assignedShortcut != nil
            && !model.isMissionControlEnabled(for: action)
        let warningColor = theme.statusForegroundColor(for: .orange)

        return HStack(alignment: .center, spacing: 10) {
            SnapGlyphView(action: action)

            VStack(alignment: .leading, spacing: 2) {
                Text(action.displayName)
                    .font(DotfilesTypography.bodyMedium)
                    .foregroundStyle(theme.fgOnSurfaceRaisedColor)

                if let conflict {
                    let others = otherConflictOwners(for: conflict, excluding: ownerLabel)
                    Label("Conflicts with \(others)", systemImage: "exclamationmark.triangle.fill")
                        .font(DotfilesTypography.secondary)
                        .foregroundStyle(warningColor)
                }
                if let macOSConflict {
                    Label("Conflicts with macOS: \(macOSConflict)", systemImage: "exclamationmark.triangle.fill")
                        .font(DotfilesTypography.secondary)
                        .foregroundStyle(warningColor)
                }
                if missingMissionControl {
                    Label("Disabled in macOS Keyboard Shortcuts", systemImage: "exclamationmark.triangle.fill")
                        .font(DotfilesTypography.secondary)
                        .foregroundStyle(warningColor)
                }
            }

            Spacer(minLength: 8)

            ShortcutRecorderView(
                shortcut: Binding(
                    get: { model.config.windows.shortcuts[action] },
                    set: { newShortcut in
                        if let newShortcut {
                            model.config.windows.shortcuts[action] = newShortcut
                        } else {
                            model.config.windows.shortcuts.removeValue(forKey: action)
                        }
                        model.commit()
                    }
                ),
                placeholder: "Unassigned",
                actionLabel: action.displayName,
                recorderID: "window.\(action.rawValue)",
                hasConflict: conflict != nil || macOSConflict != nil,
                keyboardLayout: model.keyboardLayoutSnapshot
            )
        }
    }
}
