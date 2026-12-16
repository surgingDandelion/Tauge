import Foundation

/// Ranking for the quick-open panel (⌘K).
///
/// The panel has to answer "type a few letters, hit return, connect" with the
/// right machine on the first row. Substring matching alone put the best hit
/// wherever the sidebar happened to place it, so matching is scored instead:
/// an exact title beats a prefix, a prefix beats a word inside the address, and
/// a subsequence ("dbp" for "db-prod-01") still finds the host without drowning
/// the exact matches. Every whitespace separated token has to match somewhere,
/// which makes "prod db" work without the user knowing the stored name.
///
/// Pure and free of UI types so the ordering can be checked headlessly.
public enum QuickOpen {
    /// One searchable entry. `aliases` are identity fields shown on the row
    /// (host address, user@host, host:port) and score as strongly as the title,
    /// so an IP search puts the machine above a workspace that merely mentions
    /// it. `keywords` (group path, tags, notes, pinyin…) are weaker hints and
    /// never outrank a title or address match.
    public struct Candidate: Sendable, Equatable {
        public var id: String
        public var title: String
        public var keywords: [String]
        /// Tie-breaker only: 0 for a cold entry, higher for a recently used
        /// machine. It never lifts a weaker match class above a stronger one.
        public var weight: Int
        public var aliases: [String]

        public init(id: String, title: String, keywords: [String] = [], weight: Int = 0,
                    aliases: [String] = []) {
            self.id = id
            self.title = title
            self.keywords = keywords
            self.weight = weight
            self.aliases = aliases
        }
    }

    public struct Match: Sendable, Equatable {
        public var candidate: Candidate
        public var score: Int

        public init(candidate: Candidate, score: Int) {
            self.candidate = candidate
            self.score = score
        }
    }

    /// The row the ↑/↓ keys land on: `delta` steps from `current`, clamped to
    /// the visible results. Kept pure so the panel's keyboard behaviour is
    /// covered headlessly (empty list, top/bottom edge, list shrinking under a
    /// stale highlight).
    public static func movedSelection(from current: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(current + delta, 0), count - 1)
    }

    /// Returns the inclusive range used by Shift+↑/↓ or Shift-click. Keeping
    /// this calculation pure makes the multi-select boundary behavior easy to
    /// check without launching the AppKit overlay.
    public static func selectionRange(anchor: Int, current: Int, count: Int) -> Set<Int> {
        guard count > 0 else { return [] }
        let start = max(0, min(anchor, current))
        let end = min(count - 1, max(anchor, current))
        guard start <= end else { return [] }
        return Set(start...end)
    }

    /// Split on whitespace; an all-space query yields no tokens and therefore
    /// "everything, in the caller's order".
    public static func tokens(_ query: String) -> [String] {
        query.split(whereSeparator: { $0.isWhitespace })
            .map { normalize(String($0)) }
            .filter { !$0.isEmpty }
    }

    public static func rank(_ candidates: [Candidate], query: String) -> [Match] {
        let tokens = tokens(query)
        guard !tokens.isEmpty else {
            return candidates.map { Match(candidate: $0, score: 0) }
        }
        var scored: [(index: Int, match: Match)] = []
        for (index, candidate) in candidates.enumerated() {
            var total = 0
            var matched = true
            for token in tokens {
                guard let score = tokenScore(token, title: candidate.title,
                                             keywords: candidate.keywords,
                                             aliases: candidate.aliases) else {
                    matched = false
                    break
                }
                total += score
            }
            if matched {
                scored.append((index, Match(candidate: candidate, score: total)))
            }
        }
        scored.sort { lhs, rhs in
            if lhs.match.score != rhs.match.score { return lhs.match.score > rhs.match.score }
            if lhs.match.candidate.weight != rhs.match.candidate.weight {
                return lhs.match.candidate.weight > rhs.match.candidate.weight
            }
            return lhs.index < rhs.index
        }
        return scored.map(\.match)
    }

    /// Best score for one token across the title, identity aliases and
    /// keywords, or nil when no field matches it.
    public static func tokenScore(_ token: String, title: String, keywords: [String],
                                  aliases: [String] = []) -> Int? {
        var best: Int?
        if let score = fieldScore(token, in: normalize(title), weight: 2) { best = score }
        for alias in aliases {
            let field = normalize(alias)
            guard !field.isEmpty else { continue }
            if let score = fieldScore(token, in: field, weight: 2) {
                best = max(best ?? score, score)
            }
        }
        for keyword in keywords {
            let field = normalize(keyword)
            guard !field.isEmpty else { continue }
            if let score = fieldScore(token, in: field, weight: 1) {
                best = max(best ?? score, score)
            }
        }
        return best
    }

    /// Score of one already-folded token inside one already-folded field.
    static func fieldScore(_ token: String, in field: String, weight: Int) -> Int? {
        if field == token { return 1_000 * weight }
        if field.hasPrefix(token) { return 700 * weight }
        if let range = field.range(of: token) {
            let distance = field.distance(from: field.startIndex, to: range.lowerBound)
            let boundary = isWordBoundary(before: range.lowerBound, in: field)
            let base = boundary ? 520 : 320
            return max(base - min(distance, 60), 100) * weight
        }
        // A two letter token matches far too much as a subsequence — "db" hides
        // inside "prod-web" — so the last-chance match needs three characters.
        // Addresses and numbers skip this pass entirely: "136" matching the
        // scattered digits of "10.103.241.163" is noise, not a hit.
        if token.count >= 3, !isAddressLike(token), isSubsequence(token, of: field) {
            return 60 * weight
        }
        return nil
    }

    /// True for IPv4/IPv6 fragments, ports and bare numbers. These match only
    /// verbatim or as a contiguous substring, never as a fuzzy subsequence.
    static func isAddressLike(_ token: String) -> Bool {
        guard token.contains(where: { $0.isNumber }) else { return false }
        if token.contains(":") { return true }
        return token.allSatisfy { $0.isNumber || $0 == "." || $0 == "/" }
    }

    /// True when the character before `index` separates words, or when the match
    /// starts the field. "prod" matching "db-prod-01" and "team/prod" counts as a
    /// word start; matching inside "reproduce" does not.
    static func isWordBoundary(before index: String.Index, in field: String) -> Bool {
        guard index > field.startIndex else { return true }
        let previous = field[field.index(before: index)]
        return previous.isWhitespace || " /._-@:,(+".contains(previous)
    }

    static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        guard !needle.isEmpty else { return true }
        var cursor = needle.startIndex
        for character in haystack {
            guard cursor < needle.endIndex else { break }
            if character == needle[cursor] { cursor = needle.index(after: cursor) }
        }
        return cursor == needle.endIndex
    }

    /// Case and diacritic folding, so "München" matches "munchen" and a Turkish
    /// dotted i does not split a match.
    static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
    }
}
