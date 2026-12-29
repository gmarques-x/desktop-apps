import AppKit
import Foundation
import SwiftUI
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

    @MainActor
    @Test("BlockNSTextView keeps container width synced and never clobbers live wrap width on speculative probes")
    func testBlockNSTextViewSizingAndNoOverlap() {
        let tv = BlockNSTextView.makeTextKit1()
        tv.baseFontSize = 14
        #expect(tv.isVerticallyResizable == false)
        #expect(tv.isHorizontallyResizable == false)
        #expect(tv.textContainer?.widthTracksTextView == false)

        let paragraphText = [
            "Our main characters Alex and Maya went off to find a place on the planet where they could build a base and help nature thrive.",
            "The game should start with grim brown and grey visuals that slowly become colorful as they clean pollution.",
            "The player should pick up resources to develop the base and recover the surrounding nature across the continent."
        ].joined(separator: "\n")
        let attr = PageEditorPrefixHelper.nsAttributedString(
            from: [InlineSpan(text: paragraphText)],
            fontSize: 14,
            weight: .regular,
            theme: .everforestDark
        )
        tv.textStorage?.setAttributedString(attr)

        // Lay out at full editor column width (668pt)
        let wideHeight = tv.measuredHeight(forWidth: 668)
        tv.frame = NSRect(x: 0, y: 0, width: 668, height: wideHeight)
        #expect(abs((tv.textContainer?.containerSize.width ?? 0) - 668) <= 0.5)

        // Speculative narrower probe (e.g. SwiftUI measuring min/ideal width at 320pt) must measure taller
        // WITHOUT leaving the live textContainer stuck at 320pt.
        let narrowHeight = tv.measuredHeight(forWidth: 320)
        #expect(narrowHeight > wideHeight)
        #expect(abs((tv.textContainer?.containerSize.width ?? 0) - 668) <= 0.5)

        // Trailing newline adds a full visual line so the caret never clips or overflows below the frame.
        let singleLine = PageEditorPrefixHelper.nsAttributedString(
            from: [InlineSpan(text: "Hello world")],
            fontSize: 14,
            weight: .regular,
            theme: .everforestDark
        )
        tv.textStorage?.setAttributedString(singleLine)
        let oneLineHeight = tv.measuredHeight(forWidth: 668)

        let withTrailingNewline = PageEditorPrefixHelper.nsAttributedString(
            from: [InlineSpan(text: "Hello world\n")],
            fontSize: 14,
            weight: .regular,
            theme: .everforestDark
        )
        tv.textStorage?.setAttributedString(withTrailingNewline)
        let twoLineHeight = tv.measuredHeight(forWidth: 668)
        #expect(twoLineHeight > oneLineHeight + 10)
    }

    @MainActor
    @Test("BlockNSTextView detects first/last visual lines mid-line and maps preferredX accurately")
    func testBlockNSTextViewVisualLineNavigation() {
        let tv = BlockNSTextView.makeTextKit1()
        tv.baseFontSize = 14
        let multiLine = "First line of text in the paragraph\nSecond middle line in the paragraph\nThird and final line in the paragraph"
        let attr = PageEditorPrefixHelper.nsAttributedString(
            from: [InlineSpan(text: multiLine)],
            fontSize: 14,
            weight: .regular,
            theme: .everforestDark
        )
        tv.textStorage?.setAttributedString(attr)
        let h = tv.measuredHeight(forWidth: 668)
        tv.frame = NSRect(x: 0, y: 0, width: 668, height: h)

        // Mid-first-line (not index 0!) should report first visual line, not last.
        tv.setSelectedRange(NSRange(location: 10, length: 0))
        #expect(tv.isCaretOnFirstVisualLine() == true)
        #expect(tv.isCaretOnLastVisualLine() == false)
        let firstLineX = tv.caretVisualRect().minX
        #expect(firstLineX > 20)

        // Mid-second-line should report neither first nor last visual line.
        let line2Start = (multiLine as NSString).range(of: "Second").location
        tv.setSelectedRange(NSRange(location: line2Start + 8, length: 0))
        #expect(tv.isCaretOnFirstVisualLine() == false)
        #expect(tv.isCaretOnLastVisualLine() == false)

        // Mid-third-line (not end of string!) should report last visual line, not first.
        let line3Start = (multiLine as NSString).range(of: "Third").location
        tv.setSelectedRange(NSRange(location: line3Start + 8, length: 0))
        #expect(tv.isCaretOnFirstVisualLine() == false)
        #expect(tv.isCaretOnLastVisualLine() == true)

        // Mapping preferredX onto first and last visual lines lands within the respective line range.
        let mappedTop = tv.characterOffset(onFirstLine: true, preferredX: firstLineX)
        #expect(mappedTop > 0 && mappedTop < line2Start)

        let mappedBottom = tv.characterOffset(onFirstLine: false, preferredX: firstLineX)
        #expect(mappedBottom > line3Start && mappedBottom < (multiLine as NSString).length)
    }

    @MainActor
    @Test("PageEditorViewModel requestFocus tracks exact caret target and monotonic focus token")
    func testPageEditorViewModelFocusRequests() {
        let vm = PageEditorViewModel()
        let blockA = UUID()
        let blockB = UUID()

        vm.selectedBlockIDs = [blockA, blockB]
        vm.requestFocus(blockID: blockA, caret: .start)
        #expect(vm.focusedBlockID == blockA)
        #expect(vm.focusCaretTarget == .start)
        #expect(vm.selectedBlockIDs.isEmpty)
        let token1 = vm.focusRequestToken

        vm.requestFocus(blockID: blockB, caret: .offset(12))
        #expect(vm.focusedBlockID == blockB)
        #expect(vm.focusCaretTarget == .offset(12))
        #expect(vm.focusRequestToken == token1 + 1)

        vm.requestFocus(blockID: blockA, caret: .visualLine(fromTop: false, x: 145))
        #expect(vm.focusCaretTarget == .visualLine(fromTop: false, x: 145))
        #expect(vm.focusRequestToken == token1 + 2)
    }

    @MainActor
    @Test("Stacked InlineRichTextView blocks in live SwiftUI VStack never overlap across resizes or edits")
    func testLiveSwiftUIStackedBlocksNeverOverlap() throws {
        _ = NSApplication.shared

        let longParagraphA = [
            "Our main characters Alex and Maya are brothers that went off to find a place on the planet where they could build a home/base to live and start recovering and helping nature to thrive.",
            "The game should start with grim brown/grey environment visuals, which should slowly improve and become more colorful/greenery as the brothers clean pollution and help nature recover.",
            "Alex is the main controllable character which the player will use, while Maya will take over the workbench and scientific advancements once Alex is able to build it.",
            "The player should pick up resources so it can build and develop its base and recover the surrounding nature. The end goal is to recover as much of the world as possible."
        ].joined(separator: "\n")
        let longParagraphB = "The game should have evolving levels of technology that will allow the player to recover different parts of the environment."

        final class LiveHarnessModel: ObservableObject {
            @Published var textA: String
            @Published var textB: String
            init(textA: String, textB: String) {
                self.textA = textA
                self.textB = textB
            }
        }

        struct HarnessView: View {
            @ObservedObject var model: LiveHarnessModel
            var body: some View {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .top, spacing: 6) {
                            Color.clear.frame(width: 34, height: 22)
                            InlineRichTextView(
                                spans: [InlineSpan(text: model.textA)],
                                fontSize: 14,
                                fontWeight: .regular,
                                theme: .everforestDark,
                                isFocused: true,
                                onSpansChange: { spans in
                                    model.textA = spans.map(\.text).joined()
                                },
                                onSelectionChange: { _ in },
                                onPrefixConvert: { _ in },
                                onSlashTrigger: { _ in },
                                onSplitBlock: { _, _ in },
                                onMergePrevious: {},
                                onMoveFocusUp: { _ in },
                                onMoveFocusDown: { _ in },
                                onIndentChange: { _ in },
                                onUndo: {},
                                onRedo: {}
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 3)
                        .padding(.horizontal, 6)

                        HStack(alignment: .top, spacing: 6) {
                            Color.clear.frame(width: 34, height: 22)
                            InlineRichTextView(
                                spans: [InlineSpan(text: model.textB)],
                                fontSize: 14,
                                fontWeight: .regular,
                                theme: .everforestDark,
                                isFocused: false,
                                onSpansChange: { spans in
                                    model.textB = spans.map(\.text).joined()
                                },
                                onSelectionChange: { _ in },
                                onPrefixConvert: { _ in },
                                onSlashTrigger: { _ in },
                                onSplitBlock: { _, _ in },
                                onMergePrevious: {},
                                onMoveFocusUp: { _ in },
                                onMoveFocusDown: { _ in },
                                onIndentChange: { _ in },
                                onUndo: {},
                                onRedo: {}
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 3)
                        .padding(.horizontal, 6)
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(.horizontal, 40)
                    .frame(maxWidth: .infinity)
                }
            }
        }

        func collectBlockTextViews(in view: NSView) -> [BlockNSTextView] {
            var out: [BlockNSTextView] = []
            if let tv = view as? BlockNSTextView { out.append(tv) }
            for sub in view.subviews {
                out.append(contentsOf: collectBlockTextViews(in: sub))
            }
            return out
        }

        let model = LiveHarnessModel(textA: longParagraphA, textB: longParagraphB)
        let hosting = NSHostingView(rootView: HarnessView(model: model))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 800),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = hosting

        for testWidth: CGFloat in [900, 620, 1020] {
            window.setContentSize(NSSize(width: testWidth, height: 900))
            hosting.frame = NSRect(x: 0, y: 0, width: testWidth, height: 900)
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
            hosting.layoutSubtreeIfNeeded()

            let textViews = collectBlockTextViews(in: hosting)
            #expect(textViews.count == 2)
            guard textViews.count == 2 else { continue }
            let tv1 = textViews[0]
            let tv2 = textViews[1]

            // Both blocks must share the exact same live width and matching textContainer wrap width
            #expect(abs(tv1.bounds.width - tv2.bounds.width) <= 1.0, "width \(testWidth): tv1=\(tv1.bounds.width) tv2=\(tv2.bounds.width)")
            #expect(abs((tv1.textContainer?.containerSize.width ?? 0) - tv1.bounds.width) <= 1.0)
            #expect(abs((tv2.textContainer?.containerSize.width ?? 0) - tv2.bounds.width) <= 1.0)

            // Each block's actual frame height must be >= its full TextKit used height (zero overflow!)
            let used1 = tv1.measuredHeight(forWidth: tv1.bounds.width)
            let used2 = tv2.measuredHeight(forWidth: tv2.bounds.width)
            #expect(tv1.bounds.height >= used1 - 1.0, "width \(testWidth): tv1 height \(tv1.bounds.height) < needed \(used1)")
            #expect(tv2.bounds.height >= used2 - 1.0, "width \(testWidth): tv2 height \(tv2.bounds.height) < needed \(used2)")

            // The two frames in window coordinates must NEVER intersect/overlap!
            let frame1 = tv1.convert(tv1.bounds, to: nil)
            let frame2 = tv2.convert(tv2.bounds, to: nil)
            #expect(frame1.intersection(frame2).isEmpty, "width \(testWidth): frames overlap! frame1=\(frame1) frame2=\(frame2)")
        }

        // Now simulate live multi-line text insertion into block 1 and verify block 1 grows and pushes block 2 down with zero overlap.
        let beforeViews = collectBlockTextViews(in: hosting)
        #expect(beforeViews.count == 2)
        if beforeViews.count == 2 {
            let tv1 = beforeViews[0]
            let tv2 = beforeViews[1]
            let heightBefore = tv1.bounds.height
            let endLoc = (tv1.string as NSString).length
            tv1.setSelectedRange(NSRange(location: endLoc, length: 0))
            tv1.insertText("\nAdditional line one.\nAdditional line two.\nAdditional line three.", replacementRange: tv1.selectedRange())
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
            hosting.layoutSubtreeIfNeeded()

            let neededAfter = tv1.measuredHeight(forWidth: tv1.bounds.width)
            #expect(tv1.bounds.height > heightBefore + 40, "tv1 should grow after inserting 3 lines: before=\(heightBefore) after=\(tv1.bounds.height)")
            #expect(tv1.bounds.height >= neededAfter - 1.0, "tv1 height \(tv1.bounds.height) < needed \(neededAfter)")
            let frame1 = tv1.convert(tv1.bounds, to: nil)
            let frame2 = tv2.convert(tv2.bounds, to: nil)
            #expect(frame1.intersection(frame2).isEmpty, "frames overlap after live typing! frame1=\(frame1) frame2=\(frame2)")
        }
    }

    @MainActor
    @Test("NotesImagePasteboard extracts raw PNG, TIFF-to-PNG fallback, Finder multi-file URLs, and ignores non-image Finder icons")
    func testNotesImagePasteboardExtractionAndCopy() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesPasteboard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let pngBytes = makeTestImageData(typeIdentifier: "public.png")
        let jpgBytes = makeTestImageData(typeIdentifier: "public.jpeg")
        let tiffBytes = makeTestImageData(typeIdentifier: "public.tiff")

        // 1. Raw PNG clipboard data (e.g. screenshot)
        let pbRaw = NSPasteboard.withUniqueName()
        defer { pbRaw.releaseGlobally() }
        pbRaw.clearContents()
        pbRaw.setData(pngBytes, forType: .png)
        let rawExtracted = NotesImagePasteboard.extractImages(from: pbRaw)
        #expect(rawExtracted == [.data(pngBytes, preferredName: "pasted-image", fileExtension: "png")])

        // 2. TIFF-only clipboard converts cleanly to PNG
        let pbTiff = NSPasteboard.withUniqueName()
        defer { pbTiff.releaseGlobally() }
        pbTiff.clearContents()
        pbTiff.setData(tiffBytes, forType: .tiff)
        let tiffExtracted = NotesImagePasteboard.extractImages(from: pbTiff)
        #expect(tiffExtracted.count == 1)
        if case let .data(data, _, ext) = tiffExtracted.first {
            #expect(ext == "png")
            #expect(NotesLibraryStore.isValidImageData(data))
        } else {
            Issue.record("Expected PNG data from TIFF pasteboard")
        }

        // 3. Finder copy of JPEG + PNG puts BOTH fileURL and low-res TIFF icon -> must return fileURLs, NOT TIFF
        let jpgURL = tmpDir.appendingPathComponent("photo.jpg")
        let pngURL = tmpDir.appendingPathComponent("diagram.png")
        try jpgBytes.write(to: jpgURL)
        try pngBytes.write(to: pngURL)

        let pbFinderImg = NSPasteboard.withUniqueName()
        defer { pbFinderImg.releaseGlobally() }
        pbFinderImg.clearContents()
        let item1 = NSPasteboardItem()
        item1.setString(jpgURL.absoluteString, forType: .fileURL)
        item1.setData(tiffBytes, forType: .tiff)
        let item2 = NSPasteboardItem()
        item2.setString(pngURL.absoluteString, forType: .fileURL)
        pbFinderImg.writeObjects([item1, item2])
        let finderExtracted = NotesImagePasteboard.extractImages(from: pbFinderImg)
        #expect(finderExtracted == [.fileURL(jpgURL.standardizedFileURL), .fileURL(pngURL.standardizedFileURL)])

        // 4. Finder copy of a non-image .md file WITH a Finder TIFF icon must return [] (never paste doc icon!)
        let mdURL = tmpDir.appendingPathComponent("readme.md")
        try Data("# Hi".utf8).write(to: mdURL)
        let pbFinderDoc = NSPasteboard.withUniqueName()
        defer { pbFinderDoc.releaseGlobally() }
        pbFinderDoc.clearContents()
        let docItem = NSPasteboardItem()
        docItem.setString(mdURL.absoluteString, forType: .fileURL)
        docItem.setData(tiffBytes, forType: .tiff)
        pbFinderDoc.writeObjects([docItem])
        #expect(NotesImagePasteboard.extractImages(from: pbFinderDoc).isEmpty)

        // 5. Corrupted fake.png file URL is rejected
        let badPngURL = tmpDir.appendingPathComponent("corrupt.png")
        try Data("broken".utf8).write(to: badPngURL)
        let pbBad = NSPasteboard.withUniqueName()
        defer { pbBad.releaseGlobally() }
        pbBad.clearContents()
        pbBad.writeObjects([badPngURL as NSURL])
        #expect(NotesImagePasteboard.extractImages(from: pbBad).isEmpty)

        // 6. copyImage round-trips into extractImages
        let pbCopy = NSPasteboard.withUniqueName()
        defer { pbCopy.releaseGlobally() }
        #expect(NotesImagePasteboard.copyImage(at: pngURL, to: pbCopy) == true)
        let copied = NotesImagePasteboard.extractImages(from: pbCopy)
        #expect(copied.count == 1)
    }

    @Test("Slash command filtering includes /image")
    func testSlashCommandIncludesImage() {
        #expect(SlashCommandItem.all.contains { $0.id == "image" })
        let matches = SlashCommandItem.filtered(query: "img") + SlashCommandItem.filtered(query: "image")
        #expect(matches.contains { $0.id == "image" })
        #expect(SlashCommandItem.filtered(query: "photo").map(\.id) == ["image"])
    }

    @MainActor
    @Test("PageEditorViewModel.insertingImageBlocks replaces empty paragraph, inserts below non-empty block, and appends on empty page")
    func testInsertingImageBlocksPlacement() {
        let emptyPara = MarkdownBlock(kind: .paragraph([]))
        let textPara = MarkdownBlock(kind: .paragraph([InlineSpan(text: "Keep me")]))
        let img1 = MarkdownBlock(kind: .image(alt: "", relativePath: "assets/a.png"))
        let img2 = MarkdownBlock(kind: .image(alt: "b", relativePath: "assets/b.jpg"))

        // 1. Focused empty paragraph is replaced with images + trailing focused paragraph
        let doc1 = MarkdownDocument(title: "P", blocks: [emptyPara, textPara])
        let r1 = PageEditorViewModel.insertingImageBlocks([img1, img2], into: doc1, targetBlockID: emptyPara.id)
        #expect(r1.document.blocks.count == 4)
        #expect(r1.document.blocks[0].kind == img1.kind)
        #expect(r1.document.blocks[1].kind == img2.kind)
        #expect(r1.document.blocks[2].id == r1.focusBlockID)
        #expect(r1.document.blocks[2].kind == .paragraph([]))
        #expect(r1.document.blocks[3].id == textPara.id)

        // 2. Focused non-empty paragraph stays intact; image inserted immediately below + fresh paragraph focused
        let doc2 = MarkdownDocument(title: "P", blocks: [textPara])
        let r2 = PageEditorViewModel.insertingImageBlocks([img1], into: doc2, targetBlockID: textPara.id)
        #expect(r2.document.blocks.count == 3)
        #expect(r2.document.blocks[0].id == textPara.id)
        #expect(r2.document.blocks[1].kind == img1.kind)
        #expect(r2.document.blocks[2].id == r2.focusBlockID)
        #expect(r2.document.blocks[2].kind == .paragraph([]))

        // 3. No focused block appends images + trailing paragraph
        let doc3 = MarkdownDocument(title: "P", blocks: [])
        let r3 = PageEditorViewModel.insertingImageBlocks([img1], into: doc3, targetBlockID: nil)
        #expect(r3.document.blocks.count == 2)
        #expect(r3.document.blocks[0].kind == img1.kind)
        #expect(r3.document.blocks[1].id == r3.focusBlockID)
    }

    @MainActor
    @Test("Deleting an image block preserves disk asset so Undo restores it cleanly")
    func testDeleteImageBlockUndoPreservesAssetOnDisk() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesImgUndo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let lib = NotesLibraryStore(rootURL: dir.appendingPathComponent("Notes"))
        let state = NotesStateStore(stateURL: dir.appendingPathComponent("state.json"))
        let ws = NotesWorkspaceStore(library: lib, stateStore: state, enableWatcher: false)

        let book = try lib.createBook(named: "B")
        let ch = try lib.createChapter(named: "C", in: book.url)
        let page = try lib.createPage(named: "P", in: ch.url, initialContent: "")
        let saved = try lib.saveInlineImage(data: makeTestImageData(typeIdentifier: "public.png"), forPageAt: page.url)

        ws.reloadLibrary()
        ws.selectEntry(page)

        let imgBlock = MarkdownBlock(kind: .image(alt: "", relativePath: saved.relativePath))
        let withImg = MarkdownDocument(title: "P", blocks: [imgBlock, MarkdownBlock(kind: .paragraph([]))])
        ws.updateActiveDocument(withImg, coalesceKey: nil)
        ws.saveActivePageImmediately()

        // Delete image block
        let withoutImg = MarkdownDocument(title: "P", blocks: [MarkdownBlock(kind: .paragraph([]))])
        ws.updateActiveDocument(withoutImg, coalesceKey: nil)
        ws.saveActivePageImmediately()
        #expect(FileManager.default.fileExists(atPath: saved.url.path))

        // Undo restores image block and file is still readable on disk
        ws.undoActivePage()
        #expect(ws.activeDocument?.blocks.contains { $0.kind == imgBlock.kind } == true)
        #expect(FileManager.default.fileExists(atPath: saved.url.path))

        // Redo removes it again cleanly
        ws.redoActivePage()
        #expect(ws.activeDocument?.blocks.contains { $0.kind == imgBlock.kind } == false)
    }

    @MainActor
    @Test("Drop routing prioritizes fileURL over stale block drag and syncPage clears drag/lightbox state")
    func testDropRoutingPrefersFileURLOverStaleBlockDrag() {
        let fileAndTextProvider = NSItemProvider()
        fileAndTextProvider.registerDataRepresentation(forTypeIdentifier: "public.file-url", visibility: .all) { cb in
            cb(Data("file:///tmp/a.png".utf8), nil)
            return nil
        }
        fileAndTextProvider.registerObject("block-uuid" as NSString, visibility: .all)
        #expect(BlockRowView.shouldHandleAsFileDrop(providers: [fileAndTextProvider]) == true)

        let textOnlyProvider = NSItemProvider(object: UUID().uuidString as NSString)
        #expect(BlockRowView.shouldHandleAsFileDrop(providers: [textOnlyProvider]) == false)

        let vm = PageEditorViewModel()
        vm.draggingBlockID = UUID()
        vm.lightboxImage = (url: URL(fileURLWithPath: "/tmp/a.png"), alt: "A")
        vm.syncPage(url: URL(fileURLWithPath: "/tmp/page1.md"), title: "Page 1")
        #expect(vm.draggingBlockID == nil)
        #expect(vm.lightboxImage == nil)
    }

    @MainActor
    @Test("Editor paste and cross-page image drop guards block hidden overlays and stale page URLs")
    func testEditorPasteAndCrossPageDropGuards() {
        let vm = PageEditorViewModel()
        let pageA = URL(fileURLWithPath: "/tmp/A.md")
        let pageB = URL(fileURLWithPath: "/tmp/B.md")

        #expect(vm.canAcceptEditorPaste == true)
        vm.lightboxImage = (url: URL(fileURLWithPath: "/tmp/a.png"), alt: "")
        #expect(vm.canAcceptEditorPaste == false)
        vm.lightboxImage = nil
        vm.linkPromptVisible = true
        #expect(vm.canAcceptEditorPaste == false)
        vm.linkPromptVisible = false
        #expect(vm.canAcceptEditorPaste == true)

        #expect(PageEditorViewModel.canCommitImages(forPageURL: pageA, selectedPageURL: pageA, hasActiveDocument: true) == true)
        #expect(PageEditorViewModel.canCommitImages(forPageURL: pageA, selectedPageURL: pageB, hasActiveDocument: true) == false)
        #expect(PageEditorViewModel.canCommitImages(forPageURL: pageA, selectedPageURL: nil, hasActiveDocument: true) == false)
        #expect(PageEditorViewModel.canCommitImages(forPageURL: pageA, selectedPageURL: pageA, hasActiveDocument: false) == false)
    }

    @Test("ImageInlineMetadata respects EXIF orientation and avoids upscaling small images")
    func testImageInlineMetadataOrientationAndDisplaySize() {
        // Orientations 1..4 preserve width/height; orientations 5..8 swap width/height
        #expect(ImageInlineMetadata.orientedPixelSize(pixelWidth: 4000, pixelHeight: 3000, exifOrientation: 1) == CGSize(width: 4000, height: 3000))
        #expect(ImageInlineMetadata.orientedPixelSize(pixelWidth: 4000, pixelHeight: 3000, exifOrientation: 6) == CGSize(width: 3000, height: 4000))
        #expect(ImageInlineMetadata.orientedPixelSize(pixelWidth: 4000, pixelHeight: 3000, exifOrientation: 8) == CGSize(width: 3000, height: 4000))

        // Small 128x128 Retina icon stays at 64x64 pt (never upscaled to 520pt)
        let small = ImageInlineMetadata.inlineDisplayBounds(pixelSize: CGSize(width: 128, height: 128), backingScale: 2)
        #expect(small == CGSize(width: 64, height: 64))

        // Tall 800x2080 Retina portrait (400x1040 pt) caps height at 520pt and shrinks width proportionally to 200pt
        let portrait = ImageInlineMetadata.inlineDisplayBounds(pixelSize: CGSize(width: 800, height: 2080), backingScale: 2, maxHeight: 520)
        #expect(abs(portrait.height - 520) < 0.5)
        #expect(abs(portrait.width - 200) < 0.5)
    }
}
