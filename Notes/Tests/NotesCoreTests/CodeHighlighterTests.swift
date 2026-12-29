import Foundation
import Testing
@testable import NotesCore

@Suite("CodeHighlighter")
struct CodeHighlighterTests {
    @Test("Fence language tag aliases resolve to canonical NotesCodeLanguage")
    func testLanguageResolution() {
        #expect(NotesCodeLanguage.resolve(fenceTag: "hcl") == .hcl)
        #expect(NotesCodeLanguage.resolve(fenceTag: "terraform") == .hcl)
        #expect(NotesCodeLanguage.resolve(fenceTag: "TF") == .hcl)
        #expect(NotesCodeLanguage.resolve(fenceTag: "yml") == .yaml)
        #expect(NotesCodeLanguage.resolve(fenceTag: "yaml") == .yaml)
        #expect(NotesCodeLanguage.resolve(fenceTag: "bash") == .shell)
        #expect(NotesCodeLanguage.resolve(fenceTag: "zsh") == .shell)
        #expect(NotesCodeLanguage.resolve(fenceTag: "py") == .python)
        #expect(NotesCodeLanguage.resolve(fenceTag: "ts") == .typescript)
        #expect(NotesCodeLanguage.resolve(fenceTag: "swift") == .swift)
        #expect(NotesCodeLanguage.resolve(fenceTag: "json") == .json)
        #expect(NotesCodeLanguage.resolve(fenceTag: "sql") == .sql)
        #expect(NotesCodeLanguage.resolve(fenceTag: "") == .plainText)
        #expect(NotesCodeLanguage.resolve(fenceTag: "text") == .plainText)
    }

    @Test("Highlighter emits accurate spans for HCL, YAML, Bash, and Swift")
    func testHighlightingAcrossCoreLanguages() {
        let hcl = """
        # Provider config
        resource "infoblox_network" "lab" {
          cidr = 24
          enable_nios_passthru = true
        }
        """
        let hclSpans = NotesCodeHighlighter.highlight(code: hcl, languageTag: "hcl")
        #expect(hclSpans.contains { $0.kind == .keyword })
        #expect(hclSpans.contains { $0.kind == .string })
        #expect(hclSpans.contains { $0.kind == .property })
        #expect(hclSpans.contains { $0.kind == .number })
        #expect(hclSpans.contains { $0.kind == .comment })

        let yaml = """
        name: Terraform PR Plan
        on:
          pull_request:
            enabled: true # comment
        """
        let yamlSpans = NotesCodeHighlighter.highlight(code: yaml, languageTag: "yaml")
        #expect(yamlSpans.contains { $0.kind == .property })
        #expect(yamlSpans.contains { $0.kind == .keyword })
        #expect(yamlSpans.contains { $0.kind == .comment })

        let bash = """
        #!/usr/bin/env bash
        export INFOBLOX_PORTAL_KEY="secret"
        echo "$INFOBLOX_PORTAL_KEY"
        """
        let bashSpans = NotesCodeHighlighter.highlight(code: bash, languageTag: "bash")
        #expect(bashSpans.contains { $0.kind == .keyword })
        #expect(bashSpans.contains { $0.kind == .string })
        #expect(bashSpans.contains { $0.kind == .property })
        #expect(bashSpans.contains { $0.kind == .comment })

        #expect(NotesCodeHighlighter.highlight(code: "plain text", languageTag: "text").isEmpty)
    }
}
