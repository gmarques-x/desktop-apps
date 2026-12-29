import AppKit
import NotesCore
import SwiftUI

@MainActor
public final class NotesSettingsWindowController: NSWindowController, NSWindowDelegate {
    private let coordinator: NotesVaultCoordinator
    private let themeMonitor: NotesThemeMonitor
    private var onQuitCallback: (() -> Void)?

    public init(
        coordinator: NotesVaultCoordinator,
        themeMonitor: NotesThemeMonitor,
        onQuit: (() -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.themeMonitor = themeMonitor
        self.onQuitCallback = onQuit

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 340),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self

        let rootView = NotesSettingsView(
            coordinator: coordinator,
            themeMonitor: themeMonitor,
            onChooseFolder: { [weak self] in self?.presentFolderChooser() },
            onRevealInFinder: { [weak self] in self?.revealCurrentVaultInFinder() },
            onRevealParentInFinder: { [weak self] in self?.revealParentInFinder() },
            onQuit: { [weak self] in self?.onQuitCallback?() }
        )
        window.contentViewController = NSHostingController(rootView: rootView)
        applyTheme(themeMonitor.palette)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func applyTheme(_ palette: NotesThemePalette) {
        window?.appearance = palette.nsAppearance
        window?.backgroundColor = palette.nsBgColor
    }

    public func present() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func presentFolderChooser() {
        let panel = NSOpenPanel()
        panel.title = "Choose Notes Vault Folder"
        panel.message = "Select an existing folder or create a new one. Existing notes will not be moved or deleted."
        panel.prompt = "Open Vault"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.showsHiddenFiles = false

        let currentParent = coordinator.activeRootURL.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: currentParent.path) {
            panel.directoryURL = currentParent
        } else {
            panel.directoryURL = coordinator.settings.homeDirectory
        }

        if let window {
            panel.beginSheetModal(for: window) { [weak self] response in
                self?.handleFolderSelection(response, url: panel.url)
            }
        } else {
            handleFolderSelection(panel.runModal(), url: panel.url)
        }
    }

    private func handleFolderSelection(_ response: NSApplication.ModalResponse, url: URL?) {
        guard response == .OK, let url else { return }
        _ = coordinator.switchVault(to: url)
    }

    private func revealCurrentVaultInFinder() {
        guard coordinator.canRevealInFinder else { return }
        NSWorkspace.shared.activateFileViewerSelecting([coordinator.activeRootURL])
    }

    private func revealParentInFinder() {
        guard let parent = coordinator.revealableParentURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([parent])
    }
}

private struct NotesSettingsView: View {
    @Bindable var coordinator: NotesVaultCoordinator
    @Bindable var themeMonitor: NotesThemeMonitor
    let onChooseFolder: () -> Void
    let onRevealInFinder: () -> Void
    let onRevealParentInFinder: () -> Void
    let onQuit: () -> Void

    var body: some View {
        let theme = themeMonitor.palette

        VStack(alignment: .leading, spacing: 14) {
            if let recovery = coordinator.recoveryError {
                recoveryCard(recovery, theme: theme)
            }

            DotfilesSectionHeader("Vault", theme: theme)

            vaultLocationCard(theme: theme)

            if let errorMessage = coordinator.errorMessage {
                feedbackBanner(
                    message: errorMessage,
                    semantic: .red,
                    systemImage: "exclamationmark.triangle.fill",
                    theme: theme,
                    dismissAction: { coordinator.errorMessage = nil }
                )
            } else if let statusMessage = coordinator.statusMessage {
                feedbackBanner(
                    message: statusMessage,
                    semantic: .green,
                    systemImage: "checkmark.circle.fill",
                    theme: theme,
                    dismissAction: { coordinator.statusMessage = nil }
                )
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(width: 540)
        .frame(minHeight: coordinator.recoveryError != nil ? 380 : 280)
        .background(theme.bgColor)
        .foregroundStyle(theme.fgOnBgColor)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
    }

    private func recoveryCard(_ error: NotesVaultValidationError, theme: NotesThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.statusForegroundColor(for: .red))
                    .accessibilityHidden(true)
                Text("Vault Folder Unavailable")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.fgOnBg1Color)
                    .accessibilityAddTraits(.isHeader)
            }

            Text(error.errorDescription ?? "The configured vault folder could not be opened.")
                .font(.system(size: 12))
                .foregroundStyle(theme.fgOnBg1Color)
                .fixedSize(horizontal: false, vertical: true)

            if let suggestion = error.recoverySuggestion {
                Text(suggestion)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.fgMutedColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button("Retry") {
                    _ = coordinator.retryUnavailableVault()
                }
                .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                .accessibilityHint("Checks whether the saved vault folder is now available and opens it.")

                Button("Choose Folder…") {
                    onChooseFolder()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))

                Button("Use Default") {
                    _ = coordinator.useDefaultVault()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))

                if coordinator.revealableParentURL != nil {
                    Button("Reveal Parent") {
                        onRevealParentInFinder()
                    }
                    .buttonStyle(SuiteButtonStyle(.ghost, theme: theme))
                }

                Spacer(minLength: 0)

                if coordinator.isInStartupRecovery {
                    Button("Quit Notes") {
                        onQuit()
                    }
                    .buttonStyle(SuiteButtonStyle(.ghost, theme: theme))
                }
            }
            .padding(.top, 2)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .fill(theme.redColor.opacity(theme.isDark ? 0.12 : 0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .strokeBorder(theme.redColor.opacity(0.42), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
    }

    private func vaultLocationCard(theme: NotesThemePalette) -> some View {
        DotfilesCardSurface(theme: theme, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    Text("Notes Folder")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.fgOnBg1Color)
                    Spacer(minLength: 8)
                    statusPill(theme: theme)
                }

                HStack(spacing: 8) {
                    Image(systemName: "folder")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                        .accessibilityHidden(true)
                    Text(coordinator.displayPath)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(theme.fgOnBgDimColor)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(coordinator.fullPath)
                        .accessibilityLabel("Current vault path")
                        .accessibilityValue(coordinator.fullPath)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .fill(theme.bgDimColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                )

                Text("Selecting a folder opens it as your Notes vault immediately without moving, copying, or deleting existing files.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.fgMutedColor)
                    .fixedSize(horizontal: false, vertical: true)

                if coordinator.isEnvironmentOverrideActive {
                    Text("Launched with NOTES_ROOT environment override. Choosing a folder here switches immediately for this session and updates your saved preference.")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.statusForegroundColor(for: .blue))
                        .fixedSize(horizontal: false, vertical: true)
                }

                DotfilesDivider(theme: theme, subtle: true)

                HStack(spacing: 8) {
                    Button("Choose Folder…") {
                        onChooseFolder()
                    }
                    .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                    .accessibilityHint("Choose an existing folder or create a new folder to open as your Notes vault.")

                    Button("Reveal in Finder") {
                        onRevealInFinder()
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                    .disabled(!coordinator.canRevealInFinder)

                    Spacer(minLength: 8)

                    Button("Use Default") {
                        _ = coordinator.useDefaultVault()
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                    .disabled(coordinator.isUsingDefaultVault)
                    .help("Switch back to the default ~/Notes folder")
                }
            }
        }
    }

    private func statusPill(theme: NotesThemePalette) -> DotfilesStatusPill {
        if coordinator.recoveryError != nil {
            return DotfilesStatusPill("Unavailable", semantic: .red, systemImage: "exclamationmark.circle", theme: theme)
        }
        switch coordinator.activeSource {
        case .defaultVault:
            return DotfilesStatusPill("Default", semantic: .neutral, theme: theme)
        case .savedPreference:
            return DotfilesStatusPill("Custom", semantic: .green, theme: theme)
        case .environmentOverride:
            return DotfilesStatusPill("NOTES_ROOT", semantic: .blue, monospaced: true, theme: theme)
        }
    }

    private func feedbackBanner(
        message: String,
        semantic: DotfilesSemanticColor,
        systemImage: String,
        theme: NotesThemePalette,
        dismissAction: @escaping () -> Void
    ) -> some View {
        let base = theme.semanticColor(for: semantic)
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.statusForegroundColor(for: semantic))
                .padding(.top, 1)
                .accessibilityHidden(true)

            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.fgOnBg1Color)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 6)

            Button("Dismiss", action: dismissAction)
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .fill(base.opacity(theme.isDark ? 0.14 : 0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .strokeBorder(base.opacity(0.35), lineWidth: 1)
        )
    }
}
