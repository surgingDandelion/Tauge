import Foundation

/// One fill-in placeholder in a quick command template (\`{{name}}\`).
public struct QuickCommandParameter: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    public var defaultValue: String
    /// When non-empty, the palette offers these values as a picker instead of a
    /// free-text field.
    public var options: [String]

    public var id: String { name }

    public init(name: String, defaultValue: String = "", options: [String] = []) {
        self.name = name
        self.defaultValue = defaultValue
        self.options = options
    }

    public var normalizedOptions: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for option in options {
            let trimmed = option.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }
}

/// A saved command template ("快捷命令").
///
/// Quick commands are deliberately never executed by the app: the palette pastes
/// the body into the active terminal and never appends Return, so a snippet can
/// hold a multi-line shell fragment without the app running it by accident.
/// Templates may contain \`{{name}}\` placeholders; the palette asks for those
/// values before pasting.
public struct QuickCommand: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var command: String
    public var note: String
    public var tags: [String]
    public var parameters: [QuickCommandParameter]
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
                parameters: [QuickCommandParameter] = [],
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
        self.parameters = parameters
        self.sortIndex = sortIndex
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastUsedAt = lastUsedAt
        self.useCount = useCount
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, command, note, tags, parameters, sortIndex
        case createdAt, updatedAt, lastUsedAt, useCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        command = try c.decode(String.self, forKey: .command)
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? ""
        tags = (try? c.decodeIfPresent([String].self, forKey: .tags)) ?? []
        parameters = (try? c.decodeIfPresent([QuickCommandParameter].self, forKey: .parameters)) ?? []
        sortIndex = (try? c.decodeIfPresent(Int.self, forKey: .sortIndex)) ?? 0
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? createdAt
        lastUsedAt = try? c.decodeIfPresent(Date.self, forKey: .lastUsedAt)
        useCount = (try? c.decodeIfPresent(Int.self, forKey: .useCount)) ?? 0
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
        [command, note] + tags + parameters.map(\.name)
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

    // MARK: - Parameters

    private static let placeholderRegex = try! NSRegularExpression(
        pattern: "\\{\\{\\s*([A-Za-z_][A-Za-z0-9_-]*)\\s*\\}\\}")

    /// Names referenced as \`{{name}}\` in the template body, in appearance
    /// order and without duplicates.
    public static func parameterNames(in command: String) -> [String] {
        let ns = command as NSString
        let matches = placeholderRegex.matches(in: command, range: NSRange(location: 0, length: ns.length))
        var seen = Set<String>()
        var names: [String] = []
        for match in matches {
            let name = ns.substring(with: match.range(at: 1))
            if seen.insert(name).inserted { names.append(name) }
        }
        return names
    }

    /// Keeps existing definitions for placeholders still present and adds a
    /// blank definition for any new placeholder. Removed placeholders drop out.
    public static func syncedParameters(existing: [QuickCommandParameter],
                                        command: String) -> [QuickCommandParameter] {
        var byName: [String: QuickCommandParameter] = [:]
        for parameter in existing where byName[parameter.name] == nil {
            byName[parameter.name] = parameter
        }
        return parameterNames(in: command).map { name in
            byName.removeValue(forKey: name) ?? QuickCommandParameter(name: name)
        }
    }

    /// Definitions currently in effect for this template body.
    public var effectiveParameters: [QuickCommandParameter] {
        Self.syncedParameters(existing: parameters, command: command)
    }

    public var usesParameters: Bool {
        !Self.parameterNames(in: command).isEmpty
    }

    /// Replaces declared \`{{name}}\` placeholders with the supplied values (or
    /// the parameter's default). Unknown placeholders are left untouched.
    /// Values have newlines flattened so a single fill-in cannot silently turn
    /// into a multi-command paste.
    public func rendered(values: [String: String]) -> String {
        let definitions = Dictionary(effectiveParameters.map { ($0.name, $0) },
                                     uniquingKeysWith: { first, _ in first })
        let ns = command as NSString
        let matches = Self.placeholderRegex.matches(in: command, range: NSRange(location: 0, length: ns.length))
        var output = ""
        var cursor = 0
        for match in matches {
            let name = ns.substring(with: match.range(at: 1))
            guard let parameter = definitions[name] else { continue }
            let raw = values[name] ?? parameter.defaultValue
            let value = raw.replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\r", with: " ")
            output += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            output += value
            cursor = match.range.location + match.range.length
        }
        output += ns.substring(from: cursor)
        return output
    }

    /// Parameters that still have no usable value (empty after trimming and no
    /// default). The palette must not paste a template while this is non-empty.
    public func missingParameters(values: [String: String]) -> [String] {
        effectiveParameters.compactMap { parameter in
            let value = (values[parameter.name] ?? parameter.defaultValue)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? parameter.name : nil
        }
    }

    public func isParameterNameValid(_ name: String) -> Bool {
        guard let first = name.first, first.isLetter || first == "_" else { return false }
        return name.allSatisfy { $0.isLetter && $0.isASCII || $0.isNumber && $0.isASCII || $0 == "_" || $0 == "-" }
    }
}
