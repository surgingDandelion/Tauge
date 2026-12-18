import AppKit
import SwiftUI
import SwiftTerm
import TaugeKit

/// Owns a tab's emulator independently of its SwiftUI host. Replaying raw
/// output on reattach isn't equivalent to restoring a terminal: the original
/// stream can depend on earlier grid sizes, modes and cursor positions.
@MainActor
final class TerminalBridge: TerminalViewDelegate {
    private var terminal: TaugeTerminalView?
    private var appliedSettings: AppSettings?
    var onResize: ((Int, Int) -> Void)?
    var onDirectoryChange: ((String) -> Void)?
    var onBackgroundReply: ((Data) -> Void)?
    var onOSCEvent: ((TerminalOSCEvent) -> Void)?
    var onScrollPosition: ((Double) -> Void)?
    private var oscScanner = TerminalOSCScanner()
    private static let maxCopiedOutputRows = 5000

    private struct WeakHost {
        weak var host: TerminalViewHost?
    }
    /// Every SwiftUI host currently registered for this bridge. A tab switch can
    /// briefly create a replacement host before dismantling the old one; the
    /// registry lets the terminal stay in a live host and move only when that
    /// host really goes away.
    private var hosts: [WeakHost] = []

    /// Focus and search only target a mounted view, not an offscreen emulator.
    var view: TaugeTerminalView? {
        guard let terminal,
              let host = terminal.superview as? TerminalViewHost,
              !host.isDismantled else { return nil }
        return terminal
    }

    /// Also called before opening an SSH channel, so tabs that connect in the
    /// background can parse output immediately even before their first mount.
    @discardableResult
    func prepare(settings: AppSettings, columns: Int, rows: Int) -> TaugeTerminalView {
        if let terminal, appliedSettings == settings { return terminal }

        let font = NSFont(name: settings.terminalFontFamily, size: settings.terminalFontSize)
            ?? NSFont.monospacedSystemFont(ofSize: settings.terminalFontSize, weight: .regular)
        let view: TaugeTerminalView
        if let terminal {
            view = terminal
            if view.font != font { view.font = font }
            if appliedSettings?.scrollbackLines != settings.scrollbackLines {
                view.changeScrollback(settings.scrollbackLines)
            }
        } else {
            var options = TerminalOptions(cols: columns, rows: rows, termName: "xterm-256color",
                                          scrollback: settings.scrollbackLines)
            options.enableOsc8Hyperlinks = true
            options.kittyClipboardPolicy = []
            // SwiftTerm uses the options' grid only for a zero-sized frame.
            view = TaugeTerminalView(frame: .zero, font: font, options: options)
            terminal = view
            view.terminalDelegate = self
            view.registerForDraggedTypes([.fileURL])
        }
        view.optionAsMetaKey = settings.optionAsMeta
        view.copyOnSelect = settings.copyOnSelect
        view.confirmMultilinePaste = settings.confirmMultilinePaste
        if appliedSettings?.terminalThemeName != settings.terminalThemeName {
            let theme = TerminalThemeCatalog.theme(named: settings.terminalThemeName)
            view.nativeForegroundColor = theme.foreground
            view.nativeBackgroundColor = theme.background
            view.caretColor = theme.caret
            view.installColors(theme.ansi)
        }
        let opacity = CGFloat(max(0.5, min(1.0, settings.terminalBackgroundOpacity)))
        if view.backgroundOpacity != opacity { view.backgroundOpacity = opacity }
        let spacing = CGFloat(max(0.9, min(1.6, settings.terminalLineHeight)))
        if view.lineSpacing != spacing { view.lineSpacing = spacing }
        appliedSettings = settings
        return view
    }

    func feed(_ data: Data) {
        guard !data.isEmpty else { return }
        let events = oscScanner.feed(data)
        terminal?.feed(byteArray: ArraySlice(data))
        // Events are delivered after the chunk is in the emulator so buffer
        // queries (cursor row, command output) see everything up to the marker.
        for event in events {
            onOSCEvent?(event)
        }
    }

    // MARK: - Host attachment

    /// Registers a SwiftUI host for this bridge and mounts the terminal into
    /// whichever live host should own it.
    func adoptHost(_ host: TerminalViewHost) {
        pruneHosts()
        if !hosts.contains(where: { $0.host === host }) {
            hosts.append(WeakHost(host: host))
        }
        reconcileHosts(preferring: host.window != nil ? host : nil)
    }

    /// Called when SwiftUI dismantles a host.
    func releaseHost(_ host: TerminalViewHost) {
        if terminal?.superview === host {
            host.detachTerminal()
        }
        hosts.removeAll { $0.host == nil || $0.host === host }
        reconcileHosts()
    }

    /// Called when a host moves into or out of a window, or is resized.
    func hostWindowChanged(_ host: TerminalViewHost) {
        reconcileHosts(preferring: host.window != nil ? host : nil)
    }

    private func pruneHosts() {
        hosts.removeAll { entry in
            guard let host = entry.host else { return true }
            return host.isDismantled
        }
    }

    private func reconcileHosts(preferring preferred: TerminalViewHost? = nil) {
        pruneHosts()
        guard let terminal else { return }
        let live = hosts.compactMap(\.host)
        // Only a host that is part of a window displays the terminal. Hosts
        // SwiftUI has created but not attached yet wait for viewDidMoveToWindow
        // instead of pulling the terminal out of the visible one.
        let windowHosts = live.filter { $0.window != nil }
        let owner = terminal.superview as? TerminalViewHost
        if let owner, owner.window != nil, live.contains(where: { $0 === owner }) {
            return
        }
        let target: TerminalViewHost?
        if let preferred, preferred.window != nil, live.contains(where: { $0 === preferred }) {
            target = preferred
        } else {
            target = windowHosts.first
        }
        if let target {
            target.adopt(terminal)
        } else if terminal.superview is TerminalViewHost {
            terminal.removeFromSuperview()
        }
    }

    func close() {
        terminal?.terminalDelegate = nil
        terminal?.removeFromSuperview()
        terminal?.updateUiClosed()
        terminal = nil
        appliedSettings = nil
        hosts.removeAll()
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        onResize?(newCols, newRows)
    }

    // The tab label stays the host's name, regardless of the remote shell title.
    func setTerminalTitle(source: TerminalView, title: String) {}

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory else { return }
        let path: String
        if directory.hasPrefix("/") {
            path = directory
        } else {
            guard let uri = URLComponents(string: directory), uri.scheme?.lowercased() == "file",
                  uri.user == nil, uri.password == nil, uri.port == nil,
                  uri.query == nil, uri.fragment == nil,
                  let decoded = uri.percentEncodedPath.removingPercentEncoding else { return }
            path = decoded
        }
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { return }
        onDirectoryChange?(path)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        let bytes = Data(data)
        if let send = (source.superview as? TerminalViewHost)?.onSend, source.window != nil {
            send(bytes)
        } else {
            // A background shell may still ask the emulator for cursor/mode
            // information. Reply to its own channel without broadcasting.
            onBackgroundReply?(bytes)
        }
    }

    func scrolled(source: TerminalView, position: Double) {
        onScrollPosition?(position)
    }
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    // MARK: - Command lifecycle helpers

    /// Scroll-invariant cursor position, used to anchor a command's output
    /// inside the retained buffer.
    func currentCursorPosition() -> (row: Int, column: Int)? {
        guard let terminal else { return nil }
        guard let snapshot = terminal.terminalContentSnapshot(region: .rows(0..<0)) else { return nil }
        return (snapshot.cursorRow, snapshot.cursorColumn)
    }

    /// Scroll-invariant row of the first row currently visible in the viewport.
    /// Cheap on purpose: it is refreshed on every scroll event.
    func viewportTopRow() -> Int? {
        guard let terminal else { return nil }
        guard let bounds = terminal.terminalContentSnapshot(region: .rows(0..<0)) else { return nil }
        let linesTop = bounds.capturedRange.lowerBound
        let maxScrollback = max(0, bounds.liveTopRow - linesTop)
        guard maxScrollback > 0 else { return linesTop }
        let position = min(max(terminal.scrollPosition, 0), 1)
        return linesTop + Int((position * Double(maxScrollback)).rounded())
    }

    /// Copies the rows achieved since `startRow` (inclusive) as plain text.
    /// Soft-wrapped continuations are joined back into their logical line and
    /// trailing blank rows are dropped.
    func extractOutput(fromRow startRow: Int) -> (text: String, endRow: Int) {
        guard let terminal else { return ("", startRow) }
        guard let live = terminal.terminalContentSnapshot(region: .rows(0..<0)) else {
            return ("", startRow)
        }
        let endRow = live.cursorRow
        guard endRow >= startRow else { return ("", endRow) }
        // Copying the whole retained buffer on the main actor would stall the UI
        // after a huge output; the most recent rows are what the copy action and
        // the sticky bar need.
        let firstRow = max(startRow, endRow - Self.maxCopiedOutputRows + 1)
        guard let snapshot = terminal.terminalContentSnapshot(region: .rows(firstRow..<(endRow + 1))) else {
            return ("", endRow)
        }
        var lines: [String] = []
        for row in snapshot.rows {
            if row.isWrapped, !lines.isEmpty {
                lines[lines.count - 1] += row.text
            } else {
                lines.append(row.text)
            }
        }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        return (lines.joined(separator: "\n"), endRow)
    }

    func scrollToBottom() {
        view?.scroll(toPosition: 1)
    }

    /// Visible bands for the command-block overlay, in the terminal view's
    /// coordinate space (origin at the top of the view).
    func blockOverlayBands(blocks: [TerminalCommandBlock], viewHeight: CGFloat) -> [CommandBlockBand] {
        guard let terminal = view, viewHeight > 0 else { return [] }
        guard let bounds = terminal.terminalContentSnapshot(region: .rows(0..<0)) else { return [] }
        let rows = bounds.inputState.dimensions.rows
        let frame = terminal.getOptimalFrameSize()
        guard rows > 0, frame.height > 0 else { return [] }
        let lineHeight = frame.height / CGFloat(rows)
        let topRow = viewportTopRow() ?? bounds.liveTopRow
        let mapped = blocks.map { ($0.startRow, $0.endRow, ($0.exitCode ?? 0) != 0) }
        return CommandBlockLayout.bands(blocks: mapped,
                                        viewportTopRow: topRow,
                                        lineHeight: lineHeight,
                                        viewHeight: viewHeight)
    }

    /// Scrolls the viewport so the given scroll-invariant row is at the top.
    func scroll(toAbsoluteRow row: Int) {
        guard let terminal else { return }
        // An empty row range still reports the buffer origin in capturedRange
        // without copying any cells.
        guard let bounds = terminal.terminalContentSnapshot(region: .rows(0..<0)) else { return }
        let linesTop = bounds.capturedRange.lowerBound
        let maxScroll = max(0, bounds.liveTopRow - linesTop)
        let target = min(max(row - linesTop, 0), maxScroll)
        terminal.scrollTo(row: target)
    }

    func clipboardCopy(source: TerminalView, content: Data) {
        guard source.window != nil else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(content, forType: .string)
    }

    func clipboardRead(source: TerminalView) -> Data? {
        guard source.window != nil else { return nil }
        return NSPasteboard.general.string(forType: .string).map { Data($0.utf8) }
    }

    func bell(source: TerminalView) {
        if source.window != nil { NSSound.beep() }
    }
}

/// TerminalView subclass that adds copy-on-select, a multiline-paste guard and
/// Finder drag-and-drop upload support.
final class TaugeTerminalView: TerminalView {
    var copyOnSelect = true
    var confirmMultilinePaste = true
    private var lastCopiedSelection: String?
    private var host: TerminalViewHost? { superview as? TerminalViewHost }

    // SwiftTerm declares becomeFirstResponder as public (not open), so it cannot
    // be overridden from another module; the mouse-down hook is enough to tell the
    // board which pane the user just clicked.
    override func mouseDown(with event: NSEvent) {
        // SwiftTerm never makes itself first responder on click (see
        // MacTerminalView.mouseDown), so a click after touching the sidebar, the
        // tab strip or the find bar left the terminal unable to receive keys —
        // the classic "sometimes I can't type" report. Take focus explicitly.
        takeFocus()
        host?.onFocus?()
        super.mouseDown(with: event)
    }

    /// Gives the terminal the keyboard unless a sheet, another window or another
    /// app currently owns it.
    func takeFocus() {
        guard let window, window.attachedSheet == nil else { return }
        // A freshly restored window is not key yet when the connect callback
        // runs; make it key first, but never steal key status from another app.
        if !window.isKeyWindow {
            guard NSApp.isActive else { return }
            window.makeKey()
        }
        if window.firstResponder !== self {
            window.makeFirstResponder(self)
        }
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        copySelectionIfNeeded()
    }

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        copySelectionIfNeeded()
    }

    override func rightMouseDown(with event: NSEvent) {
        // A full-screen program (vim, tmux, htop) owns the mouse: the right
        // button belongs to it. Everywhere else the right button pastes, which
        // is what a terminal with a three-button mouse is expected to do;
        // copying is already covered by copy-on-select.
        guard !isReportingMouseEvents else {
            super.rightMouseDown(with: event)
            return
        }
        paste(nil)
        takeFocus()
    }

    /// Copies the active selection once per distinct text.
    ///
    /// Copy-on-select used to run only from `mouseUp`, which is unreliable: a
    /// drag that ends outside the view never delivers mouse-up, and SwiftTerm
    /// settles the selection inside its own drag tracking. Running the copy at
    /// the end of every drag event makes the clipboard follow the highlight.
    private func copySelectionIfNeeded() {
        guard copyOnSelect else { return }
        guard let text = getSelection(), !text.isEmpty else {
            lastCopiedSelection = nil
            return
        }
        guard text != lastCopiedSelection else { return }
        lastCopiedSelection = text
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    override func paste(_ sender: Any?) {
        guard confirmMultilinePaste,
              let text = NSPasteboard.general.string(forType: .string),
              text.contains("\n") || text.contains("\r") else {
            super.paste(sender as Any)
            return
        }
        let lines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).filter { !$0.isEmpty }.count
        let alert = NSAlert()
        alert.messageText = L("粘贴 %d 行内容？", lines)
        alert.informativeText = L("内容包含换行，粘贴后可能立即执行多条命令。")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("粘贴"))
        alert.addButton(withTitle: L("取消"))
        if alert.runModal() == .alertFirstButtonReturn {
            super.paste(sender as Any)
        }
        // The modal alert took the keyboard away; hand it back so the next
        // keystroke is not swallowed.
        takeFocus()
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) != nil {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            return .copy
        }
        return super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                            options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty,
           let handler = host?.onFilesDropped {
            handler(urls)
            takeFocus()
            return true
        }
        return super.performDragOperation(sender)
    }
}

/// SwiftUI owns this wrapper, not the terminal subview. The bridge registers
/// every live host, so a replacement host created during a tab switch never
/// steals the terminal from a host that is still on screen, and dismantling a
/// host hands the terminal to whichever host survives.
final class TerminalViewHost: NSView {
    var onSend: ((Data) -> Void)?
    var onFilesDropped: (([URL]) -> Void)?
    var onFocus: (() -> Void)?

    private(set) var isDismantled = false
    weak var bridge: TerminalBridge?

    private var terminal: TaugeTerminalView? { subviews.first as? TaugeTerminalView }

    /// Points this host at the bridge it currently represents. A host reused by
    /// SwiftUI for another tab releases the previous bridge first, and a host
    /// SwiftUI updates again after dismantling becomes usable again.
    func connect(to bridge: TerminalBridge?) {
        isDismantled = false
        guard self.bridge !== bridge else { return }
        let previous = self.bridge
        self.bridge = bridge
        previous?.releaseHost(self)
    }

    func adopt(_ view: TaugeTerminalView) {
        guard !isDismantled else { return }
        if view.superview !== self {
            view.removeFromSuperview()
            addSubview(view)
        }
        fitTerminal()
    }

    func detachTerminal() {
        terminal?.removeFromSuperview()
    }

    func dismantle() {
        guard !isDismantled else { return }
        isDismantled = true
        let previous = bridge
        bridge = nil
        previous?.releaseHost(self)
        detachTerminal()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard !isDismantled else { return }
        fitTerminal()
        bridge?.hostWindowChanged(self)
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        fitTerminal()
        bridge?.hostWindowChanged(self)
    }

    private func fitTerminal() {
        // A freshly mounted host has no layout yet. Keep the terminal's last
        // grid instead of sending a transient size to the shell.
        guard let terminal, bounds.width > 0, bounds.height > 0, terminal.frame != bounds else { return }
        terminal.frame = bounds
    }
}

struct TerminalContainer: NSViewRepresentable {
    let bridge: TerminalBridge
    let settings: AppSettings
    let initialColumns: Int
    let initialRows: Int
    let onSend: (Data) -> Void
    var onFilesDropped: (([URL]) -> Void)? = nil
    var onFocus: (() -> Void)? = nil

    func makeNSView(context: Context) -> TerminalViewHost {
        TerminalViewHost(frame: .zero)
    }

    func updateNSView(_ host: TerminalViewHost, context: Context) {
        host.connect(to: bridge)
        host.onSend = onSend
        host.onFilesDropped = onFilesDropped
        host.onFocus = onFocus
        _ = bridge.prepare(settings: settings, columns: initialColumns, rows: initialRows)
        bridge.adoptHost(host)
    }

    static func dismantleNSView(_ host: TerminalViewHost, coordinator: Void) {
        host.dismantle()
    }
}

/// The palette of the active theme, kept for chrome that surrounds the
/// terminal (pane backgrounds, status bar). It follows the selected theme so the
/// card behind the terminal never contradicts it.
@MainActor
enum TerminalPalette {
    static var theme: TerminalTheme { TerminalThemeCatalog.theme(named: AppState.shared.settings.terminalThemeName) }
    static var background: NSColor { theme.background }
    static var foreground: NSColor { theme.foreground }
    static var caret: NSColor { theme.caret }
}
