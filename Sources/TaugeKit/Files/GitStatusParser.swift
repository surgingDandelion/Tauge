import Foundation

/// One entry from \`git status --porcelain=v1 -z\`.
public struct GitFileStatus: Equatable, Sendable {
    public enum Change: String, Sendable {
        case modified = "M"
        case added = "A"
        case deleted = "D"
        case renamed = "R"
        case copied = "C"
        case untracked = "?"
        case conflicted = "!"
    }

    /// Path relative to the repository root.
    public let path: String
    public let change: Change
    public let code: String
    /// True when the change is staged in the index.
    public let staged: Bool
    /// Original path for renames and copies.
    public let originalPath: String?

    public init(path: String, change: Change, code: String, staged: Bool, originalPath: String? = nil) {
        self.path = path
        self.change = change
        self.code = code
        self.staged = staged
        self.originalPath = originalPath
    }
}

public enum GitStatusParser {
    /// Parses the NUL-separated output of \`git status --porcelain=v1 -z\`.
    public static func parse(_ output: String) -> [GitFileStatus] {
        let tokens = output.split(separator: "\u{0}", omittingEmptySubsequences: true).map(String.init)
        var result: [GitFileStatus] = []
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            index += 1
            guard token.count >= 3 else { continue }
            let chars = Array(token)
            let x = chars[0]
            let y = chars[1]
            guard chars[2] == " " else { continue }
            let path = String(chars.dropFirst(3))
            var original: String?
            if x == "R" || x == "C" || y == "R" || y == "C" {
                if index < tokens.count {
                    original = tokens[index]
                    index += 1
                }
            }
            if x == "!" || y == "!" { continue }
            let change: GitFileStatus.Change
            if x == "?" || y == "?" { change = .untracked }
            else if x == "U" || y == "U" || (x == "A" && y == "A") || (x == "D" && y == "D") { change = .conflicted }
            else {
                let primary = y != " " ? y : x
                switch primary {
                case "A": change = .added
                case "D": change = .deleted
                case "R": change = .renamed
                case "C": change = .copied
                default: change = .modified
                }
            }
            let staged = x != " " && x != "?"
            result.append(GitFileStatus(path: path, change: change, code: String([x, y]), staged: staged,
                                        originalPath: original))
        }
        return result
    }
}

/// Read-only git commands, safe to send over the session's exec channel.
/// Paths are single-quoted so arguments cannot inject shell syntax.
public enum GitCommands {
    public static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func topLevel(root: String) -> String {
        "git -C \(quote(root)) rev-parse --show-toplevel 2>/dev/null"
    }

    public static func branch(root: String) -> String {
        "git -C \(quote(root)) rev-parse --abbrev-ref HEAD 2>/dev/null"
    }

    /// Untracked directories are reported as directories, not as every file
    /// inside them, so a large untracked tree cannot flood the output.
    public static func status(root: String) -> String {
        "git -C \(quote(root)) status --porcelain=v1 -z --untracked-files=normal 2>/dev/null"
    }

    public static func diff(root: String, path: String) -> String {
        "git -C \(quote(root)) diff HEAD -- \(quote(path)) 2>/dev/null"
    }
}

public struct DiffLine: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case file, hunk, addition, deletion, context, meta }
    public let kind: Kind
    public let text: String

    public init(kind: Kind, text: String) {
        self.kind = kind
        self.text = text
    }
}

public enum UnifiedDiffParser {
    public static func parse(_ diff: String) -> [DiffLine] {
        guard !diff.isEmpty else { return [] }
        var lines: [DiffLine] = []
        for raw in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(raw)
            if line.hasSuffix("\r") { line.removeLast() }
            if line.hasPrefix("@@") { lines.append(DiffLine(kind: .hunk, text: line)) }
            else if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("diff --git")
                        || line.hasPrefix("index ") || line.hasPrefix("new file") || line.hasPrefix("deleted file")
                        || line.hasPrefix("similarity index") || line.hasPrefix("rename from") || line.hasPrefix("rename to") {
                lines.append(DiffLine(kind: .file, text: line))
            } else if line.hasPrefix("+") { lines.append(DiffLine(kind: .addition, text: line)) }
            else if line.hasPrefix("-") { lines.append(DiffLine(kind: .deletion, text: line)) }
            else if line.hasPrefix("\\") { lines.append(DiffLine(kind: .meta, text: line)) }
            else { lines.append(DiffLine(kind: .context, text: line)) }
        }
        return lines
    }

    /// A diff for a file git does not track yet: the whole text is added.
    public static func syntheticAddition(path: String, text: String) -> String {
        var lines = text.isEmpty ? [] : text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        var output = "--- /dev/null\n+++ b/\(path)\n@@ -0,0 +1,\(lines.count) @@\n"
        for line in lines { output += "+" + line + "\n" }
        return output
    }
}
