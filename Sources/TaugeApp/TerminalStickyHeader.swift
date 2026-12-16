import SwiftUI
import TaugeKit

/// Pinned command bar shown while the terminal is scrolled into history.
///
/// It names the command block under the viewport (from OSC 133 markers), lets a
/// click jump back to the start of that block, and offers a one-click return to
/// the live bottom of the shell.
struct TerminalStickyHeader: View {
    @ObservedObject var tab: TerminalTab
    @EnvironmentObject private var app: AppState

    private struct Model {
        var command: String
        var block: TerminalCommandBlock?
        var isRunning: Bool
        var exitCode: Int?
        var failed: Bool
        var duration: TimeInterval?
        var startRow: Int?
    }

    private var model: Model? {
        if tab.isCommandRunning {
            return Model(command: tab.runningCommand ?? L("远程命令正在运行"),
                         block: nil,
                         isRunning: true,
                         exitCode: nil,
                         failed: false,
                         duration: nil,
                         startRow: nil)
        }
        if let block = tab.stickyBlock {
            let text = block.command.isEmpty ? L("命令输出") : block.command
            return Model(command: text,
                         block: block,
                         isRunning: false,
                         exitCode: block.exitCode,
                         failed: (block.exitCode ?? 0) != 0,
                         duration: block.duration,
                         startRow: block.startRow)
        }
        if let last = tab.lastCommand {
            return Model(command: last, block: nil, isRunning: false,
                         exitCode: tab.lastExitCode, failed: (tab.lastExitCode ?? 0) != 0,
                         duration: tab.lastCommandDuration, startRow: nil)
        }
        return nil
    }

    var body: some View {
        if let model, tab.connectionState.isConnected, tab.terminalScrollPosition < 0.995 {
            HStack(spacing: 7) {
                Image(systemName: model.isRunning ? "ellipsis.circle" : (model.failed ? "xmark.circle.fill" : "chevron.up.circle"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(model.failed ? Theme.danger : (model.isRunning ? Theme.accent : Theme.secondary))
                Text(model.command)
                    .font(TechFont.mono(10.5))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(Color.primary)
                if let exitCode = model.exitCode, exitCode != 0 {
                    Text(L("退出码 %d", exitCode))
                        .font(TechFont.mono(8.5, .medium))
                        .foregroundStyle(Theme.danger)
                }
                if let duration = model.duration, duration >= 1 {
                    Text(TerminalTab.formatDuration(duration))
                        .font(TechFont.mono(8.5))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 6)
                Button {
                    tab.jumpToShellBottom()
                    app.scheduleTerminalFocus(0.02)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down.to.line")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(L("回到底部"))
                            .font(.system(size: 9.5))
                    }
                    .foregroundStyle(Theme.secondary)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(Theme.fieldBackground, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Theme.separator, lineWidth: 0.7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("回到终端最底部"))
            }
            .padding(.horizontal, 9)
            .frame(height: 25)
            .background(Theme.paneHeader.opacity(0.96))
            .overlay(alignment: .bottom) {
                Rectangle().fill(Theme.separator.opacity(0.7)).frame(height: 0.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(Theme.separator.opacity(0.8), lineWidth: 0.6))
            .contentShape(Rectangle())
            .onTapGesture {
                if let block = model.block {
                    tab.jumpToCommand(block)
                } else {
                    tab.jumpToShellBottom()
                }
                app.scheduleTerminalFocus(0.02)
            }
            .help(L("点击跳到该命令开头"))
        }
    }
}
