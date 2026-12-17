import Foundation
import TaugeKit

/// ESC ] <code> ; <payload> terminated by ST (ESC \) or BEL.
private func oscBytes(_ code: Int, _ payload: String, st: Bool = true) -> [UInt8] {
    var bytes: [UInt8] = [0x1B, 0x5D]
    bytes.append(contentsOf: Array(String(code).utf8))
    bytes.append(0x3B)
    bytes.append(contentsOf: Array(payload.utf8))
    if st {
        bytes.append(contentsOf: [0x1B, 0x5C])
    } else {
        bytes.append(0x07)
    }
    return bytes
}

private func textBytes(_ text: String) -> [UInt8] { Array(text.utf8) }

/// Covers the command-lifecycle features added on top of the shell integration:
/// the OSC scanner, tauge:// deep links, parameterised quick commands, the quit
/// summary and portable workspace templates.
func runCommandFeatureChecks() {
    // MARK: - OSC scanner

    run("osc scanner recognises command lifecycle markers") {
        var scanner = TerminalOSCScanner()
        var stream = textBytes("hello")
        stream.append(contentsOf: [0x1B, 0x5B, 0x33, 0x31, 0x6D]) // CSI 31 m
        stream.append(contentsOf: oscBytes(133, "A"))
        stream.append(contentsOf: oscBytes(133, "B"))
        stream.append(contentsOf: oscBytes(133, "C;cmd=ZWNobyBoaQ=="))
        stream.append(contentsOf: oscBytes(133, "D;2"))
        stream.append(contentsOf: textBytes("world"))
        let events = scanner.feed(Data(stream))
        expectEqual(events, [.promptStarted,
                             .commandStarted(command: "echo hi"),
                             .commandFinished(exitCode: 2)], "A/B ignored, C and D parsed")
    }

    run("osc scanner accepts BEL terminated sequences") {
        var scanner = TerminalOSCScanner()
        var stream = oscBytes(133, "C", st: false)
        stream.append(contentsOf: oscBytes(133, "D;0", st: false))
        let events = scanner.feed(Data(stream))
        expectEqual(events, [.commandStarted(command: nil), .commandFinished(exitCode: 0)], "BEL terminator")
    }

    run("osc scanner survives sequences split across reads") {
        var scanner = TerminalOSCScanner()
        let stream = oscBytes(133, "C;cmd=bHMgLWw=")
        let cut = 12
        expect(scanner.feed(Data(stream[..<cut])).isEmpty, "no event before the terminator")
        expectEqual(scanner.feed(Data(stream[cut...])), [.commandStarted(command: "ls -l")], "event after the terminator")
    }

    run("osc scanner parses notifications and skips progress") {
        var scanner = TerminalOSCScanner()
        var stream = oscBytes(777, "notify;Deploy;Success on prod", st: false)
        stream.append(contentsOf: oscBytes(9, "Build complete", st: false))
        stream.append(contentsOf: oscBytes(9, "4;1;50", st: false))
        let events = scanner.feed(Data(stream))
        expectEqual(events, [.notification(title: "Deploy", body: "Success on prod"),
                             .notification(title: "", body: "Build complete")], "777 and 9 notify, 9;4 ignored")
    }

    run("osc scanner ignores unrelated and malformed sequences") {
        var scanner = TerminalOSCScanner()
        var stream = oscBytes(0, "title", st: false)
        stream.append(contentsOf: oscBytes(7, "file://ssh.invalid/tmp", st: false))
        stream.append(contentsOf: oscBytes(133, "X", st: false))
        stream.append(contentsOf: oscBytes(133, "D;abc", st: false))
        // ESC inside a payload that is not the string terminator.
        stream.append(contentsOf: [0x1B, 0x5D])
        stream.append(contentsOf: textBytes("133;C"))
        stream.append(contentsOf: [0x1B, 0x78])
        expect(scanner.feed(Data(stream)).isEmpty, "titles, cwd, unknown actions and broken sequences produce nothing")
        var recovery = textBytes("tail")
        recovery.append(contentsOf: oscBytes(133, "D;1", st: false))
        expectEqual(scanner.feed(Data(recovery)), [.commandFinished(exitCode: 1)], "scanner recovers after a broken sequence")
    }

    // MARK: - tauge:// URLs

    run("tauge url parses connect, workspace and quick command links") {
        expectEqual(TaugeURL.parse(URL(string: "tauge://connect?host=prod-web")!)?.action,
                    .connect(host: "prod-web", sftp: false), "connect link")
        expectEqual(TaugeURL.parse(URL(string: "tauge://sftp?host=prod-web")!)?.action,
                    .connect(host: "prod-web", sftp: true), "sftp link")
        expectEqual(TaugeURL.parse(URL(string: "tauge://connect?host=prod-web&sftp=1")!)?.action,
                    .connect(host: "prod-web", sftp: true), "sftp flag")
        expectEqual(TaugeURL.parse(URL(string: "tauge://workspace?name=%E7%BA%BF%E4%B8%8A%E6%8E%92%E9%9A%9C")!)?.action,
                    .workspace(name: "线上排障"), "workspace link decodes percent escapes")
        expectEqual(TaugeURL.parse(URL(string: "tauge://quick-command/restart")!)?.action,
                    .quickCommand(nameOrID: "restart"), "quick command link")
        expectEqual(TaugeURL.parse(URL(string: "tauge://workspace?template=%2Ftmp%2Fops.json")!)?.action,
                    .workspaceTemplate(path: "/tmp/ops.json"), "workspace template link")
        expectEqual(TaugeURL.parse(URL(string: "tauge://template?path=/tmp/ops.json")!)?.action,
                    .workspaceTemplate(path: "/tmp/ops.json"), "template link")
        expect(TaugeURL.parse(URL(string: "tauge://template")!) == nil, "template link without a path is rejected")
        expect(TaugeURL.parse(URL(string: "tauge://connect")!) == nil, "connect without a host is rejected")
        expect(TaugeURL.parse(URL(string: "https://example.com/connect?host=x")!) == nil, "other schemes are rejected")
        expect(TaugeURL.parse(URL(string: "tauge://unknown?host=x")!) == nil, "unknown actions are rejected")
    }

    // MARK: - Quick command parameters

    run("quick command parameters are discovered and rendered") {
        expectEqual(QuickCommand.parameterNames(in: "ssh {{host}} '{{ env }}' && echo done"),
                    ["host", "env"], "names in appearance order")
        expectEqual(QuickCommand.parameterNames(in: "awk '{print $1}' | sed 's/{//g'"), [],
                    "shell and awk braces are not parameters")
        expectEqual(QuickCommand.parameterNames(in: "echo {{1abc}} {{ }} {{a b}}"), [],
                    "invalid placeholder names are ignored")

        let command = QuickCommand(name: "restart",
                                   command: "ssh {{host}} sudo systemctl restart {{service}}",
                                   parameters: [QuickCommandParameter(name: "host", defaultValue: "prod-1"),
                                                QuickCommandParameter(name: "service", defaultValue: "nginx")])
        expectEqual(command.rendered(values: [:]),
                    "ssh prod-1 sudo systemctl restart nginx", "defaults fill every placeholder")
        expectEqual(command.rendered(values: ["host": "web-2", "service": "redis"]),
                    "ssh web-2 sudo systemctl restart redis", "values override defaults")
        let multiline = command.rendered(values: ["host": "a\nb", "service": "c\r\nd"])
        expectEqual(multiline, "ssh a b sudo systemctl restart c d", "newlines in a value are flattened")
        expectEqual(command.missingParameters(values: [:]), [], "defaults satisfy every parameter")

        let blank = QuickCommand(name: "tail", command: "tail -f {{path}}",
                                parameters: [QuickCommandParameter(name: "path")])
        expectEqual(blank.missingParameters(values: [:]), ["path"], "empty parameter blocks the paste")
        expectEqual(blank.missingParameters(values: ["path": "  "]), ["path"], "blank value still blocks")
        expectEqual(blank.missingParameters(values: ["path": "/var/log/app.log"]), [], "filled parameter passes")
        expectEqual(blank.rendered(values: ["path": "/var/log/app.log"]), "tail -f /var/log/app.log", "rendered body")
    }

    run("quick command parameters stay in sync with the body") {
        let existing = [QuickCommandParameter(name: "host", defaultValue: "prod", options: ["prod", "stage"]),
                        QuickCommandParameter(name: "gone", defaultValue: "x")]
        let synced = QuickCommand.syncedParameters(existing: existing, command: "ssh {{host}} {{path}}")
        expectEqual(synced.map(\.name), ["host", "path"], "removed placeholders drop, new ones are added")
        expectEqual(synced.first?.defaultValue, "prod", "existing definitions are kept")
        expectEqual(synced.first?.normalizedOptions, ["prod", "stage"], "enum options are kept")
        let command = QuickCommand(name: "x", command: "ssh {{host}} {{path}}", parameters: existing)
        expectEqual(command.effectiveParameters.map(\.name), ["host", "path"], "effective parameters follow the body")
        expect(command.usesParameters, "template with placeholders reports parameters")
        expect(!QuickCommand(name: "plain", command: "ls -la").usesParameters, "plain template has no parameters")
    }

    run("quick command parameters survive the store and old rows") {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("tauge-parameters-" + UUID().uuidString)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let url = root.appendingPathComponent("commands.sqlite")
        let database = try SQLiteDatabase(path: url.path)
        let store = try HostStore(database: database)
        defer { database.close() }
        let command = QuickCommand(name: "deploy",
                                   command: "kubectl -n {{namespace}} rollout restart deploy/{{app}}",
                                   parameters: [QuickCommandParameter(name: "namespace", defaultValue: "prod", options: ["prod", "stage"]),
                                                QuickCommandParameter(name: "app")])
        try store.save(quickCommand: command)
        let loaded = try store.quickCommands().first { $0.id == command.id }
        expectEqual(loaded?.parameters, command.parameters, "parameters survive the JSON column")

        // A database created before parameters existed must keep loading.
        let legacyURL = root.appendingPathComponent("legacy.sqlite")
        let legacy = try SQLiteDatabase(path: legacyURL.path)
        try legacy.execute("""
        CREATE TABLE quick_commands (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            command TEXT NOT NULL,
            note TEXT NOT NULL DEFAULT '',
            tags TEXT NOT NULL DEFAULT '[]',
            sort INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            last_used_at REAL,
            use_count INTEGER NOT NULL DEFAULT 0
        );
        """)
        try legacy.execute("""
        INSERT INTO quick_commands (id, name, command, note, tags, sort, created_at, updated_at, use_count)
        VALUES ('00000000-0000-0000-0000-000000000001', 'legacy', 'echo hi', '', '[]', 0, 0, 0, 0);
        """)
        let legacyStore = try HostStore(database: legacy)
        defer { legacy.close() }
        let migrated = try legacyStore.quickCommands()
        expectEqual(migrated.count, 1, "legacy row still loads")
        expectEqual(migrated.first?.parameters, [], "legacy row has no parameters")

        let decoded = try JSONDecoder().decode(QuickCommand.self, from: Data("""
        {"id":"00000000-0000-0000-0000-000000000002","name":"old","command":"echo old"}
        """.utf8))
        expectEqual(decoded.parameters, [], "JSON without parameters decodes")
        expectEqual(decoded.tags, [], "JSON without tags decodes")
    }

    // MARK: - Command block layout

    run("command block bands map rows onto the viewport") {
        let blocks: [(startRow: Int, endRow: Int, failed: Bool)] = [
            (8, 12, true),    // starts above the viewport
            (10, 12, false),  // fully visible
            (13, 20, true),   // clipped at the bottom
            (21, 40, false)   // entirely below
        ]
        let bands = CommandBlockLayout.bands(blocks: blocks, viewportTopRow: 10, lineHeight: 20, viewHeight: 100)
        expectEqual(bands, [CommandBlockBand(id: 8, top: 0, height: 60, failed: true, showsDivider: false),
                            CommandBlockBand(id: 10, top: 0, height: 60, failed: false, showsDivider: true),
                            CommandBlockBand(id: 13, top: 60, height: 40, failed: true, showsDivider: true)],
                    "bands are clipped to the viewport and keep their failure flag")
        expect(CommandBlockLayout.bands(blocks: [], viewportTopRow: 0, lineHeight: 20, viewHeight: 100).isEmpty,
               "no blocks, no bands")
        expect(CommandBlockLayout.bands(blocks: blocks, viewportTopRow: 10, lineHeight: 0, viewHeight: 100).isEmpty,
               "unknown row height produces nothing")
    }

    run("design settings default and decode with defaults") {
        let defaults = AppSettings()
        expect(defaults.terminalCardFrame && defaults.dimInactivePanes, "card frame and dimming are on by default")
        expect(!defaults.focusFollowsMouse && !defaults.commandBlockDividers && !defaults.sessionRailVisible,
               "mouse focus, block dividers and the session rail are opt-in")
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        expectEqual(decoded, defaults, "settings without the new keys decode to the defaults")
    }

    // MARK: - Quit summary

    run("quit summary only asks when something would be lost") {
        expect(!QuitSummary().needsConfirmation, "nothing running needs no confirmation")
        expect(QuitSummary(runningCommands: ["web: sleep 100"]).needsConfirmation, "running command asks")
        expect(QuitSummary(activeTransfers: 2).needsConfirmation, "active transfers ask")
        expect(QuitSummary(unsavedWorkspaces: ["线上"]).needsConfirmation, "unsaved workspace asks")
        expect(QuitSummary(activeTransfers: 0, unsavedWorkspaces: []).isEmpty, "empty summary")
    }

    // MARK: - Workspace templates

    run("workspace template export carries no credentials") {
        let groupID = UUID()
        let host = SSHHost(id: UUID(), groupID: groupID, name: "web-1", hostname: "10.0.0.1",
                           port: 2222, username: "deploy", authMethod: .privateKey, savesPassword: true,
                           startupCommand: "tmux attach")
        let paneID = UUID()
        let board = BoardDefinition(name: "线上排障", panes: [
            BoardPaneDefinition(id: paneID, hostID: host.id, showsSFTP: true,
                                terminalDirectory: "/var/log", lastRemoteDirectory: "/etc")
        ], layout: "grid", tree: .pane(paneID), focusedPaneID: paneID)
        guard let template = WorkspaceTemplate.make(board: board, hostsByID: [host.id: host],
                                                    groupPath: { $0 == groupID ? "生产/华东" : nil }) else {
            throw CheckError.message("template was not produced")
        }
        let json = String(decoding: try JSONEncoder().encode(template), as: UTF8.self).lowercased()
        for secret in ["password", "passphrase", "privatekey", "secret", "identityfile"] {
            expect(!json.contains(secret), "template does not mention " + secret)
        }
        expectEqual(template.panes.first?.host.groupPath, "生产/华东", "group path is recorded")
        expectEqual(template.panes.first?.startupCommand, "tmux attach", "startup command is recorded")
        let decoded = try WorkspaceTemplate.decode(try JSONEncoder().encode(template))
        expectEqual(decoded, template, "template round trips")
    }

    run("workspace template import resolves hosts and prunes missing panes") {
        let webID = UUID(), dbID = UUID()
        let web = SSHHost(id: webID, name: "web-1", hostname: "10.0.0.1", port: 22, username: "deploy")
        let db = SSHHost(id: dbID, name: "db-1", hostname: "10.0.0.2", port: 22, username: "deploy")
        let webPane = UUID(), dbPane = UUID(), ghostPane = UUID()
        let tree = BoardSplitNode.split(axis: .horizontal, fraction: 0.5,
                                        first: .pane(webPane),
                                        second: .split(axis: .vertical, fraction: 0.5,
                                                       first: .pane(dbPane), second: .pane(ghostPane)))
        let template = WorkspaceTemplate(
            name: "排障",
            layout: "grid",
            tree: tree,
            focusedPaneID: dbPane,
            panes: [
                WorkspaceTemplate.Pane(id: webPane,
                                       host: .init(name: "web-1", hostname: "10.0.0.1", port: 22, username: "deploy", groupPath: nil),
                                       showsSFTP: true),
                WorkspaceTemplate.Pane(id: dbPane,
                                       host: .init(name: "db-1", hostname: "10.0.0.2", port: 22, username: "deploy", groupPath: nil)),
                WorkspaceTemplate.Pane(id: ghostPane,
                                       host: .init(name: "gone", hostname: "10.0.0.9", port: 22, username: "deploy", groupPath: nil))
            ])

        let resolution = template.resolveHosts(hosts: [web, db], groupPaths: [:])
        expectEqual(resolution.hostForPane[webPane], webID, "host matched by address, port and user")
        expectEqual(resolution.hostForPane[dbPane], dbID, "second host matched")
        expectEqual(resolution.missing.map(\.id), [ghostPane], "unknown host is reported as missing")

        guard let board = template.instantiate(resolution: resolution) else {
            throw CheckError.message("instantiate returned nil")
        }
        expectEqual(board.panes.count, 2, "missing pane is skipped")
        expectEqual(Set(board.panes.map(\.hostID)), [webID, dbID], "resolved hosts are used")
        let oldIDs = Set(template.panes.map(\.id))
        expect(board.panes.allSatisfy { !oldIDs.contains($0.id) }, "pane ids are regenerated")
        let newWeb = board.panes.first { $0.hostID == webID }
        let newDB = board.panes.first { $0.hostID == dbID }
        expectEqual(newWeb?.showsSFTP, true, "SFTP flag survives")
        guard case .split(_, _, let first, let second) = board.tree,
              let newWeb, let newDB else {
            throw CheckError.message("split tree was not preserved")
        }
        expectEqual(first, .pane(newWeb.id), "first leaf remapped")
        expectEqual(second, .pane(newDB.id), "pruned branch collapses to its remaining leaf")
        expectEqual(board.focusedPaneID, newDB.id, "focus follows the remapped pane")
    }

    run("workspace template import refuses ambiguous and unsupported input") {
        let a = SSHHost(name: "web", hostname: "10.0.0.1", port: 22, username: "deploy")
        let b = SSHHost(name: "web", hostname: "10.0.0.1", port: 22, username: "deploy")
        let pane = UUID()
        let template = WorkspaceTemplate(name: "x", panes: [
            WorkspaceTemplate.Pane(id: pane, host: .init(name: "web", hostname: "10.0.0.1", port: 22, username: "deploy", groupPath: nil))
        ])
        let resolution = template.resolveHosts(hosts: [a, b], groupPaths: [:])
        expect(resolution.hostForPane.isEmpty, "two identical candidates are not resolved")
        expectEqual(resolution.missing.map(\.id), [pane], "ambiguous host is reported as missing")
        expect(template.instantiate(resolution: resolution) == nil, "nothing to instantiate")

        let future = WorkspaceTemplate(schemaVersion: WorkspaceTemplate.currentSchemaVersion + 1,
                                       name: "future",
                                       panes: template.panes)
        let data = try JSONEncoder().encode(future)
        do {
            _ = try WorkspaceTemplate.decode(data)
            throw CheckError.message("expected an unsupported-version error")
        } catch let error as WorkspaceTemplate.TemplateError {
            expectEqual(error, .unsupportedVersion(WorkspaceTemplate.currentSchemaVersion + 1), "newer versions are rejected")
        }
        let empty = try JSONEncoder().encode(WorkspaceTemplate(name: "empty"))
        do {
            _ = try WorkspaceTemplate.decode(empty)
            throw CheckError.message("expected an empty-template error")
        } catch let error as WorkspaceTemplate.TemplateError {
            expectEqual(error, .empty, "templates without panes are rejected")
        }
    }
}
