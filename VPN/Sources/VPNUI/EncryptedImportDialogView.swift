import DotfilesUI
import SwiftUI
import VPNCore

@MainActor
@Observable
public final class EncryptedImportFormState {
    public var displayName: String
    public var passphrase: String = ""
    public var errorMessage: String?
    public var isPassphraseVisible: Bool = false
    public var isDecrypting: Bool = false

    public init(displayName: String) {
        self.displayName = displayName
    }

    /// Wipes sensitive passphrase material and resets transient form flags.
    public func reset() {
        passphrase = ""
        errorMessage = nil
        isPassphraseVisible = false
        isDecrypting = false
    }
}

/// Native macOS passphrase modal for decrypting OpenSSL `.conf.enc` WireGuard profiles.
public struct EncryptedImportDialogView: View {
    public let fileURL: URL
    public let form: EncryptedImportFormState
    public let themeMonitor: DotfilesThemeMonitor
    public let showsHeader: Bool
    public let onImport: (String, String) async -> String?
    public let onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        fileURL: URL,
        form: EncryptedImportFormState? = nil,
        themeMonitor: DotfilesThemeMonitor,
        showsHeader: Bool = false,
        onImport: @escaping (String, String) async -> String?,
        onCancel: @escaping () -> Void
    ) {
        self.fileURL = fileURL
        self.form = form ?? EncryptedImportFormState(
            displayName: WireGuardConfigParser.suggestedDisplayName(from: fileURL)
        )
        self.themeMonitor = themeMonitor
        self.showsHeader = showsHeader
        self.onImport = onImport
        self.onCancel = onCancel
    }

    private var trimmedDisplayName: String {
        form.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubmit: Bool {
        !form.isDecrypting && !form.passphrase.isEmpty && !trimmedDisplayName.isEmpty
    }

    public var body: some View {
        let theme = themeMonitor.palette

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: DotfilesDesignTokens.sectionSpacing) {
                if showsHeader {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Decrypt WireGuard Profile")
                            .font(DotfilesTypography.pageTitle)
                            .foregroundStyle(theme.fgOnBgColor)
                        Text("Enter the OpenSSL passphrase to import this encrypted configuration.")
                            .font(DotfilesTypography.secondary)
                            .foregroundStyle(theme.fgMutedColor)
                    }
                }

                fileSummaryCard(theme: theme)

                if let errorMessage = form.errorMessage {
                    DotfilesBannerCard(
                        message: errorMessage,
                        systemImage: "exclamationmark.triangle.fill",
                        semantic: .red,
                        theme: theme
                    )
                }

                credentialsCard(theme: theme)
            }
            .padding(DotfilesDesignTokens.pagePadding)
            .background(theme.bgColor)

            DotfilesDivider(theme: theme)

            HStack(spacing: 10) {
                Text("AES-256-CBC · stdin")
                    .font(.caption)
                    .foregroundStyle(theme.fgSubtleColor)

                Spacer()

                Button("Cancel") {
                    form.reset()
                    onCancel()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                .keyboardShortcut(.cancelAction)
                .disabled(form.isDecrypting)

                Button(action: submit) {
                    HStack(spacing: 6) {
                        if form.isDecrypting {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(form.isDecrypting ? "Decrypting…" : "Decrypt & Import")
                    }
                }
                .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .padding(.horizontal, DotfilesDesignTokens.pagePadding)
            .padding(.vertical, 12)
            .background(theme.bgDimColor)
        }
        .animation(DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion), value: form.errorMessage != nil)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgOnBgColor)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func fileSummaryCard(theme: DotfilesThemePalette) -> some View {
        DotfilesCardSurface(theme: theme, padding: 12) {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.title2)
                    .foregroundStyle(theme.accentForegroundColor)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(fileURL.lastPathComponent)
                        .font(DotfilesTypography.bodyMedium)
                        .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                        .lineLimit(1)

                    Text(VPNPaths.prettyPath(fileURL))
                        .font(DotfilesTypography.secondary)
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                DotfilesStatusPill(
                    "OpenSSL",
                    semantic: .neutral,
                    systemImage: "key.fill",
                    theme: theme
                )
            }
        }
    }

    private func credentialsCard(theme: DotfilesThemePalette) -> some View {
        DotfilesCardSurface(theme: theme, padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Profile Name")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.fgMutedColor)

                    VPNFocusableTextField(
                        text: Binding(
                            get: { form.displayName },
                            set: { newValue in
                                form.displayName = newValue
                                form.errorMessage = nil
                            }
                        ),
                        placeholder: "Home Lab",
                        theme: theme,
                        isSecure: false,
                        autoFocus: false,
                        accessibilityLabel: "Profile Name",
                        onSubmit: {
                            if canSubmit {
                                submit()
                            }
                        },
                        onCancel: {
                            cancelImport()
                        }
                    )
                    .disabled(form.isDecrypting)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("OpenSSL Passphrase")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.fgMutedColor)

                    VPNFocusableTextField(
                        text: Binding(
                            get: { form.passphrase },
                            set: { newValue in
                                form.passphrase = newValue
                                form.errorMessage = nil
                            }
                        ),
                        placeholder: "Enter decryption passphrase",
                        theme: theme,
                        isSecure: !form.isPassphraseVisible,
                        autoFocus: true,
                        accessibilityLabel: "OpenSSL Passphrase",
                        onSubmit: {
                            if canSubmit {
                                submit()
                            }
                        },
                        onCancel: {
                            cancelImport()
                        },
                        trailingAccessory: AnyView(
                            DotfilesIconButton(
                                systemName: form.isPassphraseVisible ? "eye.slash" : "eye",
                                tooltip: form.isPassphraseVisible ? "Hide passphrase" : "Show passphrase",
                                accessibilityLabel: form.isPassphraseVisible ? "Hide passphrase" : "Show passphrase",
                                size: .inline,
                                iconSize: 12,
                                surface: .bg1,
                                theme: theme
                            ) {
                                form.isPassphraseVisible.toggle()
                            }
                            .disabled(form.isDecrypting)
                        )
                    )
                    .disabled(form.isDecrypting)
                }

                Text(guidanceText)
                    .font(.caption)
                    .foregroundStyle(trimmedDisplayName.isEmpty ? theme.statusForegroundColor(for: .orange) : theme.fgMutedColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var guidanceText: String {
        if trimmedDisplayName.isEmpty {
            return "Enter a display name for this VPN profile."
        }
        if form.passphrase.isEmpty {
            return "Enter the OpenSSL passphrase to decrypt this profile. Stored locally in ~/.config/vpn/profiles/ with 0600 permissions."
        }
        return "The decrypted WireGuard configuration is stored locally in ~/.config/vpn/profiles/ with 0600 permissions. Your original encrypted file is never modified."
    }

    private func cancelImport() {
        guard !form.isDecrypting else { return }
        form.reset()
        onCancel()
    }

    private func submit() {
        guard canSubmit else { return }
        form.errorMessage = nil
        form.isDecrypting = true
        let displayName = trimmedDisplayName
        let passphrase = form.passphrase

        Task { @MainActor in
            let err = await onImport(displayName, passphrase)
            form.isDecrypting = false
            if let err {
                form.errorMessage = err
            } else {
                form.reset()
            }
        }
    }
}
