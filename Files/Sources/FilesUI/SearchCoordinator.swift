import FilesCore
import Foundation

/// Coordinates saved searches, incremental search criteria, and injectable Spotlight providers.
@MainActor
@Observable
public final class SearchCoordinator {
    public var savedSearches: [SavedSearchItem] = []
    public var isFilterPopoverOpen: Bool = false
    public var saveSearchSheetOpen: Bool = false
    public var saveSearchNameDraft: String = ""
    public var extensionsDraft: String = ""

    @ObservationIgnored public var spotlightProvider: any SpotlightSearchProviding
    @ObservationIgnored private weak var preferences: WorkspacePreferencesCoordinator?

    public init(
        savedSearches: [SavedSearchItem] = [],
        spotlightProvider: any SpotlightSearchProviding = MDFindSpotlightProvider(),
        preferences: WorkspacePreferencesCoordinator? = nil
    ) {
        self.savedSearches = savedSearches
        self.spotlightProvider = spotlightProvider
        self.preferences = preferences
    }

    public func attach(preferences: WorkspacePreferencesCoordinator) {
        self.preferences = preferences
    }

    public func syncFromSharedState(_ state: FilesPersistedState) {
        savedSearches = state.savedSearches
    }

    @discardableResult
    public func saveSearch(name: String, criteria: FileSearchCriteria, pinnedRootURL: URL?) -> SavedSearchItem? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, criteria.isActive else { return nil }
        let existingID = savedSearches.first(where: { $0.name.lowercased() == trimmed.lowercased() })?.id ?? UUID()
        let item = SavedSearchItem(
            id: existingID,
            name: trimmed,
            criteria: criteria,
            pinnedRootPath: pinnedRootURL.map { FileEntry.standardize($0).path }
        )
        if let idx = savedSearches.firstIndex(where: { $0.id == existingID }) {
            savedSearches[idx] = item
        } else {
            savedSearches.append(item)
        }
        preferences?.updateSharedState { state in
            state.saveSearch(item)
        }
        return item
    }

    public func removeSavedSearch(id: UUID) {
        savedSearches.removeAll { $0.id == id }
        preferences?.updateSharedState { state in
            state.removeSavedSearch(id: id)
        }
    }
}
