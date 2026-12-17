import AppKit
import SwiftUI
import TaugeKit

/// Exercises the command-lifecycle features against a scratch catalog:
/// the ⌘P session switcher, the quit summary, tauge:// links, saving the last
/// command as a quick command and the new settings.
///
/// Run with: Tauge --verify-command-features
/// No user data is used. The only connection attempt goes to the loopback
/// discard port (127.0.0.1:9), which is refused immediately.
@MainActor
enum CommandFeatureSelfTest {
    static func run() -> Never {
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        var passed = true
        func expect(_ condition: Bool, _ description: String) {
            print("\(condition ? "ok" : "FAIL") command features: \(description)")
            if !condition { passed = false }
        }

        do {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let catalog = root.appendingPathComponent("catalog.sqlite")
            let store = try HostStore(url: catalog)
            // Port 9 (discard) on loopback: nothing is ever dialled by this test,
            // but a stray connect would fail immediately rather than hang.
            let hostA = SSHHost(name: "fixture-a", hostname: "127.0.0.1", port: 9, authMethod: .agent)
            let hostB = SSHHost(name: "fixture-b", hostname: "127.0.0.1", port: 9, authMethod: .agent)
            for host in [hostA, hostB] { try store.save(host: host) }
            let paneA = UUID(), paneB = UUID()
            let board = BoardDefinition(name: "ops-board",
                                        panes: [BoardPaneDefinition(id: paneA, hostID: hostA.id),
                                                BoardPaneDefinition(id: paneB, hostID: hostB.id)],
                                        layout: "grid",
                                        tree: .split(axis: .horizontal, fraction: 0.5,
                                                     first: .pane(paneA), second: .pane(paneB)),
                                        focusedPaneID: paneA)
            try store.save(board: board)
            let restart = QuickCommand(name: "restart",
                                       command: "sudo systemctl restart {{service}}",
                                       parameters: [QuickCommandParameter(name: "service", defaultValue: "nginx")])
            try store.save(quickCommand: restart)
            var settings = AppSettings()
            settings.autoReconnect = false
            settings.commandNotifications = true
            try store.save(settings: settings)
            try LocalVaultStore(directory: root).setSecret(nil, for: .hostPassword(hostA.id))
            setenv(CatalogLocation.overrideEnvironmentKey, catalog.path, 1)

            let app = AppState.shared

            // Session switcher: workspace panes.
            app.openBoardTab(board.id, connect: false)
            let panes = app.sessionSwitcherItems()
            expect(panes.count == 2, "workspace panes are listed")
            expect(panes.contains { $0.id == paneA && $0.hostName == "fixture-a" && $0.boardName == "ops-board" },
                   "pane rows carry host and workspace names")
            expect(app.sessionSwitcherItems(query: "fixture-b").map(\.id) == [paneB], "query filters by host name")

            // Command lifecycle through OSC 133 events.
            guard let sessionA = app.boardSession(id: paneA) else {
                expect(false, "workspace pane session exists")
                exit(1)
            }
            expect(!app.quitSummary().needsConfirmation, "idle app does not ask before quitting")
            sessionA.handleOSCEvent(.commandStarted(command: "sleep 30"))
            expect(sessionA.isCommandRunning, "command start marks the session busy")
            expect(app.quitSummary().runningCommands == ["fixture-a: sleep 30"], "quit summary names the running command")
            expect(app.sessionSwitcherItems(query: "sleep 30").map(\.id) == [paneA], "switcher finds the running command")
            sessionA.handleOSCEvent(.commandFinished(exitCode: 130))
            expect(!sessionA.isCommandRunning, "command finish clears the busy state")
            expect(sessionA.lastCommand == "sleep 30" && sessionA.lastExitCode == 130, "last command and exit code are kept")
            expect(!app.quitSummary().needsConfirmation, "finished command no longer blocks quitting")

            // A plain terminal tab joins the switcher and receives the last command.
            let tab = TerminalTab(host: hostA, localFiles: app.environment.localFiles)
            app.tabs.append(tab)
            app.selectedTabID = tab.id
            app.selectedBoardID = nil
            expect(app.sessionSwitcherItems().count == 3, "plain tab is listed next to the panes")
            expect(app.sessionSwitcherItems().contains { $0.id == tab.id && $0.isActive }, "selected tab is marked active")
            app.focusSession(id: paneB)
            expect(app.currentBoard?.focusedPaneID == paneB, "focusSession focuses a workspace pane")

            // Unsaved workspace edits block quitting.
            app.selectedBoardID = board.id
            app.boardDirty = true
            expect(app.quitSummary().unsavedWorkspaces == ["ops-board"], "unsaved workspace is reported")
            app.boardDirty = false

            // Save the last command as a quick command.
            app.selectedBoardID = nil
            app.selectedTabID = tab.id
            tab.handleOSCEvent(.commandStarted(command: "sleep 30"))
            tab.handleOSCEvent(.commandFinished(exitCode: 0))
            let before = app.quickCommands.count
            app.saveLastCommandAsQuickCommand()
            expect(app.quickCommands.count == before + 1, "last command is saved as a quick command")
            expect(app.quickCommands.last?.command == "sleep 30", "saved body is the last command")
            expect(app.showingSettings, "the editor opens for the saved command")
            app.showingSettings = false

            // tauge:// links.
            app.alert = nil
            app.handleTaugeURL(URL(string: "tauge://quick-command?name=restart")!)
            expect(app.showingQuickCommands && app.quickCommandPaletteQuery == "restart",
                   "quick-command link opens the palette on that command")
            app.showingQuickCommands = false
            app.alert = nil
            app.handleTaugeURL(URL(string: "tauge://connect?host=missing-host")!)
            expect(app.alert != nil, "unknown host link explains itself instead of connecting")
            app.alert = nil
            app.handleTaugeURL(URL(string: "tauge://workspace?name=missing-board")!)
            expect(app.alert != nil, "unknown workspace link explains itself")
            app.alert = nil
            expect(!app.handleTaugeURL(URL(string: "https://example.com")!), "unrelated URLs are ignored")

            // Settings round trip.
            var updated = app.settings
            updated.commandNotifications = false
            updated.stickyCommandHeader = false
            updated.notificationThresholdSeconds = 30
            app.updateSettings(updated)
            let reloaded = try store.settings()
            expect(reloaded.commandNotifications == false && reloaded.stickyCommandHeader == false
                   && reloaded.notificationThresholdSeconds == 30, "new settings persist")

            // Session rail and the tick that keeps its rows current.
            app.toggleSessionRail(true)
            expect(app.fileScope.railVisible, "session rail can be turned on")
            app.toggleSessionRail(false)
            expect(!app.fileScope.railVisible, "session rail can be turned off")
            let tick = app.sessionTick
            sessionA.handleOSCEvent(.commandStarted(command: "sleep 1"))
            sessionA.handleOSCEvent(.commandFinished(exitCode: 0))
            expect(app.sessionTick > tick, "command state changes bump the session tick")

            // Block overlay geometry on a real terminal view: the row height
            // comes from SwiftTerm, so this is the part a unit check cannot cover.
            let overlayTab = TerminalTab(host: hostA, localFiles: app.environment.localFiles)
            let hostView = TerminalViewHost(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
            let hostWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 400),
                                      styleMask: [.titled], backing: .buffered, defer: false)
            hostWindow.contentView = hostView
            defer { hostWindow.close() }
            let terminalView = overlayTab.bridge.prepare(settings: app.settings, columns: 80, rows: 20)
            hostView.connect(to: overlayTab.bridge)
            overlayTab.bridge.adoptHost(hostView)
            hostView.frame = NSRect(x: 0, y: 0, width: 640, height: 400)
            terminalView.frame = hostView.bounds
            overlayTab.bridge.feed(Data("hello\r\n".utf8))
            overlayTab.handleOSCEvent(.promptStarted)
            overlayTab.handleOSCEvent(.commandStarted(command: "ls"))
            overlayTab.bridge.feed(Data("a b c\r\n".utf8))
            overlayTab.handleOSCEvent(.commandFinished(exitCode: 1))
            let bands = overlayTab.bridge.blockOverlayBands(blocks: overlayTab.commandBlocks,
                                                            viewHeight: terminalView.bounds.height)
            expect(bands.count == 1, "a finished command produces one band")
            if let band = bands.first {
                expect(band.failed && band.showsDivider, "failed block carries the failure flag and a divider")
                expect(band.height > 0 && band.top >= 0
                       && band.top + band.height <= terminalView.bounds.height + 0.5,
                       "band stays inside the terminal view")
            } else {
                expect(false, "band geometry is available")
            }

            // Scrolled into history: a block that starts above the viewport is
            // clipped and loses its divider, and never exceeds the view.
            overlayTab.handleOSCEvent(.promptStarted)
            overlayTab.handleOSCEvent(.commandStarted(command: "seq 1 60"))
            overlayTab.bridge.feed(Data((0..<60).map { "line \($0)\r\n" }.joined().utf8))
            overlayTab.handleOSCEvent(.commandFinished(exitCode: 0))
            terminalView.scroll(toPosition: 0.5)
            let scrolled = overlayTab.bridge.blockOverlayBands(blocks: overlayTab.commandBlocks,
                                                              viewHeight: terminalView.bounds.height)
            expect(scrolled.count == 1, "the block spanning the viewport stays visible after scrolling")
            if let band = scrolled.first {
                expect(!band.showsDivider && band.top == 0, "a block starting above the viewport is clipped and loses its divider")
                expect(band.height <= terminalView.bounds.height + 0.5, "a scrolled band never exceeds the view")
            } else {
                expect(false, "scrolled band geometry is available")
            }

            // Picking a pane from another workspace only dials that pane.
            let paneC = UUID(), paneD = UUID()
            let otherBoard = BoardDefinition(name: "other-board",
                                             panes: [BoardPaneDefinition(id: paneC, hostID: hostB.id),
                                                     BoardPaneDefinition(id: paneD, hostID: hostA.id)],
                                             layout: "grid",
                                             tree: .split(axis: .horizontal, fraction: 0.5,
                                                          first: .pane(paneC), second: .pane(paneD)),
                                             focusedPaneID: paneC)
            try store.save(board: otherBoard)
            app.boards.append(otherBoard)
            app.openBoardTab(otherBoard.id, connect: false)
            if let pick = app.sessionSwitcherItems().first(where: { $0.id == paneC }) {
                app.openSession(pick)
                expect(app.currentBoard?.id == otherBoard.id && app.currentBoard?.focusedPaneID == paneC,
                       "picking a pane focuses it in its workspace")
                expect(app.boardSession(id: paneD)?.connectionState == .idle,
                       "the other pane in that workspace is left alone")
            } else {
                expect(false, "pane of the second workspace is listed")
            }

            // One sidebar shortcut: the host list on the start page, the rail
            // in a tab or workspace.
            app.selectedTabID = nil
            app.selectedBoardID = nil
            let hostSidebar = app.settings.startPageSidebarVisible
            app.toggleSidebarOrRail()
            expect(app.settings.startPageSidebarVisible == !hostSidebar, "on the start page the shortcut toggles the host sidebar")
            app.toggleSidebarOrRail()
            expect(app.settings.startPageSidebarVisible == hostSidebar, "and toggles it back")
            app.selectedTabID = tab.id
            let rail = app.fileScope.railVisible
            app.toggleSidebarOrRail()
            expect(app.fileScope.railVisible == !rail, "in a tab the shortcut toggles the session rail")
            app.toggleSessionRail(rail)

            // Every tab and workspace owns its file window: a panel opened in
            // one is never shown in another, and the two do not affect each other.
            let tabScope = app.fileScope
            app.selectedTabID = nil
            app.selectedBoardID = board.id
            let boardScope = app.fileScope
            expect(tabScope !== boardScope, "a tab and a workspace own different file windows")
            boardScope.viewer.visible = true
            boardScope.railVisible = true
            expect(!tabScope.viewer.visible && !tabScope.railVisible,
                   "opening the file window in one does not open it in the other")
            boardScope.viewer.visible = false
            boardScope.railVisible = false
            app.selectedTabID = tab.id
            expect(app.fileScope === tabScope, "switching back returns the tab's own file window")

            // File tree and viewer models without a network.
            let viewer = app.fileScope.viewer
            expect(FileTreeModel.normalize("/srv/app/") == "/srv/app", "tree normalizes trailing slashes")
            expect(FileTreeModel.normalize("relative") == "/relative", "tree roots are absolute")
            app.alert = nil
            viewer.open(entry: FileEntry(path: "/x.txt", name: "x.txt", kind: .file), tab: tab, client: nil)
            expect(app.alert != nil, "opening without an SFTP client explains itself")
            app.alert = nil
            var buffer = FileViewerModel.OpenFile(sessionID: tab.id, hostName: "fixture-a", path: "/x.txt", name: "x.txt")
            buffer.text = "a"
            buffer.originalText = "a"
            viewer.files.append(buffer)
            viewer.activeID = buffer.id
            viewer.updateText("b", fileID: buffer.id)
            expect(viewer.files.last?.isDirty == true, "editing marks the buffer dirty")
            viewer.updateText("a", fileID: buffer.id)
            expect(viewer.files.last?.isDirty == false, "reverting the text clears the dirty flag")
            viewer.removeFile(buffer.id)
            expect(viewer.files.isEmpty, "closing removes the buffer")

            // Title bar update entry: a known release installs on click,
            // downloads show their progress, and idle clicks run a check.
            expect(UpdateController.titleBarAction(phase: .idle, hasUpdate: false) == .check,
                   "the update icon checks for updates when idle")
            expect(UpdateController.titleBarAction(phase: .upToDate, hasUpdate: false) == .check,
                   "the update icon re-checks when already up to date")
            expect(UpdateController.titleBarAction(phase: .checking, hasUpdate: false) == .showProgress,
                   "clicking while checking brings the update window forward")
            expect(UpdateController.titleBarAction(phase: .available, hasUpdate: true) == .install,
                   "clicking the arrow installs a known update")
            expect(UpdateController.titleBarAction(phase: .downloading, hasUpdate: true) == .showProgress,
                   "clicking during a download shows progress")
            expect(UpdateController.titleBarAction(phase: .failed, hasUpdate: true) == .retry,
                   "clicking after a failed install retries")
            expect(UpdateController.titleBarAction(phase: .failed, hasUpdate: false) == .showProgress,
                   "clicking after a failed check shows the error window")
            expect(!UpdateController.shared.hasKnownUpdate,
                   "a fresh updater has no title bar update arrow")
            expect(UpdateController.automaticCheckInterval == 30 * 60,
                   "automatic update checks run every 30 minutes")
        } catch {
            print("FAIL command features: \(error)")
            passed = false
        }
        exit(passed ? 0 : 1)
    }
}
