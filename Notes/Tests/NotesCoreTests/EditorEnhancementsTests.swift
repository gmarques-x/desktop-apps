import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@Suite("EditorEnhancements")
struct EditorEnhancementsTests {
    @Test("H4 headings parse, serialize, trigger prefix conversion, and appear in outline")
    func testH4HeadingsEndToEnd() {
        let md = """
        ## Section

        ### Subsection

        #### Deep Detail with **bold**
        """
        let doc = MarkdownBlockCodec.parse(md, pageTitle: "Test")
        #expect(doc.blocks.count == 3)
        guard case let .heading(level, spans) = doc.blocks[2].kind else {
            Issue.record("Expected H4 heading block, got \(doc.blocks[2].kind)")
            return
        }
        #expect(level == 4)
        #expect(spans.map(\.text).joined() == "Deep Detail with bold")

        let serialized = MarkdownBlockCodec.serialize(doc)
        #expect(serialized.contains("#### Deep Detail with **bold**"))

        let prefix = PageEditorPrefixHelper.detectPrefix(in: "#### Details")
        #expect(prefix == PrefixConversionResult(kind: .heading(level: 4, []), remainder: "Details"))

        let outline = NotesOutlineHelper.extractHeadings(from: doc)
        #expect(outline.map(\.level) == [2, 3, 4])
        #expect(SlashCommandItem.all.contains { $0.id == "h4" })
    }

    @Test("Toggle blocks round-trip standard HTML details/summary syntax and preserve malformed HTML as raw")
    func testToggleBlockParseSerializeAndFallback() {
        let md = """
        <details>
        <summary>Runbook **Steps** with [[Target Page]]</summary>

        Step 1: Verify `plan`
        Step 2: Apply cleanly
        </details>

        <details>
        <summary>Unclosed details block
        """
        let doc = MarkdownBlockCodec.parse(md, pageTitle: "Runbook")
        #expect(doc.blocks.count == 2)

        guard case let .toggle(summary, body) = doc.blocks[0].kind else {
            Issue.record("Expected .toggle block, got \(doc.blocks[0].kind)")
            return
        }
        #expect(summary.map(\.text).joined() == "Runbook Steps with [[Target Page]]")
        #expect(body.map(\.text).joined() == "Step 1: Verify plan\nStep 2: Apply cleanly")

        // Unclosed <details> must remain preserved rawMarkdown, never dropped
        if case .rawMarkdown = doc.blocks[1].kind {
            // expected
        } else {
            Issue.record("Expected unclosed details to remain .rawMarkdown, got \(doc.blocks[1].kind)")
        }

        // Wiki-links inside toggle blocks are indexed
        let wikiTargets = NotesWikiLinkParser.extractNormalizedTargets(from: doc)
        #expect(wikiTargets.contains("target page"))

        // Round-trip serialization
        let serialized = MarkdownBlockCodec.serialize(MarkdownDocument(title: "Runbook", blocks: [doc.blocks[0]]))
        #expect(serialized.contains("<details>"))
        #expect(serialized.contains("<summary>Runbook **Steps** with [[Target Page]]</summary>"))
        #expect(serialized.contains("</details>"))
        let reparsed = MarkdownBlockCodec.parse(serialized, pageTitle: "Runbook")
        #expect(reparsed.blocks.map(\.kind) == [doc.blocks[0].kind])

        // Prefix & slash command discovery
        let togglePrefix = PageEditorPrefixHelper.detectPrefix(in: ">>> Hidden notes")
        #expect(togglePrefix == PrefixConversionResult(kind: .toggle(summary: [], body: []), remainder: "Hidden notes"))
        #expect(SlashCommandItem.all.contains { $0.id == "toggle" })
    }

    @Test("Callout title normalization trims whitespace and collapses blank titles to nil")
    func testCalloutTitleNormalization() {
        #expect(MarkdownBlock.normalizedCalloutTitle("  Custom Title  ") == "Custom Title")
        #expect(MarkdownBlock.normalizedCalloutTitle("   ") == nil)
        #expect(MarkdownBlock.normalizedCalloutTitle("") == nil)
    }
}
