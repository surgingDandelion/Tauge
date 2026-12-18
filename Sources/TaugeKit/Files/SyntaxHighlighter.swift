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
        let lineComment = lineCommentToken(language).map { Array($0.unicodeScalars) }
        let supportsBlockComment = blockCommentLanguages.contains(language)
        let caseInsensitive = language == .sql

        // Lines are split on scalar paragraph breaks (LF, CRLF, CR and U+2029).
        // String.split(separator: "\n") cannot do that: "\r\n" is a single
        // Character, so a CRLF file would be handed to one pass as one line,
        // which turns the first comment into a span over the rest of the file
        // and makes the scan quadratic.
        let scalars = Array(text.unicodeScalars)
        var spans: [HighlightSpan] = []
        var inBlockComment = false
        var base = 0
        var start = 0
        while start <= scalars.count {
            var lineEnd = start
            var breakLength = 0
            while lineEnd < scalars.count {
                let scalar = scalars[lineEnd]
                if scalar == "\n" {
                    breakLength = 1
                    break
                }
                if scalar == "\r" {
                    breakLength = (lineEnd + 1 < scalars.count && scalars[lineEnd + 1] == "\n") ? 2 : 1
                    break
                }
                if scalar == "\u{2029}" {
                    breakLength = 1
                    break
                }
                lineEnd += 1
            }
            if lineEnd > start {
                scanLine(scalars[start..<lineEnd], base: base, keywords: keywords, types: types,
                         lineComment: lineComment, supportsBlockComment: supportsBlockComment,
                         caseInsensitive: caseInsensitive, inBlockComment: &inBlockComment, spans: &spans)
            }
            if lineEnd >= scalars.count { break }
            var lineLength = 0
            for index in start..<lineEnd { lineLength += scalars[index].utf16.count }
            base += lineLength + breakLength
            start = lineEnd + breakLength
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

    /// Scans one line. `utf16` is the UTF-16 offset of the scalar at `i`
    /// relative to `base`; every branch advances it by the scalars it consumed,
    /// so the whole scan is linear in the line length.
    private static func scanLine(_ scalars: ArraySlice<Unicode.Scalar>, base: Int,
                                 keywords: Set<String>, types: Set<String>,
                                 lineComment: [Unicode.Scalar]?, supportsBlockComment: Bool,
                                 caseInsensitive: Bool, inBlockComment: inout Bool,
                                 spans: inout [HighlightSpan]) {
        let first = scalars.startIndex
        let total = scalars.count
        var lineLength = 0
        for scalar in scalars { lineLength += scalar.utf16.count }
        let openBlock: [Unicode.Scalar] = ["/", "*"]
        let closeBlock: [Unicode.Scalar] = ["*", "/"]

        func matches(_ token: [Unicode.Scalar], at index: Int) -> Bool {
            guard index + token.count <= total else { return false }
            for offset in 0..<token.count where scalars[first + index + offset] != token[offset] { return false }
            return true
        }
        func advance(_ from: Int, _ to: Int) -> Int {
            var value = 0
            for index in from..<min(to, total) { value += scalars[first + index].utf16.count }
            return value
        }

        var i = 0
        var utf16 = 0
        while i < total {
            let scalar = scalars[first + i]
            if inBlockComment {
                if matches(closeBlock, at: i) {
                    let startUTF16 = base + utf16
                    utf16 += advance(i, i + 2)
                    i += 2
                    spans.append(HighlightSpan(range: NSRange(location: startUTF16, length: base + utf16 - startUTF16), kind: .comment))
                    inBlockComment = false
                } else {
                    i += 1
                    utf16 += scalar.utf16.count
                }
                continue
            }
            if supportsBlockComment, matches(openBlock, at: i) {
                let startUTF16 = base + utf16
                var j = i + 2
                var closed = false
                while j < total {
                    if matches(closeBlock, at: j) { j += 2; closed = true; break }
                    j += 1
                }
                utf16 += advance(i, j)
                i = min(j, total)
                spans.append(HighlightSpan(range: NSRange(location: startUTF16, length: base + utf16 - startUTF16), kind: .comment))
                if !closed { inBlockComment = true }
                continue
            }
            if let lineComment, matches(lineComment, at: i) {
                let startUTF16 = base + utf16
                let endUTF16 = base + lineLength
                if endUTF16 > startUTF16 {
                    spans.append(HighlightSpan(range: NSRange(location: startUTF16, length: endUTF16 - startUTF16), kind: .comment))
                }
                return
            }
            if scalar == "\"" || scalar == "'" || scalar == "\u{60}" {
                let quote = scalar
                let startUTF16 = base + utf16
                var j = i + 1
                while j < total {
                    let c = scalars[first + j]
                    if c == "\\" && quote != "'" { j += 2; continue }
                    j += 1
                    if c == quote { break }
                }
                utf16 += advance(i, j)
                i = min(j, total)
                spans.append(HighlightSpan(range: NSRange(location: startUTF16, length: base + utf16 - startUTF16), kind: .string))
                continue
            }
            if scalar >= "0" && scalar <= "9" {
                let startUTF16 = base + utf16
                var j = i + 1
                while j < total {
                    let c = scalars[first + j]
                    if (c >= "0" && c <= "9") || (c >= "a" && c <= "f") || (c >= "A" && c <= "F")
                        || c == "x" || c == "X" || c == "." || c == "_" { j += 1 } else { break }
                }
                utf16 += advance(i, j)
                i = j
                spans.append(HighlightSpan(range: NSRange(location: startUTF16, length: base + utf16 - startUTF16), kind: .number))
                continue
            }
            if isIdentifierStart(scalar) {
                let wordStart = i
                var j = i + 1
                while j < total, isIdentifierBody(scalars[first + j]) { j += 1 }
                let word = String(String.UnicodeScalarView(scalars[(first + wordStart)..<(first + j)]))
                let lookup = caseInsensitive ? word.lowercased() : word
                let startUTF16 = base + utf16
                utf16 += advance(i, j)
                i = j
                if keywords.contains(lookup) {
                    spans.append(HighlightSpan(range: NSRange(location: startUTF16, length: base + utf16 - startUTF16), kind: .keyword))
                } else if types.contains(lookup) || (lookup.first?.isUppercase == true && lookup.count > 1) {
                    spans.append(HighlightSpan(range: NSRange(location: startUTF16, length: base + utf16 - startUTF16), kind: .type))
                }
                continue
            }
            i += 1
            utf16 += scalar.utf16.count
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
