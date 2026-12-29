import AppKit
import FilesCore
import Foundation

@MainActor
@Observable
public final class SidebarModel {
    public var favorites: [FavoriteItem]
    public var savedNetworkShares: [SavedNetworkShare]
    public var sectionOrder: [SidebarSectionID]
    public var collapsedSections: Set<SidebarSectionID>
    public var systemLocationOrder: [String]
    public private(set) var cloudProviders: [CloudStorageProvider] = []
    public private(set) var systemLocations: [SystemLocation] = []
    public private(set) var trashCount: Int = 0

    // Transient UI state
    public var hoveredFavoriteID: UUID?
    public var hoveredCloudID: String?
    public var hoveredNetworkShareID: String?
    public var hoveredSystemID: String?
    public var hoveredAddFavoriteButton = false
    public var hoveredAddNetworkShareButton = false
    public var mountingShareID: String?
    public var draggingFavoriteID: UUID?
    public var favoriteDragGrabOffsetInRow: CGFloat = 0
    public var favoriteDragPointerY: CGFloat = 0
    public var dropTargetFavoriteID: UUID?
    public var dropTargetFileFavoriteID: UUID?
    public var dropTargetCloudID: String?
    public var dropTargetNetworkShareID: String?
    public var dropTargetSystemID: String?
    public var isDropTargetedOnFavoritesSection = false

    @ObservationIgnored private weak var store: WorkspaceStore?

    public init(
        favorites: [FavoriteItem],
        savedNetworkShares: [SavedNetworkShare] = [],
        sectionOrder: [SidebarSectionID] = SidebarSectionID.defaultOrder,
        collapsedSections: Set<SidebarSectionID> = [],
        systemLocationOrder: [String] = [],
        store: WorkspaceStore?
    ) {
        self.favorites = favorites
        self.savedNetworkShares = savedNetworkShares
        self.sectionOrder = FilesPersistedState.normalizeSectionOrder(sectionOrder)
        self.collapsedSections = collapsedSections
        self.systemLocationOrder = systemLocationOrder
        self.store = store
        refreshDiscovery()
    }

    public func attach(store: WorkspaceStore) {
        self.store = store
        refreshTrashCount()
    }

    public func syncFromSharedState(_ state: FilesPersistedState) {
        favorites = state.favorites
        savedNetworkShares = state.savedNetworkShares
        sectionOrder = FilesPersistedState.normalizeSectionOrder(state.sidebarSectionOrder)
        collapsedSections = Set(state.collapsedSidebarSections)
        systemLocationOrder = state.systemLocationOrder
        applySystemLocationOrdering()
    }

    public func isSectionCollapsed(_ section: SidebarSectionID) -> Bool {
        collapsedSections.contains(section)
    }

    public func toggleSectionCollapsed(_ section: SidebarSectionID) {
        if collapsedSections.contains(section) {
            collapsedSections.remove(section)
        } else {
            collapsedSections.insert(section)
        }
        let updated = Array(collapsedSections)
        store?.preferences.updateSharedState { state in
            state.collapsedSidebarSections = updated
        }
    }

    public func moveSection(_ section: SidebarSectionID, direction: Int) {
        guard let idx = sectionOrder.firstIndex(of: section) else { return }
        let target = idx + direction
        guard sectionOrder.indices.contains(target) else { return }
        let item = sectionOrder.remove(at: idx)
        sectionOrder.insert(item, at: target)
        let updated = sectionOrder
        store?.preferences.updateSharedState { state in
            state.sidebarSectionOrder = updated
        }
    }

    public func moveSystemLocation(id: String, direction: Int) {
        guard let idx = systemLocations.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + direction
        guard systemLocations.indices.contains(target) else { return }
        let moved = systemLocations.remove(at: idx)
        systemLocations.insert(moved, at: target)
        systemLocationOrder = systemLocations.map(\.id)
        let updated = systemLocationOrder
        store?.preferences.updateSharedState { state in
            state.systemLocationOrder = updated
        }
    }

    public func refreshDiscovery() {
        Task.detached(priority: .utility) {
            let clouds = CloudStorageDiscovery.discover()
            let systems = SystemLocationDiscovery.discover()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.cloudProviders = clouds
                self.systemLocations = systems
                self.applySystemLocationOrdering()
            }
        }
        refreshTrashCount()
    }

    private func applySystemLocationOrdering() {
        guard !systemLocationOrder.isEmpty else { return }
        let rankByID = Dictionary(uniqueKeysWithValues: systemLocationOrder.enumerated().map { ($1, $0) })
        systemLocations.sort { lhs, rhs in
            let lRank = rankByID[lhs.id] ?? Int.max
            let rRank = rankByID[rhs.id] ?? Int.max
            if lRank != rRank { return lRank < rRank }
            return lhs.id < rhs.id
        }
    }

    public func refreshTrashCount() {
        let handler = store?.operations.trashHandler ?? SystemTrashHandler()
        Task.detached(priority: .utility) {
            let count = handler.trashItemCount()
            await MainActor.run { [weak self] in
                self?.trashCount = count
            }
        }
    }

    @discardableResult
    public func addFavorite(url: URL, customName: String? = nil) -> Bool {
        let normalized = FavoriteItem.normalizePath(url.path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: normalized, isDirectory: &isDir), isDir.boolValue else {
            return false
        }
        guard !favorites.contains(where: { FavoriteItem.normalizePath($0.path) == normalized }) else {
            return false
        }
        let item = FavoriteItem(path: normalized, customName: customName)
        favorites.append(item)
        store?.preferences.updateSharedState { state in
            if !state.favorites.contains(where: { FavoriteItem.normalizePath($0.path) == normalized }) {
                state.favorites.append(item)
            }
        }
        return true
    }

    public func removeFavorite(id: UUID) {
        favorites.removeAll { $0.id == id }
        store?.preferences.updateSharedState { state in
            state.removeFavorite(id: id)
        }
    }

    public func moveFavorite(id: UUID, before targetID: UUID?) {
        guard let sourceIndex = favorites.firstIndex(where: { $0.id == id }) else { return }
        if sourceIndex < favorites.count, targetID == id { return }
        let moved = favorites.remove(at: sourceIndex)
        if let targetID, let targetIndex = favorites.firstIndex(where: { $0.id == targetID }) {
            favorites.insert(moved, at: targetIndex)
        } else {
            favorites.append(moved)
        }
        persistFavoritesOrder()
    }

    public func moveFavorite(from sourceIndex: Int, to targetIndex: Int) {
        guard sourceIndex != targetIndex,
              favorites.indices.contains(sourceIndex),
              favorites.indices.contains(targetIndex) else { return }
        let moved = favorites.remove(at: sourceIndex)
        favorites.insert(moved, at: targetIndex)
    }

    public func persistFavoritesOrder() {
        let currentFavorites = favorites
        store?.preferences.updateSharedState { state in
            state.favorites = currentFavorites
        }
    }

    public func presentAddFavoritePanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add to Favorites"
        panel.message = "Choose one or more folders to add to Favorites."
        if panel.runModal() == .OK {
            for url in panel.urls {
                _ = addFavorite(url: url)
            }
        }
    }

    public func ejectVolume(_ location: SystemLocation) {
        guard let url = location.url, location.isEjectable else { return }
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            refreshDiscovery()
        } catch {
            store?.alertErrorMessage = error.localizedDescription
        }
    }

    public func ejectMountedShare(url: URL) {
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            refreshDiscovery()
            store?.networkMonitor.refreshMountedShares()
        } catch {
            store?.alertErrorMessage = error.localizedDescription
        }
    }

    @discardableResult
    public func addSavedNetworkShare(name: String, address: String) -> Bool {
        let normalized = SavedNetworkShare.normalizeAddress(address)
        guard !normalized.isEmpty else { return false }
        guard !savedNetworkShares.contains(where: { SavedNetworkShare.normalizeAddress($0.address).lowercased() == normalized.lowercased() }) else {
            return false
        }
        let share = SavedNetworkShare(name: name, address: normalized)
        savedNetworkShares.append(share)
        store?.preferences.updateSharedState { state in
            _ = state.addSavedNetworkShare(name: name, address: normalized)
        }
        return true
    }

    public func removeSavedNetworkShare(id: UUID) {
        let removedAddress = savedNetworkShares.first(where: { $0.id == id })?.address
        savedNetworkShares.removeAll { $0.id == id }
        if let removedAddress {
            try? store?.preferences.credentialStore.delete(forShareAddress: removedAddress)
        }
        store?.preferences.updateSharedState { state in
            state.removeSavedNetworkShare(id: id)
        }
    }
}
