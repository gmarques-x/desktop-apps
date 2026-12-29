import Foundation
import Testing
@testable import NotesCore

@Suite("MarkdownBlockCodec")
struct MarkdownBlockCodecTests {
    @Test("Round-trip all supported blocks")
    func testRoundTripAllSupportedBlocks() {
        let md = """
        # Architecture Overview

        ## Goals

        ### Constraints

        A paragraph with **bold**, *italic*, `code`, ~~strike~~, and [Docs](https://example.com).

        - First bullet
          - Nested bullet
            - Deep bullet

        1. Step one
        2. Step two
        3. Step three

        - [ ] Open task
        - [x] Done task

        > A calm quote line.

        > [!NOTE] Custom Note Title
        > Note body text.

        > [!TIP]
        > Tip body text.

        > [!IMPORTANT]
        > Important body text.

        > [!WARNING]
        > Warning body text.

        > [!CAUTION]
        > Caution body text.

        ```swift
        let answer = 42
        ```

        ---

        ![System](assets/system.diagram.json)
        """

        let doc = MarkdownBlockCodec.parse(md, pageTitle: "Other Title")
        #expect(doc.hasMatchingLeadingH1 == false)
        #expect(doc.blocks.contains { if case .heading(1, _) = $0.kind { return true }; return false })
        #expect(doc.blocks.contains { if case .heading(2, _) = $0.kind { return true }; return false })
        #expect(doc.blocks.contains { if case .heading(3, _) = $0.kind { return true }; return false })
        #expect(doc.blocks.contains { if case .bulletItem(2, _) = $0.kind { return true }; return false })
        #expect(doc.blocks.contains { if case .checklistItem(0, true, _) = $0.kind { return true }; return false })
        #expect(doc.blocks.contains { if case .checklistItem(0, false, _) = $0.kind { return true }; return false })
        #expect(doc.blocks.contains { if case .callout(.note, "Custom Note Title", _) = $0.kind { return true }; return false })
        #expect(doc.blocks.contains { if case .callout(.caution, nil, _) = $0.kind { return true }; return false })
        #expect(doc.blocks.contains { if case .codeBlock("swift", "let answer = 42") = $0.kind { return true }; return false })
        #expect(doc.blocks.contains { if case .divider = $0.kind { return true }; return false })
        #expect(doc.blocks.contains { if case .diagram("System", "assets/system.diagram.json") = $0.kind { return true }; return false })

        let out = MarkdownBlockCodec.serialize(doc)
        let reparsed = MarkdownBlockCodec.parse(out, pageTitle: "Other Title")
        #expect(reparsed.blocks.map(\.kind) == doc.blocks.map(\.kind))
        #expect(out.contains("**bold**"))
        #expect(out.contains("*italic*"))
        #expect(out.contains("`code`"))
        #expect(out.contains("~~strike~~"))
        #expect(out.contains("[Docs](https://example.com)"))
        #expect(out.contains("1. Step one\n2. Step two\n3. Step three"))
        #expect(out.contains("![System](assets/system.diagram.json)"))
    }

    @Test("Preserves raw tables, HTML, footnotes, and unclosed fence")
    func testPreservesRawTablesHTMLAndUnclosedFence() {
        let md = """
        Intro line.

        | Col A | Col B |
        | --- | --- |
        | 1 | 2 |

        <div class="custom">
        raw html
        </div>

        [^1]: Footnote body

        ![photo](images/cat.png)

        ```python
        print("unclosed")
        """

        let doc = MarkdownBlockCodec.parse(md, pageTitle: "Raw")
        let rawBlocks = doc.blocks.compactMap { block -> String? in
            if case let .rawMarkdown(raw) = block.kind { return raw }
            return nil
        }
        #expect(rawBlocks.count >= 4)

        let out = MarkdownBlockCodec.serialize(doc)
        #expect(out.contains("| Col A | Col B |"))
        #expect(out.contains("<div class=\"custom\">"))
        #expect(out.contains("[^1]: Footnote body"))
        #expect(out.contains("![photo](images/cat.png)"))
        #expect(out.contains("print(\"unclosed\")"))
    }

    @Test("Broken diagram link preserved verbatim")
    func testBrokenDiagramLinkPreserved() {
        let md = "![Missing](assets/does-not-exist.diagram.json)"
        let doc = MarkdownBlockCodec.parse(md, pageTitle: "Broken")
        #expect(doc.blocks.count == 1)
        #expect(doc.blocks[0].kind == .diagram(title: "Missing", relativePath: "assets/does-not-exist.diagram.json"))
        #expect(MarkdownBlockCodec.serialize(doc).trimmingCharacters(in: .whitespacesAndNewlines) == md)
    }

    @Test("Matching leading H1 flag and rename sync")
    func testMatchingLeadingH1FlagAndRenameSync() {
        var doc = MarkdownBlockCodec.parse("# My Page\n\nHello", pageTitle: "My Page")
        #expect(doc.hasMatchingLeadingH1 == true)
        #expect(doc.blocks.count == 1)
        #expect(doc.blocks[0].kind == .paragraph([InlineSpan(text: "Hello")]))
        #expect(MarkdownBlockCodec.serialize(doc).hasPrefix("# My Page\n\nHello"))

        doc.title = "Renamed Page"
        #expect(MarkdownBlockCodec.serialize(doc).hasPrefix("# Renamed Page\n\nHello"))

        let lower = MarkdownBlockCodec.parse("# my page\n\nHi", pageTitle: "My Page")
        #expect(lower.hasMatchingLeadingH1 == true)
        #expect(lower.blocks.count == 1)

        let nonMatching = MarkdownBlockCodec.parse("# Intro\n\nHi", pageTitle: "My Page")
        #expect(nonMatching.hasMatchingLeadingH1 == false)
        #expect(nonMatching.blocks.count == 2)
    }

    @Test("Diagram reference helpers extract and rewrite links")
    func testDiagramReferenceHelpers() {
        let md = "![A](assets/a.diagram.json)\n\nText\n\n![B](assets/b.diagram.json)"
        #expect(MarkdownBlockCodec.referencedDiagramRelativePaths(in: md) == [
            "assets/a.diagram.json",
            "assets/b.diagram.json"
        ])
        let rewritten = MarkdownBlockCodec.rewritingDiagramLink(
            in: md,
            from: "assets/a.diagram.json",
            to: "assets/a-copy.diagram.json"
        )
        #expect(rewritten.contains("![A](assets/a-copy.diagram.json)"))
        #expect(rewritten.contains("![B](assets/b.diagram.json)"))
    }

    @Test("Round-trip inline image blocks under assets/ while preserving non-assets links as rawMarkdown")
    func testInlineImageRoundTripAndFiltering() {
        let md = """
        Intro paragraph.

        ![Screenshot](assets/shot-1.png)

        ![](assets/photo.JPG)

        ![External](https://example.com/a.png)

        ![Outside](images/cat.png)

        ![Diagram](assets/flow.diagram.json)
        """

        let doc = MarkdownBlockCodec.parse(md, pageTitle: "Images")
        #expect(doc.blocks.contains { $0.kind == .image(alt: "Screenshot", relativePath: "assets/shot-1.png") })
        #expect(doc.blocks.contains { $0.kind == .image(alt: "", relativePath: "assets/photo.JPG") })
        #expect(doc.blocks.contains { $0.kind == .diagram(title: "Diagram", relativePath: "assets/flow.diagram.json") })
        #expect(doc.blocks.contains { $0.kind == .rawMarkdown("![External](https://example.com/a.png)") })
        #expect(doc.blocks.contains { $0.kind == .rawMarkdown("![Outside](images/cat.png)") })

        let imageBlock = MarkdownBlockKind.image(alt: "Hero", relativePath: "assets/hero.webp")
        #expect(imageBlock.isTextEditable == false)
        #expect(imageBlock.plainText == "Hero")

        let serialized = MarkdownBlockCodec.serialize(doc)
        let reparsed = MarkdownBlockCodec.parse(serialized, pageTitle: "Images")
        #expect(reparsed.blocks.map(\.kind) == doc.blocks.map(\.kind))
    }

    @Test("Inline asset reference helpers extract and rewrite both diagrams and images outside code fences")
    func testInlineAssetReferenceHelpers() {
        let md = """
        ```markdown
        ![FencedImg](assets/fenced.png)
        ![FencedDiag](assets/fenced.diagram.json)
        ```

        ![Shot](assets/shot.png)

        ![Flow](assets/flow.diagram.json)

        ![Dup](assets/shot.png)
        """
        #expect(MarkdownBlockCodec.referencedInlineAssetRelativePaths(in: md) == [
            "assets/shot.png",
            "assets/flow.diagram.json"
        ])
        #expect(MarkdownBlockCodec.referencedDiagramRelativePaths(in: md) == [
            "assets/flow.diagram.json"
        ])

        let rewritten = MarkdownBlockCodec.rewritingInlineAssetLink(
            in: md,
            from: "assets/shot.png",
            to: "assets/shot-copy.png"
        )
        #expect(rewritten.contains("![FencedImg](assets/fenced.png)"))
        #expect(rewritten.contains("![Shot](assets/shot-copy.png)"))
        #expect(rewritten.contains("![Dup](assets/shot-copy.png)"))
        #expect(rewritten.contains("![Flow](assets/flow.diagram.json)"))
    }

    @Test("PageUndoStack coalescing, branching, and limit")
    func testPageUndoStackCoalescingAndBranching() {
        let d0 = MarkdownDocument(title: "Doc", blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "")]))])
        let d1 = MarkdownDocument(title: "Doc", blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "H")]))])
        let d2 = MarkdownDocument(title: "Doc", blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "He")]))])
        let d3 = MarkdownDocument(title: "Doc", blocks: [MarkdownBlock(kind: .heading(level: 1, [InlineSpan(text: "He")]))])

        let stack = PageUndoStack(initial: d0, limit: 2)
        #expect(!stack.canUndo)
        stack.record(d1, coalesceKey: "typing-1")
        stack.record(d2, coalesceKey: "typing-1")
        #expect(stack.canUndo)

        let undone = stack.undo(current: d2)
        #expect(undone == d0)
        #expect(stack.canRedo)

        // New structural edit clears redo branch.
        stack.record(d3, coalesceKey: nil)
        #expect(!stack.canRedo)

        // Limit enforcement (max 2 entries in undo history).
        let d4 = MarkdownDocument(title: "Doc", blocks: [MarkdownBlock(kind: .divider)])
        let d5 = MarkdownDocument(title: "Doc", blocks: [MarkdownBlock(kind: .quote([InlineSpan(text: "q")]))])
        stack.record(d4, coalesceKey: nil)
        stack.record(d5, coalesceKey: nil)
        let u1 = stack.undo(current: d5)
        let u2 = u1.flatMap { stack.undo(current: $0) }
        #expect(u1 == d4)
        #expect(u2 == d3)
        #expect(!stack.canUndo)
    }
}
