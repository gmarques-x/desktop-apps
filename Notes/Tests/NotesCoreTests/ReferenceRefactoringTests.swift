import Foundation
import Testing
@testable import NotesCore

@Suite("ReferenceRefactoring")
struct ReferenceRefactoringTests {
    private func makeTempLibrary() throws -> (NotesLibraryStore, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RefRefactor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (NotesLibraryStore(rootURL: dir), dir)
    }

    @Test("Wiki-link rewriter updates bare, aliased, heading, and qualified links while skipping code")
    func testWikiLinkRewriterPreservesAliasesHeadingsAndSkipsCode() {
        let input = """
        See [[Old Plan]], [[Old Plan|My Alias]], [[Old Plan#Q1 Goals]], and [[Roadmap/Old Plan#Risks|Risk View]].
        Inline code `[[Old Plan]]` must stay untouched.

        ```markdown
        [[Old Plan]] inside a fence must stay untouched.
        ```
        """

        let updated = NotesReferenceRefactorer.rewriteWikiLinks(
            in: input,
            oldTitle: "Old Plan",
            newTitle: "New Plan",
            oldChapter: "Roadmap",
            newChapter: "Roadmap",
            oldBook: "Education",
            newBook: "Education",
            rewriteBareTitle: true
        )

        #expect(updated.contains("[[New Plan]]"))
        #expect(updated.contains("[[New Plan|My Alias]]"))
        #expect(updated.contains("[[New Plan#Q1 Goals]]"))
        #expect(updated.contains("[[Roadmap/New Plan#Risks|Risk View]]"))
        #expect(updated.contains("`[[Old Plan]]`"))
        #expect(updated.contains("[[Old Plan]] inside a fence"))
    }

    @Test("Renaming and moving pages, chapters, and books automatically updates diagram linkedNotePath and wiki-links")
    func testRenameAndMoveRefactorDiagramsAndMarkdown() throws {
        let (library, root) = try makeTempLibrary()
        defer { try? FileManager.default.removeItem(at: root) }

        let bookA = try library.createBook(named: "Education")
        let bookB = try library.createBook(named: "Career")
        let ch1 = try library.createChapter(named: "Roadmap", in: bookA.url)
        let ch2 = try library.createChapter(named: "Archive", in: bookB.url)

        let target = try library.createPage(named: "Q1 Plan", in: ch1.url, initialContent: "- [ ] Ship repo")
        let hub = try library.createPage(
            named: "Hub",
            in: ch1.url,
            initialContent: "Start at [[Q1 Plan|Quarter One]] and [[Roadmap/Q1 Plan#Lab]]."
        )

        // Create both a standalone diagram and an inline diagram referencing target
        let standalone = try library.createStandaloneDiagram(named: "Map", in: ch1.url)
        let inlineDiag = try library.createInlineDiagram(title: "Inline", forPageAt: hub.url)

        for diagURL in [standalone.url, inlineDiag.url] {
            var doc = try DiagramDocument.load(from: diagURL)
            doc.nodes.append(
                DiagramNode(
                    kind: .linkedNote,
                    x: 64,
                    y: 64,
                    width: 224,
                    height: 124,
                    text: "",
                    fillColor: .surface,
                    strokeColor: .blue,
                    linkedNotePath: "Education/Roadmap/Q1 Plan.md"
                )
            )
            try doc.save(to: diagURL)
        }

        // 1. Rename page: Q1 Plan -> Q1 Execution
        let renamedTarget = try library.renamePage(at: target.url, to: "Q1 Execution")
        let hubAfterRename = try String(contentsOf: hub.url, encoding: .utf8)
        #expect(hubAfterRename.contains("[[Q1 Execution|Quarter One]]"))
        #expect(hubAfterRename.contains("[[Roadmap/Q1 Execution#Lab]]"))

        for diagURL in [standalone.url, inlineDiag.url] {
            let doc = try DiagramDocument.load(from: diagURL)
            #expect(doc.nodes.first?.linkedNotePath == "Education/Roadmap/Q1 Execution.md")
        }

        // 2. Rename chapter: Roadmap -> Infoblox 2027
        let renamedCh1 = try library.renameChapter(at: ch1.url, to: "Infoblox 2027")
        let standaloneInRenamedCh = renamedCh1.appendingPathComponent("Map.diagram.json")
        let inlineInRenamedCh = renamedCh1.appendingPathComponent("assets/\(inlineDiag.url.lastPathComponent)")
        let hubInRenamedCh = renamedCh1.appendingPathComponent("Hub.md")
        let targetInRenamedCh = renamedCh1.appendingPathComponent(renamedTarget.lastPathComponent)

        let docAfterChapterRename = try DiagramDocument.load(from: standaloneInRenamedCh)
        #expect(docAfterChapterRename.nodes.first?.linkedNotePath == "Education/Infoblox 2027/Q1 Execution.md")
        let hubAfterChapterRename = try String(contentsOf: hubInRenamedCh, encoding: .utf8)
        #expect(hubAfterChapterRename.contains("[[Infoblox 2027/Q1 Execution#Lab]]"))

        // 3. Move page to another book/chapter: Education/Infoblox 2027/Q1 Execution.md -> Career/Archive/Q1 Execution.md
        _ = try library.moveItem(at: targetInRenamedCh, toParent: ch2.url)
        let docAfterMove = try DiagramDocument.load(from: standaloneInRenamedCh)
        #expect(docAfterMove.nodes.first?.linkedNotePath == "Career/Archive/Q1 Execution.md")
        let inlineAfterMove = try DiagramDocument.load(from: inlineInRenamedCh)
        #expect(inlineAfterMove.nodes.first?.linkedNotePath == "Career/Archive/Q1 Execution.md")

        // 4. Rename destination book: Career -> Growth
        _ = try library.renameBook(at: bookB.url, to: "Growth")
        let docAfterBookRename = try DiagramDocument.load(from: standaloneInRenamedCh)
        #expect(docAfterBookRename.nodes.first?.linkedNotePath == "Growth/Archive/Q1 Execution.md")
    }
}
