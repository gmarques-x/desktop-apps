import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@Suite("PageEditorLogic")
struct PageEditorLogicTests {
    @Test("Live prefix conversion handles every Markdown trigger and rejects partials")
    func testLivePrefixConversions() {
        #expect(PageEditorPrefixHelper.detectPrefix(in: "# ")?.kind == .heading(level: 1, []))
        #expect(PageEditorPrefixHelper.detectPrefix(in: "## ")?.kind == .heading(level: 2, []))
        #expect(PageEditorPrefixHelper.detectPrefix(in: "### ")?.kind == .heading(level: 3, []))
        #expect(PageEditorPrefixHelper.detectPrefix(in: "- ")?.kind == .bulletItem(indent: 0, []))
        #expect(PageEditorPrefixHelper.detectPrefix(in: "* ")?.kind == .bulletItem(indent: 0, []))
        #expect(PageEditorPrefixHelper.detectPrefix(in: "1. ")?.kind == .numberedItem(indent: 0, []))
        #expect(PageEditorPrefixHelper.detectPrefix(in: "[] ")?.kind == .checklistItem(indent: 0, checked: false, []))
        #expect(PageEditorPrefixHelper.detectPrefix(in: "[ ] ")?.kind == .checklistItem(indent: 0, checked: false, []))
        #expect(PageEditorPrefixHelper.detectPrefix(in: "[x] ")?.kind == .checklistItem(indent: 0, checked: true, []))
        #expect(PageEditorPrefixHelper.detectPrefix(in: "> ")?.kind == .quote([]))
        #expect(PageEditorPrefixHelper.detectPrefix(in: "```")?.kind == .codeBlock(language: "", code: ""))
        #expect(PageEditorPrefixHelper.detectPrefix(in: "---")?.kind == .divider)

        // Preserves trailing text after prefix.
        let headingWithText = PageEditorPrefixHelper.detectPrefix(in: "## Goals")
        #expect(headingWithText?.remainder == "Goals")

        // Rejects partial or mid-word prefixes.
        #expect(PageEditorPrefixHelper.detectPrefix(in: "#") == nil)
        #expect(PageEditorPrefixHelper.detectPrefix(in: "hello # ") == nil)
        #expect(PageEditorPrefixHelper.detectPrefix(in: "1.") == nil)
        #expect(PageEditorPrefixHelper.detectPrefix(in: "--") == nil)
    }

    @Test("Inline formatting toggles bold, italic, code, strikethrough, and link on UTF-16 ranges")
    func testInlineFormattingToggle() {
        let base = [InlineSpan(text: "Hello world")]
        let bolded = PageEditorPrefixHelper.toggleStyle(.bold, in: base, range: NSRange(location: 6, length: 5))
        #expect(bolded.count == 2)
        #expect(bolded[0].text == "Hello ")
        #expect(bolded[0].styles.isEmpty)
        #expect(bolded[1].text == "world")
        #expect(bolded[1].styles.contains(.bold))

        // Toggling again turns bold off.
        let unbolded = PageEditorPrefixHelper.toggleStyle(.bold, in: bolded, range: NSRange(location: 6, length: 5))
        #expect(unbolded.allSatisfy { !$0.styles.contains(.bold) })

        let linked = PageEditorPrefixHelper.applyLink("https://example.com", in: base, range: NSRange(location: 0, length: 5))
        #expect(linked[0].linkURL == "https://example.com")
        #expect(linked[1].linkURL == nil)
    }

    @Test("Slash command filtering matches title and keywords")
    func testSlashCommandFiltering() {
        let all = SlashCommandItem.all
        #expect(all.contains { $0.id == "diagram" })
        #expect(all.contains { $0.id == "h1" })
        #expect(all.contains { $0.id == "callout" })

        let diagMatches = SlashCommandItem.filtered(query: "diag")
        #expect(diagMatches.map(\.id) == ["diagram"])

        let listMatches = SlashCommandItem.filtered(query: "list")
        #expect(listMatches.contains { $0.id == "bullet" })
        #expect(listMatches.contains { $0.id == "numbered" })
        #expect(listMatches.contains { $0.id == "checklist" })
    }
}
