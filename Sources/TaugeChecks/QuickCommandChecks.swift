import Foundation
import TaugeKit

/// Covers the quick-command catalog and the rules the ⌘⇧K palette relies on:
/// saved order, tag parsing, trailing-newline stripping and ranking by name,
/// body and tags.
func runQuickCommandChecks() {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("tauge-quick-command-checks-" + UUID().uuidString)
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }

    run("quickCommand store round trip and ordering") {
        let url = root.appendingPathComponent("commands.sqlite")
        let database = try SQLiteDatabase(path: url.path)
        let store = try HostStore(database: database)
        defer { database.close() }

        let first = QuickCommand(name: "查看 Nginx 错误日志",
                                 command: "tail -n 200 /var/log/nginx/error.log",
                                 note: "排查 502",
                                 tags: ["日志", "nginx"],
                                 sortIndex: 0)
        let second = QuickCommand(name: "重启服务",
                                  command: "sudo systemctl restart nginx",
                                  tags: ["运维"],
                                  sortIndex: 1)
        try store.save(quickCommand: first)
        try store.save(quickCommand: second)

        let loaded = try store.quickCommands()
        expectEqual(loaded.map(\.name), [first.name, second.name], "sort order survives")
        expectEqual(loaded.first?.tags, first.tags, "tags survive the JSON column")
        expectEqual(loaded.first?.note, first.note, "note survives")

        try store.markQuickCommandUsed(id: first.id)
        let used = try store.quickCommands().first { $0.id == first.id }
        expectEqual(used?.useCount, 1, "usage counter increments")
        expect(used?.lastUsedAt != nil, "last used timestamp is written")

        var edited = try store.quickCommands().first { $0.id == second.id }!
        edited.command = "sudo systemctl reload nginx"
        edited.sortIndex = -1
        try store.save(quickCommand: edited)
        expectEqual(try store.quickCommands().first?.name, second.name, "editing sort reorders the catalog")

        try store.deleteQuickCommand(id: first.id)
        expectEqual(try store.quickCommands().map(\.id), [second.id], "delete removes only the requested row")
    }

    run("quickCommand strips trailing line breaks only") {
        let command = QuickCommand(name: "multi", command: "set -e\n\necho one\necho two\n\n")
        expectEqual(command.pastedBody, "set -e\n\necho one\necho two", "trailing newlines are removed")
        expect(command.pastedBody.contains("\n\necho one"), "internal blank lines are preserved")
        expectEqual(QuickCommand(name: "spaces", command: "echo hi\n   ").pastedBody, "echo hi",
                    "trailing spaces after a newline cannot leave the newline behind")
        expectEqual(command.previewLine, "set -e", "the first non-empty line is the preview")
        expectEqual(QuickCommand(name: "blank", command: "\n\n  echo hi\n").previewLine, "echo hi",
                    "leading blank lines are skipped for the preview")
    }

    run("quickCommand parses tags without duplicates") {
        expectEqual(QuickCommand.normalizedTags(" 日志, nginx，运维, LOGS, logs "), ["日志", "nginx", "运维", "LOGS"],
                    "commas, full-width commas, blanks and case-insensitive duplicates are handled")
        expectEqual(QuickCommand.normalizedTags(" , ，\n "), [], "a blank tag field yields no tags")
    }

    run("quickCommand warns before an unsafe multi-line paste") {
        let body = "set -e\n\necho one"
        expect(QuickCommand.needsPasteConfirmation(body, bracketedPaste: false, confirmsMultilinePaste: true),
               "a multi-line body needs a warning when bracketed paste is off")
        expect(!QuickCommand.needsPasteConfirmation(body, bracketedPaste: true, confirmsMultilinePaste: true),
               "bracketed paste makes line breaks safe")
        expect(!QuickCommand.needsPasteConfirmation(body, bracketedPaste: false, confirmsMultilinePaste: false),
               "the user can turn the warning off")
        expect(!QuickCommand.needsPasteConfirmation("df -h", bracketedPaste: false, confirmsMultilinePaste: true),
               "a single-line command is always pasted directly")
        expectEqual(QuickCommand.pasteLineCount(body), 2, "blank lines do not count in the warning")
    }

    run("quickCommand search matches title, body and tags") {
        let commands = [
            QuickCommand(name: "重启 Nginx", command: "sudo systemctl restart nginx", tags: ["运维"], sortIndex: 0),
            QuickCommand(name: "看日志", command: "tail -f /var/log/app.log", tags: ["日志"], sortIndex: 1),
            QuickCommand(name: "磁盘占用", command: "df -h", note: "容量排查", sortIndex: 2),
        ]
        func ranked(_ query: String) -> [String] {
            let candidates = commands.map {
                QuickOpen.Candidate(id: $0.id.uuidString, title: $0.name,
                                    keywords: $0.quickOpenKeywords, weight: $0.quickOpenWeight)
            }
            let byID = Dictionary(uniqueKeysWithValues: commands.map { ($0.id.uuidString, $0.name) })
            return QuickOpen.rank(candidates, query: query).compactMap { byID[$0.candidate.id] }
        }
        expectEqual(ranked("nginx").first, "重启 Nginx", "a name match outranks a body-only match")
        expectEqual(ranked("df -h").first, "磁盘占用", "the command body is searchable")
        expectEqual(ranked("日志").first, "看日志", "a tag is searchable")
        expectEqual(ranked("容量").first, "磁盘占用", "the note is searchable")
        expectEqual(ranked("nothing-here").count, 0, "unmatched queries return nothing")
    }
}
