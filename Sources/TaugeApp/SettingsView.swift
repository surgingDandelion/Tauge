import SwiftUI
import AppKit
import TaugeKit

struct SettingsView: View {
    @EnvironmentObject private var app: AppState
    @ObservedObject private var updater = UpdateController.shared
    @ViewState private var selectedSection = SettingsSection.general
    @ViewState private var hoveredSection: SettingsSection?
    @ViewState private var editingProxyDraft: ProxyConfig?
    @ViewState private var expandedTestProxyID: UUID?
    @ViewState private var cliInstallMessage: String?
    @ViewState private var commandDraft: QuickCommand?
    @ViewState private var commandOriginal: QuickCommand?
    @ViewState private var commandTagsText = ""
    @ViewState private var commandIsNew = false
    @ViewState private var commandError: String?
    @ViewState private var commandPendingDelete: QuickCommand?
    @ViewState private var recentlySavedCommandID: UUID?
    @ViewState private var scrollToTopRequest = 0
    @ViewState private var commandBodyFocused = false
    @FocusState private var focusedCommandField: CommandField?
    private let onClose: (() -> Void)?

    private enum CommandField: Hashable {
        case name, tags, note, body
    }

    init(onClose: (() -> Void)? = nil) {
        self.onClose = onClose
    }

    enum SettingsSection: String, CaseIterable, Identifiable {
        case general, appearance, terminal, commands, transfer, proxies, security, shortcuts, advanced, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: return L("通用")
            case .appearance: return L("外观")
            case .terminal: return L("终端")
            case .commands: return L("快捷命令")
            case .transfer: return L("传输")
            case .proxies: return L("代理")
            case .security: return L("安全")
            case .shortcuts: return L("快捷键")
            case .advanced: return L("高级")
            case .about: return L("关于")
            }
        }
        var symbol: String {
            switch self {
            case .general: return "gearshape"
            case .appearance: return "paintpalette"
            case .terminal: return "terminal"
            case .commands: return "chevron.left.forwardslash.chevron.right"
            case .transfer: return "arrow.up.arrow.down"
            case .proxies: return "network"
            case .security: return "lock.shield"
            case .shortcuts: return "keyboard"
            case .advanced: return "wrench.and.screwdriver"
            case .about: return "info.circle"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let onClose {
                header(onClose: onClose)
                Theme.separator.frame(height: 1)
            }
            HStack(spacing: 0) {
                sidebar
                Theme.separator.frame(width: 1)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 19) {
                            Text(selectedSection.title)
                                .font(.system(size: 24, weight: .semibold))
                                .accessibilityAddTraits(.isHeader)
                            switch selectedSection {
                            case .general: generalSection
                            case .appearance: appearanceSection
                            case .terminal: terminalSection
                            case .commands: commandsSection
                            case .transfer: transferSection
                            case .proxies: proxiesSection
                            case .security: securitySection
                            case .shortcuts: shortcutsSection
                            case .advanced: advancedSection
                            case .about: aboutSection
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 29)
                        .padding(.vertical, 24)
                        .id("settings-top")
                    }
                    .onChange(of: scrollToTopRequest) { _ in
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo("settings-top", anchor: .top)
                        }
                    }
                }
                .id(selectedSection)
                .controlSize(.small)
                .accessibilityIdentifier("tauge-settings-content-\(selectedSection.rawValue)")
            }
        }
        .background(Theme.windowBackground)
        .frame(width: 740, height: 560)
        // A nested sheet: the settings sheet already owns the window's single
        // presentation slot, so proxy editing here must not go through the
        // ContentView router.
        .sheet(item: $editingProxyDraft) { draft in
            ProxyEditorView(
                proxy: draft,
                onSave: { _ in editingProxyDraft = nil },
                onCancel: { editingProxyDraft = nil }
            )
            .environmentObject(app)
        }
        .onAppear { applyPendingNavigation() }
        .confirmationDialog(L("删除快捷命令？"),
                            isPresented: Binding(get: { commandPendingDelete != nil },
                                                 set: { if !$0 { commandPendingDelete = nil } }),
                            presenting: commandPendingDelete) { command in
            Button(L("删除"), role: .destructive) {
                if commandDraft?.id == command.id { closeCommandEditor() }
                app.deleteQuickCommand(command.id)
                commandPendingDelete = nil
            }
            Button(L("取消"), role: .cancel) { commandPendingDelete = nil }
        } message: { command in
            Text(L("「%@」将从快捷命令中移除。", command.trimmedName))
        }
    }

    private func header(onClose: @escaping () -> Void) -> some View {
        HStack(spacing: 9) {
            Button {
                guard canReplaceCommandDraft() else { return }
                onClose()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(Theme.tabRailBackground, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.separator))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(L("返回")))
            .help(L("返回"))
            Text(L("设置"))
                .font(.system(size: 15, weight: .semibold))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 17)
        .frame(height: 49)
        .background(Theme.windowBackground)
    }

    private var sidebar: some View {
        ScrollView {
            VStack(spacing: 3) {
                ForEach(SettingsSection.allCases) { section in
                    let selected = selectedSection == section
                    Button { selectedSection = section } label: {
                        HStack(spacing: 8) {
                            Group {
                                if section == .commands {
                                    QuickCommandGlyph(size: 9.5,
                                                      tint: selected ? Theme.accent : Theme.secondary)
                                } else {
                                    Image(systemName: section.symbol)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(selected ? Theme.accent : Theme.secondary)
                                }
                            }
                            .frame(width: 17)
                            Text(section.title)
                                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        }
                        .padding(.horizontal, 9)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                        .background(selected ? Theme.rowSelection : (hoveredSection == section ? Theme.rowHover : .clear),
                                    in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { hoveredSection = section }
                        else if hoveredSection == section { hoveredSection = nil }
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("tauge-settings-section-\(section.rawValue)")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 14)
        }
        .frame(width: 146)
        .background(Theme.sidebarBackground)
    }

    // MARK: - General

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            settingsGroup(L("界面")) {
                row(L("语言")) {
                    Picker(L("语言"), selection: binding(\.language)) {
                        ForEach(TaugeLanguage.allCases) { language in
                            Text(language.displayName).tag(language.rawValue)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 153)
                }
                row(L("默认视图")) {
                    Picker(L("默认视图"), selection: Binding(get: { app.settings.navigationMode },
                                                          set: { app.toggleBoard($0 == "board") })) {
                        Text(L("标签视图")).tag("tabs")
                        Text(L("工作区视图")).tag("board")
                    }
                    .labelsHidden()
                    .frame(width: 153)
                }
                toggleRow(L("侧边栏"), detail: L("显示起始页连接库（⌘B）"),
                          isOn: Binding(get: { app.settings.startPageSidebarVisible }, set: { app.toggleSidebar($0) }))
            }
            settingsGroup(L("会话")) {
                toggleRow(L("关闭窗口时"), detail: L("运行中的会话需要确认"), isOn: binding(\.confirmCloseRunning))
                toggleRow(L("自动重连"), detail: L("网络中断后指数退避重连"), isOn: binding(\.autoReconnect))
                toggleRow(L("恢复上次目录"), detail: L("每个终端标签和工作区窗格分别记住自己的目录，互不影响。"),
                          isOn: binding(\.restoreLastDirectory))
                toggleRow(L("长命令通知"), detail: L("命令在后台运行超过阈值后，完成时发送系统通知。"),
                          isOn: notificationsBinding)
                row(L("通知阈值")) {
                    Picker(L("通知阈值"), selection: binding(\.notificationThresholdSeconds)) {
                        Text(L("5 秒")).tag(5)
                        Text(L("10 秒")).tag(10)
                        Text(L("30 秒")).tag(30)
                        Text(L("60 秒")).tag(60)
                    }
                    .labelsHidden()
                    .frame(width: 110)
                    .disabled(!app.settings.commandNotifications)
                }
                toggleRow(L("粘性命令条"), detail: L("向上滚动查看历史输出时，在终端顶部固定当前命令。"),
                          isOn: binding(\.stickyCommandHeader))
            }
            settingsGroup(L("更新与集成")) {
                toggleRow(L("自动检查更新"), detail: L("每半小时检查一次 GitHub 发布"), isOn: binding(\.automaticallyChecksForUpdates))
                toggleRow(L("MCP 通道"),
                          detail: L("开启后，Tauge 提供本地 MCP 命令通道，复用当前主机目录、凭据库和 SSH 连接能力。"),
                          isOn: binding(\.mcpEnabled))
                row("tauge mcp", detail: L("连接方式为本地 stdio，不监听 TCP 端口，也不需要地址和端口。")) {
                    HStack(spacing: 7) {
                        Button(action: copyMCPCommand) {
                            Label(L("复制命令"), systemImage: "doc.on.doc")
                        }
                        Button(L("安装 tauge 命令"), action: installCLI)
                    }
                }
                if let cliInstallMessage {
                    note(cliInstallMessage)
                        .textSelection(.enabled)
                }
            }
            settingsGroup(L("隐私")) {
                note(L("主机信息、凭据与会话内容只保存在本机，不会上传。"))
            }
        }
    }

    // MARK: - Appearance

    private enum AppearanceChoice: String, CaseIterable, Identifiable {
        case system, light, dark

        var id: String { rawValue }

        var title: String {
            switch self {
            case .system: return L("跟随系统")
            case .light: return L("浅色")
            case .dark: return L("深色")
            }
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            settingsGroup(L("主题")) {
                HStack(spacing: 12) {
                    ForEach(AppearanceChoice.allCases) { appearance in
                        let selected = app.settings.appearance == appearance.rawValue
                        Button {
                            binding(\.appearance).wrappedValue = appearance.rawValue
                        } label: {
                            VStack(spacing: 7) {
                                appearanceSample(appearance)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .strokeBorder(selected ? Theme.accent : Theme.cardStroke, lineWidth: selected ? 1.5 : 1)
                                    )
                                Text(appearance.title)
                                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(appearance.title))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
            }
            settingsGroup(L("终端外观")) {
                row(L("终端配色")) {
                    Picker(L("终端配色"), selection: binding(\.terminalThemeName)) {
                        ForEach(TerminalThemeCatalog.names, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 153)
                }
                row(L("背景透明度")) {
                    HStack(spacing: 8) {
                        Slider(value: binding(\.terminalBackgroundOpacity), in: 0.6...1.0)
                            .accessibilityLabel(Text(L("背景透明度")))
                            .frame(width: 130)
                        Text(String(format: "%.0f%%", app.settings.terminalBackgroundOpacity * 100))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.secondary)
                            .frame(minWidth: 34, alignment: .trailing)
                    }
                }
            }
            settingsGroup(L("会话与命令块")) {
                toggleRow(L("终端卡片边框"), detail: L("把单个标签的终端放进圆角卡片，留出窗口边距。"),
                          isOn: binding(\.terminalCardFrame))
                toggleRow(L("非活动窗格变暗"), detail: L("工作区里没有焦点的窗格整体变暗，突出当前窗格。"),
                          isOn: binding(\.dimInactivePanes))
                toggleRow(L("鼠标悬停聚焦窗格"), detail: L("指针移到哪个窗格，键盘焦点就跟到哪个窗格。"),
                          isOn: binding(\.focusFollowsMouse))
                toggleRow(L("命令分隔线"), detail: L("在每条命令之间画分隔线，失败的命令块标红。需要远程 shell 的命令标记。"),
                          isOn: binding(\.commandBlockDividers))
                toggleRow(L("竖向会话栏"), detail: L("在左侧常驻列出所有标签和窗格，显示状态、目录和正在运行的命令（⌘B）。"),
                          isOn: sessionRailBinding)
            }
            settingsGroup(L("文件树与编辑器")) {
                toggleRow(L("文件树跟随终端目录"), detail: L("终端里 cd 到别的目录后，左侧文件树自动换根。"),
                          isOn: binding(\.followTerminalDirectory))
                toggleRow(L("显示 Git 状态"), detail: L("在文件树里显示分支和文件状态角标，并为变更文件提供只读 Diff。"),
                          isOn: binding(\.fileTreeGitBadges))
                toggleRow(L("打开文本文件直接编辑"), detail: L("关闭时先显示只读预览，再点“编辑”进入编辑。"),
                          isOn: binding(\.editorOpenInEditMode))
                toggleRow(L("自动换行"), detail: L("预览和编辑器里的长行自动折行。"),
                          isOn: binding(\.editorAutoWrap))
                row(L("编辑器字号")) {
                    Picker(L("编辑器字号"), selection: binding(\.editorFontSize)) {
                        ForEach([11, 12, 13, 14, 15, 16], id: \.self) { size in
                            Text("\(size) pt").tag(size)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 100)
                }
                row(L("缩进宽度")) {
                    Picker(L("缩进宽度"), selection: binding(\.editorTabWidth)) {
                        ForEach([2, 4, 8], id: \.self) { width in
                            Text("\(width)").tag(width)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 100)
                }
            }
        }
    }

    private var sessionRailBinding: Binding<Bool> {
        Binding(
            get: { app.fileScope.railVisible },
            set: { app.toggleSessionRail($0) }
        )
    }

    private func appearanceSample(_ appearance: AppearanceChoice) -> some View {
        Group {
            if appearance == .system {
                HStack(spacing: 0) {
                    appearanceWindow(dark: false)
                    appearanceWindow(dark: true)
                }
            } else {
                appearanceWindow(dark: appearance == .dark)
            }
        }
        .frame(height: 65)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }

    private func appearanceWindow(dark: Bool) -> some View {
        let surface = dark ? Color(nsColor: NSColor(srgbRed: 0.13, green: 0.15, blue: 0.18, alpha: 1)) : Color.white
        let chrome = dark ? Color.white.opacity(0.09) : Color.black.opacity(0.045)
        let line = dark ? Color.white.opacity(0.18) : Color.black.opacity(0.14)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                ForEach(0..<3) { _ in
                    Circle().fill(line).frame(width: 3, height: 3)
                }
            }
            .padding(.leading, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 13)
            .background(chrome)
            Rectangle().fill(line).frame(height: 0.5)
            HStack(spacing: 7) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(0..<3) { _ in
                        Capsule().fill(line).frame(width: 13, height: 2)
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: 24)
                .padding(.top, 7)
                .background(chrome)
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(line).frame(width: 20, height: 3)
                    Capsule().fill(line).frame(maxWidth: 43).frame(height: 2)
                    Capsule().fill(line).frame(maxWidth: 32).frame(height: 2)
                    Spacer(minLength: 0)
                }
                .padding(.top, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(surface)
    }

    // MARK: - Terminal

    private var terminalSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            settingsGroup {
                row(L("字体")) {
                    Picker(L("字体"), selection: binding(\.terminalFontFamily)) {
                        ForEach(["SF Mono", "Menlo", "Monaco", "JetBrains Mono", "Fira Code", "Hack"], id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 153)
                }
                row(L("字号")) {
                    HStack(spacing: 8) {
                        Text("\(Int(app.settings.terminalFontSize)) pt")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.secondary)
                        Stepper(L("字号"), value: binding(\.terminalFontSize), in: 9...28)
                            .labelsHidden()
                    }
                }
                row(L("行高")) {
                    HStack(spacing: 8) {
                        Slider(value: binding(\.terminalLineHeight), in: 0.9...1.6)
                            .accessibilityLabel(Text(L("行高")))
                            .frame(width: 130)
                        Text(String(format: "%.2f", app.settings.terminalLineHeight))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.secondary)
                            .frame(minWidth: 34, alignment: .trailing)
                    }
                }
                row(L("回滚行数")) {
                    Picker(L("回滚行数"), selection: binding(\.scrollbackLines)) {
                        Text("1,000").tag(1000)
                        Text("5,000").tag(5000)
                        Text("10,000").tag(10000)
                        Text("50,000").tag(50000)
                    }
                    .labelsHidden()
                    .frame(width: 153)
                }
            }
            settingsGroup(L("输入与剪贴板")) {
                toggleRow(L("Option 键"), detail: L("作为 Meta 键发送"), isOn: binding(\.optionAsMeta))
                toggleRow(L("复制"), detail: L("选中即复制"), isOn: binding(\.copyOnSelect))
                toggleRow(L("粘贴"), detail: L("多行粘贴前确认"), isOn: binding(\.confirmMultilinePaste))
                toggleRow(L("命令广播"),
                          detail: L("开启后，在任一窗格输入的内容会同时发送给其他已连接窗格。默认关闭，工作区标题栏的「广播」开关可以随时切换。"),
                          isOn: binding(\.broadcastInput))
            }
        }
    }

    // MARK: - Quick commands

    private var commandsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if commandDraft != nil {
                commandEditor
            }
            settingsGroup(L("命令模板")) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("%d 条命令", app.quickCommands.count))
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(L("双击 Control 唤出，选中后直接粘贴到当前终端，不会自动回车。"))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.secondary)
                    }
                    Spacer(minLength: 0)
                    QuickCommandNewButton { beginNewCommand() }
                }
                .padding(.vertical, 9)

                if app.quickCommands.isEmpty {
                    commandEmptyCard
                } else {
                    VStack(spacing: 7) {
                        ForEach(app.quickCommands) { command in
                            commandCard(command)
                        }
                    }
                    .padding(.vertical, 9)
                }
            }
            note(L("快捷命令保存在本地目录库中；多行命令会原样粘贴，执行仍由你在终端里确认。"))
        }
    }

    private var commandEmptyCard: some View {
        HStack(spacing: 11) {
            QuickCommandGlyphTile(size: 34, tint: Theme.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("还没有快捷命令"))
                    .font(.system(size: 12.5, weight: .semibold))
                Text(L("新建一条，之后双击 Control 即可粘贴到当前终端。"))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.fieldBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.hairline.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        .padding(.bottom, 10)
    }

    private func commandCard(_ command: QuickCommand) -> some View {
        QuickCommandLibraryCard(command: command,
                                isEditing: commandDraft?.id == command.id,
                                isSaved: recentlySavedCommandID == command.id,
                                onEdit: { beginEditCommand(command) },
                                onDelete: { commandPendingDelete = command })
    }

    private var commandEditor: some View {
        let isNew = commandIsNew
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                QuickCommandGlyphTile(size: 26, tint: Theme.accent, hovered: true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(isNew ? L("新建快捷命令") : L("编辑快捷命令"))
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(L("模板会原样粘贴到终端，不会自动回车"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 0)
                if commandDraftIsDirty {
                    TechTag(text: L("未保存"), systemName: "circle.fill", tint: Theme.warning)
                }
                PaneIconButton(systemName: "xmark",
                               help: L("关闭")) {
                    requestCloseCommandEditor()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Theme.headerBackground.opacity(0.55))

            Theme.separator.frame(height: 1)

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    commandField(L("名称")) {
                        commandTextInput(L("例如：查看 Nginx 错误日志"),
                                         text: commandBinding(\.name),
                                         field: .name)
                    }
                    commandField(L("标签（逗号分隔）")) {
                        commandTextInput(L("例如：日志, nginx"),
                                         text: $commandTagsText,
                                         field: .tags)
                    }
                }

                if !parsedCommandTags.isEmpty {
                    HStack(spacing: 4) {
                        Text(L("标签预览"))
                            .font(TechFont.mono(8, .semibold))
                            .foregroundStyle(Theme.secondary)
                        ForEach(parsedCommandTags, id: \.self) { tag in
                            TechTag(text: tag, tint: Theme.accent)
                        }
                    }
                }

                commandField(L("备注（可选）")) {
                    commandTextInput(L("这条命令适合什么时候用"),
                                     text: commandBinding(\.note),
                                     field: .note)
                }

                commandField(L("命令内容")) {
                    commandEditorHeader
                        .padding(.bottom, 1)
                    commandTextEditor
                }

                if !commandParameters.isEmpty {
                    commandField(L("参数")) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(commandParameters) { parameter in
                                HStack(spacing: 8) {
                                    Text("{{\(parameter.name)}}")
                                        .font(TechFont.mono(10, .semibold))
                                        .foregroundStyle(Theme.accent)
                                        .frame(width: 118, alignment: .leading)
                                        .lineLimit(1)
                                    commandTextInput(L("默认值（可选）"),
                                                     text: parameterBinding(parameter, \.defaultValue),
                                                     field: .name)
                                    commandTextInput(L("枚举选项（逗号分隔，可选）"),
                                                     text: parameterOptionsBinding(parameter),
                                                     field: .tags)
                                }
                            }
                            Text(L("在命令里用双花括号包住参数名，粘贴前会提示填写；枚举选项用逗号分隔。"))
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                }

                if let commandError {
                    Text(commandError)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.danger)
                }

                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    TechActionButton(title: L("取消"),
                                     kind: .ghost,
                                     height: 26) {
                        requestCloseCommandEditor()
                    }
                    .keyboardShortcut(.cancelAction)
                    TechActionButton(systemName: "checkmark",
                                     title: L("保存"),
                                     kind: .primary,
                                     isEnabled: canSaveCommandDraft,
                                     height: 26) {
                        saveCommandDraft()
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                    .help(L("保存（⌘↩）"))
                }
            }
            .padding(14)
        }
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [Theme.cardTop, Theme.cardBottom],
                                     startPoint: .top,
                                     endPoint: .bottom))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(commandDraftIsDirty ? Theme.accent.opacity(0.38) : Theme.cardStroke,
                              lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: Theme.shadow.opacity(0.35), radius: 5, y: 2)
    }

    private func commandField<Content: View>(_ title: String,
                                             @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(TechFont.mono(8.5, .semibold))
                .tracking(0.6)
                .foregroundStyle(Theme.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func commandTextInput(_ placeholder: String,
                                  text: Binding<String>,
                                  field: CommandField) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(Theme.fieldBackground, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(focusedCommandField == field ? Theme.accent.opacity(0.65) : Theme.separator.opacity(0.85),
                                  lineWidth: focusedCommandField == field ? 1 : 0.7)
            }
            .focused($focusedCommandField, equals: field)
    }

    private var commandEditorHeader: some View {
        HStack(spacing: 6) {
            Text("SHELL")
                .font(TechFont.mono(7.5, .semibold))
                .tracking(1.0)
                .foregroundStyle(Theme.secondary.opacity(0.7))
            Text(L("%d 行", commandDraftLineCount))
                .font(TechFont.mono(8.5))
                .foregroundStyle(Theme.secondary)
            Spacer(minLength: 0)
            Text(L("不会自动回车"))
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.secondary)
            SearchShortcutHint(keys: "⌘↩", title: L("保存"))
        }
    }

    private var commandTextEditor: some View {
        ZStack(alignment: .topLeading) {
            CommandTextEditor(text: commandBinding(\.command)) { focused in
                commandBodyFocused = focused
            }
            if commandDraft?.command.isEmpty ?? true {
                Text(L("输入要粘贴到终端的命令…"))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.secondary.opacity(0.7))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 132)
        .background(Theme.fieldBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(commandBodyFocused ? Theme.accent.opacity(0.55) : Theme.separator.opacity(0.85),
                              lineWidth: commandBodyFocused ? 1 : 0.7)
        }
    }

    private var commandParameters: [QuickCommandParameter] {
        let draft = commandDraft
        return QuickCommand.syncedParameters(existing: draft?.parameters ?? [], command: draft?.command ?? "")
    }

    private func parameterBinding(_ parameter: QuickCommandParameter,
                                  _ keyPath: WritableKeyPath<QuickCommandParameter, String>) -> Binding<String> {
        Binding(
            get: { commandParameters.first { $0.name == parameter.name }?[keyPath: keyPath] ?? parameter[keyPath: keyPath] },
            set: { value in
                guard var draft = commandDraft else { return }
                var list = QuickCommand.syncedParameters(existing: draft.parameters, command: draft.command)
                guard let index = list.firstIndex(where: { $0.name == parameter.name }) else { return }
                list[index][keyPath: keyPath] = value
                draft.parameters = list
                commandDraft = draft
                commandError = nil
            }
        )
    }

    private func parameterOptionsBinding(_ parameter: QuickCommandParameter) -> Binding<String> {
        Binding(
            get: { commandParameters.first { $0.name == parameter.name }?.options.joined(separator: ", ") ?? "" },
            set: { value in
                guard var draft = commandDraft else { return }
                var list = QuickCommand.syncedParameters(existing: draft.parameters, command: draft.command)
                guard let index = list.firstIndex(where: { $0.name == parameter.name }) else { return }
                var seen = Set<String>()
                var options: [String] = []
                for raw in value.split(whereSeparator: { $0 == "," || $0 == "，" || $0.isNewline }) {
                    let option = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !option.isEmpty, seen.insert(option).inserted else { continue }
                    options.append(option)
                }
                list[index].options = options
                draft.parameters = list
                commandDraft = draft
                commandError = nil
            }
        )
    }

    private var parsedCommandTags: [String] {
        QuickCommand.normalizedTags(commandTagsText)
    }

    private var commandDraftLineCount: Int {
        guard let command = commandDraft?.command, !command.isEmpty else { return 0 }
        return command.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    private var canSaveCommandDraft: Bool {
        guard let commandDraft else { return false }
        return !commandDraft.trimmedName.isEmpty
            && !commandDraft.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var commandDraftIsDirty: Bool {
        guard let draft = commandDraft else { return false }
        return commandDraftIsDirty(draft)
    }

    private func commandDraftIsDirty(_ draft: QuickCommand) -> Bool {
        let tags = QuickCommand.normalizedTags(commandTagsText)
        if let original = commandOriginal {
            return draft.name != original.name
                || draft.command != original.command
                || draft.note != original.note
                || tags != original.tags
                || QuickCommand.syncedParameters(existing: draft.parameters, command: draft.command) != original.parameters
        }
        return !draft.trimmedName.isEmpty
            || !draft.command.isEmpty
            || !draft.note.isEmpty
            || !tags.isEmpty
            || !QuickCommand.parameterNames(in: draft.command).isEmpty
    }

    private func commandBinding(_ keyPath: WritableKeyPath<QuickCommand, String>) -> Binding<String> {
        Binding(
            get: { commandDraft?[keyPath: keyPath] ?? "" },
            set: { value in
                guard var draft = commandDraft else { return }
                draft[keyPath: keyPath] = value
                commandDraft = draft
                commandError = nil
            }
        )
    }

    private func focusCommandField(_ field: CommandField) {
        DispatchQueue.main.async { focusedCommandField = field }
    }

    private func beginNewCommand() {
        guard canReplaceCommandDraft() else { return }
        selectedSection = .commands
        commandDraft = QuickCommand(name: "", command: "")
        commandOriginal = nil
        commandTagsText = ""
        commandIsNew = true
        commandError = nil
        scrollToTopRequest += 1
        focusCommandField(.name)
    }

    private func beginEditCommand(_ command: QuickCommand) {
        if commandDraft?.id == command.id, !commandIsNew {
            scrollToTopRequest += 1
            focusCommandField(.name)
            return
        }
        guard canReplaceCommandDraft() else { return }
        selectedSection = .commands
        commandDraft = command
        commandOriginal = command
        commandTagsText = command.tags.joined(separator: ", ")
        commandIsNew = false
        commandError = nil
        scrollToTopRequest += 1
        focusCommandField(.name)
    }

    private func requestCloseCommandEditor() {
        guard canReplaceCommandDraft() else { return }
        closeCommandEditor()
    }

    private func canReplaceCommandDraft() -> Bool {
        guard let draft = commandDraft, commandDraftIsDirty(draft) else { return true }
        let alert = NSAlert()
        alert.messageText = L("放弃未保存的修改？")
        alert.informativeText = L("快捷命令的修改还没有保存。")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("继续编辑"))
        alert.addButton(withTitle: L("放弃修改"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func closeCommandEditor() {
        commandDraft = nil
        commandOriginal = nil
        commandTagsText = ""
        commandError = nil
        focusedCommandField = nil
        commandBodyFocused = false
    }

    private func saveCommandDraft() {
        guard var draft = commandDraft else { return }
        draft.tags = QuickCommand.normalizedTags(commandTagsText)
        draft.parameters = QuickCommand.syncedParameters(existing: draft.parameters, command: draft.command)
        if draft.trimmedName.isEmpty {
            commandError = L("请填写名称")
            return
        }
        if draft.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            commandError = L("请填写命令内容")
            return
        }
        if app.saveQuickCommand(draft, isNew: commandIsNew) {
            let savedID = draft.id
            closeCommandEditor()
            flashSaved(savedID)
        }
    }

    private func flashSaved(_ id: UUID) {
        withAnimation(.easeOut(duration: 0.12)) { recentlySavedCommandID = id }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            if recentlySavedCommandID == id {
                withAnimation(.easeOut(duration: 0.2)) { recentlySavedCommandID = nil }
            }
        }
    }

    /// The palette can ask settings to open directly on a command (⌘E) or on
    /// the blank editor (⌘N).
    private func applyPendingNavigation() {
        if let raw = app.pendingSettingsSection {
            app.pendingSettingsSection = nil
            if let section = SettingsSection(rawValue: raw) { selectedSection = section }
        }
        if let id = app.pendingQuickCommandID {
            app.pendingQuickCommandID = nil
            if let command = app.quickCommand(id: id) {
                beginEditCommand(command)
            }
        }
        if app.pendingQuickCommandCreate {
            app.pendingQuickCommandCreate = false
            beginNewCommand()
        }
    }

    // MARK: - Transfer

    private var transferSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            settingsGroup(L("传输任务")) {
                row(L("并发传输")) {
                    Picker(L("并发传输"), selection: binding(\.defaultTransferConcurrency)) {
                        Text("1").tag(1)
                        Text(L("2（推荐）")).tag(2)
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .labelsHidden()
                    .frame(width: 153)
                }
                row(L("失败重试")) {
                    Picker(L("失败重试"), selection: binding(\.transferRetryCount)) {
                        Text("0").tag(0)
                        Text("1").tag(1)
                        Text("2").tag(2)
                        Text(L("3（推荐）")).tag(3)
                        Text("5").tag(5)
                    }
                    .labelsHidden()
                    .frame(width: 153)
                }
                row(L("冲突策略")) {
                    Picker(L("冲突策略"), selection: binding(\.conflictPolicy)) {
                        Text(L("每次都询问")).tag("ask")
                        Text(L("覆盖")).tag("overwrite")
                        Text(L("跳过")).tag("skip")
                        Text(L("重命名")).tag("rename")
                        Text(L("仅较新")).tag("onlyIfNewer")
                    }
                    .labelsHidden()
                    .frame(width: 153)
                }
            }
            settingsGroup(L("上传目录")) {
                note(L("拖拽到侧边栏主机时使用的默认上传目录在主机设置中配置。"))
            }
        }
    }

    // MARK: - Proxies

    private var proxiesSection: some View {
        VStack(alignment: .leading, spacing: 17) {
            settingsGroup(L("代理服务器")) {
                row(L("%d 个代理", app.proxies.count)) {
                    Button(L("新建代理…")) {
                        var proxy = ProxyConfig(name: "HTTP CONNECT", type: .http)
                        proxy.port = ProxyType.http.defaultPort
                        editingProxyDraft = proxy
                    }
                }

                if app.proxies.isEmpty {
                    note(L("还没有代理。新建后可在这里编辑、测试、删除。"))
                } else {
                    ForEach(app.proxies) { proxy in
                        let endpoint = proxy.endpointDescription
                            + (proxy.username.isEmpty ? "" : L(" · 用户 ") + proxy.username)
                        row(proxy.name, detail: endpoint, monospaced: true) {
                            HStack(spacing: 8) {
                                Button(L("编辑")) { editingProxyDraft = proxy }
                                Button(expandedTestProxyID == proxy.id ? L("收起") : L("测试")) {
                                    expandedTestProxyID = expandedTestProxyID == proxy.id ? nil : proxy.id
                                }
                                Button(L("删除")) {
                                    if expandedTestProxyID == proxy.id { expandedTestProxyID = nil }
                                    app.deleteProxy(proxy.id)
                                }
                            }
                        }
                        if expandedTestProxyID == proxy.id {
                            ProxyTestView(proxy: proxy)
                                .environmentObject(app)
                                .padding(.vertical, 10)
                                .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
                        }
                    }
                }
            }
            note(L("代理只用于连接的第一跳 TCP，支持 HTTP CONNECT、SOCKS5 与 SOCKS5（远端 DNS）；HTTPS（TLS）代理暂未实现。")
                 + L("配置了代理的主机不再经过跳板机：代理与跳板机只能二选一。"))
            note(L("提示：连接失败时先点「测试」。它只验证到代理这一段，能把「代理地址/端口不可达」和「代理拒绝这条隧道」分开，")
                 + L("分别对应代理配置问题与目标机/账号问题。"))
        }
    }

    // MARK: - Security

    private var securitySection: some View {
        VStack(alignment: .leading, spacing: 20) {
            settingsGroup(L("已知主机")) {
                if app.knownHosts.isEmpty {
                    note(L("首次连接时会展示主机密钥指纹，确认后写入 known_hosts。"))
                } else {
                    ForEach(app.knownHosts) { entry in
                        row(entry.hostPort, detail: entry.keyType + "  " + entry.fingerprintSHA256, monospaced: true) {
                            Button(L("移除")) { app.forgetHostKey(entry) }
                        }
                    }
                    note(L("%d 条记录", app.knownHosts.count))
                }
            }
            settingsGroup(L("私钥")) {
                row(L("%d 条记录", app.keys.count)) {
                    Button(L("导入私钥…")) { app.showingKeyImporter = true }
                }
                if app.keys.isEmpty {
                    note(L("尚未导入私钥。支持 OpenSSH 新格式、PKCS#1、PKCS#8 与 SEC1（Ed25519 / ECDSA / RSA）。"))
                } else {
                    ForEach(app.keys) { key in
                        row(key.name, detail: key.fingerprintSHA256, monospaced: true) {
                            Button(L("删除")) { app.deletePrivateKey(key.id) }
                        }
                    }
                }
            }
            settingsGroup(L("凭据存储")) {
                note(L("密码与口令保存在应用目录的加密库里（vault.v1.enc，仅当前用户可读）。"))
                note(L("启动、连接或显示已保存的密码时，不需要 Touch ID 或 Mac 登录密码。仅能无提示读取的旧钥匙串凭据会自动迁移；无法迁移时请在对应配置里重新输入一次。"))
            }
        }
    }

    // MARK: - Shortcuts

    private var shortcutsSection: some View {
        settingsGroup {
            ForEach(Self.shortcutRows, id: \.0) { shortcut in
                row(shortcut.0) {
                    Text(shortcut.1)
                        .font(TechFont.mono(11, .medium))
                        .foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 7)
                        .frame(minHeight: 22)
                        .background(Theme.tabRailBackground, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.separator))
                }
            }
        }
    }

    private static var shortcutRows: [(String, String)] {
        [
            (L("新建标签"), "⌘T"),
            (L("关闭标签"), "⌘W"),
            (L("重新连接"), "⌘R"),
            (L("显示/隐藏 SFTP"), "⇧⌘O"),
            (L("切换标签 1–9"), "⌘1 … ⌘9"),
            (L("增/减字号"), "⌘+ / ⌘-"),
            (L("快速打开"), "⌘K"),
            (L("快捷命令"), L("双击 Control")),
            (L("快捷命令（备用）"), "⇧⌘K"),
            (L("传输中心"), "⇧⌘J"),
            (L("新建主机"), "⌘N"),
            (L("新建分组"), "⇧⌘N"),
            (L("保存编辑的文件"), "⌘S")
        ]
    }

    // MARK: - Advanced

    private var advancedSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            settingsGroup(L("本地存储")) {
                row(L("日志目录"), detail: SessionLogger.defaultDirectory().path, monospaced: true) {
                    Button(L("打开")) { NSWorkspace.shared.open(SessionLogger.defaultDirectory()) }
                }
                row(L("数据库"), detail: app.environment.databaseURL.path, monospaced: true) {
                    VStack(alignment: .trailing, spacing: 6) {
                        HStack(spacing: 7) {
                            Text(app.catalogReadOnly ? L("只读（无法保存修改）") : L("可写"))
                                .font(.system(size: 11))
                                .foregroundStyle(app.catalogReadOnly ? Theme.warning : Theme.secondary)
                            Button(L("在 Finder 中显示")) { app.revealCatalogInFinder() }
                        }
                        Button(L("迁移到可写位置…")) { app.chooseCatalogLocation() }
                    }
                }
                if app.environment.isEphemeralDatabase {
                    note(L("当前使用临时数据库（应用支持目录不可写），配置不会持久保存。"), color: Theme.warning)
                }
                if app.catalogReadOnly {
                    note(L("数据库当前位置不可写：修改不会被保存。请从 Finder 直接启动 Tauge.app，或使用上方的“迁移到可写位置…”。"), color: Theme.warning)
                }
            }
            settingsGroup(L("主机配置")) {
                row(L("导出主机配置")) {
                    Button(L("导出…")) { app.exportCatalog() }
                }
                row(L("导入主机配置")) {
                    Button(L("导入…")) { app.importCatalog() }
                }
                row(L("从 SSH 配置导入")) {
                    Button(L("导入 ~/.ssh/config")) { app.importSSHConfig() }
                }
            }
        }
    }

    // MARK: - About

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 11) {
                TechAppLogo(size: 45)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tauge").font(.system(size: 18, weight: .semibold))
                    Text(L("版本 %@（构建 %@）", TaugeAppInfo.version, TaugeAppInfo.build))
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 0)
            }
            settingsGroup {
                row(L("检查更新"), detail: updater.lastCheck.map {
                    L("上次检查：%@", $0.formatted(date: .abbreviated, time: .shortened))
                } ?? L("尚未检查更新")) {
                    Button(L("检查更新…")) { updater.checkForUpdates(manual: true) }
                        .disabled(updater.isBusy)
                }
                note(L("本地优先的 macOS SSH / SFTP 客户端。终端、文件浏览与传输共享同一条 SSH 连接。"))
            }
            settingsGroup(L("开源组件")) {
                note(L("终端渲染基于 SwiftTerm（MIT）；SSH 协议栈基于 SwiftNIO SSH（Apache 2.0）。"))
            }
        }
    }

    // MARK: - Helpers

    private func copyMCPCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("tauge mcp", forType: .string)
    }

    private func installCLI() {
        do {
            let path = try TaugeCLIInstaller.install()
            cliInstallMessage = L("已安装到 %@", path.path)
        } catch {
            cliInstallMessage = error.localizedDescription
        }
    }

    /// Turning notifications on asks for system permission right away, so the
    /// first long command that finishes in the background is not lost.
    private var notificationsBinding: Binding<Bool> {
        Binding(
            get: { app.settings.commandNotifications },
            set: { newValue in
                var updated = app.settings
                updated.commandNotifications = newValue
                app.updateSettings(updated)
                if newValue { NotificationService.shared.requestAuthorization() }
            }
        )
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { app.settings[keyPath: keyPath] },
            set: { newValue in
                var updated = app.settings
                updated[keyPath: keyPath] = newValue
                app.updateSettings(updated)
            }
        )
    }

    private func settingsGroup<Content: View>(_ title: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.secondary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 7)
            }
            Theme.separator.frame(height: 1)
            content()
        }
    }

    private func row<Content: View>(
        _ title: String, detail: String? = nil, monospaced: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    if let detail {
                        if monospaced {
                            Text(detail)
                                .font(TechFont.mono(11))
                                .foregroundStyle(Theme.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        } else {
                            Text(detail)
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                content().fixedSize(horizontal: true, vertical: false)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 42)
            Theme.separator.frame(height: 1)
        }
    }

    private func toggleRow(_ title: String, detail: String? = nil, isOn: Binding<Bool>) -> some View {
        row(title, detail: detail) {
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }

    private func note(_ text: String, color: Color = Theme.secondary) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 7)
    }
}

/// One card in Settings → 快捷命令. The whole card is the edit target and
/// the trailing menu contains the rarer destructive action.
private struct QuickCommandLibraryCard: View {
    let command: QuickCommand
    let isEditing: Bool
    let isSaved: Bool
    let onEdit: () -> Void
    let onDelete: () -> Void

    @ViewState private var hovering = false

    var body: some View {
        HStack(spacing: 7) {
            Button(action: onEdit) {
                HStack(spacing: 10) {
                    QuickCommandGlyphTile(size: 32,
                                          tint: Theme.accent,
                                          hovered: isEditing || hovering)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Text(command.trimmedName)
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                            ForEach(command.tags.prefix(3), id: \.self) { tag in
                                TechTag(text: tag, maxCharacters: 16)
                            }
                            if isSaved {
                                TechTag(text: L("已保存"), systemName: "checkmark", tint: Theme.success)
                            }
                        }
                        HStack(spacing: 5) {
                            Text("$")
                                .font(TechFont.mono(9, .semibold))
                                .foregroundStyle(Theme.accent.opacity(isEditing || hovering ? 1 : 0.65))
                            Text(command.previewLine)
                                .font(TechFont.mono(10))
                                .foregroundStyle(Theme.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if command.useCount > 0 {
                        Text("×\(command.useCount)")
                            .font(TechFont.mono(8.5, .medium))
                            .foregroundStyle(Theme.secondary.opacity(0.75))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("编辑快捷命令"))

            QuickCommandRowMenu(onEdit: onEdit, onDelete: onDelete)
                .opacity(hovering || isEditing ? 1 : 0.62)
        }
        .padding(.leading, 11)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LinearGradient(colors: [Theme.cardTop, Theme.cardBottom],
                                     startPoint: .top,
                                     endPoint: .bottom))
        }
        .overlay(alignment: .leading) {
            if hovering || isEditing {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(Theme.accent)
                    .frame(width: 2.5, height: 22)
                    .padding(.leading, 2)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isEditing ? Theme.accent.opacity(0.46)
                                        : (hovering ? Theme.accent.opacity(0.24) : Theme.hairline.opacity(0.85)),
                              lineWidth: isEditing ? 1 : 0.8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .shadow(color: Theme.shadow.opacity(hovering ? 0.45 : 0.2),
                radius: hovering ? 5 : 2, y: 1)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.1)) { hovering = inside }
        }
    }
}

private struct QuickCommandRowMenu: View {
    let onEdit: () -> Void
    let onDelete: () -> Void

    @ViewState private var hovering = false

    var body: some View {
        Menu {
            Button(L("编辑"), action: onEdit)
            Divider()
            Button(L("删除"), role: .destructive, action: onDelete)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hovering ? Theme.accent : Theme.secondary)
                .frame(width: 24, height: 24)
                .background(hovering ? Theme.rowHover : Color.clear,
                            in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.1)) { hovering = inside }
        }
        .help(L("更多操作"))
        .accessibilityLabel(L("更多操作"))
    }
}

/// AppKit-backed command editor.
///
/// SwiftUI's TextEditor always shows the enclosing NSScrollView's scroller on
/// macOS, even for a one-line template, which put a bright bar inside the
/// command card. A minimal NSTextView keeps the same editing behaviour
/// (selection, undo, IME) while owning the scroller and the focus callback.
private struct QuickCommandNewButton: View {
    let action: () -> Void

    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "plus")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(L("新建"))
                    .font(TechFont.mono(9.5, .semibold))
            }
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Theme.accent.opacity(hovering ? 0.16 : 0.10),
                        in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(Theme.accent.opacity(hovering ? 0.48 : 0.28), lineWidth: 0.8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.1)) { hovering = inside }
        }
        .help(L("新建快捷命令"))
    }
}

private struct CommandTextEditor: NSViewRepresentable {
    @Binding var text: String
    var onFocusChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .automatic
        scroll.horizontalScrollElasticity = .none
        scroll.focusRingType = .none

        let textView = NSTextView(frame: scroll.contentView.bounds)
        textView.delegate = context.coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.focusRingType = .none
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.textColor = .labelColor
        textView.insertionPointColor = .controlAccentColor
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.usesFindBar = false
        textView.textContainerInset = NSSize(width: 6, height: 7)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                  height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: max(scroll.contentSize.width, 480),
                                                       height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.string = text
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scroll.documentView as? NSTextView else { return }
        if textView.string != text {
            textView.string = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CommandTextEditor

        init(_ parent: CommandTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }

        func textDidBeginEditing(_ notification: Notification) {
            parent.onFocusChange(true)
        }

        func textDidEndEditing(_ notification: Notification) {
            parent.onFocusChange(false)
        }
    }
}
