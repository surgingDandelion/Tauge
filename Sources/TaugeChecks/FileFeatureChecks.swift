import Foundation
import TaugeKit

/// Covers the file-tree and file-viewer building blocks: preview classification,
/// syntax highlighting, git status parsing and unified diff parsing.
func runFileFeatureChecks() {
    run("preview classifier picks the right viewer") {
        expectEqual(FilePreviewClassifier.kind(path: "/a/b/photo.PNG", size: 1024, maxTextBytes: 100, sample: nil), .image,
                    "images by extension")
        expectEqual(FilePreviewClassifier.kind(path: "/a/photo.jpg", size: FilePreviewClassifier.maxImageBytes + 1, maxTextBytes: 100, sample: nil),
                    .tooLarge, "oversized images fall back to the info card")
        expectEqual(FilePreviewClassifier.kind(path: "/a/README.md", size: 100, maxTextBytes: 1000, sample: nil), .markdown,
                    "markdown gets rendered preview")
        expectEqual(FilePreviewClassifier.kind(path: "/a/script.py", size: 100, maxTextBytes: 1000, sample: nil), .text(.python),
                    "known code extension carries its language")
        expectEqual(FilePreviewClassifier.kind(path: "/a/Dockerfile", size: 100, maxTextBytes: 1000, sample: nil), .text(.shell),
                    "extensionless Dockerfile is shell-like text")
        expectEqual(FilePreviewClassifier.kind(path: "/a/blob.dat", size: 10, maxTextBytes: 1000, sample: Data([0, 1, 2, 3])),
                    .binary, "NUL bytes mark a binary file")
        expectEqual(FilePreviewClassifier.kind(path: "/a/notes.dat", size: 10, maxTextBytes: 1000, sample: Data("hello world".utf8)),
                    .text(.plain), "printable unknown extension is plain text")
        expectEqual(FilePreviewClassifier.kind(path: "/a/big.log", size: 1001, maxTextBytes: 1000, sample: nil), .tooLarge,
                    "files above the text limit are not loaded")
        expectEqual(FilePreviewClassifier.kind(path: "/a/blob.dat", size: 100_000, maxTextBytes: 2 * 1024 * 1024,
                                               sample: Data([0, 1, 2, 3])),
                    .binary, "a large unknown binary is still detected from its first bytes")
        expect(FilePreviewClassifier.isKnownByPath("/a/b.py"), "code extension is known without probing")
        expect(!FilePreviewClassifier.isKnownByPath("/a/blob.dat"), "unknown extension needs a content probe")
    }

    run("syntax highlighter marks keywords, strings, comments and numbers") {
        let source = "let value = \"hi\" // note\nreturn 42"
        let spans = SyntaxHighlighter.highlight(text: source, language: .swift)
        let ns = source as NSString
        func kinds(at substring: String) -> [HighlightSpan.Kind] {
            let range = ns.range(of: substring)
            guard range.location != NSNotFound else { return [] }
            return spans.filter { NSLocationInRange(range.location, $0.range) }.map(\.kind)
        }
        expectEqual(kinds(at: "let"), [.keyword], "let is a keyword")
        expectEqual(kinds(at: "\"hi\""), [.string], "string literal")
        expectEqual(kinds(at: "// note"), [.comment], "trailing comment")
        expectEqual(kinds(at: "42"), [.number], "number")
        expectEqual(kinds(at: "return"), [.keyword], "keyword on the second line keeps its offset")
        expect(kinds(at: "value").isEmpty, "plain identifiers produce no span")
    }

    run("syntax highlighter ignores comment markers inside strings") {
        let source = "echo 'a#b' # real comment"
        let spans = SyntaxHighlighter.highlight(text: source, language: .shell)
        let ns = source as NSString
        let quoted = ns.range(of: "'a#b'")
        let comment = ns.range(of: "# real comment")
        expectEqual(spans.filter { NSLocationInRange(quoted.location, $0.range) }.map(\.kind), [.string],
                    "quoted hash stays a string")
        expectEqual(spans.filter { NSLocationInRange(comment.location, $0.range) }.map(\.kind), [.comment],
                    "the later hash starts the comment")
    }

    run("syntax highlighter handles block comments and unknown languages") {
        let source = "func run() {\n  /* note */\n  return 1\n}"
        let spans = SyntaxHighlighter.highlight(text: source, language: .swift)
        let ns = source as NSString
        let comment = ns.range(of: "/* note */")
        expect(spans.contains { $0.kind == .comment && $0.range == comment }, "block comment is a single span")
        expect(SyntaxHighlighter.highlight(text: source, language: .plain).isEmpty, "plain text stays unstyled")
        expect(SyntaxHighlighter.language(forPath: "/etc/nginx/nginx.conf") == .conf, "conf extension")
        expect(SyntaxHighlighter.language(forPath: "/x/data.bin") == .plain, "unknown extension")
    }

    run("syntax highlighter splits CRLF and CR files into lines") {
        let lf = "[Service]\n# note\nRestart=on-failure\n"
        for (label, source) in [("LF", lf),
                                ("CRLF", lf.replacingOccurrences(of: "\n", with: "\r\n")),
                                ("CR", lf.replacingOccurrences(of: "\n", with: "\r"))] {
            let spans = SyntaxHighlighter.highlight(text: source, language: .conf)
            let ns = source as NSString
            let comment = ns.range(of: "# note")
            let keyword = ns.range(of: "on-failure")
            expectEqual(spans.filter { NSLocationInRange(comment.location, $0.range) }.map(\.kind), [.comment],
                        "\(label): the comment ends at the line break")
            expectEqual(spans.filter { NSLocationInRange(keyword.location, $0.range) }.map(\.kind), [.keyword],
                        "\(label): a keyword after the comment keeps its offset")
            expect(spans.allSatisfy { NSMaxRange($0.range) <= ns.length }, "\(label): spans stay inside the text")
        }
    }

    run("syntax highlighter stays linear on long lines") {
        let line = String(repeating: "abc 123 ", count: 20_000)
        let source = "# header\n" + line + "\n"
        let started = Date()
        let spans = SyntaxHighlighter.highlight(text: source, language: .conf)
        let elapsed = Date().timeIntervalSince(started)
        expect(spans.count > 20_000, "a long line produces all of its spans")
        expect(elapsed < 2, "highlighting a \(source.count)-character line took \(elapsed)s")
    }

    run("git status parser reads porcelain v1 -z records") {
        let output = " M b.txt\u{0}R  renamed.txt\u{0}a.txt\u{0}?? untracked.txt\u{0}A  new.swift\u{0}D  gone.txt\u{0}UU conflict.txt\u{0}"
        let entries = GitStatusParser.parse(output)
        expectEqual(entries.map(\.path), ["b.txt", "renamed.txt", "untracked.txt", "new.swift", "gone.txt", "conflict.txt"],
                    "paths in output order")
        expectEqual(entries[0].change, .modified, "worktree modification")
        expectEqual(entries[0].staged, false, "unstaged change")
        expectEqual(entries[1].change, .renamed, "rename")
        expectEqual(entries[1].originalPath, "a.txt", "rename keeps the original path")
        expectEqual(entries[2].change, .untracked, "untracked")
        expectEqual(entries[3].change, .added, "staged addition")
        expectEqual(entries[3].staged, true, "staged flag")
        expectEqual(entries[4].change, .deleted, "deletion")
        expectEqual(entries[5].change, .conflicted, "both modified is a conflict")
        expect(GitStatusParser.parse("").isEmpty, "empty output has no entries")
    }

    run("git commands quote paths and stay read-only") {
        expectEqual(GitCommands.quote("a b'c"), "'a b'\\''c'", "single quotes are escaped")
        let status = GitCommands.status(root: "/srv/project")
        expect(status.hasPrefix("git -C '/srv/project' status --porcelain=v1 -z"), "status command")
        expect(status.contains("--untracked-files=normal"), "untracked directories are not expanded into every file")
        let diff = GitCommands.diff(root: "/srv/project", path: "a b'.txt")
        expect(diff.contains("diff HEAD -- 'a b'\\''.txt'"), "diff path is quoted")
        for command in [GitCommands.topLevel(root: "/x"), GitCommands.branch(root: "/x"), status, diff] {
            expect(!command.contains("reset") && !command.contains("checkout") && !command.contains("add "),
                   "no mutating git subcommand")
        }
    }

    run("unified diff parser classifies lines") {
        let diff = """
        diff --git a/x.swift b/x.swift
        index 111..222 100644
        --- a/x.swift
        +++ b/x.swift
        @@ -1,3 +1,4 @@
         let a = 1
        -let b = 2
        +let b = 3
        +let c = 4
         let d = 5
        """
        let lines = UnifiedDiffParser.parse(diff)
        expectEqual(lines.first(where: { $0.text == "@@ -1,3 +1,4 @@" })?.kind, .hunk, "hunk header")
        expectEqual(lines.first(where: { $0.text == "-let b = 2" })?.kind, .deletion, "deletion")
        expectEqual(lines.first(where: { $0.text == "+let b = 3" })?.kind, .addition, "addition")
        expectEqual(lines.first(where: { $0.text == " let d = 5" })?.kind, .context, "context")
        expectEqual(lines.first(where: { $0.text == "+++ b/x.swift" })?.kind, .file, "file header")
        expect(UnifiedDiffParser.parse("").isEmpty, "empty diff")
        let synthetic = UnifiedDiffParser.syntheticAddition(path: "new.txt", text: "one\ntwo\n")
        let syntheticLines = UnifiedDiffParser.parse(synthetic)
        expectEqual(syntheticLines.filter { $0.kind == .addition }.count, 2, "untracked file lines become additions")
        expectEqual(syntheticLines.first(where: { $0.kind == .hunk })?.text, "@@ -0,0 +1,2 @@", "synthetic hunk header")
    }
}
