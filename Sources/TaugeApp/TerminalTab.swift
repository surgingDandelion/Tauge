import AppKit
import Foundation
import TaugeKit

enum TabConnectionState: Equatable {
    case idle
    case connecting(String)
    case connected
    case disconnected(String)
    case failed(String)

    var isConnected: Bool { self == .connected }
    var isBusy: Bool {
        if case .connecting = self { return true }
        return false
    }

    var label: String {
        switch self {
        case .idle: return L("未连接")
        case .connecting(let stage): return stage
        case .connected: return L("已连接")
        case .disconnected(let reason): return L("已断开 · %@", reason)
        case .failed(let reason): return L("失败 · %@", reason)
        }
    }
}

/// What a tab shows. An SFTP tab has no shell: it connects, opens the file
/// browser and lets several servers be browsed side by side.
enum TabKind: String, Codable, Sendable {
    case terminal
    case sftp
}

/// One finished command in the scrollback, anchored by scroll-invariant buffer
/// rows so the sticky header can find the command under the viewport.
struct TerminalCommandBlock: Identifiable, Equatable {
    let id: UUID
    var command: String
    var startRow: Int
    var endRow: Int
    var exitCode: Int?
    var duration: TimeInterval?
    var finishedAt: Date
}

/// One terminal tab: owns its SSH connection, terminal channel, SFTP client and
/// the two browser panes. Tabs are created instantly and connect in the
/// background so the UI never blocks on the network.
///
/// The tab strip is labelled with the host's own name, nothing the remote shell
/// sends (see `TerminalBridge.setTerminalTitle`). Browser-only
/// tabs get a suffix so they never collide with a shell tab of the same host.
@MainActor
final class TerminalTab: ObservableObject, Identifiable {
    let id: UUID
    let kind: TabKind
    let hostID: UUID
    @Published var host: SSHHost
    @Published var title: String
    @Published var connectionState: TabConnectionState = .idle
    /// Fraction of the pane height used by the terminal when the SFTP browser
    /// is open. Kept on the tab so the divider position survives view churn.
    @Published var sftpSplitFraction: Double = 0.5
    @Published var showsSFTP = false
    @Published var sftpLoading = false
    @Published var statusMessage = ""
    @Published var statusDetail = ""
    @Published var reportFingerprint = false
    @Published private(set) var terminalDirectory: String?
    var onTerminalDirectoryChange: ((String) -> Void)?
    /// Command lifecycle fed by OSC 133 markers from the remote shell.
    @Published private(set) var isCommandRunning = false
    @Published private(set) var runningCommand: String?
    @Published private(set) var lastCommand: String?
    @Published private(set) var lastExitCode: Int?
    @Published private(set) var lastCommandDuration: TimeInterval?
    @Published private(set) var lastCommandFinishedAt: Date?
    @Published private(set) var lastCommandOutput = ""
    @Published private(set) var commandBlocks: [TerminalCommandBlock] = []
    /// Command block under the viewport, refreshed on scroll (sticky header).
    @Published private(set) var stickyBlock: TerminalCommandBlock?
    /// Scroll position reported by SwiftTerm (1 = bottom, 0 = top).
    @Published var terminalScrollPosition: Double = 1
    private var commandStartedAt: Date?
    private var runningBlockStartRow: Int?
    private var runningOutputStartRow: Int?
    private var lastPromptRow: Int?

    let bridge = TerminalBridge()
    /// Primary remote pane (the tab's own host). Extra panes let one local
    /// browser talk to several servers at once.
    let remote: RemoteBrowserModel
    @Published var extraRemotes: [RemoteBrowserModel] = []
    let local: LocalBrowserModel

    var client: SSHClient?
    var terminalSession: SSHTerminalSession?
    /// SSH connections opened purely for extra SFTP panes, keyed by pane id.
    var remoteClients: [UUID: SSHClient] = [:]
    /// Extra panes to reopen once the tab's own connection is established.
    var pendingPaneHostIDs: [UUID] = []
    /// SFTP client of the primary pane.
    var sftpClient: SFTPClient? { remote.client }
    var logger: SessionLogger?
    var encoding: TextEncodingKind = .utf8
    var terminalType = "xterm-256color"
    var routeSummary = ""
    var connectTask: Task<Void, Never>?
    /// Pending automatic reconnect of the tab's own connection.
    var reconnectTask: Task<Void, Never>?
    /// Pending automatic reconnect of an extra pane's dedicated connection.
    var paneReconnectTasks: [UUID: Task<Void, Never>] = [:]
    var connectedAt: Date?
    var reconnectAttempt = 0
    var didAutoOpenSFTP = false
    /// A visible SFTP panel waiting for the shell's first directory report so
    /// it can replace the login-directory fallback with the real working folder.
    var awaitingSFTPDirectoryReport = false
    var isClosing = false

    init(id: UUID = UUID(),
         kind: TabKind = .terminal,
         host: SSHHost,
         localFiles: LocalFileService,
         startRemoteDirectory: String? = nil,
         terminalDirectory: String? = nil,
         localStartDirectory: String? = nil,
         showsSFTP: Bool = false) {
        self.id = id
        self.kind = kind
        self.hostID = host.id
        self.host = host
        self.title = TerminalTab.label(for: host)
        self.showsSFTP = showsSFTP || kind == .sftp
        self.terminalDirectory = terminalDirectory
        self.remote = RemoteBrowserModel()
        self.remote.hostID = host.id
        self.remote.hostName = Self.label(for: host)
        // A host's configured upload folder wins; otherwise reopen the folder the
        // user last browsed locally.
        self.local = LocalBrowserModel(service: localFiles,
                                       startDirectory: host.defaultUploadDirectory ?? localStartDirectory)
        self.remote.showHidden = false
        if let start = startRemoteDirectory, !start.isEmpty {
            self.remote.path = start
        }
        bridge.onResize = { [weak self] columns, rows in self?.resize(columns: columns, rows: rows) }
        bridge.onDirectoryChange = { [weak self] directory in
            guard let self, !self.isClosing, self.terminalDirectory != directory else { return }
            self.terminalDirectory = directory
            if self.awaitingSFTPDirectoryReport {
                self.awaitingSFTPDirectoryReport = false
                if self.showsSFTP, self.kind == .terminal {
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        await AppState.shared.showSFTPPanel(tab: self)
                    }
                }
            }
            self.onTerminalDirectoryChange?(directory)
            AppState.shared.sessionDidChange()
        }
        bridge.onBackgroundReply = { [weak self] data in self?.write(data) }
        bridge.onOSCEvent = { [weak self] event in self?.handleOSCEvent(event) }
        bridge.onScrollPosition = { [weak self] position in
            guard let self else { return }
            if self.terminalScrollPosition != position { self.terminalScrollPosition = position }
            self.updateStickyBlock()
        }
    }

    /// Tab-strip label: exactly the name the user gave the host. Nothing else is
    /// ever appended — an SFTP tab is told apart by its folder icon, and the two
    /// kinds are separate tabs even with "reuse connection" on.
    static func label(for host: SSHHost) -> String {
        host.name.isEmpty ? host.hostname : host.name
    }

    var isTerminalActive: Bool { terminalSession?.isActive == true }

    func write(_ data: Data) {
        terminalSession?.write(data)
        logger?.append(data)
    }

    func write(_ text: String) {
        write(Data(text.utf8))
    }

    /// Output coming back from the server: shown in the terminal and written to
    /// the session log when logging is enabled.
    func receive(_ data: Data) {
        bridge.feed(data)
        logger?.append(data)
    }

    // MARK: - Command lifecycle (OSC 133 / notifications)

    func handleOSCEvent(_ event: TerminalOSCEvent) {
        guard !isClosing, kind == .terminal else { return }
        switch event {
        case .promptStarted:
            lastPromptRow = bridge.currentCursorPosition()?.row
        case .commandStarted(let command):
            let cleaned = command?.trimmingCharacters(in: .whitespacesAndNewlines)
            let text = (cleaned?.isEmpty ?? true) ? nil : cleaned
            isCommandRunning = true
            runningCommand = text
            commandStartedAt = Date()
            AppState.shared.sessionDidChange()
            let cursor = bridge.currentCursorPosition()
            runningBlockStartRow = lastPromptRow ?? cursor?.row
            // After the echoed newline the cursor sits on the first output row;
            // when the command line did not end with one, output starts below it.
            runningOutputStartRow = cursor.map { $0.column == 0 ? $0.row : $0.row + 1 }
        case .commandFinished(let exitCode):
            finishCommand(exitCode: exitCode)
        case .notification(let title, let body):
            guard AppState.shared.settings.commandNotifications else { return }
            let hostName = TerminalTab.label(for: host)
            let finalTitle = title.isEmpty ? hostName : title
            let finalBody = body.isEmpty ? hostName : body
            NotificationService.shared.send(title: finalTitle, body: finalBody, tabID: id)
        }
    }

    private func finishCommand(exitCode: Int?) {
        guard isCommandRunning else { return }
        let finishedAt = Date()
        let startedAt = commandStartedAt ?? finishedAt
        let duration = max(0, finishedAt.timeIntervalSince(startedAt))
        let finishedCommand = runningCommand ?? ""
        let (output, endRow) = bridge.extractOutput(fromRow: runningOutputStartRow ?? runningBlockStartRow ?? 0)
        let startRow = runningBlockStartRow ?? endRow
        let block = TerminalCommandBlock(id: UUID(),
                                         command: finishedCommand,
                                         startRow: startRow,
                                         endRow: max(endRow, startRow),
                                         exitCode: exitCode,
                                         duration: duration,
                                         finishedAt: finishedAt)
        commandBlocks.append(block)
        if commandBlocks.count > 100 {
            commandBlocks.removeFirst(commandBlocks.count - 100)
        }
        if !finishedCommand.isEmpty { lastCommand = finishedCommand }
        lastExitCode = exitCode
        lastCommandDuration = duration
        lastCommandFinishedAt = finishedAt
        lastCommandOutput = output
        isCommandRunning = false
        runningCommand = nil
        commandStartedAt = nil
        runningBlockStartRow = nil
        runningOutputStartRow = nil
        lastPromptRow = nil
        updateStickyBlock()
        AppState.shared.sessionDidChange()
        notifyIfNeeded(duration: duration, exitCode: exitCode, command: finishedCommand)
    }

    /// Drops command state that can no longer complete (the shell went away
    /// before printing a prompt, e.g. logout or a dropped connection).
    func resetCommandState() {
        isCommandRunning = false
        runningCommand = nil
        commandStartedAt = nil
        runningBlockStartRow = nil
        runningOutputStartRow = nil
        lastPromptRow = nil
        commandBlocks.removeAll()
        stickyBlock = nil
        lastCommandOutput = ""
        terminalScrollPosition = 1
    }

    private func notifyIfNeeded(duration: TimeInterval, exitCode: Int?, command: String) {
        let settings = AppState.shared.settings
        guard settings.commandNotifications else { return }
        guard !NSApp.isActive else { return }
        guard duration >= Double(max(1, settings.notificationThresholdSeconds)) else { return }
        let hostName = TerminalTab.label(for: host)
        let failed = (exitCode ?? 0) != 0
        let title = failed ? L("%@ · 命令失败", hostName) : L("%@ · 命令完成", hostName)
        var body = command.isEmpty ? L("远程命令") : command
        if body.count > 140 { body = String(body.prefix(137)) + "…" }
        if let exitCode, exitCode != 0 {
            body += " · " + L("退出码 %d", exitCode)
        }
        body += " · " + L("耗时 %@", Self.formatDuration(duration))
        NotificationService.shared.send(title: title, body: body, tabID: id)
    }

    static func formatDuration(_ duration: TimeInterval) -> String {
        if duration < 60 { return String(format: "%.0f s", duration) }
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    /// The command block under the current viewport, used by the sticky header.
    private func block(underViewportTop topRow: Int?) -> TerminalCommandBlock? {
        guard !commandBlocks.isEmpty else { return nil }
        guard let topRow else { return commandBlocks.last }
        if let containing = commandBlocks.last(where: { $0.startRow <= topRow && topRow <= $0.endRow + 1 }) {
            return containing
        }
        if let previous = commandBlocks.last(where: { $0.startRow <= topRow }) {
            return previous
        }
        return commandBlocks.first
    }

    private func updateStickyBlock() {
        let next = block(underViewportTop: bridge.viewportTopRow())
        guard next?.id != stickyBlock?.id else { return }
        stickyBlock = next
    }

    func jumpToCommand(_ block: TerminalCommandBlock) {
        bridge.scroll(toAbsoluteRow: max(0, block.startRow - 1))
    }

    func jumpToShellBottom() {
        bridge.scrollToBottom()
    }

    /// The size the terminal view last asked for.
    ///
    /// A tab's view is mounted (and sized to the pane) before the SSH channel
    /// exists, so its resize callbacks arrive while `terminalSession` is still
    /// nil. Remembering the last size here lets the channel be opened with the
    /// real pane size instead of the 100x30 placeholder — otherwise full-screen
    /// programs (vim, htop, tmux) drew themselves in the top-left corner of an
    /// oversized grid, which read as "the content only fills half the window".
    private(set) var terminalColumns = 100
    private(set) var terminalRows = 30

    func resize(columns: Int, rows: Int) {
        guard columns > 0, rows > 0, columns != terminalColumns || rows != terminalRows else { return }
        terminalColumns = columns
        terminalRows = rows
        terminalSession?.resize(columns: columns, rows: rows)
    }

    func setEncoding(_ encoding: TextEncodingKind) {
        self.encoding = encoding
    }

    func attach(client: SSHClient, session: SSHTerminalSession, encoding: TextEncodingKind, terminalType: String, route: String, logger: SessionLogger?) {
        self.client = client
        self.terminalSession = session
        self.encoding = encoding
        self.terminalType = terminalType
        self.routeSummary = route
        self.logger = logger
        self.connectedAt = Date()
        self.reconnectAttempt = 0
        self.connectionState = .connected
        resetCommandState()
        AppState.shared.sessionDidChange()
    }

    /// Connection for a tab with no shell: keeps the client, skips the
    /// terminal channel.
    func attachClientOnly(client: SSHClient, encoding: TextEncodingKind, terminalType: String, route: String) {
        self.client = client
        self.encoding = encoding
        self.terminalType = terminalType
        self.routeSummary = route
        self.connectedAt = Date()
        self.reconnectAttempt = 0
        self.connectionState = .connected
    }

    /// Every remote pane, primary first.
    var allRemotes: [RemoteBrowserModel] { [remote] + extraRemotes }

    func sshClient(for pane: RemoteBrowserModel) -> SSHClient? {
        if pane === remote { return client }
        return remoteClients[pane.id]
    }

    /// Drops a pane (and its dedicated SSH connection) without touching the tab.
    func removeRemotePane(_ pane: RemoteBrowserModel) {
        guard pane !== remote else { return }
        if let sftp = pane.client {
            Task { await sftp.shutdown() }
        }
        if let ssh = remoteClients.removeValue(forKey: pane.id) {
            Task { await ssh.disconnect() }
        }
        paneReconnectTasks[pane.id]?.cancel()
        paneReconnectTasks[pane.id] = nil
        pane.setClient(nil)
        extraRemotes.removeAll { $0.id == pane.id }
    }

    func markConnecting(_ stage: String) {
        connectionState = .connecting(stage)
    }

    func markDisconnected(_ reason: String) {
        connectionState = .disconnected(reason)
        terminalSession = nil
        resetCommandState()
        AppState.shared.sessionDidChange()
    }

    func markFailed(_ message: String) {
        connectionState = .failed(message)
        terminalSession = nil
        resetCommandState()
        AppState.shared.sessionDidChange()
    }

    /// Sends a startup command once the shell prompt has had a moment to
    /// appear. Used for hosts configured with "run command on connect".
    func runStartupCommandIfNeeded(
        confirm: @escaping @MainActor (String, CommandRiskAssessment) async -> Bool
    ) {
        guard let command = host.startupCommand, !command.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self else { return }
            let assessment = CommandRiskClassifier.assess(command)
            if assessment.requiresConfirmation, !(await confirm(command, assessment)) { return }
            self.write(command + "\n")
        }
    }

    func teardown() {
        logger?.close()
        logger = nil
        terminalSession?.close()
        terminalSession = nil
        for pane in allRemotes {
            if let sftp = pane.client {
                Task { await sftp.shutdown() }
            }
            pane.setClient(nil)
        }
        for (_, ssh) in remoteClients {
            Task { await ssh.disconnect() }
        }
        remoteClients.removeAll()
        if let client {
            Task { await client.disconnect() }
        }
        client = nil
    }

    func close() {
        isClosing = true
        connectTask?.cancel()
        connectTask = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        for (_, task) in paneReconnectTasks { task.cancel() }
        paneReconnectTasks.removeAll()
        teardown()
        bridge.close()
        extraRemotes.removeAll()
        connectionState = .idle
    }

    /// Metadata persisted for crash recovery. Contents and secrets are never
    /// stored, per the PRD's recovery requirements.
    var snapshot: WorkspaceSnapshot.Tab {
        let extraHostIDs = extraRemotes.compactMap(\.hostID)
        let unopenedHostIDs = pendingPaneHostIDs.filter { !extraHostIDs.contains($0) }
        return WorkspaceSnapshot.Tab(hostID: hostID,
                                     title: title,
                                     lastRemoteDirectory: remote.recordedDirectory,
                                     terminalDirectory: terminalDirectory,
                                     showsSFTP: showsSFTP,
                                     additionalHostIDs: extraHostIDs + unopenedHostIDs,
                                     kind: kind.rawValue)
    }
}

/// Appends raw terminal output to a per-host log file. Writes are serialized on
/// a private queue so a chatty build log cannot stall the main thread.
final class SessionLogger: @unchecked Sendable {
    private let handle: FileHandle
    private let queue = DispatchQueue(label: "com.tauge.session-log")
    private let redactions: [String]

    init?(directory: URL, hostName: String, redactions: [String] = []) {
        let fm = FileManager.default
        let safeHost = hostName.replacingOccurrences(of: "/", with: "_")
        let folder = directory.appendingPathComponent(safeHost, isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let file = folder.appendingPathComponent(formatter.string(from: Date()) + ".log")
        if !fm.fileExists(atPath: file.path) {
            fm.createFile(atPath: file.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: file) else { return nil }
        handle.seekToEndOfFile()
        self.handle = handle
        self.redactions = redactions
    }

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        queue.async { [handle, redactions] in
            var payload = data
            if !redactions.isEmpty, var text = String(data: data, encoding: .utf8) {
                for secret in redactions where !secret.isEmpty {
                    text = text.replacingOccurrences(of: secret, with: "[redacted]")
                }
                payload = Data(text.utf8)
            }
            try? handle.write(contentsOf: payload)
        }
    }

    func close() {
        queue.sync { [handle] in
            try? handle.close()
        }
    }

    static func defaultDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Logs", isDirectory: true)
    }
}
