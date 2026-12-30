import DotfilesUI
import SwiftUI

extension SettingsView {
    // MARK: - Permissions

    var permissionsTab: some View {
        let theme = model.theme
        let active = model.permissions.canRunEventTap
        let allGranted = model.permissions.allGranted
        let missingTitles = model.permissions.missingRequiredPermissions.map(\.title)
        let pausedHeadline = missingTitles.isEmpty
            ? "Engine Paused — Accessibility Required"
            : "Engine Paused — \(missingTitles.joined(separator: " & ")) Required"

        let statusMessage: String = {
            if allGranted {
                return "All permissions are granted. Hyperkey, window snapping, launcher, and live switcher previews are ready."
            }
            if active {
                return "Core engine is running. Grant Screen Recording below to enable live window thumbnails in the Cmd+Tab switcher."
            }
            return "Grant \(missingTitles.joined(separator: " and ")) in System Settings to activate Hyperkey, window shortcuts, app launcher, and Cmd+Tab switcher."
        }()

        let requiredPermissions = CorePermission.allCases.filter(\.isRequired)
        let optionalPermissions = CorePermission.allCases.filter { !$0.isRequired }

        return VStack(alignment: .leading, spacing: DotfilesDesignTokens.detailSectionSpacing) {
            configErrorSection

            if !active {
                DotfilesBannerCard(
                    title: pausedHeadline,
                    message: statusMessage,
                    systemImage: "exclamationmark.triangle.fill",
                    semantic: .orange,
                    theme: theme
                )
            } else {
                cardSection {
                    HStack(alignment: .top, spacing: 10) {
                        DotfilesStatusIndicator("Engine active", semantic: .green, theme: theme)
                            .padding(.top, 1)
                        Text(statusMessage)
                            .font(DotfilesTypography.secondary)
                            .foregroundStyle(theme.fgMutedColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            cardSection("Required") {
                ForEach(Array(requiredPermissions.enumerated()), id: \.element) { idx, permission in
                    permissionRow(
                        permission,
                        granted: isPermissionGranted(permission),
                        showsTopDivider: idx > 0
                    )
                }
            }

            cardSection("Optional") {
                ForEach(Array(optionalPermissions.enumerated()), id: \.element) { idx, permission in
                    permissionRow(
                        permission,
                        granted: isPermissionGranted(permission),
                        showsTopDivider: idx > 0
                    )
                }
            }

            HStack {
                Text("Core detects permission changes automatically without restarting.")
                    .font(DotfilesTypography.secondary)
                    .foregroundStyle(theme.fgMutedColor)
                Spacer()
                Button {
                    model.permissions.refresh()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                .accessibilityLabel("Refresh permission status")
            }
            .padding(.horizontal, 2)
        }
    }

    private func isPermissionGranted(_ permission: CorePermission) -> Bool {
        switch permission {
        case .accessibility: return model.permissions.accessibilityGranted
        case .inputMonitoring: return model.permissions.inputMonitoringGranted
        case .screenRecording: return model.permissions.screenRecordingGranted
        case .fullDiskAccess: return model.permissions.fullDiskAccessGranted
        }
    }

    private func permissionSymbol(for permission: CorePermission) -> String {
        switch permission {
        case .accessibility: return "figure.stand"
        case .inputMonitoring: return "keyboard"
        case .screenRecording: return "display"
        case .fullDiskAccess: return "internaldrive"
        }
    }

    private func permissionRow(_ permission: CorePermission, granted: Bool, showsTopDivider: Bool) -> some View {
        let theme = model.theme

        return DotfilesSettingRow(
            permission.title,
            subtitle: permission.purpose,
            systemImage: permissionSymbol(for: permission),
            showsTopDivider: showsTopDivider,
            theme: theme
        ) {
            if granted {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.statusForegroundColor(for: .green))
                        .accessibilityHidden(true)
                    Text("Granted")
                        .font(DotfilesTypography.control)
                        .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(permission.title), Granted")
            } else {
                HStack(spacing: 10) {
                    if !permission.isRequired {
                        Text("Off")
                            .font(DotfilesTypography.secondary)
                            .foregroundStyle(theme.fgMutedColor)
                    }
                    Button("Open System Settings") {
                        model.permissions.request(permission)
                    }
                    .buttonStyle(
                        SuiteButtonStyle(
                            permission.isRequired ? .primary : .secondary,
                            size: .compact,
                            theme: theme
                        )
                    )
                    .accessibilityLabel("Grant \(permission.title) permission")
                }
            }
        }
    }
}
