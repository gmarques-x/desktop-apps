import AppKit
import CoreConfig
import DotfilesUI
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    // MARK: - App Launcher

    var launcherTab: some View {
        let theme = model.theme
        let launcherEnabled = model.config.launcher.enabled
        let launcherConflicts = model.conflicts.filter { conflict in
            conflict.owners.contains { $0.hasPrefix("Launcher:") }
        }

        return VStack(alignment: .leading, spacing: DotfilesDesignTokens.detailSectionSpacing) {
            configErrorSection

            cardSection("Behavior") {
                toggleRow(
                    "Enable App Launcher",
                    subtitle: "Launch, focus, or hide favorite applications with a single global shortcut.",
                    systemImage: "bolt",
                    isOn: Binding(
                        get: { model.config.launcher.enabled },
                        set: { model.config.launcher.enabled = $0; model.commit() }
                    )
                )

                DotfilesSettingRow(
                    "Applications",
                    subtitle: "Bind any installed application to a Hyper or modifier shortcut.",
                    systemImage: "plus.app",
                    showsTopDivider: true,
                    theme: theme
                ) {
                    Button {
                        pickApplication()
                    } label: {
                        Label("Add Application…", systemImage: "plus")
                    }
                    .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                    .disabled(!launcherEnabled)
                }
            }

            conflictSection(for: launcherConflicts)
            macOSConflictSection(for: model.launcherMacOSConflicts)

            if let removed = model.recentlyRemovedLauncherBinding {
                DotfilesBannerCard(
                    message: "Removed shortcut for \(removed.binding.appName).",
                    systemImage: "arrow.uturn.backward.circle.fill",
                    semantic: .blue,
                    theme: theme,
                    onDismiss: {
                        model.dismissRemovedLauncherBinding()
                    }
                ) {
                    Button("Undo") {
                        model.undoRemoveLauncherBinding()
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    .accessibilityLabel("Undo removing \(removed.binding.appName)")
                }
            }

            cardSection("App shortcuts (\(model.config.launcher.bindings.count))") {
                if model.config.launcher.bindings.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "bolt.slash")
                            .font(.title2)
                            .foregroundStyle(theme.fgMutedColor)
                            .accessibilityHidden(true)
                        Text("No App Shortcuts Configured")
                            .font(DotfilesTypography.pageTitle)
                            .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                        Text("Click Add Application to launch, focus, or hide an app with a single shortcut.")
                            .font(DotfilesTypography.body)
                            .foregroundStyle(theme.fgMutedColor)
                            .multilineTextAlignment(.center)
                        Button {
                            pickApplication()
                        } label: {
                            Label("Add Application…", systemImage: "plus")
                        }
                        .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                        .disabled(!launcherEnabled)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                } else {
                    ForEach(Array(model.config.launcher.bindings.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { cardDivider }
                        launcherRow(
                            item: item,
                            binding: model.launcherBinding(id: item.id, fallback: item)
                        )
                        .padding(.vertical, 8)
                        .disabled(!launcherEnabled)
                    }
                }
            }
        }
    }

    private func launcherRow(item: LauncherBinding, binding: Binding<LauncherBinding>) -> some View {
        let ownerLabel = "Launcher: \(item.appName)"
        let conflict = model.conflict(for: item.shortcut)
        let macOSConflict = model.coreOwnerMacOSConflictDescription(owner: ownerLabel, shortcut: item.shortcut)
        let hasConflict = conflict != nil || macOSConflict != nil

        return LauncherRowLayout(spacing: 10, lineSpacing: 8, wrappedLeadingIndent: 34) {
            launcherIdentityBlock(
                item: item,
                ownerLabel: ownerLabel,
                conflict: conflict,
                macOSConflict: macOSConflict
            )
            launcherHideToggle(item: item, binding: binding)
            launcherShortcutAndRemoveCluster(item: item, binding: binding, hasConflict: hasConflict)
        }
    }

    private func launcherIdentityBlock(
        item: LauncherBinding,
        ownerLabel: String,
        conflict: ShortcutConflict?,
        macOSConflict: String?
    ) -> some View {
        let theme = model.theme
        let warningColor = theme.statusForegroundColor(for: .orange)

        return HStack(alignment: .center, spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.appPath))
                .resizable()
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.appName)
                    .font(DotfilesTypography.bodyMedium)
                    .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)

                if let conflict {
                    let others = otherConflictOwners(for: conflict, excluding: ownerLabel)
                    Label("Conflicts with \(others)", systemImage: "exclamationmark.triangle.fill")
                        .font(DotfilesTypography.secondary)
                        .foregroundStyle(warningColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let macOSConflict {
                    Label("Conflicts with macOS: \(macOSConflict)", systemImage: "exclamationmark.triangle.fill")
                        .font(DotfilesTypography.secondary)
                        .foregroundStyle(warningColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else if item.shortcut == nil {
                    Text("Click to assign a shortcut")
                        .font(DotfilesTypography.secondary)
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                }
            }
            .frame(minWidth: 72, alignment: .leading)
            .help("\(item.appPath)\n\(item.bundleIdentifier)")
        }
    }

    private func launcherHideToggle(item: LauncherBinding, binding: Binding<LauncherBinding>) -> some View {
        Toggle(isOn: binding.toggleHide) {
            Text("Hide if frontmost")
                .font(DotfilesTypography.secondary)
                .foregroundStyle(model.theme.fgMutedColor)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .toggleStyle(.checkbox)
        .controlSize(.small)
        .fixedSize(horizontal: true, vertical: false)
        .help("Pressing the shortcut while \(item.appName) is already frontmost hides it.")
        .accessibilityLabel("Hide \(item.appName) if frontmost")
        .accessibilityHint("Pressing the shortcut while \(item.appName) is already frontmost hides it.")
    }

    private func launcherShortcutAndRemoveCluster(
        item: LauncherBinding,
        binding: Binding<LauncherBinding>,
        hasConflict: Bool
    ) -> some View {
        let theme = model.theme
        return HStack(spacing: 8) {
            ShortcutRecorderView(
                shortcut: binding.shortcut,
                placeholder: "Unassigned",
                actionLabel: item.appName,
                recorderID: SettingsViewModel.launcherRecorderID(for: item.id),
                hasConflict: hasConflict,
                keyboardLayout: model.keyboardLayoutSnapshot
            )

            if item.isPersistent {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(
                        minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                        minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                    )
                    .help("\(item.appName) is always available in App Launcher.")
                    .accessibilityLabel("Pinned system application")
            } else {
                DotfilesIconButton(
                    systemName: "trash",
                    tooltip: "Remove \(item.appName)",
                    accessibilityLabel: "Remove \(item.appName)",
                    isDestructive: true,
                    size: .inline,
                    surface: .bg1,
                    theme: theme
                ) {
                    model.removeLauncherBinding(id: item.id)
                }
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func pickApplication() {
        ShortcutRecordingCoordinator.shared.cancelActiveRecording()
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let bundle = Bundle(url: url)
        let bundleID = bundle?.bundleIdentifier ?? url.deletingPathExtension().lastPathComponent
        let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent

        if model.config.launcher.bindings.contains(where: { $0.bundleIdentifier == bundleID }) {
            let msg = "\(name) is already in App Launcher."
            model.setStatusMessage(msg, tone: .info)
            model.onShowNotice?(msg)
            return
        }

        if model.recentlyRemovedLauncherBinding?.binding.bundleIdentifier == bundleID {
            model.dismissRemovedLauncherBinding()
        }

        let suggestedShortcut = suggestUnusedHyperShortcut(forAppName: name)
        let binding = LauncherBinding(
            shortcut: suggestedShortcut,
            bundleIdentifier: bundleID,
            appPath: url.path,
            appName: name,
            toggleHide: true
        )
        model.config.launcher.bindings.append(binding)
        model.commit()
    }

    private func suggestUnusedHyperShortcut(forAppName appName: String) -> KeyShortcut? {
        var usedShortcuts = Set(model.config.windows.shortcuts.values)
        for existing in model.config.launcher.bindings {
            if let sc = existing.shortcut {
                usedShortcuts.insert(sc)
            }
        }

        guard let initial = appName.lowercased().first(where: { $0 >= "a" && $0 <= "z" }) else {
            return nil
        }

        if let candidate = KeyShortcut(string: "hyper+\(initial)"),
           !usedShortcuts.contains(candidate) {
            return candidate
        }
        return nil
    }
}

/// Identity-preserving responsive row layout for App Launcher bindings.
/// Keeps a single `ShortcutRecorderView` instance mounted across single-line and 2-line transitions
/// so active shortcut recording is never torn down when the recorder widens.
private struct LauncherRowLayout: Layout {
    let spacing: CGFloat
    let lineSpacing: CGFloat
    let wrappedLeadingIndent: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        let maxWidth = proposal.width ?? .infinity

        let identityIdeal = subviews[0].sizeThatFits(.unspecified)
        let hideSize = subviews[1].sizeThatFits(.unspecified)
        let actionSize = subviews[2].sizeThatFits(.unspecified)

        let controlsWidth = hideSize.width + spacing + actionSize.width
        let singleLineWidth = identityIdeal.width + spacing + controlsWidth

        if singleLineWidth <= maxWidth {
            let height = max(identityIdeal.height, max(hideSize.height, actionSize.height))
            return CGSize(width: proposal.width ?? singleLineWidth, height: height)
        }

        let identityWrapped = subviews[0].sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
        let row2Height = max(hideSize.height, actionSize.height)
        let totalHeight = identityWrapped.height + lineSpacing + row2Height
        let fallbackWidth = max(identityWrapped.width, wrappedLeadingIndent + controlsWidth)
        return CGSize(width: proposal.width ?? fallbackWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }

        let identityIdeal = subviews[0].sizeThatFits(.unspecified)
        let hideSize = subviews[1].sizeThatFits(.unspecified)
        let actionSize = subviews[2].sizeThatFits(.unspecified)

        let controlsWidth = hideSize.width + spacing + actionSize.width
        let singleLineWidth = identityIdeal.width + spacing + controlsWidth

        if singleLineWidth <= bounds.width {
            let rowHeight = bounds.height
            let identityWidth = max(0, bounds.width - controlsWidth - spacing)
            let identitySize = subviews[0].sizeThatFits(ProposedViewSize(width: identityWidth, height: nil))

            subviews[0].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + (rowHeight - identitySize.height) * 0.5),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: identityWidth, height: identitySize.height)
            )

            let actionX = bounds.maxX - actionSize.width
            subviews[2].place(
                at: CGPoint(x: actionX, y: bounds.minY + (rowHeight - actionSize.height) * 0.5),
                anchor: .topLeading,
                proposal: ProposedViewSize(actionSize)
            )

            let hideX = actionX - spacing - hideSize.width
            subviews[1].place(
                at: CGPoint(x: hideX, y: bounds.minY + (rowHeight - hideSize.height) * 0.5),
                anchor: .topLeading,
                proposal: ProposedViewSize(hideSize)
            )
            return
        }

        let identitySize = subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: identitySize.height)
        )

        let row2Top = bounds.minY + identitySize.height + lineSpacing
        let row2Height = max(hideSize.height, actionSize.height)

        let hideX = bounds.minX + wrappedLeadingIndent
        subviews[1].place(
            at: CGPoint(x: hideX, y: row2Top + (row2Height - hideSize.height) * 0.5),
            anchor: .topLeading,
            proposal: ProposedViewSize(hideSize)
        )

        let minActionX = hideX + hideSize.width + spacing
        let actionX = max(minActionX, bounds.maxX - actionSize.width)
        subviews[2].place(
            at: CGPoint(x: actionX, y: row2Top + (row2Height - actionSize.height) * 0.5),
            anchor: .topLeading,
            proposal: ProposedViewSize(actionSize)
        )
    }
}
