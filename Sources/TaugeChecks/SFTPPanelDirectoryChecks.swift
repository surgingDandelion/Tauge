import Foundation
import TaugeKit

/// Covers the default folder of a terminal tab's SFTP panel: it should be the
/// shell's current directory, with saved SFTP locations only as fallbacks.
func runSFTPPanelDirectoryChecks() {
    run("sftp panel defaults to the terminal directory") {
        expectEqual(SFTPPanelDirectory.terminal(nil), nil, "a missing report has no directory")
        expectEqual(SFTPPanelDirectory.terminal(""), nil, "an empty report is ignored")
        expectEqual(SFTPPanelDirectory.terminal("   "), nil, "a blank report is ignored")
        expectEqual(SFTPPanelDirectory.terminal("relative/app"), nil, "a relative report is ignored")
        expectEqual(SFTPPanelDirectory.terminal("/srv/app/"), "/srv/app", "trailing slashes are normalized")
        expectEqual(SFTPPanelDirectory.terminal("/srv/../var/log"), "/var/log",
                    "relative components are resolved")
        expectEqual(SFTPPanelDirectory.terminal("/"), "/", "root stays root")

        expectEqual(SFTPPanelDirectory.initial(terminalDirectory: "/srv/app/",
                                               paneStart: "/start",
                                               opened: "/opened",
                                               saved: "/saved"),
                    "/srv/app",
                    "terminal directory wins over pane and saved folders")
        expectEqual(SFTPPanelDirectory.initial(terminalDirectory: nil,
                                               paneStart: "/start",
                                               opened: "/opened",
                                               saved: "/saved"),
                    "/start",
                    "pane start is the first fallback")
        expectEqual(SFTPPanelDirectory.initial(terminalDirectory: "relative",
                                               paneStart: nil,
                                               opened: "/opened",
                                               saved: "/saved"),
                    "/opened",
                    "an unusable report falls through to the opened folder")
        expectEqual(SFTPPanelDirectory.initial(terminalDirectory: nil,
                                               paneStart: nil,
                                               opened: nil,
                                               saved: "/saved"),
                    "/saved",
                    "saved folder remains the last fallback")
        expectEqual(SFTPPanelDirectory.initial(terminalDirectory: nil,
                                               paneStart: nil,
                                               opened: nil,
                                               saved: nil),
                    nil,
                    "no candidate leaves the server login directory behaviour unchanged")
    }
}
