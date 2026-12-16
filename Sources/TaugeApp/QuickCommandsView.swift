import AppKit
import SwiftUI
import TaugeKit

/// The quick-command palette (⌘⇧K): a searchable deck of saved command
/// templates. Return pastes the highlighted body into the active terminal and
/// never sends Return, so multi-line snippets cannot run by accident.
struct QuickCommandsView: View {
    private static let listViewportHeight: CGFloat = 318
    private static let previewHeight: CGFloat = 108

    @EnvironmentObject private var app: AppState
    @ViewState private var query = ""
    @ViewState private var selectedID: UUID?
    @ViewState private var focusRequest = 0
    @ViewState private var hoveredID: UUID?
    @ViewState private var copiedID: UUID?
    @ViewState private var parameterCommand: QuickCommand?
    @ViewState private var parameterValues: [String: String] = [:]
    @ViewState private var parameterMessage: String?

    private var results: [QuickCommand] {
        app.quickCommandResults(query: query)
    }

    /// The keyboard highlight always follows the current result list, even
    /// when an edit shrinks it under a stale id.
    private var focused: QuickCommand? {
        if let selectedID, let match = results.first(where: { $0.id == selectedID }) {
            return match
        }
        return results.first
    }

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let items = results
        let focusedItem = focused
        GeometryReader { geometry in
            let inset = min(60, geometry.size.height * 0.085)
            let panelHeight = geometry.size.height - inset - 22
            ZStack(alignment: .top) {
                Color.black.opacity(0.2)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { dismiss() }

                panel(items: items, focused: focusedItem, panelHeight: panelHeight)
                    .frame(width: min(700, max(0, geometry.size.width - 30)))
                    .padding(.top, inset)
                    .transition(.opacity.combined(with: .scale(scale: 0.985, anchor: .top)))
            }
        }
        .onAppear { applyInitialQuery() }
    }

    private func applyInitialQuery() {
        guard let initial = app.quickCommandPaletteQuery else { return }
        app.quickCommandPaletteQuery = nil
        query = initial
        selectedID = nil
        focusRequest += 1
    }

    private func panel(items: [QuickCommand], focused: QuickCommand?, panelHeight: CGFloat) -> some View {
        let available = max(132, panelHeight - 32 - 56 - 108 - 36 - 3)
        let natural = CGFloat(items.count) * 46 + CGFloat(max(0, items.count - 1)) * 3 + 16
        let listHeight: CGFloat
        if app.quickCommands.isEmpty || items.isEmpty {
            listHeight = min(196, available)
        } else {
            listHeight = min(Self.listViewportHeight, max(132, min(natural, available)))
        }
        return VStack(spacing: 0) {
            header
            if let parameterCommand {
                hairline
                parameterEditor(parameterCommand)
                hairline
                parameterFooter(parameterCommand)
            } else {
                searchBar
                hairline
                Group {
                    if app.quickCommands.isEmpty {
                        emptyState
                    } else if items.isEmpty {
                        noMatchState
                    } else {
                        list(items: items, focusedID: focused?.id)
                    }
                }
                .frame(height: listHeight)
                .animation(.easeOut(duration: 0.14), value: listHeight)

                hairline
                preview(focused)
                hairline
                footer
            }
        }
        .background {
            ZStack {
                LinearGradient(colors: [Theme.cardTop, Theme.cardBottom],
                               startPoint: .top,
                               endPoint: .bottom)
                RadialGradient(colors: [Theme.accent.opacity(0.10), .clear],
                               center: .topLeading,
                               startRadius: 0,
                               endRadius: 300)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.22), radius: 26, y: 14)
        .shadow(color: Theme.shadow, radius: 4, y: 2)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 7) {
            QuickCommandGlyph(size: 11, tint: Theme.accent)
            Text(L("快捷命令"))
                .font(.system(size: 11.5, weight: .semibold))
            Text("QUICK COMMANDS")
                .font(TechFont.mono(7.5, .semibold))
                .tracking(1.15)
                .foregroundStyle(Theme.secondary.opacity(0.62))
            Text("·")
                .font(TechFont.mono(8))
                .foregroundStyle(Theme.secondary.opacity(0.45))
            Text(L("%d 条命令", app.quickCommands.count))
                .font(TechFont.mono(8.5))
                .foregroundStyle(Theme.secondary)
            Spacer(minLength: 8)
            targetChip
        }
        .padding(.horizontal, 16)
        .frame(height: 32)
        .background(Theme.headerBackground.opacity(0.62))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.separator.opacity(0.55)).frame(height: 0.5)
        }
    }

    private var targetChip: some View {
        let connected = app.canPasteQuickCommand
        let title = app.activeTerminalTab?.title ?? L("当前终端")
        return HStack(spacing: 5) {
            Circle()
                .fill(connected ? Theme.success : Theme.warning)
                .frame(width: 5, height: 5)
                .shadow(color: (connected ? Theme.success : Theme.warning).opacity(0.55), radius: 2.5)
            Text(connected ? L("粘贴到 %@", title) : L("未连接终端"))
                .font(TechFont.mono(8.5, .medium))
                .lineLimit(1)
        }
        .foregroundStyle(connected ? Theme.secondary : Theme.warning)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Theme.tagBackground, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(Theme.hairline.opacity(connected ? 0.8 : 0.4), lineWidth: 0.6)
        }
        .help(connected ? L("命令将粘贴到“%@”的当前光标位置", title) : L("先打开并连接一个终端标签"))
        .accessibilityLabel(connected ? L("粘贴到 %@", title) : L("未连接终端"))
    }

    // MARK: - Search

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .accessibilityHidden(true)
            QuickOpenSearchField(query: query, onChange: setQuery, onKeyDown: handleKey,
                                 focusRequest: focusRequest,
                                 placeholder: L("搜索名称、命令或标签"))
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
                .accessibilityLabel(L("清空搜索"))
            }
            if isSearching {
                Text(L("%d 个结果", results.count))
                    .font(TechFont.mono(8.5))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize()
            }
            Button(action: dismiss) {
                Text("esc")
                    .font(TechFont.mono(10, .medium))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 33, height: 25)
                    .background(Theme.fieldBackground, in: RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Theme.cardStroke, lineWidth: 0.8)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("关闭"))
            .accessibilityLabel(L("关闭"))
        }
        .padding(.leading, 16)
        .padding(.trailing, 13)
        .frame(height: 56)
        .background(Theme.panelBackground.opacity(0.45))
    }

    private var hairline: some View {
        Rectangle()
            .fill(Theme.separator)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    // MARK: - List

    private func list(items: [QuickCommand], focusedID: UUID?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(items) { command in
                        row(command,
                            isFocused: command.id == focusedID,
                            isHovered: command.id == hoveredID,
                            isCopied: command.id == copiedID)
                            .id(command.id)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity)
            .onChange(of: focusedID) { id in
                if let id { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) } }
            }
            .onChange(of: query) { _ in
                if let id = focusedID { proxy.scrollTo(id, anchor: .top) }
            }
        }
    }

    private func row(_ command: QuickCommand,
                     isFocused: Bool,
                     isHovered: Bool,
                     isCopied: Bool) -> some View {
        Button {
            app.pasteQuickCommand(command)
        } label: {
            HStack(spacing: 10) {
                QuickCommandGlyphTile(size: 26,
                                      tint: isFocused ? Theme.accent : Theme.secondary,
                                      hovered: isFocused || isHovered)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(command.trimmedName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        ForEach(command.tags.prefix(3), id: \.self) { tag in
                            TechTag(text: tag, maxCharacters: 16)
                        }
                    }
                    HStack(spacing: 5) {
                        Text("›")
                            .font(TechFont.mono(9, .semibold))
                            .foregroundStyle(isFocused ? Theme.accent : Theme.secondary.opacity(0.65))
                        Text(command.previewLine)
                            .font(TechFont.mono(10))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if isCopied {
                    TechTag(text: L("已复制"), systemName: "checkmark", tint: Theme.success)
                } else if command.useCount > 0 {
                    Text("×\(command.useCount)")
                        .font(TechFont.mono(8.5, .medium))
                        .foregroundStyle(Theme.secondary.opacity(0.8))
                        .padding(.horizontal, 3)
                }
                if isFocused, !isCopied {
                    SearchKeycap(keys: "↩")
                        .foregroundStyle(Theme.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 46)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(rowFill(isFocused: isFocused, isHovered: isHovered))
            }
            .overlay(alignment: .leading) {
                if isFocused {
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(Theme.accent)
                        .frame(width: 2.5, height: 20)
                        .padding(.leading, 2)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isFocused ? Theme.accent.opacity(0.32) : .clear, lineWidth: 0.8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("quick-command-" + command.id.uuidString)
        .accessibilityAddTraits(isFocused ? .isSelected : [])
        .onHover { inside in
            if inside {
                hoveredID = command.id
            } else if hoveredID == command.id {
                hoveredID = nil
            }
        }
        .help(command.note.isEmpty ? command.command : command.note + "\n\n" + command.command)
    }

    private func rowFill(isFocused: Bool, isHovered: Bool) -> AnyShapeStyle {
        if isFocused {
            return AnyShapeStyle(LinearGradient(colors: [Theme.accent.opacity(0.16),
                                                         Theme.accent.opacity(0.05)],
                                                startPoint: .leading,
                                                endPoint: .trailing))
        }
        return AnyShapeStyle(isHovered ? Theme.rowHover : Color.clear)
    }

    // MARK: - Parameters

    private func parameterEditor(_ command: QuickCommand) -> some View {
        let parameters = command.effectiveParameters
        let rendered = command.rendered(values: parameterValues)
        return ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(command.name)
                        .font(.system(size: 13, weight: .semibold))
                    Text(L("填写参数后粘贴到终端，不会自动回车。"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.secondary)
                }
                ForEach(parameters) { parameter in
                    HStack(spacing: 8) {
                        Text(parameter.name)
                            .font(TechFont.mono(10.5, .semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(width: 110, alignment: .leading)
                        if parameter.normalizedOptions.isEmpty {
                            TextField(L("输入值"), text: valueBinding(for: parameter))
                                .textFieldStyle(.plain)
                                .font(TechFont.mono(10.5))
                                .padding(.horizontal, 8)
                                .frame(height: 26)
                                .background(Theme.fieldBackground, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(Theme.separator, lineWidth: 0.8))
                                .onSubmit { pasteParameterized(command) }
                        } else {
                            Picker("", selection: valueBinding(for: parameter, fallback: parameter.normalizedOptions.first ?? "")) {
                                ForEach(parameter.normalizedOptions, id: \.self) { option in
                                    Text(option).tag(option)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 220)
                        }
                        Spacer(minLength: 0)
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("将要粘贴"))
                        .font(TechFont.mono(8.5, .semibold))
                        .tracking(0.8)
                        .foregroundStyle(Theme.secondary)
                    Text(rendered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? " " : rendered)
                        .font(TechFont.mono(10.5))
                        .foregroundStyle(Color.primary)
                        .lineLimit(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Theme.fieldBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Theme.separator.opacity(0.8), lineWidth: 0.7))
                }
                if let parameterMessage {
                    Text(parameterMessage)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.warning)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .frame(maxHeight: 250)
        .onExitCommand { closeParameterForm() }
    }

    private func parameterFooter(_ command: QuickCommand) -> some View {
        let missing = command.missingParameters(values: parameterValues)
        return HStack(spacing: 10) {
            SearchShortcutHint(keys: "↩", title: L("粘贴"))
            SearchShortcutHint(keys: "esc", title: L("返回"))
            if !missing.isEmpty {
                Text(L("还缺 %d 个参数", missing.count))
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.warning)
            }
            Spacer(minLength: 0)
            Button(L("返回")) { closeParameterForm() }
                .buttonStyle(.plain)
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.secondary)
            TechActionButton(title: L("粘贴"), kind: .primary, height: 24) {
                pasteParameterized(command)
            }
            .disabled(!missing.isEmpty)
            .opacity(missing.isEmpty ? 1 : 0.45)
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Theme.tabRailBackground.opacity(0.8))
    }

    private func valueBinding(for parameter: QuickCommandParameter, fallback: String = "") -> Binding<String> {
        Binding(
            get: {
                if let existing = parameterValues[parameter.name], !existing.isEmpty || !parameter.defaultValue.isEmpty {
                    return existing.isEmpty ? parameter.defaultValue : existing
                }
                return parameter.defaultValue.isEmpty ? fallback : parameter.defaultValue
            },
            set: { parameterValues[parameter.name] = $0 }
        )
    }

    private func closeParameterForm() {
        parameterCommand = nil
        parameterValues = [:]
        parameterMessage = nil
        focusRequest += 1
    }

    // MARK: - Preview

    private func preview(_ command: QuickCommand?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(L("命令预览"))
                    .font(TechFont.mono(8.5, .semibold))
                    .tracking(0.8)
                    .foregroundStyle(Theme.secondary)
                if let command, commandLines(command).count > 1 {
                    TechTag(text: L("多行"), systemName: "text.alignleft")
                }
                Spacer(minLength: 0)
                if let command {
                    Text(L("%d 行", commandLines(command).count))
                        .font(TechFont.mono(8.5))
                        .foregroundStyle(Theme.secondary)
                    Text(L("不会自动回车"))
                        .font(.system(size: 9))
                        .foregroundStyle(Theme.secondary)
                }
            }

            if let command {
                terminalPreview(command)
            } else {
                Text(L("选择一条命令查看内容"))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 9)
        .padding(.bottom, 10)
        .frame(height: Self.previewHeight, alignment: .topLeading)
        .background(Theme.panelBackground.opacity(0.35))
    }

    private func terminalPreview(_ command: QuickCommand) -> some View {
        let lines = commandLines(command)
        let shown = Array(lines.prefix(4))
        let remaining = max(0, lines.count - shown.count)
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                ForEach(Array(shown.indices), id: \.self) { index in
                    Text(String(format: "%02d", index + 1))
                        .font(TechFont.mono(8))
                        .foregroundStyle(Theme.secondary.opacity(0.5))
                }
                if remaining > 0 {
                    Text("··")
                        .font(TechFont.mono(8))
                        .foregroundStyle(Theme.secondary.opacity(0.5))
                }
            }
            .frame(width: 17, alignment: .trailing)

            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : line)
                        .font(TechFont.mono(10.5))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if remaining > 0 {
                    Text(L("… 还有 %d 行", remaining))
                        .font(TechFont.mono(8.5))
                        .foregroundStyle(Theme.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.fieldBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Theme.separator.opacity(0.8), lineWidth: 0.7)
        }
    }

    /// Normalises CRLF / CR and keeps blank lines so the preview gutter stays
    /// aligned with what the terminal will receive.
    private func commandLines(_ command: QuickCommand) -> [String] {
        var body = command.pastedBody
        if body.isEmpty { return [] }
        body = body.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            SearchShortcutHint(keys: "↑↓", title: L("选择"))
            SearchShortcutHint(keys: "↩", title: L("粘贴"))
            SearchShortcutHint(keys: "⌘E", title: L("编辑"))
            SearchShortcutHint(keys: "⌘N", title: L("新建"))
            Spacer(minLength: 0)
            QuickCommandsIconButton(systemName: copiedID == nil ? "doc.on.doc" : "checkmark",
                                    help: L("复制命令"),
                                    tint: copiedID == nil ? Theme.secondary : Theme.success) {
                copyFocused()
            }
            .disabled(focused == nil)
            .opacity(focused == nil ? 0.4 : 1)
            QuickCommandsIconButton(systemName: "square.and.arrow.down",
                                    help: L("保存上一条命令为快捷命令")) {
                app.saveLastCommandAsQuickCommand()
            }
            QuickCommandsIconButton(systemName: "slider.horizontal.3",
                                    help: L("管理快捷命令…")) {
                app.showQuickCommandManager()
            }
            QuickCommandsIconButton(systemName: "plus",
                                    help: L("新建快捷命令"),
                                    tint: Theme.accent) {
                app.showQuickCommandManager(editing: nil, creating: true)
            }
        }
        .font(.system(size: 10.5))
        .foregroundStyle(Theme.secondary)
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Theme.tabRailBackground.opacity(0.8))
    }

    // MARK: - Empty states

    private var emptyState: some View {
        VStack(spacing: 10) {
            QuickCommandGlyphTile(size: 46, tint: Theme.secondary)
            VStack(spacing: 3) {
                Text(L("还没有快捷命令"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.primary)
                Text(L("把常用命令存成模板，双击 Control 随时粘贴到当前终端。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
            }
            TechActionButton(systemName: "plus",
                             title: L("新建快捷命令"),
                             kind: .primary,
                             height: 28) {
                app.showQuickCommandManager(editing: nil, creating: true)
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noMatchState: some View {
        VStack(spacing: 9) {
            TechIconTile(systemName: "magnifyingglass", tint: Theme.secondary, size: 42)
            VStack(spacing: 3) {
                Text(L("没有匹配的快捷命令"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.primary)
                Text(L("换个关键词，或新建一条命令。"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondary)
            }
            TechActionButton(title: L("清空搜索"), kind: .secondary, height: 26) {
                setQuery("")
                focusRequest += 1
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Interaction

    private func setQuery(_ text: String) {
        guard query != text else { return }
        query = text
        selectedID = nil
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard app.showingQuickCommands, !app.hasPresentedSheet, app.alert == nil else { return false }
        if parameterCommand != nil {
            switch event.keyCode {
            case 53: closeParameterForm(); return true
            case 36, 76:
                if let command = parameterCommand { pasteParameterized(command) }
                return true
            default:
                return false
            }
        }
        switch event.keyCode {
        case 125: move(1); return true
        case 126: move(-1); return true
        case 53: dismiss(); return true
        case 36, 76: activateFocused(); return true
        default:
            break
        }
        if event.modifierFlags.contains(.command) {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "e":
                if let focused { app.showQuickCommandManager(editing: focused.id) }
                return true
            case "n":
                app.showQuickCommandManager(editing: nil, creating: true)
                return true
            case "s":
                app.saveLastCommandAsQuickCommand()
                return true
            default:
                return false
            }
        }
        return false
    }

    private func move(_ delta: Int) {
        let order = results
        guard !order.isEmpty else { return }
        let currentID = focused?.id
        let current = currentID.flatMap { id in order.firstIndex { $0.id == id } } ?? 0
        let next = QuickOpen.movedSelection(from: current, by: delta, count: order.count)
        guard next != current else { return }
        withAnimation(.easeOut(duration: 0.1)) {
            selectedID = order[next].id
        }
    }

    private func activateFocused() {
        guard let command = focused else { return }
        beginActivation(command)
    }

    private func beginActivation(_ command: QuickCommand) {
        if command.usesParameters {
            var values: [String: String] = [:]
            for parameter in command.effectiveParameters where !parameter.defaultValue.isEmpty {
                values[parameter.name] = parameter.defaultValue
            }
            parameterCommand = command
            parameterValues = values
            parameterMessage = nil
        } else {
            app.pasteQuickCommand(command)
        }
    }

    private func pasteParameterized(_ command: QuickCommand) {
        let missing = command.missingParameters(values: parameterValues)
        guard missing.isEmpty else {
            parameterMessage = L("请填写参数：%@", missing.joined(separator: "、"))
            return
        }
        var rendered = command
        rendered.command = command.rendered(values: parameterValues)
        rendered.parameters = []
        parameterCommand = nil
        parameterValues = [:]
        parameterMessage = nil
        app.pasteQuickCommand(rendered)
    }

    private func copyFocused() {
        guard let command = focused else { return }
        app.copyQuickCommand(command)
        withAnimation(.easeOut(duration: 0.12)) { copiedID = command.id }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            if copiedID == command.id {
                withAnimation(.easeOut(duration: 0.2)) { copiedID = nil }
            }
        }
    }

    private func dismiss() {
        app.dismissQuickCommands()
    }
}

private struct QuickCommandsIconButton: View {
    var systemName: String
    var help: String
    var tint: Color = Theme.secondary
    var action: () -> Void

    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background {
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .fill(hovering ? Theme.rowHover : Color.clear)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        .strokeBorder(hovering ? Theme.hairline : .clear, lineWidth: 0.7)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.1)) { hovering = inside }
        }
        .help(help)
        .accessibilityLabel(help)
    }
}
