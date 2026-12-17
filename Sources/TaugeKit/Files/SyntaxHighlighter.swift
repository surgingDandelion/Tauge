import Foundation

/// Languages the lightweight highlighter knows how to colour.
public enum HighlightLanguage: String, Sendable, Equatable {
    case shell, python, yaml, json, toml, javascript, typescript, go, rust, swift, sql, conf, markdown, plain
}

public struct HighlightSpan: Equatable, Sendable {
    public enum Kind: Sendable { case keyword, string, comment, number, type }
    public let range: NSRange
    public let kind: Kind

    public init(range: NSRange, kind: Kind) {
        self.range = range
        self.kind = kind
    }
}

public enum SyntaxHighlighter {
    public static func language(forPath path: String) -> HighlightLanguage {
        let name = (path as NSString).lastPathComponent
        let lower = name.lowercased()
        if lower == "dockerfile" || lower == "makefile" || lower == "cmakelists.txt" { return .shell }
        let ext = (lower as NSString).pathExtension
        switch ext {
        case "sh", "bash", "zsh", "fish", "ksh", "bashrc", "zshrc", "bash_profile", "profile": return .shell
        case "py", "pyw": return .python
        case "yml", "yaml": return .yaml
        case "json", "jsonc": return .json
        case "toml": return .toml
        case "js", "jsx", "mjs", "cjs": return .javascript
        case "ts", "tsx", "mts", "cts": return .typescript
        case "go": return .go
        case "rs": return .rust
        case "swift": return .swift
        case "sql": return .sql
        case "conf", "cfg", "ini", "properties", "env", "service", "socket", "editorconfig": return .conf
        case "md", "markdown", "mdown", "mkd": return .markdown
        default:
            if lower.hasSuffix("rc") && ext.isEmpty { return .shell }
            return .plain
        }
    }

    /// Spans over the UTF-16 range of \`text\` (the coordinate space NSTextStorage
    /// uses). Only identifiers, strings, comments and numbers get spans; callers
    /// paint everything else with the base style.
    public static func highlight(text: String, language: HighlightLanguage) -> [HighlightSpan] {
        guard language != .plain, language != .markdown, !text.isEmpty else { return [] }
        let keywords = keywordSet(language)
        let types = typeSet(language)
        let lineComment = lineCommentToken(language)
        let supportsBlockComment = blockCommentLanguages.contains(language)
        let caseInsensitive = language == .sql

        var spans: [HighlightSpan] = []
        var offset = 0
        var inBlockComment = false
        for sub in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(sub)
            scanLine(line, base: offset, keywords: keywords, types: types,
                     lineComment: lineComment, supportsBlockComment: supportsBlockComment,
                     caseInsensitive: caseInsensitive, inBlockComment: &inBlockComment, spans: &spans)
            offset += line.utf16.count + 1
        }
        return spans
    }

    private static let blockCommentLanguages: Set<HighlightLanguage> = [.javascript, .typescript, .go, .rust, .swift, .sql]

    private static func lineCommentToken(_ language: HighlightLanguage) -> String? {
        switch language {
        case .shell, .python, .yaml, .toml, .conf: return "#"
        case .javascript, .typescript, .go, .rust, .swift: return "//"
        case .sql: return "--"
        case .json, .markdown, .plain: return nil
        }
    }

    private static func scanLine(_ line: String, base: Int,
                                 keywords: Set<String>, types: Set<String>,
                                 lineComment: String?, supportsBlockComment: Bool,
                                 caseInsensitive: Bool, inBlockComment: inout Bool,
                                 spans: inout [HighlightSpan]) {
        let scalars = Array(line.unicodeScalars)
        let lineLength = line.utf16.count
        let total = scalars.count
        var i = 0
        var utf16Offset = 0

        func offsetOf(_ index: Int) -> Int {
            var value = base
            for k in 0..<min(index, scalars.count) { value += scalars[k].utf16.count }
            return value
        }
        func matches(_ token: String, at index: Int) -> Bool {
            let tokenScalars = Array(token.unicodeScalars)
            guard index + tokenScalars.count <= total else { return false }
            for (k, scalar) in tokenScalars.enumerated() where scalars[index + k] != scalar { return false }
            return true
        }

        while i < total {
            let scalar = scalars[i]
            if inBlockComment {
                if matches("*/", at: i) {
                    let end = offsetOf(i + 2)
                    spans.append(HighlightSpan(range: NSRange(location: base + utf16Offset, length: end - (base + utf16Offset)), kind: .comment))
                    inBlockComment = false
                    utf16Offset = end - base
                    i += 2
                } else {
                    i += 1
                    utf16Offset += scalar.utf16.count
                }
                continue
            }
            if supportsBlockComment, matches("/*", at: i) {
                let startUTF16 = base + utf16Offset
                var j = i + 2
                var closed = false
                while j < total {
                    if matches("*/", at: j) { j += 2; closed = true; break }
                    j += 1
                }
                let endUTF16 = offsetOf(j)
                spans.append(HighlightSpan(range: NSRange(location: startUTF16, length: endUTF16 - startUTF16), kind: .comment))
                if !closed { inBlockComment = true }
                utf16Offset = endUTF16 - base
                i = j
                continue
            }
            if let lineComment, matches(lineComment, at: i) {
                let startUTF16 = base + utf16Offset
                let endUTF16 = base + lineLength
                if endUTF16 > startUTF16 {
                    spans.append(HighlightSpan(range: NSRange(location: startUTF16, length: endUTF16 - startUTF16), kind: .comment))
                }
                return
            }
            if scalar == "\"" || scalar == "'" || scalar == "\u{60}" {
                let quote = scalar
                let startUTF16 = base + utf16Offset
                var j = i + 1
                while j < total {
                    let c = scalars[j]
                    if c == "\\" && quote != "'" { j += 2; continue }
                    j += 1
                    if c == quote { break }
                }
                let endUTF16 = offsetOf(j)
                spans.append(HighlightSpan(range: NSRange(location: startUTF16, length: endUTF16 - startUTF16), kind: .string))
                utf16Offset = endUTF16 - base
                i = j
                continue
            }
            if scalar >= "0" && scalar <= "9" {
                let startUTF16 = base + utf16Offset
                var j = i + 1
                while j < total {
                    let c = scalars[j]
                    if (c >= "0" && c <= "9") || (c >= "a" && c <= "f") || (c >= "A" && c <= "F")
                        || c == "x" || c == "X" || c == "." || c == "_" { j += 1 } else { break }
                }
                let endUTF16 = offsetOf(j)
                spans.append(HighlightSpan(range: NSRange(location: startUTF16, length: endUTF16 - startUTF16), kind: .number))
                utf16Offset = endUTF16 - base
                i = j
                continue
            }
            if isIdentifierStart(scalar) {
                let start = i
                var j = i + 1
                while j < total, isIdentifierBody(scalars[j]) { j += 1 }
                let word = String(String.UnicodeScalarView(scalars[start..<j]))
                let lookup = caseInsensitive ? word.lowercased() : word
                let startUTF16 = base + utf16Offset
                let endUTF16 = offsetOf(j)
                if keywords.contains(lookup) {
                    spans.append(HighlightSpan(range: NSRange(location: startUTF16, length: endUTF16 - startUTF16), kind: .keyword))
                } else if types.contains(lookup) || (lookup.first?.isUppercase == true && lookup.count > 1) {
                    spans.append(HighlightSpan(range: NSRange(location: startUTF16, length: endUTF16 - startUTF16), kind: .type))
                }
                utf16Offset = endUTF16 - base
                i = j
                continue
            }
            i += 1
            utf16Offset += scalar.utf16.count
        }
    }

    private static func isIdentifierStart(_ scalar: Unicode.Scalar) -> Bool {
        (scalar >= "a" && scalar <= "z") || (scalar >= "A" && scalar <= "Z") || scalar == "_" || scalar.value > 0x7F
    }

    private static func isIdentifierBody(_ scalar: Unicode.Scalar) -> Bool {
        isIdentifierStart(scalar) || (scalar >= "0" && scalar <= "9")
    }

    private static func keywordSet(_ language: HighlightLanguage) -> Set<String> {
        switch language {
        case .shell:
            return ["if", "then", "else", "elif", "fi", "for", "while", "do", "done", "case", "esac", "in",
                    "function", "local", "return", "export", "readonly", "declare", "unset", "source", "exit", "set"]
        case .python:
            return ["def", "class", "import", "from", "as", "return", "if", "elif", "else", "for", "while",
                    "in", "not", "and", "or", "is", "None", "True", "False", "try", "except", "finally",
                    "with", "as", "lambda", "pass", "break", "continue", "yield", "async", "await", "raise", "global"]
        case .yaml, .toml, .conf:
            return ["true", "false", "null", "yes", "no", "on", "off"]
        case .json:
            return ["true", "false", "null"]
        case .javascript, .typescript:
            return ["const", "let", "var", "function", "return", "if", "else", "for", "while", "class", "new",
                    "import", "from", "export", "default", "async", "await", "try", "catch", "finally", "throw",
                    "typeof", "instanceof", "this", "null", "undefined", "true", "false", "interface", "type", "enum"]
        case .go:
            return ["package", "import", "func", "var", "const", "type", "struct", "interface", "return", "if",
                    "else", "for", "range", "go", "defer", "chan", "select", "switch", "case", "default",
                    "map", "nil", "true", "false", "break", "continue", "error", "string", "int"]
        case .rust:
            return ["fn", "let", "mut", "const", "static", "struct", "enum", "impl", "trait", "pub", "use",
                    "mod", "match", "if", "else", "for", "while", "loop", "return", "self", "Self", "super",
                    "crate", "where", "async", "await", "move", "ref", "type", "true", "false", "Option", "Result"]
        case .swift:
            return ["let", "var", "func", "struct", "class", "enum", "protocol", "extension", "import", "return",
                    "if", "else", "guard", "for", "while", "repeat", "switch", "case", "default", "break",
                    "continue", "self", "Self", "init", "deinit", "public", "private", "internal", "fileprivate",
                    "static", "final", "weak", "lazy", "mutating", "override", "throws", "throw", "try", "catch",
                    "do", "defer", "async", "await", "true", "false", "nil", "in", "where", "as", "is", "some", "any"]
        case .sql:
            return ["select", "from", "where", "insert", "into", "values", "update", "set", "delete", "create",
                    "table", "drop", "alter", "join", "left", "right", "inner", "outer", "on", "group", "by",
                    "order", "having", "limit", "offset", "as", "and", "or", "not", "null", "is", "in", "like",
                    "distinct", "union", "all", "case", "when", "then", "else", "end", "index", "primary", "key"]
        case .markdown, .plain:
            return []
        }
    }

    private static func typeSet(_ language: HighlightLanguage) -> Set<String> {
        switch language {
        case .swift: return ["String", "Int", "Double", "Bool", "Array", "Dictionary", "Set", "Void", "Any", "Optional", "Data", "Date", "URL"]
        case .rust: return ["String", "Vec", "Option", "Result", "Box", "Arc", "HashMap", "u8", "u32", "u64", "usize", "i32", "i64", "bool", "str"]
        case .go: return ["string", "int", "int64", "uint", "byte", "rune", "bool", "error", "any", "float64"]
        case .python: return ["int", "str", "float", "bool", "list", "dict", "set", "tuple", "bytes", "object"]
        case .typescript, .javascript: return ["string", "number", "boolean", "any", "void", "unknown", "never", "Promise", "Array", "Record"]
        case .sql: return ["int", "integer", "text", "varchar", "timestamp", "boolean", "bigint", "numeric", "date"]
        default: return []
        }
    }
}
