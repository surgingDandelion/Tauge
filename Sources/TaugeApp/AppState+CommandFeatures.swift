import AppKit
import Foundation
import UniformTypeIdentifiers
import TaugeKit

/// One open terminal or workspace pane shown in the ⌘P session switcher.
struct SessionSwitcherItem: Identifiable {
    let id: UUID
    let boardID: UUID?
    let boardName: String?
    let hostName: String
    let address: String
    let kind: TabKind
    let stateLabel: String
    let isConnected: Bool
    let directory: String?
    let runningCommand: String?
    let lastCommand: String?
    let lastExitCode: Int?
    let isActive: Bool
    let activity: String?
    /// Transfers still running for this session's host.
    let activeTransfers: Int
}

extension AppState {
    // MARK: - Copy last command / output

    func copyLastCommand() {
        guard let text = activeTerminalTab?.lastCommand, !text.isEmpty else { return }
        writePasteboard(text)
    }

    func copyLastCommandOutput() {
        guard let text = activeTerminalTab?.lastCommandOutput, !text.isEmpty else { return }
        writePasteboard(text)
    }

    func copyLastCommandAndOutput() {
        guard let tab = activeTerminalTab else { return }
        let command = tab.lastCommand ?? ""
        let output = tab.lastCommandOutput
        guard !command.isEmpty || !output.isEmpty else { return }
        let combined = output.isEmpty ? command : (command.isEmpty ? output : command + "\n" + output)
        writePasteboard(combined)
    }

    private func writePasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    // MARK: - Quick command helpers

    func saveLastCommandAsQuickCommand() {
        var source = activeTerminalTab?.lastCommand?.trimmingCharacters(in: .whitespacesAndNewlines)
        if source?.isEmpty != false {
            source = activeTerminalView?.getSelection()?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let command = source, !command.isEmpty else {
            presentMessage(L("没有可保存的命令"), L("先在终端里运行一条命令，或选中一段命令文本，再保存为快捷命令。"))
            return
        }
        let firstLine = command.split(whereSeparator: \.isNewline).first.map(String.init) ?? command
        var name = firstLine.trimmingCharacters(in: .whitespaces)
        if name.count > 36 { name = String(name.prefix(35)) + "…" }
        if name.isEmpty { name = L("上一条命令") }
        var quick = QuickCommand(name: name,
                                 command: command,
                                 parameters: QuickCommand.syncedParameters(existing: [], command: command))
        quick.sortIndex = (quickCommands.map(\.sortIndex).max() ?? -1) + 1
        if saveQuickCommand(quick, isNew: true) {
            showQuickCommandManager(editing: quick.id)
        }
    }

    // MARK: - Session switcher (⌘P)

    func showSessionSwitcher() {
        guard !hasPresentedSheet, alert == nil else { return }
        showingCommandPalette = false
        showingQuickCommands = false
        showingCatalogSearch = false
        showingSessionSwitcher.toggle()
        if showingSessionSwitcher {
            NSApp.activate(ignoringOtherApps: true)
        } else {
            scheduleTerminalFocus(0.05)
        }
    }

    /// Toggles whether the file tree follows the terminal's working directory.
    func updateFollowTerminal(_ enabled: Bool) {
        guard settings.followTerminalDirectory != enabled else { return }
        var updated = settings
        updated.followTerminalDirectory = enabled
        updateSettings(updated)
    }

    /// Called by sessions when their command state changes.
    func sessionDidChange() {
        sessionTick &+= 1
        // The current file window's tree follows the active session even when
        // its rail is hidden, so diff and Git badges stay available.
        fileScope.tree.sync(with: self)
    }

    /// ⌘B: the left sidebar of whatever is showing — the host list on the
    /// start page, the session/file rail in a tab or workspace. One shortcut
    /// for "the sidebar", so there is nothing to remember per view.
    func toggleSidebarOrRail() {
        if isStartPageSelected {
            toggleSidebar()
        } else {
            toggleSessionRail()
        }
    }

    /// Shows or hides the rail of the current tab or workspace. The choice is
    /// also remembered as the default for tabs opened later.
    func toggleSessionRail(_ visible: Bool? = nil) {
        let scope = fileScope
        let next = visible ?? !scope.railVisible
        guard next != scope.railVisible else { return }
        scope.railVisible = next
        if settings.sessionRailVisible != next {
            var updated = settings
            updated.sessionRailVisible = next
            updateSettings(updated)
        }
    }

    func dismissSessionSwitcher() {
        guard showingSessionSwitcher else { return }
        showingSessionSwitcher = false
        scheduleTerminalFocus(0.05)
    }

    func sessionSwitcherItems(query: String = "") -> [SessionSwitcherItem] {
        var items: [SessionSwitcherItem] = []
        var seen = Set<UUID>()
        for tab in tabs where seen.insert(tab.id).inserted {
            items.append(makeSwitcherItem(tab: tab, boardID: nil, boardName: nil,
                                          isActive: selectedBoardID == nil && selectedTabID == tab.id))
        }
        for boardID in openBoardIDs {
            let board = boards.first { $0.id == boardID }
            let sessions: [TerminalTab]
            if currentBoard?.id == boardID {
                sessions = boardSessions
            } else if let cached = boardSessionCache[boardID] {
                sessions = board?.panes.compactMap { cached[$0.id] } ?? Array(cached.values)
            } else {
                sessions = []
            }
            for session in sessions where seen.insert(session.id).inserted {
                let active = selectedBoardID == boardID && currentBoard?.focusedPaneID == session.id
                items.append(makeSwitcherItem(tab: session, boardID: boardID, boardName: board?.name, isActive: active))
            }
            // A workspace tab restored from the catalog has no sessions yet:
            // list its panes from the definition so they can be opened from here.
            if sessions.isEmpty, let board {
                for pane in board.panes where seen.insert(pane.id).inserted {
                    guard let host = host(id: pane.hostID) else { continue }
                    items.append(SessionSwitcherItem(id: pane.id,
                                                      boardID: boardID,
                                                      boardName: board.name,
                                                      hostName: host.name.isEmpty ? host.hostname : host.name,
                                                      address: host.displayAddress,
                                                      kind: .terminal,
                                                      stateLabel: L("未连接"),
                                                      isConnected: false,
                                                      directory: pane.terminalDirectory,
                                                      runningCommand: nil,
                                                      lastCommand: nil,
                                                      lastExitCode: nil,
                                                      isActive: false,
                                                      activity: nil,
                                                      activeTransfers: activeTransferCount(for: host.id)))
                }
            }
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        let needle = trimmed.lowercased()
        return items.filter { item in
            let haystack = [item.hostName, item.address, item.directory ?? "", item.runningCommand ?? "",
                            item.lastCommand ?? "", item.boardName ?? "", item.stateLabel]
                .joined(separator: " ").lowercased()
            return haystack.contains(needle)
        }
    }

    private func makeSwitcherItem(tab: TerminalTab, boardID: UUID?, boardName: String?, isActive: Bool) -> SessionSwitcherItem {
        let host = host(id: tab.hostID) ?? tab.host
        let command = tab.isCommandRunning ? tab.runningCommand : tab.lastCommand
        var activity: String?
        if let running = tab.runningCommand, tab.isCommandRunning {
            activity = L("运行中：%@", running)
        } else if let exit = tab.lastExitCode, exit != 0 {
            activity = L("上次退出码 %d", exit)
        }
        return SessionSwitcherItem(id: tab.id,
                                   boardID: boardID,
                                   boardName: boardName,
                                   hostName: host.name.isEmpty ? host.hostname : host.name,
                                   address: host.displayAddress,
                                   kind: tab.kind,
                                   stateLabel: tab.connectionState.label,
                                   isConnected: tab.connectionState.isConnected,
                                   directory: tab.terminalDirectory,
                                   runningCommand: tab.isCommandRunning ? (tab.runningCommand ?? "") : nil,
                                   lastCommand: command,
                                   lastExitCode: tab.lastExitCode,
                                   isActive: isActive,
                                   activity: activity,
                                   activeTransfers: activeTransferCount(for: tab.hostID))
    }

    private func activeTransferCount(for hostID: UUID) -> Int {
        transfers.filter { !$0.state.isTerminal && $0.hostID == hostID }.count
    }

    func openSession(_ item: SessionSwitcherItem) {
        showingSessionSwitcher = false
        if let boardID = item.boardID {
            if currentBoard?.id != boardID {
                openBoardTab(boardID, connect: false)
            }
            focusBoardPane(item.id)
            // Only the pane that was picked dials; the rest of the workspace
            // stays as it was.
            if let session = boardSession(id: item.id), !session.connectionState.isConnected {
                connectBoardSession(session)
            }
            scheduleTerminalFocus(0.05)
            return
        }
        if let tab = tabs.first(where: { $0.id == item.id }) {
            selectTab(tab)
        }
    }

    /// Focuses a session by id (used when a notification is clicked).
    func focusSession(id: UUID) {
        showingSessionSwitcher = false
        if let tab = tabs.first(where: { $0.id == id }) {
            selectTab(tab)
            return
        }
        for boardID in openBoardIDs {
            let sessions: [TerminalTab]
            if currentBoard?.id == boardID {
                sessions = boardSessions
            } else {
                sessions = boardSessionCache[boardID].map { Array($0.values) } ?? []
            }
            if sessions.contains(where: { $0.id == id }) {
                if currentBoard?.id != boardID {
                    openBoardTab(boardID, connect: false)
                }
                focusBoardPane(id)
                scheduleTerminalFocus(0.05)
                return
            }
        }
    }

    // MARK: - Quit summary

    func quitSummary() -> QuitSummary {
        var running: [String] = []
        var seen = Set<UUID>()
        func collect(_ tab: TerminalTab) {
            guard seen.insert(tab.id).inserted, tab.isCommandRunning else { return }
            let name = TerminalTab.label(for: tab.host)
            let command = tab.runningCommand ?? L("远程命令")
            running.append(name + ": " + command)
        }
        for tab in tabs { collect(tab) }
        for boardID in openBoardIDs {
            let sessions: [TerminalTab]
            if currentBoard?.id == boardID {
                sessions = boardSessions
            } else {
                sessions = boardSessionCache[boardID].map { Array($0.values) } ?? []
            }
            for session in sessions { collect(session) }
        }
        var unsaved: [String] = []
        if boardDirty, let board = currentBoard, !draftBoardIDs.contains(board.id) {
            unsaved.append(board.name)
        }
        for id in draftBoardIDs {
            if let board = boards.first(where: { $0.id == id }) {
                unsaved.append(board.name)
            }
        }
        return QuitSummary(runningCommands: running,
                           activeTransfers: activeTransferCount,
                           unsavedWorkspaces: unsaved)
    }

    // MARK: - tauge:// URL scheme

    @discardableResult
    func handleTaugeURL(_ url: URL) -> Bool {
        guard let parsed = TaugeURL.parse(url) else { return false }
        NSApp.activate(ignoringOtherApps: true)
        switch parsed.action {
        case .connect(let query, let sftp):
            guard let target = resolveHost(query: query) else {
                presentMessage(L("找不到主机"),
                               L("没有名为“%@”的主机。请先在 Tauge 中创建或导入这台主机。", query))
                return true
            }
            if sftp { openSFTPTab(for: target) } else { openTab(for: target) }
        case .workspace(let name):
            guard let board = resolveBoard(query: name) else {
                presentMessage(L("找不到工作区"), L("没有名为“%@”的工作区。", name))
                return true
            }
            openBoardTab(board.id, connect: true)
        case .quickCommand(let query):
            showingCommandPalette = false
            showingSessionSwitcher = false
            guard let command = resolveQuickCommand(query: query) else {
                quickCommandPaletteQuery = query
                showingQuickCommands = true
                return true
            }
            // With a live shell and no parameters to fill in, paste straight
            // away (never with Return). Otherwise open the palette on it.
            if canPasteQuickCommand, !command.usesParameters {
                pasteQuickCommand(command)
            } else {
                quickCommandPaletteQuery = command.name
                showingQuickCommands = true
            }
        case .workspaceTemplate(let path):
            importWorkspaceTemplate(from: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
        }
        return true
    }

    private func resolveHost(query: String) -> SSHHost? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: trimmed), let host = hosts.first(where: { $0.id == id }) {
            return host
        }
        let named = hosts.filter { $0.name == trimmed }
        if named.count == 1 { return named[0] }
        let addressed = hosts.filter { $0.hostname.caseInsensitiveCompare(trimmed) == .orderedSame }
        if addressed.count == 1 { return addressed[0] }
        return nil
    }

    private func resolveBoard(query: String) -> BoardDefinition? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: trimmed), let board = boards.first(where: { $0.id == id }) {
            return board
        }
        return boards.first { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
    }

    private func resolveQuickCommand(query: String) -> QuickCommand? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: trimmed), let command = quickCommands.first(where: { $0.id == id }) {
            return command
        }
        if let exact = quickCommands.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return exact
        }
        return quickCommands.first { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    // MARK: - Workspace templates

    private func groupPathsByID() -> [UUID: String] {
        var result: [UUID: String] = [:]
        for group in groups {
            result[group.id] = groupPath(for: group.id)
        }
        return result
    }

    func exportCurrentWorkspaceTemplate() {
        guard let board = currentBoard else {
            presentMessage(L("没有打开的工作区"), L("请先打开或创建要导出的工作区。"))
            return
        }
        let hostsByID = Dictionary(uniqueKeysWithValues: hosts.map { ($0.id, $0) })
        let groupPaths = groupPathsByID()
        guard let template = WorkspaceTemplate.make(board: board,
                                                   hostsByID: hostsByID,
                                                   groupPath: { $0.flatMap { groupPaths[$0] } }) else {
            presentMessage(L("无法导出工作区"), L("工作区中的部分主机已不存在，请先移除这些窗格或恢复主机。"))
            return
        }
        let panel = NSSavePanel()
        panel.title = L("导出工作区模板")
        panel.nameFieldStringValue = sanitizeFileName(board.name) + ".tauge-workspace.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(template)
            try data.write(to: url, options: .atomic)
        } catch {
            present(error, title: L("导出工作区模板失败"))
        }
    }

    func importWorkspaceTemplate() {
        let panel = NSOpenPanel()
        panel.title = L("导入工作区模板")
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importWorkspaceTemplate(from: url)
    }

    /// Imports a template file as a new workspace after showing what will be
    /// created. Hosts that cannot be resolved are listed and skipped; startup
    /// commands are never taken from the template — the local host's own
    /// setting is what runs.
    func importWorkspaceTemplate(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let template = try WorkspaceTemplate.decode(data)
            let groupPaths = groupPathsByID()
            let resolution = template.resolveHosts(hosts: hosts, groupPaths: groupPaths)
            let resolvedCount = resolution.hostForPane.count
            guard resolvedCount > 0 else {
                let missingNames = resolution.missing.map { "\($0.host.name) (\($0.host.username)@\($0.host.hostname):\($0.host.port))" }
                    .joined(separator: "\n")
                presentMessage(L("无法导入工作区模板"),
                               L("模板中的主机在本机都不存在：\n") + missingNames)
                return
            }
            var lines: [String] = []
            lines.append(L("模板：%@", template.name))
            lines.append(L("可导入窗格：%d 个", resolvedCount))
            if !resolution.missing.isEmpty {
                lines.append(L("未找到的主机（将跳过）：%d 个", resolution.missing.count))
                for pane in resolution.missing {
                    lines.append("  · \(pane.host.name) (\(pane.host.username)@\(pane.host.hostname):\(pane.host.port))")
                }
            }
            let startups = resolution.hostForPane.values
                .compactMap { host(id: $0) }
                .filter { !($0.startupCommand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .sorted { $0.name < $1.name }
            if !startups.isEmpty {
                lines.append(L("以下主机在本机配置了启动命令，连接时会执行："))
                for host in startups {
                    lines.append("  · \(host.name): \(host.startupCommand ?? "")")
                }
            }
            let alert = NSAlert()
            alert.messageText = L("导入工作区“%@”？", template.name)
            alert.informativeText = lines.joined(separator: "\n")
            alert.alertStyle = startups.isEmpty ? .informational : .warning
            alert.addButton(withTitle: L("导入"))
            alert.addButton(withTitle: L("取消"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            guard let board = template.instantiate(resolution: resolution) else { return }
            var imported = board
            imported.name = uniqueBoardName(template.name)
            try store.save(board: imported)
            boards.append(imported)
            openBoardTab(imported.id, connect: false)
            presentMessage(L("已导入工作区“%@”", imported.name),
                           L("工作区已作为新标签打开。连接窗格后才会建立 SSH 会话。"))
        } catch {
            present(error, title: L("导入工作区模板失败"))
        }
    }

    private func uniqueBoardName(_ base: String) -> String {
        let existing = Set(boards.map { $0.name.lowercased() })
        if !existing.contains(base.lowercased()) { return base }
        var index = 2
        while existing.contains("\(base) \(index)".lowercased()) { index += 1 }
        return "\(base) \(index)"
    }

    private func sanitizeFileName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ ."))
        let filtered = String(trimmed.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
        return filtered.isEmpty ? "workspace" : filtered
    }
}
