import SwiftUI
import TaugeKit

/// Vertical rail to the right of the terminals with two tabs: the open sessions
/// list and the focused session's remote file tree (⌘B). It always sits on that
/// side; switching tabs only changes what it shows. The rail belongs to one
/// tab's or workspace's file window.
struct SessionRailView: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject var scope: FileScope
    @ObservedObject private var tree: FileTreeModel

    init(scope: FileScope) {
        self.scope = scope
        self.tree = scope.tree
    }

    private var section: RailSection { scope.railSection }

    var body: some View {
        VStack(spacing: 0) {
            switcher
            Rectangle().fill(Theme.separator).frame(height: 1)
            if section == .sessions {
                sessionsContent
            } else {
                FileTreePanel(tree: tree, viewer: scope.viewer)
            }
        }
        .frame(width: section == .files ? 286 : 216)
        .background(Theme.sidebarBackground)
        .overlay(alignment: .leading) {
            Rectangle().fill(Theme.separator).frame(width: 0.5)
        }
        .onAppear { tree.sync(with: app) }
        .onChange(of: app.sessionTick) { _ in tree.sync(with: app) }
        .onChange(of: app.settings.followTerminalDirectory) { _ in tree.sync(with: app) }
        .onChange(of: app.settings.fileTreeGitBadges) { _ in tree.sync(with: app) }
        .onChange(of: scope.railSection) { value in
            if value == .files { tree.sync(with: app) }
        }
    }

    private var switcher: some View {
        HStack(spacing: 2) {
            sectionButton(.sessions, title: L("会话"), icon: "rectangle.stack")
            sectionButton(.files, title: L("文件"), icon: "folder")
        }
        .padding(2)
        .background(Theme.fieldBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
            .strokeBorder(Theme.separator.opacity(0.8), lineWidth: 0.7))
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Theme.headerBackground.opacity(0.5))
    }

    private func sectionButton(_ target: RailSection, title: String, icon: String) -> some View {
        let active = section == target
        return Button {
            scope.railSection = target
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 8.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: active ? .semibold : .regular))
            }
            .foregroundStyle(active ? Theme.accent : Theme.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(active ? Theme.cardBackground : Color.clear)
            )
            .overlay(RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .strokeBorder(active ? Theme.accent.opacity(0.25) : Color.clear, lineWidth: 0.7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: - Sessions

    private var sessionsContent: some View {
        let items = app.sessionSwitcherItems()
        return VStack(spacing: 0) {
            header(count: items.count)
            Rectangle().fill(Theme.separator).frame(height: 1)
            if items.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(items) { item in
                            row(item)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 7)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "rectangle.stack")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text(L("会话"))
                .font(.system(size: 11.5, weight: .semibold))
            Text(L("%d 个会话", count))
                .font(TechFont.mono(8.5))
                .foregroundStyle(Theme.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
    }

    private func row(_ item: SessionSwitcherItem) -> some View {
        Button {
            app.openSession(item)
        } label: {
            HStack(alignment: .top, spacing: 7) {
                Circle()
                    .fill(dotColor(item))
                    .frame(width: 6, height: 6)
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(item.hostName)
                            .font(.system(size: 11.5, weight: item.isActive ? .semibold : .regular))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if item.kind == .sftp {
                            Image(systemName: "folder")
                                .font(.system(size: 8.5))
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                    if let board = item.boardName {
                        Text(board)
                            .font(TechFont.mono(8))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                    }
                    Text(item.directory?.isEmpty == false ? item.directory! : item.address)
                        .font(TechFont.mono(8.5))
                        .foregroundStyle(Theme.secondary.opacity(0.85))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let activity = item.activity {
                        Text(activity)
                            .font(TechFont.mono(8.5))
                            .foregroundStyle(item.runningCommand != nil ? Theme.accent : Theme.danger)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if item.activeTransfers > 0 {
                        Text(L("传输 %d", item.activeTransfers))
                            .font(TechFont.mono(8.5, .medium))
                            .foregroundStyle(Theme.accent)
                    }
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(item.isActive ? Theme.rowSelection : Color.clear)
            )
            .overlay(alignment: .leading) {
                if item.isActive {
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(Theme.accent)
                        .frame(width: 2.5, height: 18)
                        .padding(.leading, 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.stateLabel)
    }

    private func dotColor(_ item: SessionSwitcherItem) -> Color {
        if item.runningCommand != nil { return Theme.accent }
        return item.isConnected ? Theme.success : Theme.secondary.opacity(0.5)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "rectangle.stack")
                .font(.system(size: 18, weight: .light))
                .foregroundStyle(Theme.secondary)
            Text(L("还没有打开的会话"))
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
