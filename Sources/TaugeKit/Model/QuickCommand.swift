import Foundation

/// A saved command template ("快捷命令").
///
/// Quick commands are deliberately plain text: the palette pastes the body into
/// the active terminal exactly as written and never appends Return, so a snippet
/// can hold a multi-line shell fragment without the app executing it by
/// accident. The usage counters are metadata only; they feed the ordering in the
/// palette.
public struct QuickCommand: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var command: String
    public var note: String
    public var tags: [String]
    public var sortIndex: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var lastUsedAt: Date?
    public var useCount: Int

    public init(id: UUID = UUID(),
                name: String,
                command: String,
                note: String = "",
                tags: [String] = [],
                sortIndex: Int = 0,
                createdAt: Date = Date(),
                updatedAt: Date = Date(),
                lastUsedAt: Date? = nil,
                useCount: Int = 0) {
        self.id = id
        self.name = name
        self.command = command
        self.note = note
        self.tags = tags
        self.sortIndex = sortIndex
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastUsedAt = lastUsedAt
        self.useCount = useCount
    }

    /// Name after trimming, used for validation and the palette row.
    public var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The body with trailing whitespace removed. A pasted trailing newline
    /// would run the command immediately, which is the one thing the palette
    /// promises not to do; internal line breaks and indentation are preserved.
    public var pastedBody: String {
        var body = command
        while let last = body.last, last.isWhitespace {
            body.removeLast()
        }
        return body
    }

    /// First non-empty line, for compact list rows.
    public var previewLine: String {
        for line in command.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed }
        }
        return ""
    }

    /// Everything the palette's ranking may match, with the title handled
    /// separately by QuickOpen.Candidate.
    public var quickOpenKeywords: [String] {
        [command, note] + tags
    }

    /// Recency tie-breaker, mirroring hosts: frequent and recently pasted
    /// commands settle at the top of an unfiltered list.
    public var quickOpenWeight: Int {
        var weight = min(max(useCount, 0), 20)
        guard let lastUsedAt else { return weight }
        let days = Date().timeIntervalSince(lastUsedAt) / 86_400
        if days < 1 { weight += 40 } else if days < 7 { weight += 20 } else if days < 30 { weight += 10 }
        return weight
    }

    /// Whether a quick command needs the same multiline warning as a
    /// clipboard paste.
    ///
    /// With bracketed paste (DEC 2004) enabled, newlines inside a paste are
    /// data and the shell does not run them until Return. A shell that has not
    /// enabled it would execute every line as it arrives, so pasting a saved
    /// multi-line snippet there needs an explicit confirmation just like the
    /// clipboard path in TaugeTerminalView.paste.
    public static func needsPasteConfirmation(_ body: String,
                                              bracketedPaste: Bool,
                                              confirmsMultilinePaste: Bool) -> Bool {
        guard confirmsMultilinePaste, !bracketedPaste else { return false }
        return body.contains { $0 == "\n" || $0 == "\r" }
    }

    /// Number of non-empty lines, matching the clipboard paste warning.
    public static func pasteLineCount(_ body: String) -> Int {
        body.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .filter { !$0.isEmpty }
            .count
    }

    /// Splits the comma separated tag field used by the editor. Both ASCII and
    /// full-width commas are accepted; blanks and duplicates are dropped.
    public static func normalizedTags(_ text: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in text.split(whereSeparator: { $0 == "," || $0 == "，" || $0.isNewline }) {
            let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty else { continue }
            let key = tag.lowercased()
            guard seen.insert(key).inserted else { continue }
            result.append(tag)
        }
        return result
    }
}
