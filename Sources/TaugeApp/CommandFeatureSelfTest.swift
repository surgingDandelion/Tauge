import AppKit
import SwiftUI
import TaugeKit

/// Exercises the command-lifecycle features against a scratch catalog:
/// the ⌘P session switcher, the quit summary, tauge:// links, saving the last
/// command as a quick command and the new settings.
///
/// Run with: Tauge --verify-command-features
/// No SSH connections or user data are used: nothing in here dials a host.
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
        } catch {
            print("FAIL command features: \(error)")
            passed = false
        }
        exit(passed ? 0 : 1)
    }
}
