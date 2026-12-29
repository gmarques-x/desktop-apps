import Foundation

public enum NotesCodeLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case plainText
    case hcl
    case yaml
    case json
    case shell
    case swift
    case python
    case javascript
    case typescript
    case go
    case rust
    case sql
    case html
    case css
    case toml
    case markdown
    case dockerfile
    case makefile
    case c
    case cpp
    case java
    case kotlin
    case ruby
    case php
    case lua
    case graphql
    case protobuf

    public var id: String { rawValue }

    public var fenceTag: String {
        switch self {
        case .plainText: return ""
        case .hcl: return "hcl"
        case .yaml: return "yaml"
        case .json: return "json"
        case .shell: return "bash"
        case .swift: return "swift"
        case .python: return "python"
        case .javascript: return "js"
        case .typescript: return "ts"
        case .go: return "go"
        case .rust: return "rust"
        case .sql: return "sql"
        case .html: return "html"
        case .css: return "css"
        case .toml: return "toml"
        case .markdown: return "markdown"
        case .dockerfile: return "dockerfile"
        case .makefile: return "makefile"
        case .c: return "c"
        case .cpp: return "cpp"
        case .java: return "java"
        case .kotlin: return "kotlin"
        case .ruby: return "ruby"
        case .php: return "php"
        case .lua: return "lua"
        case .graphql: return "graphql"
        case .protobuf: return "proto"
        }
    }

    public var displayName: String {
        switch self {
        case .plainText: return "Plain Text"
        case .hcl: return "HCL / Terraform"
        case .yaml: return "YAML"
        case .json: return "JSON"
        case .shell: return "Bash / Shell"
        case .swift: return "Swift"
        case .python: return "Python"
        case .javascript: return "JavaScript"
        case .typescript: return "TypeScript"
        case .go: return "Go"
        case .rust: return "Rust"
        case .sql: return "SQL"
        case .html: return "HTML / XML"
        case .css: return "CSS"
        case .toml: return "TOML / INI"
        case .markdown: return "Markdown"
        case .dockerfile: return "Dockerfile"
        case .makefile: return "Makefile"
        case .c: return "C"
        case .cpp: return "C++"
        case .java: return "Java"
        case .kotlin: return "Kotlin"
        case .ruby: return "Ruby"
        case .php: return "PHP"
        case .lua: return "Lua"
        case .graphql: return "GraphQL"
        case .protobuf: return "Protobuf"
        }
    }

    /// Common curated choices shown in the code block header quick-picker.
    public static let pickerPresets: [NotesCodeLanguage] = [
        .plainText, .hcl, .yaml, .json, .shell, .swift, .python,
        .typescript, .javascript, .go, .rust, .sql, .toml, .dockerfile, .markdown
    ]

    public static func resolve(fenceTag: String) -> NotesCodeLanguage {
        let lower = fenceTag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch lower {
        case "", "text", "txt", "plain", "plaintext":
            return .plainText
        case "hcl", "tf", "terraform", "tfvars":
            return .hcl
        case "yml", "yaml":
            return .yaml
        case "json", "jsonc", "jsonl":
            return .json
        case "sh", "bash", "zsh", "shell", "fish", "console", "terminal":
            return .shell
        case "swift":
            return .swift
        case "py", "python", "python3":
            return .python
        case "js", "jsx", "javascript", "mjs", "cjs":
            return .javascript
        case "ts", "tsx", "typescript":
            return .typescript
        case "go", "golang":
            return .go
        case "rs", "rust":
            return .rust
        case "sql", "pgsql", "postgres", "sqlite", "mysql":
            return .sql
        case "html", "htm", "xml", "svg", "plist":
            return .html
        case "css", "scss", "sass", "less":
            return .css
        case "toml", "ini", "conf", "cfg":
            return .toml
        case "md", "markdown", "mdx":
            return .markdown
        case "dockerfile", "docker":
            return .dockerfile
        case "make", "makefile", "mk":
            return .makefile
        case "c", "h":
            return .c
        case "cpp", "c++", "cc", "cxx", "hpp":
            return .cpp
        case "java":
            return .java
        case "kt", "kotlin":
            return .kotlin
        case "rb", "ruby":
            return .ruby
        case "php":
            return .php
        case "lua":
            return .lua
        case "graphql", "gql":
            return .graphql
        case "proto", "protobuf":
            return .protobuf
        default:
            return .plainText
        }
    }
}

public enum NotesCodeTokenKind: Equatable, Sendable {
    case keyword
    case string
    case comment
    case number
    case type
    case function
    case property
    case preprocessor
    case heading
    case tag
}

public struct NotesCodeHighlightSpan: Equatable, Sendable {
    public let range: NSRange
    public let kind: NotesCodeTokenKind

    public init(range: NSRange, kind: NotesCodeTokenKind) {
        self.range = range
        self.kind = kind
    }
}

public enum NotesCodeHighlighter {
    public static let maxHighlightCharacters = 80_000

    private struct Rule {
        let regex: NSRegularExpression
        let kind: NotesCodeTokenKind
        let captureGroup: Int
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var ruleCache: [NotesCodeLanguage: [Rule]] = [:]

    public static func highlight(code: String, languageTag: String) -> [NotesCodeHighlightSpan] {
        highlight(code: code, language: NotesCodeLanguage.resolve(fenceTag: languageTag))
    }

    /// Returns ordered spans where later spans override earlier ones (strings and comments always win).
    public static func highlight(code: String, language: NotesCodeLanguage) -> [NotesCodeHighlightSpan] {
        guard language != .plainText, !code.isEmpty, code.utf16.count <= maxHighlightCharacters else {
            return []
        }

        let activeRules = rules(for: language)
        guard !activeRules.isEmpty else { return [] }

        let fullRange = NSRange(location: 0, length: (code as NSString).length)
        var spans: [NotesCodeHighlightSpan] = []
        spans.reserveCapacity(96)

        for r in activeRules {
            r.regex.enumerateMatches(in: code, options: [], range: fullRange) { match, _, _ in
                guard let match, r.captureGroup < match.numberOfRanges else { return }
                let rng = match.range(at: r.captureGroup)
                guard rng.location != NSNotFound, rng.length > 0 else { return }
                spans.append(NotesCodeHighlightSpan(range: rng, kind: r.kind))
            }
        }
        return spans
    }

    private static func compile(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: options)
    }

    private static func wordRule(_ words: [String], kind: NotesCodeTokenKind, caseInsensitive: Bool = false) -> Rule? {
        let joined = words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        let opts: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let re = compile("\\b(?:\(joined))\\b", opts) else { return nil }
        return Rule(regex: re, kind: kind, captureGroup: 0)
    }

    private static func rule(_ pattern: String, _ kind: NotesCodeTokenKind, options: NSRegularExpression.Options = [], group: Int = 0) -> Rule? {
        guard let re = compile(pattern, options) else { return nil }
        return Rule(regex: re, kind: kind, captureGroup: group)
    }

    private static func rules(for language: NotesCodeLanguage) -> [Rule] {
        cacheLock.lock()
        if let cached = ruleCache[language] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let built = buildRules(for: language)
        cacheLock.lock()
        ruleCache[language] = built
        cacheLock.unlock()
        return built
    }

    private static func buildRules(for language: NotesCodeLanguage) -> [Rule] {
        var r: [Rule?] = []

        let numRule = rule("\\b(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+|\\d+(?:_\\d+)*(?:\\.\\d+(?:_\\d+)*)?(?:[eE][+-]?\\d+)?)[fFdDlLuUzZ]?\\b", .number)
        let typeRule = rule("\\b[A-Z][A-Za-z0-9_]*\\b", .type)
        let callRule = rule("\\b([a-zA-Z_][A-Za-z0-9_]*)\\s*(?=\\()", .function, group: 1)
        let doubleStr = rule("\"(?:\\\\.|[^\"\\\\\\r\\n])*\"", .string)
        let singleStr = rule("'(?:\\\\.|[^'\\\\\\r\\n])*'", .string)
        let backtickStr = rule("`(?:\\\\.|[^`\\\\])*`", .string)
        let tripleDouble = rule("\"\"\"[\\s\\S]*?\"\"\"", .string)
        let tripleSingle = rule("'''[\\s\\S]*?'''", .string)
        let slashComment = rule("//[^\\r\\n]*", .comment)
        let blockComment = rule("/\\*[\\s\\S]*?\\*/", .comment)
        let hashComment = rule("#[^\\r\\n]*", .comment)
        let dashComment = rule("--[^\\r\\n]*", .comment)
        let htmlComment = rule("<!--[\\s\\S]*?-->", .comment)

        switch language {
        case .plainText:
            return []

        case .hcl:
            r += [numRule]
            r.append(rule("^\\s*(resource|data|variable|output|locals|module|provider|terraform|backend|required_providers|dynamic|for_each|import|moved|check|list)\\b", .keyword, options: [.anchorsMatchLines], group: 1))
            r.append(rule("([a-zA-Z_][a-zA-Z0-9_-]*)\\s*=", .property, group: 1))
            r.append(wordRule(["true", "false", "null"], kind: .keyword))
            r += [doubleStr, slashComment, hashComment, blockComment]

        case .yaml:
            r.append(rule("^\\s*-?\\s*([a-zA-Z0-9_.-]+)\\s*:", .property, options: [.anchorsMatchLines], group: 1))
            r += [numRule]
            r.append(wordRule(["true", "false", "null", "yes", "no", "on", "off"], kind: .keyword, caseInsensitive: true))
            r += [doubleStr, singleStr, hashComment]

        case .json:
            r.append(rule("\"((?:\\\\.|[^\"\\\\])*)\"\\s*:", .property, group: 1))
            r += [numRule]
            r.append(wordRule(["true", "false", "null"], kind: .keyword))
            r += [doubleStr, slashComment, blockComment]

        case .shell:
            r += [numRule, callRule]
            r.append(rule("\\$\\{?[A-Za-z_][A-Za-z0-9_]*\\}?", .property))
            r.append(rule("\\$[0-9@*#?$!-]", .property))
            r.append(wordRule([
                "if", "then", "else", "elif", "fi", "for", "in", "do", "done", "while", "until",
                "case", "esac", "function", "select", "local", "export", "readonly", "declare",
                "unset", "return", "exit", "break", "continue", "shift", "source", "eval", "exec",
                "trap", "set", "true", "false", "cd", "echo"
            ], kind: .keyword))
            r += [doubleStr, singleStr, hashComment]

        case .swift:
            r += [numRule, typeRule, callRule]
            r.append(rule("@[A-Za-z_][A-Za-z0-9_]*", .preprocessor))
            r.append(rule("#(?:if|else|elseif|endif|available|selector|keyPath|file|line|column|function|error|warning|require|expect)\\b", .preprocessor))
            r.append(wordRule([
                "import", "struct", "class", "enum", "protocol", "extension", "actor", "func",
                "init", "deinit", "var", "let", "static", "public", "private", "internal",
                "fileprivate", "open", "final", "override", "mutating", "nonmutating", "indirect",
                "weak", "unowned", "lazy", "nonisolated", "isolated", "sending", "consuming",
                "if", "else", "guard", "switch", "case", "default", "for", "in", "while", "repeat",
                "return", "break", "continue", "throw", "throws", "rethrows", "try", "catch", "do",
                "defer", "async", "await", "as", "is", "some", "any", "where", "inout", "typealias",
                "associatedtype", "self", "Self", "super", "nil", "true", "false", "get", "set"
            ], kind: .keyword))
            r += [tripleDouble, doubleStr, slashComment, blockComment]

        case .python:
            r += [numRule, typeRule, callRule]
            r.append(rule("^\\s*@[A-Za-z_][A-Za-z0-9_.]*", .preprocessor, options: [.anchorsMatchLines]))
            r.append(wordRule([
                "def", "class", "import", "from", "as", "return", "yield", "async", "await",
                "if", "elif", "else", "for", "while", "in", "not", "and", "or", "is", "try",
                "except", "finally", "raise", "with", "pass", "break", "continue", "lambda",
                "global", "nonlocal", "assert", "del", "match", "case", "True", "False", "None",
                "self", "cls"
            ], kind: .keyword))
            r += [tripleDouble, tripleSingle, doubleStr, singleStr, hashComment]

        case .javascript, .typescript:
            r += [numRule, typeRule, callRule]
            r.append(rule("@[A-Za-z_][A-Za-z0-9_]*", .preprocessor))
            var kws = [
                "import", "export", "from", "default", "function", "return", "const", "let", "var",
                "class", "extends", "new", "this", "super", "if", "else", "switch", "case", "break",
                "continue", "for", "of", "in", "while", "do", "try", "catch", "finally", "throw",
                "async", "await", "yield", "typeof", "instanceof", "void", "delete", "true", "false",
                "null", "undefined", "static", "get", "set"
            ]
            if language == .typescript {
                kws += ["interface", "type", "enum", "namespace", "implements", "declare", "readonly", "public", "private", "protected", "abstract", "override", "as", "keyof", "infer", "never", "unknown", "any", "satisfies"]
            }
            r.append(wordRule(kws, kind: .keyword))
            r += [backtickStr, doubleStr, singleStr, slashComment, blockComment]

        case .go:
            r += [numRule, typeRule, callRule]
            r.append(wordRule([
                "package", "import", "func", "var", "const", "type", "struct", "interface", "map",
                "chan", "go", "defer", "return", "if", "else", "for", "range", "switch", "case",
                "default", "select", "break", "continue", "fallthrough", "goto", "true", "false",
                "nil", "iota", "string", "int", "int64", "uint", "float64", "bool", "byte", "error", "any"
            ], kind: .keyword))
            r += [backtickStr, doubleStr, slashComment, blockComment]

        case .rust:
            r += [numRule, typeRule, callRule]
            r.append(rule("#!?\\[[^\\]]+\\]", .preprocessor))
            r.append(rule("'[a-z_][a-zA-Z0-9_]*", .property))
            r.append(wordRule([
                "fn", "let", "mut", "const", "static", "pub", "use", "mod", "crate", "super",
                "self", "Self", "struct", "enum", "trait", "impl", "for", "in", "while", "loop",
                "if", "else", "match", "return", "break", "continue", "where", "as", "ref",
                "move", "async", "await", "unsafe", "extern", "dyn", "type", "true", "false"
            ], kind: .keyword))
            r += [doubleStr, slashComment, blockComment]

        case .sql:
            r += [numRule, callRule]
            r.append(wordRule([
                "SELECT", "FROM", "WHERE", "JOIN", "INNER", "LEFT", "RIGHT", "FULL", "OUTER", "ON",
                "GROUP", "BY", "HAVING", "ORDER", "ASC", "DESC", "LIMIT", "OFFSET", "INSERT", "INTO",
                "VALUES", "UPDATE", "SET", "DELETE", "CREATE", "ALTER", "DROP", "TABLE", "INDEX",
                "VIEW", "DATABASE", "SCHEMA", "PRIMARY", "KEY", "FOREIGN", "REFERENCES", "NOT",
                "NULL", "UNIQUE", "DEFAULT", "AS", "AND", "OR", "IN", "IS", "LIKE", "BETWEEN",
                "DISTINCT", "UNION", "ALL", "CASE", "WHEN", "THEN", "ELSE", "END", "EXISTS", "BEGIN",
                "COMMIT", "ROLLBACK", "TRUE", "FALSE"
            ], kind: .keyword, caseInsensitive: true))
            r += [singleStr, doubleStr, dashComment, blockComment]

        case .html:
            r.append(rule("</?([a-zA-Z][a-zA-Z0-9:-]*)", .tag, group: 1))
            r.append(rule("\\b([a-zA-Z_:][a-zA-Z0-9_.:-]*)\\s*=", .property, group: 1))
            r.append(rule("<!DOCTYPE[^>]*>", .preprocessor, options: [.caseInsensitive]))
            r += [doubleStr, singleStr, htmlComment]

        case .css:
            r.append(rule("(?:^|[,\\s])([.#][a-zA-Z_-][a-zA-Z0-9_-]*)", .tag, options: [.anchorsMatchLines], group: 1))
            r.append(rule("([a-zA-Z-]+)\\s*:", .property, group: 1))
            r.append(rule("#[0-9a-fA-F]{3,8}\\b", .number))
            r.append(rule("@[a-zA-Z-]+", .preprocessor))
            r += [numRule, doubleStr, singleStr, blockComment, slashComment]

        case .toml:
            r.append(rule("^\\s*\\[+[^\\]]+\\]+", .type, options: [.anchorsMatchLines]))
            r.append(rule("^\\s*([a-zA-Z0-9_.-]+)\\s*=", .property, options: [.anchorsMatchLines], group: 1))
            r += [numRule]
            r.append(wordRule(["true", "false"], kind: .keyword))
            r += [tripleDouble, tripleSingle, doubleStr, singleStr, hashComment]

        case .markdown:
            r.append(rule("^#{1,6}\\s+.*$", .heading, options: [.anchorsMatchLines]))
            r.append(rule("^\\s*>\\s?.*$", .comment, options: [.anchorsMatchLines]))
            r.append(rule("\\*\\*[^*\\r\\n]+\\*\\*|__[^_\\r\\n]+__", .keyword))
            r.append(rule("\\[[^\\]\\r\\n]+\\]\\([^)\\r\\n]+\\)", .property))
            r.append(rule("`[^`\\r\\n]+`", .string))

        case .dockerfile:
            r.append(rule("^\\s*(FROM|RUN|CMD|LABEL|EXPOSE|ENV|ADD|COPY|ENTRYPOINT|VOLUME|USER|WORKDIR|ARG|ONBUILD|STOPSIGNAL|HEALTHCHECK|SHELL)\\b", .keyword, options: [.anchorsMatchLines, .caseInsensitive], group: 1))
            r.append(rule("\\$\\{?[A-Za-z_][A-Za-z0-9_]*\\}?", .property))
            r += [doubleStr, singleStr, hashComment]

        case .makefile:
            r.append(rule("^[a-zA-Z0-9_.-]+\\s*:", .heading, options: [.anchorsMatchLines]))
            r.append(rule("^\\s*(include|ifeq|ifneq|ifdef|ifndef|else|endif|export|define|endef)\\b", .keyword, options: [.anchorsMatchLines], group: 1))
            r.append(rule("\\$[(@<^?*+]|\\$\\([^)]+\\)", .property))
            r += [doubleStr, singleStr, hashComment]

        case .c, .cpp:
            r += [numRule, typeRule, callRule]
            r.append(rule("^\\s*#[a-zA-Z_][a-zA-Z0-9_]*", .preprocessor, options: [.anchorsMatchLines]))
            var kws = ["auto", "break", "case", "char", "const", "continue", "default", "do", "double", "else", "enum", "extern", "float", "for", "goto", "if", "inline", "int", "long", "return", "short", "signed", "sizeof", "static", "struct", "switch", "typedef", "union", "unsigned", "void", "volatile", "while", "NULL", "true", "false", "bool"]
            if language == .cpp {
                kws += ["class", "namespace", "using", "template", "typename", "public", "private", "protected", "virtual", "override", "final", "new", "delete", "this", "try", "catch", "throw", "constexpr", "nullptr"]
            }
            r.append(wordRule(kws, kind: .keyword))
            r += [doubleStr, singleStr, slashComment, blockComment]

        case .java, .kotlin:
            r += [numRule, typeRule, callRule]
            r.append(rule("@[A-Za-z_][A-Za-z0-9_]*", .preprocessor))
            var kws = ["public", "private", "protected", "static", "final", "abstract", "class", "interface", "enum", "extends", "implements", "new", "return", "if", "else", "switch", "case", "default", "for", "while", "do", "break", "continue", "try", "catch", "finally", "throw", "throws", "void", "boolean", "int", "long", "double", "float", "true", "false", "null", "this", "super", "import", "package"]
            if language == .kotlin {
                kws += ["fun", "val", "var", "object", "companion", "data", "sealed", "open", "override", "when", "is", "in", "as", "suspend", "inline", "typealias"]
            }
            r.append(wordRule(kws, kind: .keyword))
            r += [tripleDouble, doubleStr, singleStr, slashComment, blockComment]

        case .ruby:
            r += [numRule, typeRule, callRule]
            r.append(rule("[:@$][a-zA-Z_][a-zA-Z0-9_]*", .property))
            r.append(wordRule(["def", "end", "class", "module", "if", "elsif", "else", "unless", "case", "when", "while", "until", "for", "in", "do", "begin", "rescue", "ensure", "raise", "return", "yield", "require", "include", "self", "super", "true", "false", "nil"], kind: .keyword))
            r += [doubleStr, singleStr, hashComment]

        case .php:
            r += [numRule, typeRule, callRule]
            r.append(rule("\\$[a-zA-Z_][a-zA-Z0-9_]*", .property))
            r.append(wordRule(["php", "namespace", "use", "class", "interface", "trait", "extends", "implements", "public", "private", "protected", "static", "final", "function", "fn", "return", "if", "elseif", "else", "switch", "case", "default", "match", "for", "foreach", "as", "while", "try", "catch", "finally", "throw", "new", "echo", "array", "const", "true", "false", "null"], kind: .keyword))
            r += [doubleStr, singleStr, slashComment, hashComment, blockComment]

        case .lua:
            r += [numRule, callRule]
            r.append(wordRule(["local", "function", "end", "if", "then", "elseif", "else", "for", "in", "while", "repeat", "until", "do", "return", "break", "and", "or", "not", "true", "false", "nil"], kind: .keyword))
            r += [doubleStr, singleStr, dashComment]

        case .graphql:
            r += [numRule, typeRule]
            r.append(rule("@[a-zA-Z_][a-zA-Z0-9_]*", .preprocessor))
            r.append(wordRule(["query", "mutation", "subscription", "fragment", "on", "type", "interface", "union", "enum", "input", "scalar", "schema", "extend", "implements", "directive", "true", "false", "null"], kind: .keyword))
            r += [tripleDouble, doubleStr, hashComment]

        case .protobuf:
            r += [numRule, typeRule]
            r.append(wordRule(["syntax", "package", "import", "public", "option", "message", "enum", "service", "rpc", "returns", "stream", "oneof", "map", "repeated", "optional", "required", "reserved", "extend", "true", "false"], kind: .keyword))
            r += [doubleStr, slashComment, blockComment]
        }

        return r.compactMap { $0 }
    }
}
