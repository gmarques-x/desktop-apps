import FilesCore
import Foundation

/// Captures and restores workspace sessions, named workspaces, and recent locations.
@MainActor
@Observable
public final class WorkspaceSessionCoordinator {
    public var namedWorkspaces: [NamedWorkspaceSnapshot] = []
    public var recentLocations: [String] = []
    public var saveWorkspaceSheetOpen: Bool = false
    public var saveWorkspaceNameDraft: String = ""
    public var renamingWorkspaceID: UUID?
    public var renameWorkspaceDraft: String = ""

    @ObservationIgnored private weak var preferences: WorkspacePreferencesCoordinator?

    public init(
        namedWorkspaces: [NamedWorkspaceSnapshot] = [],
        recentLocations: [String] = [],
        preferences: WorkspacePreferencesCoordinator? = nil
    ) {
        self.namedWorkspaces = namedWorkspaces
        self.recentLocations = recentLocations
        self.preferences = preferences
    }

    public func attach(preferences: WorkspacePreferencesCoordinator) {
        self.preferences = preferences
    }

    public func syncFromSharedState(_ state: FilesPersistedState) {
        namedWorkspaces = state.namedWorkspaces
        recentLocations = state.recentLocations
    }

    public func recordRecentLocation(_ url: URL) {
        let normalized = FileEntry.standardize(url).path
        recentLocations.removeAll { $0 == normalized }
        recentLocations.insert(normalized, at: 0)
        if recentLocations.count > 25 {
            recentLocations = Array(recentLocations.prefix(25))
        }
        preferences?.updateSharedState { state in
            state.recordRecentLocation(url)
        }
    }

    public func persistLastSession(_ snapshot: WorkspaceSessionSnapshot) {
        preferences?.updateSharedState { state in
            state.lastSession = snapshot
        }
    }

    @discardableResult
    public func saveNamedWorkspace(name: String, session: WorkspaceSessionSnapshot) -> NamedWorkspaceSnapshot? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let existingID = namedWorkspaces.first(where: { $0.name.lowercased() == trimmed.lowercased() })?.id ?? UUID()
        let workspace = NamedWorkspaceSnapshot(
            id: existingID,
            name: trimmed,
            updatedAt: Date(),
            session: session
        )
        if let idx = namedWorkspaces.firstIndex(where: { $0.id == existingID }) {
            namedWorkspaces[idx] = workspace
        } else {
            namedWorkspaces.append(workspace)
        }
        preferences?.updateSharedState { state in
            _ = state.saveNamedWorkspace(workspace)
        }
        return workspace
    }

    public func renameNamedWorkspace(id: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = namedWorkspaces.firstIndex(where: { $0.id == id }) else { return }
        namedWorkspaces[idx].name = trimmed
        namedWorkspaces[idx].updatedAt = Date()
        let updated = namedWorkspaces[idx]
        preferences?.updateSharedState { state in
            _ = state.saveNamedWorkspace(updated)
        }
    }

    public func deleteNamedWorkspace(id: UUID) {
        namedWorkspaces.removeAll { $0.id == id }
        preferences?.updateSharedState { state in
            state.removeNamedWorkspace(id: id)
        }
    }
}
