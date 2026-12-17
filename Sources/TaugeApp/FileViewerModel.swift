import AppKit
import Foundation
import SwiftUI
import TaugeKit

/// Tabs, buffers and save logic for the right-hand file viewer.
@MainActor
final class FileViewerModel: ObservableObject {
    struct OpenFile: Identifiable {
        let id = UUID()
        let sessionID: UUID
        var hostName: String
        var path: String
        var name: String
        var kind: FilePreviewKind = .text(.plain)
        var language: HighlightLanguage = .plain
        var text: String = ""
        var originalText: String = ""
        var isDirty = false
        var isEditing = false
        var showingDiff = false
        var isLoading = true
        var error: String?
        var image: NSImage?
        var byteSize: Int64 = 0
        var modified: Date?
        var originalModified: Date?
        var originalSize: Int64?
        var diffLines: [DiffLine] = []
        var diffLoaded = false
        var diffLoading = false
        var diffError: String?
        var client: SFTPClient?
        var ssh: SSHClient?

        var isEditable: Bool {
            switch kind {
            case .text, .markdown: return true
            default: return false
            }
        }

        var isMarkdown: Bool {
            if case .markdown = kind { return true }
            return false
        }
    }

    @Published var files: [OpenFile] = []
    @Published var activeID: UUID?
    @Published var visible = false
    @Published var panelWidth: CGFloat = 460
    /// The file tree of the tab or workspace this panel belongs to. Git badges
    /// and diffs come from it.
    var tree: FileTreeModel?

    var activeFile: OpenFile? {
        activeID.flatMap { id in files.first { $0.id == id } }
    }

    var activeIndex: Int? {
        activeID.flatMap { id in files.firstIndex { $0.id == id } }
    }

    // MARK: - Opening

    func open(entry: FileEntry, tab: TerminalTab, client: SFTPClient?, startEditing: Bool = false, showDiff: Bool = false) {
        guard entry.isFile || entry.kind == .symlink || entry.kind == .other else { return }
        if let index = files.firstIndex(where: { $0.sessionID == tab.id && $0.path == entry.path }) {
            activeID = files[index].id
            visible = true
            if startEditing, files[index].isEditable {
                files[index].isEditing = true
                files[index].showingDiff = false
            }
            if showDiff {
                files[index].showingDiff = true
                files[index].isEditing = false
                if !files[index].diffLoaded, !files[index].diffLoading { loadDiff(fileID: files[index].id) }
            }
            return
        }
        guard let resolved = client ?? tab.remote.client else {
            AppState.shared.presentMessage(L("无法打开文件"), L("当前会话还没有可用的 SFTP 连接。"))
            return
        }
        var file = OpenFile(sessionID: tab.id,
                            hostName: TerminalTab.label(for: tab.host),
                            path: entry.path,
                            name: entry.name,
                            byteSize: entry.size,
                            modified: entry.modified,
                            client: resolved,
                            ssh: tab.client)
        file.isEditing = startEditing
        file.showingDiff = showDiff
        files.append(file)
        activeID = file.id
        visible = true
        let id = file.id
        Task { await self.load(fileID: id) }
    }

    private func load(fileID: UUID) async {
        guard let index = files.firstIndex(where: { $0.id == fileID }) else { return }
        let snapshot = files[index]
        guard let client = snapshot.client else {
            files[index].error = L("SFTP 连接已断开")
            files[index].isLoading = false
            return
        }
        let maxText = Int64(AppState.shared.settings.editorMaxFileSize)
        do {
            let attributes = try? await client.stat(snapshot.path)
            let size = Int64(attributes?.size ?? UInt64(max(0, snapshot.byteSize)))
            let modified = attributes?.modifyTime.map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? snapshot.modified
            // Unknown extensions are decided by content, so probe the first
            // bytes even for files far larger than the sample.
            let sample = size > 0 && size <= maxText && !FilePreviewClassifier.isKnownByPath(snapshot.path)
                ? try? await client.readFile(snapshot.path, limit: Int(Self.sampleLimit))
                : nil
            let kind = FilePreviewClassifier.kind(path: snapshot.path, size: size, maxTextBytes: maxText, sample: sample)
            guard let current = files.firstIndex(where: { $0.id == fileID }) else { return }
            files[current].byteSize = size
            files[current].modified = modified
            files[current].originalModified = modified
            files[current].originalSize = size
            files[current].kind = kind
            switch kind {
            case .text(let language):
                files[current].language = language
                let data = try await client.readFile(snapshot.path, limit: Int(maxText) + 1)
                guard let latest = files.firstIndex(where: { $0.id == fileID }) else { return }
                let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
                files[latest].text = text
                files[latest].originalText = text
                files[latest].isLoading = false
            case .markdown:
                files[current].language = .markdown
                let data = try await client.readFile(snapshot.path, limit: Int(maxText) + 1)
                guard let latest = files.firstIndex(where: { $0.id == fileID }) else { return }
                let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
                files[latest].text = text
                files[latest].originalText = text
                files[latest].isLoading = false
            case .image:
                let data = try await client.readFile(snapshot.path)
                guard let latest = files.firstIndex(where: { $0.id == fileID }) else { return }
                files[latest].image = NSImage(data: data)
                files[latest].isLoading = false
                if files[latest].image == nil { files[latest].error = L("无法解码图片") }
            case .binary, .tooLarge:
                files[current].isLoading = false
            }
            if let latest = files.firstIndex(where: { $0.id == fileID }), files[latest].showingDiff {
                loadDiff(fileID: fileID)
            }
        } catch {
            guard let latest = files.firstIndex(where: { $0.id == fileID }) else { return }
            files[latest].error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            files[latest].isLoading = false
        }
    }

    private static let sampleLimit: Int64 = 4096

    // MARK: - Modes

    func select(_ id: UUID) {
        guard files.contains(where: { $0.id == id }) else { return }
        activeID = id
    }

    func showPreview() {
        guard let index = activeIndex else { return }
        files[index].isEditing = false
        files[index].showingDiff = false
    }

    func startEditing() {
        guard let index = activeIndex, files[index].isEditable else { return }
        files[index].isEditing = true
        files[index].showingDiff = false
    }

    func showDiff() {
        guard let index = activeIndex else { return }
        files[index].isEditing = false
        files[index].showingDiff = true
        if !files[index].diffLoaded, !files[index].diffLoading { loadDiff(fileID: files[index].id) }
    }

    func updateText(_ text: String, fileID: UUID) {
        guard let index = files.firstIndex(where: { $0.id == fileID }) else { return }
        guard files[index].text != text else { return }
        files[index].text = text
        files[index].isDirty = text != files[index].originalText
    }

    // MARK: - Saving

    func requestSave(fileID: UUID, closeAfter: Bool = false) {
        guard let index = files.firstIndex(where: { $0.id == fileID }),
              files[index].isEditable, let client = files[index].client else { return }
        let snapshot = files[index]
        guard snapshot.isDirty || closeAfter else { return }
        Task {
            var conflict = false
            if let originalModified = snapshot.originalModified {
                if let attributes = try? await client.stat(snapshot.path) {
                    let remoteModified = attributes.modifyTime.map { Date(timeIntervalSince1970: TimeInterval($0)) }
                    let remoteSize = Int64(attributes.size ?? 0)
                    let timeChanged = remoteModified.map { abs($0.timeIntervalSince(originalModified)) > 1 } ?? false
                    let sizeChanged = snapshot.originalSize != nil && snapshot.originalSize != remoteSize
                    conflict = timeChanged || sizeChanged
                } else {
                    conflict = true
                }
            }
            if conflict {
                self.presentConflict(fileID: fileID, client: client, text: snapshot.text,
                                     path: snapshot.path, closeAfter: closeAfter)
                return
            }
            await self.write(snapshot.text, to: snapshot.path, fileID: fileID, client: client, closeAfter: closeAfter)
        }
    }

    private func presentConflict(fileID: UUID, client: SFTPClient, text: String, path: String, closeAfter: Bool) {
        let alert = NSAlert()
        alert.messageText = L("文件已在外部修改")
        alert.informativeText = L("打开之后远端文件发生了变化。覆盖会丢失那些改动。")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("覆盖"))
        alert.addButton(withTitle: L("另存为…"))
        alert.addButton(withTitle: L("取消"))
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            Task { await self.write(text, to: path, fileID: fileID, client: client, closeAfter: closeAfter) }
        } else if response == .alertSecondButtonReturn {
            let save = NSAlert()
            save.messageText = L("另存为")
            save.informativeText = L("输入远端新路径：")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
            field.stringValue = path + ".local"
            save.accessoryView = field
            save.addButton(withTitle: L("保存"))
            save.addButton(withTitle: L("取消"))
            if save.runModal() == .alertFirstButtonReturn {
                let target = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard target.hasPrefix("/") else {
                    AppState.shared.presentMessage(L("保存失败"), L("请输入以 / 开头的远端绝对路径。"))
                    return
                }
                Task { await self.write(text, to: target, fileID: fileID, client: client, closeAfter: closeAfter) }
            }
        }
    }

    private func write(_ text: String, to path: String, fileID: UUID, client: SFTPClient, closeAfter: Bool) async {
        let app = AppState.shared
        do {
            let data = Data(text.utf8)
            try await client.writeFile(path, data: data)
            let attributes = try? await client.stat(path)
            if let index = files.firstIndex(where: { $0.id == fileID }) {
                files[index].path = path
                files[index].name = (path as NSString).lastPathComponent
                files[index].originalText = text
                files[index].text = text
                files[index].isDirty = false
                files[index].byteSize = Int64(data.count)
                files[index].modified = attributes?.modifyTime.map { Date(timeIntervalSince1970: TimeInterval($0)) }
                files[index].originalModified = files[index].modified
                files[index].originalSize = attributes?.size.map { Int64($0) } ?? Int64(data.count)
                files[index].diffLoaded = false
                if files[index].showingDiff { loadDiff(fileID: fileID) }
            }
            tree?.refreshAfterChange(path: path, app: app)
            if closeAfter { removeFile(fileID) }
        } catch {
            app.present(error, title: L("保存失败"))
        }
    }

    // MARK: - Diff

    func loadDiff(fileID: UUID) {
        guard let index = files.firstIndex(where: { $0.id == fileID }) else { return }
        guard let ssh = files[index].ssh else {
            files[index].diffError = L("当前会话不支持远程命令")
            files[index].diffLoaded = true
            return
        }
        guard let tree, tree.boundSessionID == files[index].sessionID,
              let root = tree.gitRoot,
              let relative = tree.gitRelativePath(forPath: files[index].path),
              !relative.isEmpty else {
            files[index].diffError = L("文件不在 Git 仓库的跟踪范围内")
            files[index].diffLoaded = true
            return
        }
        let status = tree.gitStatus(forPath: files[index].path)
        let text = files[index].text
        files[index].diffLoading = true
        files[index].diffError = nil
        files[index].diffLoaded = false
        Task {
            var lines: [DiffLine] = []
            var message: String?
            if status?.change == .untracked {
                lines = UnifiedDiffParser.parse(UnifiedDiffParser.syntheticAddition(path: relative, text: text))
            } else {
                do {
                    let output = try await ssh.runCommand(GitCommands.diff(root: root, path: relative))
                    let parsed = UnifiedDiffParser.parse(output)
                    if parsed.isEmpty { message = L("没有未提交的改动") } else { lines = parsed }
                } catch {
                    message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
            guard let latest = files.firstIndex(where: { $0.id == fileID }) else { return }
            files[latest].diffLines = lines
            files[latest].diffError = message
            files[latest].diffLoaded = true
            files[latest].diffLoading = false
        }
    }

    // MARK: - Closing

    func requestClose(fileID: UUID) {
        guard let index = files.firstIndex(where: { $0.id == fileID }) else { return }
        guard files[index].isDirty else {
            removeFile(fileID)
            return
        }
        let alert = NSAlert()
        alert.messageText = L("保存对“%@”的修改？", files[index].name)
        alert.informativeText = L("关闭前是否把修改写回远端？")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("保存"))
        alert.addButton(withTitle: L("不保存"))
        alert.addButton(withTitle: L("取消"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            requestSave(fileID: fileID, closeAfter: true)
        case .alertSecondButtonReturn:
            removeFile(fileID)
        default:
            break
        }
    }

    func removeFile(_ id: UUID) {
        guard let index = files.firstIndex(where: { $0.id == id }) else { return }
        files.remove(at: index)
        if activeID == id {
            activeID = files.indices.contains(index) ? files[index].id : files.last?.id
        }
        if files.isEmpty { visible = false }
    }

    func closePanel() {
        visible = false
    }
}
