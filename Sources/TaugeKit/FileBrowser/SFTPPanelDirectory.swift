import Foundation

/// Resolves the remote folder a terminal tab's SFTP panel opens when it is
/// shown. The shell's current directory is the default; saved SFTP locations
/// are only fallbacks for panes without a shell or a reported directory.
public enum SFTPPanelDirectory {
    /// A shell-reported directory prepared for SFTP browsing, or nil when the
    /// report is empty or not absolute.
    public static func terminal(_ directory: String?) -> String? {
        guard let directory else { return nil }
        let trimmed = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        return POSIXPath.normalize(trimmed)
    }

    /// The directory for the first attach of a terminal tab's main SFTP pane.
    /// The terminal directory wins over the pane's own start/opened/saved
    /// candidates; without one, those keep their existing order.
    public static func initial(terminalDirectory: String?,
                               paneStart: String?,
                               opened: String?,
                               saved: String?) -> String? {
        if let directory = terminal(terminalDirectory) { return directory }
        return paneStart ?? opened ?? saved
    }
}
