import AppKit
import SwiftUI
import TaugeKit

/// File tab of the rail: remote file tree for the focused session of the tab
/// or workspace that owns this file window.
struct FileTreePanel: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject var tree: FileTreeModel
    @ObservedObject var viewer: FileViewerModel

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(Theme.separator).frame(height: 1)
            if tree.rootPath.isEmpty {
                placeholder
            } else if let error = tree.errorText, tree.client == nil {
                errorState(error)
            } else if tree.connecting && tree.client == nil {
                loadingState
            } else {
                treeList
            }
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "folder")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text(tree.hostName.isEmpty ? L("文件") : tree.hostName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                if tree.gitAvailable, let branch = tree.gitBranch {
                    Text(branch)
                        .font(TechFont.mono(8.5, .medium))
                        .foregroundStyle(Theme.accent)
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Theme.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                        .help(L("当前 Git 分支"))
                }
                Spacer(minLength: 2)
                railIconButton(tree.connecting ? "ellipsis" : "arrow.clockwise", help: L("刷新文件树")) {
                    tree.refresh(app: app)
                }
            }
            HStack(spacing: 5) {
                Text(tree.rootPath.isEmpty ? L("未连接") : tree.rootPath)
                    .font(TechFont.mono(8.5))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(tree.rootPath)
                Spacer(minLength: 2)
                if !tree.rootPath.isEmpty {
                    Button {
                        app.updateFollowTerminal(!app.settings.followTerminalDirectory)
                        tree.sync(with: app)
                    } label: {
                        Image(systemName: app.settings.followTerminalDirectory ? "location.fill" : "location")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(app.settings.followTerminalDirectory ? Theme.accent : Theme.secondary)
                            .frame(width: 18, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(app.settings.followTerminalDirectory ? L("正在跟随终端目录（点击锁定）") : L("目录已锁定（点击跟随终端）"))
                    if tree.rootPath != "/" {
                        Button {
                            tree.setRoot(POSIXPath.parent(tree.rootPath), app: app)
                        } label: {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(Theme.secondary)
                                .frame(width: 18, height: 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(L("上一级目录"))
                    }
                    if tree.gitAvailable {
                        Button {
                            tree.onlyChanges.toggle()
                            if tree.onlyChanges { tree.expandChangedDirectories(app: app) }
                        } label: {
                            Text(L("变更"))
                                .font(.system(size: 9.5, weight: tree.onlyChanges ? .semibold : .regular))
                                .foregroundStyle(tree.onlyChanges ? Theme.accent : Theme.secondary)
                                .padding(.horizontal, 5)
                                .frame(height: 17)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(tree.onlyChanges ? Theme.accent.opacity(0.12) : Color.clear)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(L("只看有 Git 变更的文件"))
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Theme.headerBackground.opacity(0.5))
    }

    private func railIconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.secondary)
                .frame(width: 20, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - States

    private var placeholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "folder")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(Theme.secondary)
            Text(L("打开并连接一个终端会话后\n这里会显示它的文件树"))
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
            if tree.errorText != nil {
                Button(L("重试")) { tree.reconnect(app: app) }
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 10)
    }

    private var loadingState: some View {
        VStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(L("正在打开 SFTP 通道…"))
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(Theme.warning)
            Text(message)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
            Button(L("重试")) { tree.reconnect(app: app) }
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Tree

    private var treeList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(tree.rows(app: app)) { row in
                    switch row {
                    case .node(let node, let depth):
                        nodeRow(node, depth: depth)
                    case .placeholder(let id, let text, let depth, let isError):
                        Text(text)
                            .font(.system(size: 10))
                            .foregroundStyle(isError ? Theme.warning : Theme.secondary.opacity(0.75))
                            .lineLimit(2)
                            .padding(.leading, CGFloat(depth) * 12 + 20)
                            .frame(height: 20, alignment: .leading)
                            .id(id)
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 5)
        }
        .scrollIndicators(.hidden)
    }

    private func nodeRow(_ node: FileTreeModel.Node, depth: Int) -> some View {
        let expanded = tree.isExpanded(node.path)
        let status = tree.gitStatus(forPath: node.path)
        let dirChanges = node.isDirectory && tree.directoryHasChanges(node.path)
        return HStack(spacing: 4) {
            if node.isDirectory {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 10)
            } else {
                Color.clear.frame(width: 10, height: 1)
            }
            Image(systemName: icon(for: node))
                .font(.system(size: 10.5, weight: .regular))
                .foregroundStyle(node.isDirectory ? Theme.accent.opacity(0.85) : Theme.secondary)
                .frame(width: 14)
            Text(node.name)
                .font(.system(size: 11.5))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 2)
            if let status {
                Text(status.change.rawValue)
                    .font(TechFont.mono(8.5, .semibold))
                    .foregroundStyle(gitColor(status.change))
                    .padding(.horizontal, 3)
                    .padding(.vertical, 0.5)
                    .background(gitColor(status.change).opacity(0.12), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .help(gitLabel(status.change))
            } else if dirChanges {
                Circle()
                    .fill(Theme.warning.opacity(0.85))
                    .frame(width: 4.5, height: 4.5)
                    .help(L("目录内有未提交的变更"))
            }
        }
        .padding(.leading, CGFloat(depth) * 12 + 1)
        .padding(.trailing, 4)
        .frame(height: 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            activate(node)
        }
        .contextMenu {
            menu(for: node)
        }
        .help(node.path)
    }

    private func activate(_ node: FileTreeModel.Node) {
        if node.isDirectory {
            tree.toggle(node, app: app)
            return
        }
        guard let tab = tree.activeSession else { return }
        viewer.open(entry: tree.fileEntry(for: node),
                    tab: tab,
                    client: tree.client,
                    startEditing: false,
                    showDiff: false)
    }

    @ViewBuilder
    private func menu(for node: FileTreeModel.Node) -> some View {
        if node.isDirectory {
            Button(L("设为根目录")) { tree.setRoot(node.path, app: app) }
            Button(L("刷新")) { tree.refreshDirectory(node.path, app: app) }
            Divider()
            Button(L("新建文件…")) { promptNewFile(in: node.path) }
            Button(L("新建文件夹…")) { promptNewDirectory(in: node.path) }
            Divider()
        } else {
            Button(L("打开预览")) { open(node, edit: false, diff: false) }
            Button(L("编辑")) { open(node, edit: true, diff: false) }
            if tree.gitStatus(forPath: node.path) != nil {
                Button(L("查看 Diff")) { open(node, edit: false, diff: true) }
            }
            Divider()
        }
        Button(L("复制路径")) { copyToPasteboard(node.path) }
        if !node.isDirectory {
            Button(L("复制相对路径")) { copyToPasteboard(relativePath(node.path)) }
            Button(L("在终端中 cd")) { pasteCD(node.path) }
            Button(L("下载到本地…")) { tree.download(path: node.path, app: app) }
            Divider()
        }
        Button(L("重命名…")) { promptRename(node) }
        Button(L("删除")) { confirmDelete(node) }
    }

    private func open(_ node: FileTreeModel.Node, edit: Bool, diff: Bool) {
        guard let tab = tree.activeSession else { return }
        viewer.open(entry: tree.fileEntry(for: node),
                    tab: tab,
                    client: tree.client,
                    startEditing: edit,
                    showDiff: diff)
    }

    private func relativePath(_ path: String) -> String {
        let root = tree.rootPath
        if root == "/", path.hasPrefix("/") { return String(path.dropFirst()) }
        if path == root { return "." }
        if path.hasPrefix(root + "/") { return String(path.dropFirst(root.count + 1)) }
        return path
    }

    private func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func pasteCD(_ path: String) {
        guard let terminal = app.activeTerminalView else { return }
        terminal.pasteText("cd " + GitCommands.quote(path) + " ")
        app.scheduleTerminalFocus(0.05)
    }

    private func promptNewFile(in directory: String) {
        if let name = promptText(title: L("新建文件"), info: L("在“%@”中创建空文件：", directory), initial: "") {
            tree.createFile(in: directory, name: name, app: app)
        }
    }

    private func promptNewDirectory(in directory: String) {
        if let name = promptText(title: L("新建文件夹"), info: L("在“%@”中创建文件夹：", directory), initial: "") {
            tree.createDirectory(in: directory, name: name, app: app)
        }
    }

    private func promptRename(_ node: FileTreeModel.Node) {
        if let name = promptText(title: L("重命名"), info: node.path, initial: node.name) {
            tree.rename(path: node.path, to: name, app: app)
        }
    }

    private func confirmDelete(_ node: FileTreeModel.Node) {
        let alert = NSAlert()
        alert.messageText = node.isDirectory ? L("删除文件夹“%@”？", node.name) : L("删除文件“%@”？", node.name)
        alert.informativeText = node.isDirectory ? L("文件夹必须为空才能删除。此操作无法撤销。") : L("此操作无法撤销。")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("删除"))
        alert.addButton(withTitle: L("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        tree.delete(path: node.path, isDirectory: node.isDirectory, app: app)
    }

    private func promptText(title: String, info: String, initial: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = initial
        alert.accessoryView = field
        alert.addButton(withTitle: L("确定"))
        alert.addButton(withTitle: L("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func icon(for node: FileTreeModel.Node) -> String {
        if node.isDirectory { return "folder" }
        let ext = (node.name as NSString).pathExtension.lowercased()
        if ["png", "jpg", "jpeg", "gif", "webp", "bmp", "tiff", "heic", "svg"].contains(ext) { return "photo" }
        if ["md", "markdown", "mdown"].contains(ext) { return "doc.richtext" }
        if ["sh", "bash", "zsh", "py", "js", "ts", "go", "rs", "swift", "json", "yaml", "yml", "toml", "conf", "ini"].contains(ext) {
            return "curlybraces"
        }
        return "doc.text"
    }

    private func gitColor(_ change: GitFileStatus.Change) -> Color {
        switch change {
        case .added, .untracked: return Theme.success
        case .deleted, .conflicted: return Theme.danger
        case .modified, .renamed, .copied: return Theme.warning
        }
    }

    private func gitLabel(_ change: GitFileStatus.Change) -> String {
        switch change {
        case .modified: return L("已修改")
        case .added: return L("已新增")
        case .deleted: return L("已删除")
        case .renamed: return L("已重命名")
        case .copied: return L("已复制")
        case .untracked: return L("未跟踪")
        case .conflicted: return L("冲突")
        }
    }
}
