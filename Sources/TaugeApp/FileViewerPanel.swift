import AppKit
import SwiftUI
import TaugeKit

struct FileViewerPanel: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject var viewer: FileViewerModel

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Rectangle().fill(Theme.separator).frame(height: 1)
            if let file = viewer.activeFile {
                fileHeader(file)
                Rectangle().fill(Theme.separator.opacity(0.7)).frame(height: 0.7)
                content(file)
                Rectangle().fill(Theme.separator.opacity(0.7)).frame(height: 0.7)
                statusBar(file)
            } else {
                placeholder
            }
        }
        .background(Theme.panelBackground)
        .overlay(alignment: .leading) {
            Rectangle().fill(Theme.separator).frame(width: 0.8)
        }
        // Nothing inside the panel may paint over the terminals beside it.
        .clipped()
    }

    // MARK: - Tabs

    private var tabBar: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(viewer.files) { file in
                        fileTab(file)
                    }
                }
                .padding(.horizontal, 4)
            }
            Button {
                viewer.closePanel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("关闭文件面板"))
            .padding(.trailing, 4)
        }
        .frame(height: 32)
        .background(Theme.headerBackground)
    }

    private func fileTab(_ file: FileViewerModel.OpenFile) -> some View {
        let active = viewer.activeID == file.id
        return HStack(spacing: 4) {
            Button {
                viewer.select(file.id)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: icon(for: file))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(active ? Theme.accent : Theme.secondary)
                    Text(file.name)
                        .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                        .lineLimit(1)
                        .frame(maxWidth: 120, alignment: .leading)
                    if file.isDirty {
                        Circle().fill(Theme.warning).frame(width: 5, height: 5)
                            .help(L("有未保存的修改"))
                    }
                }
                .padding(.leading, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                viewer.requestClose(fileID: file.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 16, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("关闭文件"))
        }
        .frame(height: 24)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(active ? Theme.cardBackground : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(active ? Theme.accent.opacity(0.35) : Color.clear, lineWidth: 0.8)
        )
        .help(file.path)
    }

    // MARK: - Header

    private func fileHeader(_ file: FileViewerModel.OpenFile) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(file.name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                if file.isDirty {
                    Text(L("未保存"))
                        .font(TechFont.mono(8))
                        .foregroundStyle(Theme.warning)
                }
                Spacer(minLength: 4)
                if file.isEditable {
                    modeButton(L("预览"), active: !file.isEditing && !file.showingDiff) { viewer.showPreview() }
                    modeButton(file.isMarkdown ? L("源码") : L("编辑"), active: file.isEditing) { viewer.startEditing() }
                    if viewer.tree?.gitStatus(forPath: file.path) != nil || file.showingDiff {
                        modeButton(L("Diff"), active: file.showingDiff) { viewer.showDiff() }
                    }
                }
                if file.showingDiff {
                    Button {
                        viewer.loadDiff(fileID: file.id)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.secondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("刷新 Diff"))
                }
                if file.isEditable, file.isEditing {
                    Button {
                        viewer.requestSave(fileID: file.id)
                    } label: {
                        Text(L("保存"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(file.isDirty ? Theme.accent : Theme.secondary)
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(Theme.fieldBackground, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(file.isDirty ? Theme.accent.opacity(0.45) : Theme.separator, lineWidth: 0.7))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!file.isDirty)
                    .help(L("保存（⌘S）"))
                }
            }
            Text(file.path)
                .font(TechFont.mono(8.5))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Theme.panelBackground.opacity(0.6))
    }

    private func modeButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? Theme.accent : Theme.secondary)
                .padding(.horizontal, 6)
                .frame(height: 20)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(active ? Theme.accent.opacity(0.12) : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Content

    @ViewBuilder
    private func content(_ file: FileViewerModel.OpenFile) -> some View {
        if file.isLoading {
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("正在读取…")).font(.system(size: 11)).foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = file.error {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(Theme.warning)
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch file.kind {
            case .image:
                imageView(file)
            case .binary:
                infoCard(file, symbol: "shippingbox", title: L("二进制文件"), detail: L("这类文件不提供文本预览，可以下载到本地查看。"))
            case .tooLarge:
                infoCard(file, symbol: "doc.badge.ellipsis", title: L("文件过大"), detail: L("文件超过了内置预览上限（") + String(app.settings.editorMaxFileSize / 1024 / 1024) + " MB），可以下载到本地查看。")
            case .markdown:
                if file.showingDiff { diffView(file) }
                else if file.isEditing { editor(file) }
                else { MarkdownPreviewView(text: file.text) }
            case .text:
                if file.showingDiff { diffView(file) }
                else if file.isEditing { editor(file) }
                else {
                    CodeTextView(text: Binding(get: { file.text }, set: { _ in }),
                                 language: file.language,
                                 fontSize: app.settings.editorFontSize,
                                 wrap: app.settings.editorAutoWrap,
                                 tabWidth: app.settings.editorTabWidth,
                                 isEditable: false)
                        // The scroll view takes exactly the slot the panel
                        // gives it and never asks for more.
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id("preview-" + file.id.uuidString)
                }
            }
        }
    }

    private func editor(_ file: FileViewerModel.OpenFile) -> some View {
        let binding = Binding(
            get: { viewer.files.first(where: { $0.id == file.id })?.text ?? file.text },
            set: { viewer.updateText($0, fileID: file.id) }
        )
        return CodeTextView(text: binding,
                            language: file.language == .markdown ? .plain : file.language,
                            fontSize: app.settings.editorFontSize,
                            wrap: app.settings.editorAutoWrap,
                            tabWidth: app.settings.editorTabWidth,
                            isEditable: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id("editor-" + file.id.uuidString)
    }

    private func imageView(_ file: FileViewerModel.OpenFile) -> some View {
        ZStack {
            Color(nsColor: .underPageBackgroundColor)
            if let image = file.image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(10)
            } else {
                Text(L("无法解码图片"))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func infoCard(_ file: FileViewerModel.OpenFile, symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Theme.secondary)
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Text(byteText(file.byteSize))
                .font(TechFont.mono(10))
                .foregroundStyle(Theme.secondary)
            if let tree = viewer.tree, tree.boundSessionID == file.sessionID {
                Button(L("下载到本地…")) {
                    tree.download(path: file.path, app: app)
                }
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func diffView(_ file: FileViewerModel.OpenFile) -> some View {
        Group {
            if file.diffLoading {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("正在获取 Diff…")).font(.system(size: 11)).foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if file.diffLines.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(Theme.secondary)
                    Text(file.diffError ?? L("没有未提交的改动"))
                        .font(.system(size: 11))
                        .foregroundStyle(file.diffError == nil ? Theme.secondary : Theme.warning)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                DiffViewerView(lines: file.diffLines)
            }
        }
    }

    // MARK: - Status bar

    private func statusBar(_ file: FileViewerModel.OpenFile) -> some View {
        HStack(spacing: 8) {
            if file.isEditable {
                Text(L("%d 行", file.text.split(separator: "\n", omittingEmptySubsequences: false).count))
                    .font(TechFont.mono(8.5))
                    .foregroundStyle(Theme.secondary)
            }
            Text(byteText(file.byteSize))
                .font(TechFont.mono(8.5))
                .foregroundStyle(Theme.secondary)
            if let status = viewer.tree?.gitStatus(forPath: file.path) {
                Text(status.change.rawValue)
                    .font(TechFont.mono(8.5, .semibold))
                    .foregroundStyle(gitColor(status.change))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Theme.tagBackground, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .help(L("Git 状态：%@", gitLabel(status.change)))
            }
            Spacer(minLength: 4)
            Text(file.isDirty ? L("有未保存修改") : L("已保存到远端"))
                .font(TechFont.mono(8.5))
                .foregroundStyle(file.isDirty ? Theme.warning : Theme.secondary)
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(Theme.headerBackground.opacity(0.6))
    }

    private func byteText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func icon(for file: FileViewerModel.OpenFile) -> String {
        switch file.kind {
        case .image: return "photo"
        case .markdown: return "doc.richtext"
        case .binary, .tooLarge: return "doc.zipper"
        default: return "doc.text"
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

    private func gitColor(_ change: GitFileStatus.Change) -> Color {
        switch change {
        case .added, .untracked: return Theme.success
        case .deleted, .conflicted: return Theme.danger
        case .modified, .renamed, .copied: return Theme.warning
        }
    }

    private var placeholder: some View {
        VStack(spacing: 6) {
            Image(systemName: "doc.text")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Theme.secondary)
            Text(L("从文件树选择文件查看"))
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MarkdownPreviewView: View {
    let text: String

    var body: some View {
        ScrollView {
            Group {
                if let attributed = try? AttributedString(
                    markdown: text,
                    options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
                ) {
                    Text(attributed)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                } else {
                    Text(text)
                        .font(TechFont.mono(11.5))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
            .padding(16)
        }
    }
}

struct DiffViewerView: View {
    let lines: [DiffLine]

    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line.text.isEmpty ? " " : line.text)
                        .font(TechFont.mono(10.5))
                        .foregroundStyle(foreground(line.kind))
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(minHeight: 16)
                        .background(background(line.kind))
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func foreground(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .hunk: return Theme.accent
        case .file: return Theme.secondary
        case .meta: return Theme.secondary
        default: return Color.primary
        }
    }

    private func background(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .addition: return Color.green.opacity(0.13)
        case .deletion: return Color.red.opacity(0.13)
        case .hunk: return Theme.accent.opacity(0.08)
        default: return Color.clear
        }
    }
}
