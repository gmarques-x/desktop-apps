import AppKit
import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@Suite("PageEditorRedesign")
struct PageEditorRedesignTests {
    // MARK: - Typography & Measure

    @Test("Typography scales proportionally from editorFontSize and clamps safely")
    func testTypographyScalingAndClamping() {
        #expect(NotesEditorMetrics.writingMeasure == 650)

        let base = NotesEditorTypography(editorFontSize: 15)
        let larger = NotesEditorTypography(editorFontSize: 19)
        let clampedLow = NotesEditorTypography(editorFontSize: 4)
        let clampedHigh = NotesEditorTypography(editorFontSize: 99)

        #expect(base.bodySize == 15)
        #expect(base.titleSize >= 32)
        #expect(larger.bodySize == 19)
        #expect(larger.h1Size > base.h1Size)
        #expect(larger.h2Size > base.h2Size)
        #expect(larger.quoteSize > base.quoteSize)
        #expect(clampedLow.bodySize == CGFloat(NotesEditorTypography.minBodySize))
        #expect(clampedHigh.bodySize == CGFloat(NotesEditorTypography.maxBodySize))
        #expect(NotesEditorTypography.lineSpacing(for: base.bodySize) >= 5)
    }

    // MARK: - Checklist Progress

    @Test("Checklist metrics attach run progress to preceding heading or standalone lead item")
    func testChecklistProgressAnalysis() {
        let heading = MarkdownBlock(kind: .heading(level: 2, [InlineSpan(text: "Before heading out")]))
        let task1 = MarkdownBlock(kind: .checklistItem(indent: 0, checked: true, [InlineSpan(text: "Pack batteries")]))
        let task2 = MarkdownBlock(kind: .checklistItem(indent: 0, checked: false, [InlineSpan(text: "Check audio levels")]))
        let task3 = MarkdownBlock(kind: .checklistItem(indent: 0, checked: false, [InlineSpan(text: "Test headphones")]))
        let spacer = MarkdownBlock(kind: .paragraph([InlineSpan(text: "Notes")]))
        let solo1 = MarkdownBlock(kind: .checklistItem(indent: 0, checked: true, [InlineSpan(text: "Done A")]))
        let solo2 = MarkdownBlock(kind: .checklistItem(indent: 0, checked: true, [InlineSpan(text: "Done B")]))

        let progress = NotesChecklistMetrics.analyze(blocks: [heading, task1, task2, task3, spacer, solo1, solo2])

        #expect(progress.headingStats[heading.id] == ChecklistRunStats(completed: 1, total: 3))
        #expect(progress.headingStats[heading.id]?.label == "1 of 3")
        #expect(progress.headingStats[heading.id]?.isComplete == false)
        #expect(progress.standaloneLeadStats[task1.id] == nil)

        #expect(progress.standaloneLeadStats[solo1.id] == ChecklistRunStats(completed: 2, total: 2))
        #expect(progress.standaloneLeadStats[solo1.id]?.isComplete == true)
        #expect(progress.standaloneLeadStats[solo2.id] == nil)

        #expect(progress.overall == ChecklistRunStats(completed: 3, total: 5))
    }

    // MARK: - Wiki Links

    @Test("Wiki link parser handles UTF-16 ranges, aliases, and rejects malformed links")
    func testWikiLinkMatchingAndRouting() {
        let text = "🎧 See [[Field Recording Kit]] and [[Porto Weekend|Porto trip]] plus [[]] and [[bad [nested]]]."
        let matches = NotesWikiLinkHelper.matches(in: text)

        #expect(matches.count == 2)
        #expect(matches[0].target == "Field Recording Kit")
        #expect(matches[0].displayText == "Field Recording Kit")
        #expect((text as NSString).substring(with: matches[0].utf16Range) == "[[Field Recording Kit]]")

        #expect(matches[1].target == "Porto Weekend")
        #expect(matches[1].displayText == "Porto trip")
        #expect((text as NSString).substring(with: matches[1].utf16Range) == "[[Porto Weekend|Porto trip]]")

        let url = NotesWikiLinkHelper.internalURL(for: "Field Recording Kit")
        #expect(url != nil)
        #expect(url.flatMap { NotesWikiLinkHelper.wikiTitle(from: $0) } == "Field Recording Kit")
        #expect(NotesWikiLinkHelper.wikiTitle(from: URL(string: "https://example.com")!) == nil)
    }

    @Test("Inline wiki links receive clickable link attributes without mutating serialized spans")
    func testInlineWikiLinkAttributedRoundTripLossless() {
        let spans = [
            InlineSpan(text: "Review [[Design Notes]] and "),
            InlineSpan(text: "[[NotCodeLink]]", styles: [.code]),
            InlineSpan(text: " or "),
            InlineSpan(text: "[[ExplicitLink]]", linkURL: "https://example.com")
        ]
        let attr = PageEditorPrefixHelper.nsAttributedString(
            from: spans,
            fontSize: 15,
            weight: .regular,
            theme: .everforestDark
        )

        // Check prose wiki link carries internal notes-wiki URL.
        let wikiRange = (attr.string as NSString).range(of: "[[Design Notes]]")
        #expect(wikiRange.location != NSNotFound)
        let proseLink = attr.attribute(.link, at: wikiRange.location, effectiveRange: nil)
        #expect(proseLink.flatMap { NotesWikiLinkHelper.wikiTitle(from: $0) } == "Design Notes")

        // Check code span is NOT turned into a clickable wiki link.
        let codeRange = (attr.string as NSString).range(of: "[[NotCodeLink]]")
        #expect(attr.attribute(.link, at: codeRange.location, effectiveRange: nil) == nil)

        // Check explicit markdown link keeps its external URL.
        let explicitRange = (attr.string as NSString).range(of: "[[ExplicitLink]]")
        let explicitLink = attr.attribute(.link, at: explicitRange.location, effectiveRange: nil) as? URL
        #expect(explicitLink?.absoluteString == "https://example.com")

        // Converting back to spans must NOT corrupt [[Design Notes]] into a markdown linkURL.
        let roundTripped = PageEditorPrefixHelper.spans(from: attr)
        #expect(roundTripped == spans)
    }

    @Test("Refreshing wiki link attributes in NSTextStorage adds and removes links cleanly")
    func testRefreshWikiLinkAttributesInStorage() {
        let initial = PageEditorPrefixHelper.nsAttributedString(
            from: [InlineSpan(text: "Hello [[Alpha]]")],
            fontSize: 15,
            weight: .regular,
            theme: .everforestDark
        )
        let storage = NSTextStorage(attributedString: initial)

        // Remove closing bracket -> wiki link attribute must be cleared.
        storage.replaceCharacters(in: NSRange(location: storage.length - 1, length: 1), with: "")
        PageEditorPrefixHelper.refreshWikiLinkAttributes(in: storage, theme: .everforestDark, strikethroughAll: false)
        let brokenRange = (storage.string as NSString).range(of: "[[Alpha]")
        #expect(storage.attribute(.link, at: brokenRange.location, effectiveRange: nil) == nil)

        // Restore closing bracket -> wiki link attribute returns cleanly.
        storage.replaceCharacters(in: NSRange(location: storage.length, length: 0), with: "]")
        PageEditorPrefixHelper.refreshWikiLinkAttributes(in: storage, theme: .everforestDark, strikethroughAll: false)
        let fixedRange = (storage.string as NSString).range(of: "[[Alpha]]")
        let linkAttr = storage.attribute(.link, at: fixedRange.location, effectiveRange: nil)
        #expect(linkAttr.flatMap { NotesWikiLinkHelper.wikiTitle(from: $0) } == "Alpha")
    }

    // MARK: - Stale Title Rename Guard

    @Test("PageEditorViewModel prevents stale title rename across page changes")
    @MainActor
    func testStaleTitleRenamePreventedOnPageChange() {
        let pageA = URL(fileURLWithPath: "/tmp/notes-test/Page A.md")
        let pageB = URL(fileURLWithPath: "/tmp/notes-test/Page B.md")

        let vm = PageEditorViewModel()
        vm.syncPage(url: pageA, title: "Page A")

        // Unedited title should not trigger rename.
        #expect(vm.pendingTitleRename(for: pageA, selectedPageURL: pageA, activeDocumentTitle: "Page A") == nil)

        // Editing title on page A produces a pending rename for page A only.
        vm.updateTitleDraft("Page A Renamed", for: pageA)
        #expect(vm.pendingTitleRename(for: pageA, selectedPageURL: pageA, activeDocumentTitle: "Page A") == "Page A Renamed")

        // If store already moved to page B, stale commit for page A or page B must be ignored.
        #expect(vm.pendingTitleRename(for: pageA, selectedPageURL: pageB, activeDocumentTitle: "Page B") == nil)
        #expect(vm.pendingTitleRename(for: pageB, selectedPageURL: pageB, activeDocumentTitle: "Page B") == nil)

        // Syncing to page B resets dirty state and draft text.
        vm.syncPage(url: pageB, title: "Page B")
        #expect(vm.titleDraft == "Page B")
        #expect(vm.isTitleDirty == false)
        #expect(vm.pendingTitleRename(for: pageB, selectedPageURL: pageB, activeDocumentTitle: "Page B") == nil)

        // Whitespace-only title is never committed.
        vm.updateTitleDraft("   \n  ", for: pageB)
        #expect(vm.pendingTitleRename(for: pageB, selectedPageURL: pageB, activeDocumentTitle: "Page B") == nil)

        // Draft edit for wrong URL is ignored.
        vm.updateTitleDraft("Wrong Page", for: pageA)
        #expect(vm.titleDraft == "   \n  ")
    }

    // MARK: - Quick Capture & Global HotKey

    @Test("Quick capture validator rejects whitespace-only text and normalizes newlines")
    func testQuickCaptureValidation() {
        #expect(NotesQuickCaptureValidator.normalizedCaptureText("") == nil)
        #expect(NotesQuickCaptureValidator.normalizedCaptureText("   \t\r\n  ") == nil)
        #expect(NotesQuickCaptureValidator.normalizedCaptureText("  Buy tape\r\nCheck mic  ") == "Buy tape\nCheck mic")
    }

    @Test("Global hotkey controller registers, invokes callback, unregisters, and handles conflicts gracefully")
    @MainActor
    func testGlobalHotKeyRegistrationAndConflict() {
        final class MockHandle: GlobalHotKeyRegistrationHandle, @unchecked Sendable {
            private let lock = NSLock()
            private var unregistered = false
            var wasUnregistered: Bool { lock.withLock { unregistered } }
            func unregister() { lock.withLock { unregistered = true } }
        }

        final class MockBackend: GlobalHotKeyBackend, @unchecked Sendable {
            private let lock = NSLock()
            private var mode: Mode
            private var storedTrigger: (@MainActor () -> Void)?
            let handle = MockHandle()

            enum Mode: Sendable {
                case succeed
                case conflict(OSStatus)
                case fail(OSStatus)
            }

            init(mode: Mode) { self.mode = mode }

            func register(
                binding: GlobalHotKeyBinding,
                onPress: @escaping @MainActor () -> Void
            ) -> Result<any GlobalHotKeyRegistrationHandle, GlobalHotKeyRegistrationError> {
                lock.withLock { storedTrigger = onPress }
                switch mode {
                case .succeed:
                    return .success(handle)
                case let .conflict(status):
                    return .failure(.conflict(status))
                case let .fail(status):
                    return .failure(.systemError(status))
                }
            }

            @MainActor
            func simulatePress() {
                let fn = lock.withLock { storedTrigger }
                fn?()
            }
        }

        // 1. Success path
        let successBackend = MockBackend(mode: .succeed)
        let controller = NotesGlobalHotKeyController(backend: successBackend)
        var triggerCount = 0
        let state = controller.register(binding: .defaultQuickCapture) {
            triggerCount += 1
        }
        #expect(state == .registered(shortcut: "⌃⌥⌘N"))
        #expect(controller.state.isRegistered == true)
        successBackend.simulatePress()
        #expect(triggerCount == 1)

        controller.unregister()
        #expect(successBackend.handle.wasUnregistered == true)
        #expect(controller.state == .unregistered)

        // 2. Conflict path (e.g. eventHotKeyExistsErr = -9878)
        let conflictBackend = MockBackend(mode: .conflict(-9878))
        let conflictController = NotesGlobalHotKeyController(backend: conflictBackend)
        let conflictState = conflictController.register(binding: .defaultQuickCapture) {}
        #expect(conflictState == .conflict(shortcut: "⌃⌥⌘N", status: -9878))
        #expect(conflictController.state.isRegistered == false)

        // 3. System failure path
        let failBackend = MockBackend(mode: .fail(-50))
        let failController = NotesGlobalHotKeyController(backend: failBackend)
        let failState = failController.register(binding: .defaultQuickCapture) {}
        #expect(failState == .failed(shortcut: "⌃⌥⌘N", status: -50))
        #expect(failController.state.isRegistered == false)
    }

    @Test("Slash command filtering matches title, subtitle, and keywords")
    func testSlashCommandFiltering() {
        #expect(SlashCommandItem.filtered(query: "").count == SlashCommandItem.all.count)
        #expect(SlashCommandItem.filtered(query: "todo").contains(where: { $0.id == "checklist" }))
        #expect(SlashCommandItem.filtered(query: "blockquote").contains(where: { $0.id == "quote" }))
        #expect(SlashCommandItem.filtered(query: "nonexistent-xyz").isEmpty)
    }
}
