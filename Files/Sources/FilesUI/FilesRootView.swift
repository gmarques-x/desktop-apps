import FilesCore
import SwiftUI

public struct FilesRootView: View {
    @Bindable var store: WorkspaceStore
    @Bindable var themeMonitor: DotfilesThemeMonitor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: WorkspaceStore, themeMonitor: DotfilesThemeMonitor) {
        self.store = store
        self.themeMonitor = themeMonitor
    }

    public var body: some View {
        let theme = themeMonitor.palette

        ZStack {
            VStack(spacing: 0) {
                TopBarView(store: store, theme: theme)

                if let persistenceError = store.preferences.persistenceErrorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.statusForegroundColor(for: .orange))
                        Text(persistenceError)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.fgOnBgColor)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Dismiss") {
                            store.preferences.persistenceErrorMessage = nil
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(theme.orangeColor.opacity(0.14))
                    .overlay(alignment: .bottom) {
                        DotfilesDivider(theme: theme)
                    }
                }

                HStack(spacing: 0) {
                    if store.sidebarVisible {
                        SidebarView(store: store, theme: theme)
                            .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                    }

                    PaneWorkspaceView(store: store, theme: theme)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if store.inspectorVisible {
                        PreviewInspectorView(store: store, model: store.inspectorModel, theme: theme)
                            .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                    }
                }
            }

            if let toast = store.statusToastMessage {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(theme.bg1Color))
                        .overlay(Capsule().strokeBorder(theme.accentColor.opacity(0.55), lineWidth: 1))
                        .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.35, lightOpacity: 0.16), radius: 10, y: 4)
                        .padding(.bottom, 34)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
                .zIndex(80)
            }

            if store.commandPalette.isPresented {
                CommandPaletteOverlayView(store: store, theme: theme)
                    .zIndex(100)
            }
        }
        .background(theme.bgDimColor)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgOnBgColor)
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 780, minHeight: 480)
        .alert(
            "Action Failed",
            isPresented: Binding(
                get: { store.alertErrorMessage != nil },
                set: { if !$0 { store.alertErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                store.alertErrorMessage = nil
            }
        } message: {
            Text(store.alertErrorMessage ?? "")
        }
        .sheet(isPresented: Binding(
            get: { store.newFolderPromptPaneID != nil },
            set: { if !$0 { store.newFolderPromptPaneID = nil } }
        )) {
            promptSheet(
                title: "New Folder",
                placeholder: "Folder name",
                confirmLabel: "Create",
                text: $store.newFolderDraft,
                validationError: store.newFolderValidationError,
                theme: theme,
                onConfirm: { store.commitNewFolderPrompt() },
                onCancel: { store.newFolderPromptPaneID = nil }
            )
        }
        .sheet(isPresented: Binding(
            get: { store.connectToServerPromptOpen },
            set: { isPresented in
                if !isPresented {
                    store.dismissMountShareSheet()
                }
            }
        )) {
            mountShareSheet(theme: theme)
        }
        .sheet(item: Binding(
            get: { store.operations.activeConflict },
            set: { newVal in
                if newVal == nil {
                    store.operations.resolveActiveConflict(.cancel)
                }
            }
        )) { prompt in
            FileConflictResolutionSheet(operations: store.operations, prompt: prompt, theme: theme)
        }
        .sheet(isPresented: Binding(
            get: { store.batchRenameModel != nil },
            set: { if !$0 { store.batchRenameModel = nil } }
        )) {
            if let model = store.batchRenameModel {
                BatchRenameSheetView(model: model, theme: theme) { plan in
                    store.batchRenameModel = nil
                    _ = store.operations.executeBatchRename(plan: plan)
                } onCancel: {
                    store.batchRenameModel = nil
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { store.checksumModel != nil },
            set: { if !$0 { store.checksumModel?.cancel(); store.checksumModel = nil } }
        )) {
            if let model = store.checksumModel {
                ChecksumSheetView(model: model, theme: theme) {
                    store.checksumModel?.cancel()
                    store.checksumModel = nil
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { store.compareModel != nil },
            set: { if !$0 { store.compareModel?.cancel(); store.compareModel = nil } }
        )) {
            if let model = store.compareModel {
                CompareSheetView(model: model, theme: theme) {
                    store.compareModel?.cancel()
                    store.compareModel = nil
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { store.bulkPermissionsModel != nil },
            set: { if !$0 { store.bulkPermissionsModel = nil } }
        )) {
            if let model = store.bulkPermissionsModel {
                BulkPermissionsSheetView(model: model, theme: theme) { plan in
                    store.bulkPermissionsModel = nil
                    _ = store.operations.applyPermissions(plan: plan)
                } onCancel: {
                    store.bulkPermissionsModel = nil
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { store.sessionCoordinator.saveWorkspaceSheetOpen },
            set: { store.sessionCoordinator.saveWorkspaceSheetOpen = $0 }
        )) {
            let trimmed = store.sessionCoordinator.saveWorkspaceNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            promptSheet(
                title: "Save Named Workspace",
                placeholder: "Workspace name (e.g. Frontend)",
                confirmLabel: "Save Workspace",
                text: Binding(
                    get: { store.sessionCoordinator.saveWorkspaceNameDraft },
                    set: { store.sessionCoordinator.saveWorkspaceNameDraft = $0 }
                ),
                validationError: trimmed.isEmpty ? "Enter a workspace name." : nil,
                theme: theme,
                onConfirm: {
                    store.saveCurrentNamedWorkspace(name: trimmed)
                    store.sessionCoordinator.saveWorkspaceSheetOpen = false
                },
                onCancel: {
                    store.sessionCoordinator.saveWorkspaceSheetOpen = false
                }
            )
        }
        .sheet(isPresented: Binding(
            get: { store.sessionCoordinator.renamingWorkspaceID != nil },
            set: { if !$0 { store.sessionCoordinator.renamingWorkspaceID = nil } }
        )) {
            let trimmed = store.sessionCoordinator.renameWorkspaceDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            promptSheet(
                title: "Rename Workspace",
                placeholder: "New workspace name",
                confirmLabel: "Rename",
                text: Binding(
                    get: { store.sessionCoordinator.renameWorkspaceDraft },
                    set: { store.sessionCoordinator.renameWorkspaceDraft = $0 }
                ),
                validationError: trimmed.isEmpty ? "Enter a workspace name." : nil,
                theme: theme,
                onConfirm: {
                    if let wsID = store.sessionCoordinator.renamingWorkspaceID {
                        store.sessionCoordinator.renameNamedWorkspace(id: wsID, to: trimmed)
                        store.showToast("Renamed workspace to “\(trimmed)”")
                    }
                    store.sessionCoordinator.renamingWorkspaceID = nil
                },
                onCancel: {
                    store.sessionCoordinator.renamingWorkspaceID = nil
                }
            )
        }
        .sheet(isPresented: Binding(
            get: { store.searchCoordinator.saveSearchSheetOpen },
            set: { store.searchCoordinator.saveSearchSheetOpen = $0 }
        )) {
            let trimmed = store.searchCoordinator.saveSearchNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            promptSheet(
                title: "Save Search",
                placeholder: "Saved search name",
                confirmLabel: "Save Search",
                text: Binding(
                    get: { store.searchCoordinator.saveSearchNameDraft },
                    set: { store.searchCoordinator.saveSearchNameDraft = $0 }
                ),
                validationError: trimmed.isEmpty ? "Enter a name for this saved search." : nil,
                theme: theme,
                onConfirm: {
                    let tab = store.activePane.activeTab
                    if let saved = store.searchCoordinator.saveSearch(
                        name: trimmed,
                        criteria: tab.searchCriteria,
                        pinnedRootURL: tab.location.url
                    ) {
                        store.showToast("Saved search “\(saved.name)”")
                    }
                    store.searchCoordinator.saveSearchSheetOpen = false
                },
                onCancel: {
                    store.searchCoordinator.saveSearchSheetOpen = false
                }
            )
        }
        .confirmationDialog(
            "Empty Trash?",
            isPresented: $store.emptyTrashConfirmOpen,
            titleVisibility: .visible
        ) {
            Button("Empty Trash", role: .destructive) {
                _ = store.emptyTrash()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Items in the Trash will be permanently deleted. This action cannot be undone.")
        }
    }

    private func promptSheet(
        title: String,
        placeholder: String,
        confirmLabel: String,
        text: Binding<String>,
        validationError: String?,
        theme: DotfilesThemePalette,
        onConfirm: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.fgOnBgColor)

            AutoFocusSheetTextField(
                text: text,
                placeholder: placeholder,
                selectAllOnFocus: true,
                onSubmit: {
                    if validationError == nil { onConfirm() }
                }
            )
            .frame(height: 24)

            if let validationError {
                Text(validationError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.statusForegroundColor(for: .red))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                    .keyboardShortcut(.cancelAction)
                Button(confirmLabel, action: onConfirm)
                    .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                    .keyboardShortcut(.defaultAction)
                    .disabled(validationError != nil)
            }
        }
        .padding(20)
        .frame(width: 340)
        .background(theme.bgColor)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
    }

    private func mountShareSheet(theme: DotfilesThemePalette) -> some View {
        let validationError = store.mountShareValidationError
        let sftpTarget = store.mountShareSFTPTarget
        let displayedError = store.mountShareError ?? (
            store.connectToServerDraft.trimmingCharacters(in: .whitespacesAndNewlines) == "smb://"
                ? nil
                : validationError
        )

        return VStack(alignment: .leading, spacing: 12) {
            Text("Mount Network Share")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.fgOnBgColor)

            VStack(alignment: .leading, spacing: 4) {
                Text("Server Address")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.fgMutedColor)
                AutoFocusSheetTextField(
                    text: Binding(
                        get: { store.connectToServerDraft },
                        set: {
                            store.connectToServerDraft = $0
                            store.mountShareError = nil
                        }
                    ),
                    placeholder: "smb://server.local/share",
                    selectAllOnFocus: false,
                    onSubmit: {
                        if let sftpTarget {
                            store.dismissMountShareSheet()
                            _ = store.handoffSFTP(target: sftpTarget)
                        } else if !store.isMountingShare && validationError == nil {
                            store.submitMountShareSheet()
                        }
                    }
                )
                .frame(height: 24)
            }

            if let sftpTarget {
                HStack(spacing: 8) {
                    Image(systemName: "terminal")
                        .foregroundStyle(theme.accentForegroundColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("SFTP uses an external SFTP client or Terminal session.")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.fgOnBgColor)
                        Text(sftpTarget.cliCommand)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(theme.fgMutedColor)
                    }
                    Spacer()
                    Button("Open SFTP") {
                        store.dismissMountShareSheet()
                        _ = store.handoffSFTP(target: sftpTarget)
                    }
                    .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius).fill(theme.bg1Color))
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Display Name (optional)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                    TextField("Auto-detected from share name", text: $store.mountShareNameDraft)
                        .textFieldStyle(.roundedBorder)
                }

                Toggle("Connect as Guest", isOn: $store.mountShareUseGuest)
                    .font(.system(size: 12))

                if !store.mountShareUseGuest {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Username (optional)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(theme.fgMutedColor)
                            TextField("Leave blank for prompt/keychain", text: $store.mountShareUsernameDraft)
                                .textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Password (optional)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(theme.fgMutedColor)
                            SecureField("Password", text: $store.mountSharePasswordDraft)
                                .textFieldStyle(.roundedBorder)
                        }
                    }

                    Toggle("Remember credentials in macOS Keychain", isOn: $store.mountShareRememberCredentials)
                        .font(.system(size: 12))
                }

                Toggle("Save in Network Shares", isOn: $store.mountShareSaveBookmark)
                    .font(.system(size: 12))
            }

            if let displayedError, sftpTarget == nil {
                Text(displayedError)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.statusForegroundColor(for: .red))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                if store.isMountingShare {
                    ProgressView()
                        .scaleEffect(0.6)
                    Text("Mounting…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.fgMutedColor)
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    store.dismissMountShareSheet()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                .keyboardShortcut(.cancelAction)

                if sftpTarget == nil {
                    Button("Mount") {
                        store.submitMountShareSheet()
                    }
                    .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.isMountingShare || validationError != nil)
                }
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 430)
        .background(theme.bgColor)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
    }
}
