import Foundation

public enum FilePreviewKind: Equatable, Sendable {
    case text(HighlightLanguage)
    case markdown
    case image
    case binary
    case tooLarge
}

/// Decides how a remote file should open: rendered preview, plain/code text,
/// image, binary info card, or a "too large" notice.
public enum FilePreviewClassifier {
    public static let maxImageBytes: Int64 = 32 * 1024 * 1024

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "bmp", "tiff", "tif", "ico", "heic"]
    private static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
    private static let textExtensions: Set<String> = [
        "txt", "text", "log", "csv", "tsv", "conf", "cfg", "ini", "properties", "env",
        "yml", "yaml", "json", "jsonc", "xml", "html", "htm", "css", "scss", "less",
        "sh", "bash", "zsh", "fish", "py", "rb", "pl", "php", "lua", "js", "jsx", "mjs", "cjs",
        "ts", "tsx", "go", "rs", "swift", "c", "h", "cc", "cpp", "hpp", "java", "kt", "kts",
        "sql", "toml", "lock", "service", "socket", "gitignore", "dockerignore", "editorconfig",
        "pem", "pub", "crt", "cer"
    ]
    private static let textNames: Set<String> = [
        "dockerfile", "makefile", "cmakelists.txt", "license", "readme", "changelog", "hosts", "fstab", "crontab"
    ]

    /// True when the extension or name already decides the viewer, so the
    /// caller does not have to read a content sample.
    public static func isKnownByPath(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        let ext = (name as NSString).pathExtension
        if imageExtensions.contains(ext) || markdownExtensions.contains(ext) { return true }
        if textNames.contains(name) || textExtensions.contains(ext) { return true }
        if name.hasSuffix("rc") && ext.isEmpty { return true }
        return SyntaxHighlighter.language(forPath: path) != .plain
    }

    public static func kind(path: String, size: Int64, maxTextBytes: Int64, sample: Data? = nil) -> FilePreviewKind {
        let name = (path as NSString).lastPathComponent.lowercased()
        let ext = (name as NSString).pathExtension
        if imageExtensions.contains(ext) {
            return size > maxImageBytes ? .tooLarge : .image
        }
        if markdownExtensions.contains(ext) { return .markdown }
        if size > maxTextBytes { return .tooLarge }
        let language = SyntaxHighlighter.language(forPath: path)
        if language != .plain { return .text(language) }
        if textNames.contains(name) || textExtensions.contains(ext) { return .text(.plain) }
        if name.hasSuffix("rc") && ext.isEmpty { return .text(.shell) }
        // Unknown extension: look at the bytes. A NUL or a high share of
        // control characters means this is not a text file.
        guard let sample, !sample.isEmpty else { return .text(.plain) }
        if sample.contains(0) { return .binary }
        let control = sample.filter { byte in
            (byte < 0x20 && byte != 0x09 && byte != 0x0A && byte != 0x0D) || byte == 0x7F
        }.count
        if control * 10 > sample.count { return .binary }
        return .text(.plain)
    }
}
