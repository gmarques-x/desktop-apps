import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@Suite("NotesModels")
struct NotesModelsTests {
    @Test("NotesMeta Codable defaults and missing keys")
    func notesMetaCodableDefaultsAndMissingKeys() throws {
        let emptyJSON = Data("{}".utf8)
        let decoded = try JSONDecoder().decode(NotesMeta.self, from: emptyJSON)
        #expect(decoded.order == [])
        #expect(decoded.icons == [:])

        let full = NotesMeta(order: ["Overview.md", "API.md"], icons: ["Overview.md": "doc.text"])
        let data = try JSONEncoder().encode(full)
        let roundTripped = try JSONDecoder().decode(NotesMeta.self, from: data)
        #expect(roundTripped == full)
    }

    @Test("NotesStateStore round-trip and corrupt fallback")
    func notesStateStoreRoundTripAndFallback() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesStateTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let stateURL = tempDir.appendingPathComponent("state.json")
        let store = NotesStateStore(stateURL: stateURL)

        let initial = store.load()
        #expect(initial.lastSelectedURL == nil)
        #expect(initial.sidebarWidth == 220)
        #expect(initial.collapsedURLs == [])

        let expected = NotesPersistedState(
            lastSelectedURL: "/tmp/Notes/Projects/Atlas/Overview.md",
            sidebarWidth: 260,
            collapsedURLs: ["/tmp/Notes/Education"]
        )
        try store.save(expected)
        #expect(store.load() == expected)

        try Data("not-valid-json".utf8).write(to: stateURL)
        #expect(store.load() == NotesPersistedState())
    }

    @Test("NotesDiagramColor resolves hex across dark and light palettes")
    func notesDiagramColorResolvesHexAcrossDarkAndLightPalettes() {
        let dark = NotesThemePalette.everforestDark
        let light = NotesThemePalette(
            id: "test-light",
            name: "Test Light",
            mode: "light",
            accent: "green",
            accentHex: "#4B7A47",
            bgDim: "#EFECE6",
            bg: "#F8F6F0",
            bg1: "#FFFFFF",
            bg2: "#ECE9E1",
            bg3: "#DFDBD0",
            fg: "#2D353B",
            grey: "#7A8478",
            grey2: "#A0A89E",
            red: "#C84B4B",
            orange: "#C96A32",
            yellow: "#B48A20",
            green: "#4B7A47",
            aqua: "#2D8A78",
            blue: "#2E6F9E",
            purple: "#8A4F8E",
            selectionBg: "#DCE8D8"
        )

        for palette in [dark, light] {
            for color in NotesDiagramColor.allCases {
                let stroke = color.hexStroke(in: palette)
                let fill = color.hexFill(in: palette)
                #expect(stroke.hasPrefix("#") && stroke.count == 7)
                #expect(fill.hasPrefix("#") && fill.count == 7)
            }
        }
    }
}
