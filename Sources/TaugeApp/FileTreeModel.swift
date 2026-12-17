import Foundation
import SwiftUI
import TaugeKit

/// Lazy-loading remote file tree for the focused terminal session.
///
/// Root defaults to the terminal's reported working directory (OSC 7) and is
/// loaded over the session's own SSH connection with a dedicated SFTP channel.
@MainActor
final class FileTreeModel: ObservableObject {
    struct Node: Identifiable, Equatable {
        let id: String
        let path: String
        let name: String
        let kind: FileEntry.Kind
        let size: Int64
        let modified: Date?
        let isHidden: Bool

        var isDirectory: Bool { kind == .directory }
    }

    enum TreeRow: Identifiable {
        case node(Node, depth: Int)
        case placeholder(id: String, text: String, depth: Int, isError: Bool)

        var id: String {
            switch self {
            case .node(let node, _): return "node:" + node.path
            case .placeholder(let id, _, _, _): return "ph:" + id
            }
        }
    }

    @Published private(set) var rootPath = ""
    @Published private(set) var hostName = ""
    @Published private(set) var boundSessionID: UUID?
    @Published private(set) var expanded: Set<String> = []
    @Published private(set) var children: [String: [Node]] = [:]
    @Published private(set) var loading: Set<String> = []
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var client: SFTPClient?
    @Published private(set) var connecting = false
    @Published private(set) var errorText: String?
    @Published private(set) var gitBranch: String?
    @Published private(set) var gitRoot: String?
    @Published private(set) var gitStatuses: [String: GitFileStatus] = [:]
    @Published private(set) var gitAvailable = false
    @Published var onlyChanges = false

    private weak var activeTab: TerminalTab?
    private var ownedSessions: Set<UUID> = []
    private var expansionCache: [UUID: Set<String>] = [:]
    /// Root the last Git probe covered; a non-repository is probed once, not
    /// on every command event.
    private var gitProbedRoot: String?
    private var showHiddenFiles = false
    private var loadTasks: [String: Task<Void, Never>] = [:]
    private var bindTask: Task<Void, Never>?
    private var gitTask: Task<Void, Never>?

    var activeSession: TerminalTab? { activeTab }

    static func normalize(_ path: String) -> String {
        var value = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.count > 1 && value.hasSuffix("/") { value.removeLast() }
        return value.isEmpty ? "/" : (value.hasPrefix("/") ? value : "/" + value)
    }

    private static func node(from entry: SFTPNameEntry, base: String) -> Node? {
        let name = entry.filename
        guard POSIXPath.isChildComponent(name) else { return nil }
        let attributes = entry.attributes
        let permissions = attributes.permissions ?? 0
        let kind: FileEntry.Kind
        if attributes.isDirectory { kind = .directory }
        else if attributes.isSymlink { kind = .symlink }
        else if permissions & 0o170000 == 0o100000 || permissions == 0 { kind = .file }
        else { kind = .other }
        let separator = base.isEmpty || base.hasSuffix("/") ? "" : "/"
        let fullPath = base + separator + name
        return Node(id: fullPath,
                    path: fullPath,
                    name: name,
                    kind: kind,
                    size: Int64(attributes.size ?? 0),
                    modified: attributes.modifyTime.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                    isHidden: name.hasPrefix("."))
    }

    private static func sorted(_ nodes: [Node]) -> [Node] {
        nodes.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    // MARK: - Binding

    /// Called whenever AppState's session tick fires: rebinds to a new active
    /// session, opens the SFTP channel once the session is connected, and
    /// follows the terminal's directory when the setting asks for it.
    func sync(with app: AppState) {
        showHiddenFiles = app.settings.showHiddenFiles
        let tab = app.activeTerminalTab
        if boundSessionID != tab?.id {
            rebind(to: tab, app: app)
            return
        }
        guard let tab else { return }
        activeTab = tab
        if client == nil, !connecting, tab.connectionState.isConnected {
            connect(for: tab, app: app)
        }
        if app.settings.followTerminalDirectory, let directory = tab.terminalDirectory, !directory.isEmpty {
            let normalized = Self.normalize(directory)
            if normalized != rootPath {
                rootPath = normalized
                expanded = []
                refresh(app: app)
            }
        }
        if !app.settings.fileTreeGitBadges {
            clearGit()
            gitProbedRoot = nil
        } else if client != nil, gitProbedRoot != rootPath, gitTask == nil {
            refreshGit(app: app)
        }
    }

    func reconnect(app: AppState) {
        guard let tab = activeTab else { return }
        closeClient()
        connect(for: tab, app: app)
    }

    /// Releases the SFTP channel and in-flight loads while keeping what is on
    /// screen (root, expansion, Git badges). Used while this file window's tab
    /// or workspace is not the active one; the next `sync` reopens the channel.
    func suspend() {
        bindTask?.cancel()
        bindTask = nil
        gitTask?.cancel()
        gitTask = nil
        for task in loadTasks.values { task.cancel() }
        loadTasks.removeAll()
        loading.removeAll()
        closeClient()
        connecting = false
        gitProbedRoot = nil
    }

    private func rebind(to tab: TerminalTab?, app: AppState) {
        bindTask?.cancel()
        gitTask?.cancel()
        gitTask = nil
        for task in loadTasks.values { task.cancel() }
        loadTasks.removeAll()
        if let old = boundSessionID, let oldTab = activeTab, oldTab.id == old {
            expansionCache[old] = expanded
        }
        closeClient()
        boundSessionID = tab?.id
        activeTab = tab
        rootPath = ""
        hostName = tab.map { TerminalTab.label(for: $0.host) } ?? ""
        expanded = []
        children = [:]
        loading = []
        errors = [:]
        errorText = nil
        clearGit()
        gitProbedRoot = nil
        connecting = false
        onlyChanges = false
        guard let tab else { return }
        showHiddenFiles = app.settings.showHiddenFiles
        expanded = expansionCache[tab.id] ?? []
        connect(for: tab, app: app)
    }

    private func closeClient() {
        if let client, let id = boundSessionID, ownedSessions.contains(id) {
            ownedSessions.remove(id)
            Task { await client.shutdown() }
        }
        client = nil
    }

    private func connect(for tab: TerminalTab, app: AppState) {
        guard !connecting else { return }
        connecting = true
        errorText = nil
        let sessionID = tab.id
        bindTask = Task { [weak self] in
            guard let self else { return }
            guard let ssh = tab.client else {
                if self.boundSessionID == sessionID {
                    self.connecting = false
                    self.errorText = L("终端尚未连接")
                }
                return
            }
            do {
                let sftp = try await ssh.openSFTP()
                guard !Task.isCancelled, self.boundSessionID == sessionID else {
                    await sftp.shutdown()
                    return
                }
                self.client = sftp
                self.ownedSessions.insert(sessionID)
                self.connecting = false
                let follow = app.settings.followTerminalDirectory
                var start = follow ? tab.terminalDirectory : nil
                if start == nil || start?.isEmpty == true { start = tab.host.startDirectory }
                var resolved = (start?.isEmpty == false) ? start! : "."
                if resolved.hasPrefix("~") {
                    if let home = try? await sftp.realPath(".") {
                        resolved = home + String(resolved.dropFirst())
                    }
                }
                if !resolved.hasPrefix("/") {
                    resolved = (try? await sftp.realPath(resolved)) ?? "/"
                }
                guard self.boundSessionID == sessionID else { return }
                let normalized = Self.normalize(resolved)
                // A root the user navigated to survives a reconnect; only the
                // first bind, or a terminal directory change while following,
                // replaces it.
                if self.rootPath.isEmpty || (follow && normalized != self.rootPath) {
                    if normalized != self.rootPath { self.expanded = [] }
                    self.rootPath = normalized
                }
                self.loadChildren(self.rootPath, app: app)
                self.refreshGit(app: app)
            } catch {
                guard self.boundSessionID == sessionID else { return }
                self.connecting = false
                self.errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    // MARK: - Tree loading

    /// Changes the visible root (manual navigation, e.g. jumping to a parent).
    func setRoot(_ path: String, app: AppState) {
        let normalized = Self.normalize(path)
        guard !normalized.isEmpty else { return }
        rootPath = normalized
        expanded = []
        errors = [:]
        children.removeAll()
        loadChildren(normalized, app: app)
        refreshGit(app: app, force: true)
    }

    func toggle(_ node: Node, app: AppState) {
        guard node.isDirectory else { return }
        if expanded.contains(node.path) {
            expanded.remove(node.path)
        } else {
            expanded.insert(node.path)
            if children[node.path] == nil { loadChildren(node.path, app: app) }
        }
        if let id = boundSessionID { expansionCache[id] = expanded }
    }

    func isExpanded(_ path: String) -> Bool { expanded.contains(path) }

    /// "Only changes" filter: opens every folder that contains a change so the
    /// changed files themselves are visible without clicking around.
    func expandChangedDirectories(app: AppState) {
        guard gitAvailable else { return }
        var directories = Set<String>()
        for relative in gitStatuses.keys {
            var current = rootPath
            for component in relative.split(separator: "/").dropLast() {
                current = POSIXPath.join(current, String(component))
                if current.hasPrefix(rootPath) { directories.insert(current) }
            }
        }
        for directory in directories.sorted(by: { $0.count < $1.count }) {
            expanded.insert(directory)
            if children[directory] == nil { loadChildren(directory, app: app) }
        }
        if let id = boundSessionID { expansionCache[id] = expanded }
    }

    func loadChildren(_ path: String, app: AppState) {
        guard let client, !loading.contains(path) else { return }
        loading.insert(path)
        errors[path] = nil
        loadTasks[path]?.cancel()
        loadTasks[path] = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.loading.contains(path) { self.loading.remove(path) }
                self.loadTasks[path] = nil
            }
            do {
                let names = try await client.listDirectory(path)
                guard !Task.isCancelled, self.client === client else { return }
                self.children[path] = Self.sorted(names.compactMap { Self.node(from: $0, base: path) })
                self.errors[path] = nil
            } catch {
                guard !Task.isCancelled, self.client === client else { return }
                if self.children[path] == nil {
                    self.errors[path] = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }

    /// Reloads the root and every expanded directory.
    func refresh(app: AppState) {
        guard client != nil else {
            if let tab = activeTab, tab.connectionState.isConnected, !connecting { connect(for: tab, app: app) }
            return
        }
        var paths = [rootPath]
        for path in expanded where path == rootPath || path.hasPrefix(rootPath + "/") {
            paths.append(path)
        }
        for path in paths { loadChildren(path, app: app) }
        refreshGit(app: app, force: true)
    }

    /// Reloads one directory after a file operation (save, create, delete…).
    func refreshDirectory(_ path: String, app: AppState) {
        let directory = Self.normalize(path)
        if children[directory] != nil || directory == rootPath || expanded.contains(directory) {
            loadChildren(directory, app: app)
        }
        refreshGit(app: app, force: true)
    }

    func refreshAfterChange(path: String, app: AppState) {
        refreshDirectory(POSIXPath.parent(Self.normalize(path)), app: app)
    }

    // MARK: - Rows

    func displayChildren(of path: String) -> [Node] {
        let all = children[path] ?? []
        return showHiddenFiles ? all : all.filter { !$0.isHidden }
    }

    func gitRelativePath(forPath path: String) -> String? {
        guard gitAvailable, let root = gitRoot else { return nil }
        let normalized = Self.normalize(path)
        if normalized == root { return "" }
        if normalized.hasPrefix(root + "/") { return String(normalized.dropFirst(root.count + 1)) }
        return nil
    }

    func gitStatus(forPath path: String) -> GitFileStatus? {
        guard let relative = gitRelativePath(forPath: path), !relative.isEmpty else { return nil }
        if let exact = gitStatuses[relative] { return exact }
        // A file inside an untracked directory has no entry of its own.
        var parent = relative
        while let slash = parent.lastIndex(of: "/") {
            parent = String(parent[parent.startIndex..<slash])
            if let status = gitStatuses[parent], status.change == .untracked {
                return GitFileStatus(path: relative, change: .untracked, code: "??", staged: false)
            }
        }
        return nil
    }

    func directoryHasChanges(_ path: String) -> Bool {
        guard let relative = gitRelativePath(forPath: path) else { return false }
        if relative.isEmpty { return !gitStatuses.isEmpty }
        let prefix = relative + "/"
        return gitStatuses.keys.contains { $0.hasPrefix(prefix) }
    }

    private func matchesOnlyChanges(_ node: Node) -> Bool {
        if node.isDirectory { return directoryHasChanges(node.path) }
        return gitStatus(forPath: node.path) != nil
    }

    /// Flat list of visible rows including loading and error placeholders.
    func rows(app: AppState) -> [TreeRow] {
        guard !rootPath.isEmpty else { return [] }
        var result: [TreeRow] = []
        func appendPlaceholder(_ id: String, _ text: String, depth: Int, isError: Bool) {
            result.append(.placeholder(id: id, text: text, depth: depth, isError: isError))
        }
        func appendChildren(of path: String, depth: Int) {
            if loading.contains(path), children[path] == nil {
                appendPlaceholder(path + ":loading", L("正在读取…"), depth: depth, isError: false)
                return
            }
            if let message = errors[path], children[path] == nil {
                appendPlaceholder(path + ":error", message, depth: depth, isError: true)
                return
            }
            var nodes = displayChildren(of: path)
            if onlyChanges, gitAvailable { nodes = nodes.filter { matchesOnlyChanges($0) } }
            if nodes.isEmpty {
                let text = (onlyChanges && gitAvailable) ? L("没有变更") : L("空目录")
                appendPlaceholder(path + ":empty", text, depth: depth, isError: false)
                return
            }
            for node in nodes {
                result.append(.node(node, depth: depth))
                if node.isDirectory, expanded.contains(node.path) {
                    appendChildren(of: node.path, depth: depth + 1)
                }
            }
        }
        appendChildren(of: rootPath, depth: 0)
        return result
    }

    func fileEntry(for node: Node) -> FileEntry {
        FileEntry(path: node.path,
                  name: node.name,
                  kind: node.kind,
                  size: node.size,
                  modified: node.modified,
                  isHidden: node.isHidden)
    }

    // MARK: - Git

    private func clearGit() {
        gitAvailable = false
        gitBranch = nil
        gitRoot = nil
        gitStatuses = [:]
    }

    func refreshGit(app: AppState, force: Bool = false) {
        guard app.settings.fileTreeGitBadges, let tab = activeTab, let ssh = tab.client,
              client != nil, !rootPath.isEmpty else {
            clearGit()
            gitProbedRoot = nil
            return
        }
        if !force, gitProbedRoot == rootPath { return }
        gitTask?.cancel()
        let root = rootPath
        let sessionID = boundSessionID
        gitProbedRoot = root
        gitTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.boundSessionID == sessionID { self.gitTask = nil } }
            var top = ""
            if let output = try? await ssh.runCommand(GitCommands.topLevel(root: root)) {
                top = output.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !Task.isCancelled, self.boundSessionID == sessionID, self.rootPath == root else { return }
            guard !top.isEmpty, top.hasPrefix("/") else {
                self.clearGit()
                return
            }
            let normalizedTop = Self.normalize(top)
            var branch: String?
            if let output = try? await ssh.runCommand(GitCommands.branch(root: normalizedTop)) {
                branch = output.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var statuses: [String: GitFileStatus] = [:]
            if let output = try? await ssh.runCommand(GitCommands.status(root: normalizedTop)) {
                for entry in GitStatusParser.parse(output) { statuses[entry.path] = entry }
            }
            guard !Task.isCancelled, self.boundSessionID == sessionID, self.rootPath == root else { return }
            self.gitRoot = normalizedTop
            self.gitBranch = branch?.isEmpty == false ? branch : nil
            self.gitStatuses = statuses
            self.gitAvailable = true
        }
    }

    // MARK: - File operations

    private func validateName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return L("请输入名称") }
        guard trimmed != ".", trimmed != "..", !trimmed.contains("/"), !trimmed.contains("\u{0}") else {
            return L("名称不能包含 / 或 ..")
        }
        return nil
    }

    func createFile(in directory: String, name: String, app: AppState) {
        if let error = validateName(name) { app.presentMessage(L("无法新建文件"), error); return }
        guard let client else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = POSIXPath.join(directory, trimmed)
        Task {
            do {
                try await client.writeFile(path, data: Data())
                self.expanded.insert(Self.normalize(directory))
                self.refreshDirectory(directory, app: app)
            } catch {
                app.present(error, title: L("新建文件失败"))
            }
        }
    }

    func createDirectory(in directory: String, name: String, app: AppState) {
        if let error = validateName(name) { app.presentMessage(L("无法新建文件夹"), error); return }
        guard let client else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = POSIXPath.join(directory, trimmed)
        Task {
            do {
                try await client.createDirectory(path)
                self.expanded.insert(Self.normalize(directory))
                self.refreshDirectory(directory, app: app)
            } catch {
                app.present(error, title: L("新建文件夹失败"))
            }
        }
    }

    func rename(path: String, to newName: String, app: AppState) {
        if let error = validateName(newName) { app.presentMessage(L("无法重命名"), error); return }
        guard let client else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let directory = POSIXPath.parent(path)
        let destination = POSIXPath.join(directory, trimmed)
        guard destination != path else { return }
        Task {
            do {
                try await client.rename(path, to: destination)
                self.refreshDirectory(directory, app: app)
            } catch {
                app.present(error, title: L("重命名失败"))
            }
        }
    }

    func delete(path: String, isDirectory: Bool, app: AppState) {
        guard let client else { return }
        let directory = POSIXPath.parent(path)
        Task {
            do {
                if isDirectory { try await client.removeDirectory(path) }
                else { try await client.removeFile(path) }
                self.expanded.remove(path)
                self.refreshDirectory(directory, app: app)
            } catch {
                app.present(error, title: L("删除失败"))
            }
        }
    }

    func download(path: String, app: AppState) {
        guard let client else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (path as NSString).lastPathComponent
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let handle: Data
            do {
                handle = try await client.open(path, flags: [.read])
            } catch {
                app.present(error, title: L("下载失败"))
                return
            }
            defer { Task { try? await client.close(handle) } }
            do {
                FileManager.default.createFile(atPath: url.path, contents: nil)
                let output = try FileHandle(forWritingTo: url)
                defer { try? output.close() }
                var offset: UInt64 = 0
                while true {
                    let chunk = try await client.read(handle: handle, offset: offset)
                    if chunk.isEmpty { break }
                    try output.write(contentsOf: chunk)
                    offset += UInt64(chunk.count)
                }
            } catch {
                app.present(error, title: L("下载失败"))
            }
        }
    }
}
