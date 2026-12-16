import SwiftUI
import TaugeKit

/// ⌘P overlay listing every open terminal tab and workspace pane with live
/// status (running command, last exit code, directory, connection state).
struct SessionSwitcherView: View {
    @EnvironmentObject private var app: AppState
    @ViewState private var query = ""
    @ViewState private var selectedID: UUID?
    @ViewState private var focusRequest = 0

    private var items: [SessionSwitcherItem] {
        app.sessionSwitcherItems(query: query)
    }

    private var focused: SessionSwitcherItem? {
        if let selectedID, let match = items.first(where: { $0.id == selectedID }) {
            return match
        }
        return items.first
    }

    var body: some View {
        let results = items
        let visible = focused
        GeometryReader { geometry in
            let inset = min(58, geometry.size.height * 0.10)
            let listHeight = min(CGFloat(max(results.count, 1)) * 50 + 20, max(120, geometry.size.height - inset - 150))
            ZStack(alignment: .top) {
                Color.black.opacity(0.18)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { dismiss() }

                VStack(spacing: 0) {
                    header(count: results.count)
                    searchBar
                    hairline
                    if results.isEmpty {
                        emptyState
                            .frame(height: min(150, listHeight))
                    } else {
                        list(results: results, focusedID: visible?.id)
                            .frame(height: listHeight)
                    }
                    hairline
                    footer
                }
                .frame(width: min(640, max(0, geometry.size.width - 30)))
                .padding(.top, inset)
                .background(Theme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
                    .allowsHitTesting(false))
                .shadow(color: .black.opacity(0.20), radius: 24, y: 12)
            }
        }
        .onAppear { focusRequest += 1 }
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "rectangle.stack")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Theme.accent)
            Text(L("会话切换"))
                .font(.system(size: 11.5, weight: .semibold))
            Text(L("%d 个会话", count))
                .font(TechFont.mono(8.5))
                .foregroundStyle(Theme.secondary)
            Spacer(minLength: 8)
        }
        .padding(.horizontal, 15)
        .frame(height: 30)
        .background(Theme.headerBackground.opacity(0.7))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.separator.opacity(0.6)).frame(height: 0.5)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.secondary)
            QuickOpenSearchField(query: query, onChange: setQuery, onKeyDown: handleKey,
                                 focusRequest: focusRequest,
                                 placeholder: L("搜索主机、目录或正在运行的命令"))
                .frame(maxWidth: .infinity)
                .frame(height: 25)
            if !query.isEmpty {
                Button {
                    setQuery("")
                    focusRequest += 1
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 24, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("清空搜索"))
            }
        }
        .padding(.horizontal, 15)
        .frame(height: 50)
        .background(Theme.panelBackground.opacity(0.5))
    }

    private var hairline: some View {
        Rectangle().fill(Theme.separator).frame(height: 1)
    }

    private func list(results: [SessionSwitcherItem], focusedID: UUID?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(results) { item in
                        row(item, isFocused: item.id == focusedID)
                            .id(item.id)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
            }
            .scrollIndicators(.hidden)
            .onChange(of: focusedID) { id in
                if let id { withAnimation(.easeOut(duration: 0.1)) { proxy.scrollTo(id) } }
            }
        }
    }

    private func row(_ item: SessionSwitcherItem, isFocused: Bool) -> some View {
        Button {
            app.openSession(item)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: item.kind == .sftp ? "folder" : "terminal")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(item.isConnected ? Theme.accent : Theme.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.hostName)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        if let board = item.boardName {
                            Text(board)
                                .font(TechFont.mono(8))
                                .foregroundStyle(Theme.secondary)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Theme.tagBackground, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                        }
                        if item.isActive {
                            Text(L("当前"))
                                .font(TechFont.mono(8, .semibold))
                                .foregroundStyle(Theme.accent)
                        }
                        Spacer(minLength: 4)
                        Circle()
                            .fill(item.isConnected ? Theme.success : Theme.secondary.opacity(0.5))
                            .frame(width: 5, height: 5)
                        Text(item.stateLabel)
                            .font(TechFont.mono(8.5))
                            .foregroundStyle(Theme.secondary)
                    }
                    HStack(spacing: 7) {
                        Text(item.address)
                            .font(TechFont.mono(8.5))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                        if let directory = item.directory, !directory.isEmpty {
                            Text(directory)
                                .font(TechFont.mono(8.5))
                                .foregroundStyle(Theme.secondary.opacity(0.85))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        if item.activeTransfers > 0 {
                            Text(L("传输 %d", item.activeTransfers))
                                .font(TechFont.mono(8.5, .medium))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                    if let activity = item.activity {
                        Text(activity)
                            .font(TechFont.mono(9))
                            .foregroundStyle(item.runningCommand != nil ? Theme.accent : Theme.danger)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Image(systemName: "return")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Theme.secondary.opacity(isFocused ? 0.8 : 0))
            }
            .padding(.horizontal, 8)
            .frame(height: item.activity == nil ? 42 : 50)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isFocused ? Theme.accent.opacity(0.14) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isFocused ? Theme.accent.opacity(0.32) : Color.clear, lineWidth: 0.8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "rectangle.stack")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(Theme.secondary)
            Text(app.sessionSwitcherItems().isEmpty ? L("还没有打开的会话") : L("没有匹配的会话"))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            SearchShortcutHint(keys: "↑↓", title: L("选择"))
            SearchShortcutHint(keys: "↩", title: L("切换"))
            SearchShortcutHint(keys: "esc", title: L("关闭"))
            Spacer()
        }
        .padding(.horizontal, 14)
        .frame(height: 32)
        .background(Theme.tabRailBackground.opacity(0.75))
    }

    private func setQuery(_ text: String) {
        guard query != text else { return }
        query = text
        selectedID = nil
    }

    private func move(_ delta: Int) {
        let order = items
        guard !order.isEmpty else { return }
        let current = focused.flatMap { item in order.firstIndex { $0.id == item.id } } ?? 0
        let next = QuickOpen.movedSelection(from: current, by: delta, count: order.count)
        guard next != current else { return }
        selectedID = order[next].id
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard app.showingSessionSwitcher, !app.hasPresentedSheet, app.alert == nil else { return false }
        switch event.keyCode {
        case 125: move(1); return true
        case 126: move(-1); return true
        case 53: dismiss(); return true
        case 36, 76:
            if let item = focused { app.openSession(item) }
            return true
        default:
            return false
        }
    }

    private func dismiss() {
        app.dismissSessionSwitcher()
    }
}
