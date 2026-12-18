import AppKit
import SwiftUI
import SwiftTerm
import TaugeKit

/// Offscreen regression check, with no catalog, network, or user preferences.
/// Run with `Tauge --verify-terminal-tab-switch`.
@MainActor
enum TerminalTabSwitchCheck {
    static func run() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            let tabFailure = await check()
            print(tabFailure.map { "FAIL terminal tab switch: \($0)" } ?? "ok terminal tab switch")
            let sftpFailure = await checkSFTPToggle()
            print(sftpFailure.map { "FAIL terminal SFTP toggle: \($0)" } ?? "ok terminal SFTP toggle")
            let directoryFailure = await checkDirectoryReport()
            print(directoryFailure.map { "FAIL terminal directory report: \($0)" } ?? "ok terminal directory report")
            let hostFailure = await checkHostOwnership()
            print(hostFailure.map { "FAIL terminal host ownership: \($0)" } ?? "ok terminal host ownership")
            let viewerFailure = await checkCodeViewerLayout()
            print(viewerFailure.map { "FAIL code viewer layout: \($0)" } ?? "ok code viewer layout")
            let noWrapFailure = await checkCodeViewerWithoutWrapping()
            print(noWrapFailure.map { "FAIL code viewer without wrapping: \($0)" } ?? "ok code viewer without wrapping")
            exit(tabFailure == nil && sftpFailure == nil && directoryFailure == nil
                  && hostFailure == nil && viewerFailure == nil && noWrapFailure == nil ? 0 : 1)
        }
        app.run()
        exit(1)
    }

    private static func check() async -> String? {
        let fixture = Fixture()
        let bridge = fixture.bridge
        let terminal = bridge.prepare(settings: fixture.settings, columns: 100, rows: 30)
        defer { bridge.close() }
        bridge.feed(Data("before first mount\r\n".utf8))

        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1240, height: 500),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: Pane(fixture: fixture))
        guard await settle(window, until: { bridge.view === terminal && terminal.terminalDimensions.cols > 100 }) else {
            return "terminal did not lay out in the wide window"
        }

        // zsh tentatively writes a reverse-video EOL marker and pads to the
        // PTY width. When the preceding line ended normally, CR lets the
        // prompt overwrite the marker — unless the terminal wrapped early.
        let columns = terminal.terminalDimensions.cols
        let prompt = "\u{1b}[1;7m%\u{1b}[0m" + String(repeating: " ", count: columns - 1)
            + "\r \r\r\u{1b}[Jfixture % \u{1b}[K\u{1b}[?2004h"
        bridge.feed(Data(prompt.utf8))
        let initialGrid = terminal.terminalDimensions
        let initialResizeCount = fixture.resizeCount

        fixture.isSelected = false
        guard await settle(window, until: { bridge.view == nil }) else { return "terminal did not unmount" }
        bridge.feed(Data("\r\nwhile hidden\r\n".utf8))
        fixture.isSelected = true
        guard await settle(window, until: { bridge.view === terminal }) else { return "terminal was rebuilt" }
        guard terminal.terminalDimensions == initialGrid, fixture.resizeCount == initialResizeCount else {
            return "switching tabs sent a size change at unchanged window size"
        }

        fixture.isSelected = false
        guard await settle(window, until: { bridge.view == nil }) else { return "terminal did not unmount again" }
        window.setContentSize(CGSize(width: 900, height: 500))
        fixture.isSelected = true
        guard await settle(window, until: {
            bridge.view === terminal && terminal.terminalDimensions.cols < initialGrid.cols
        }), fixture.resizeCount > initialResizeCount else { return "real resize did not reach the terminal" }

        let lines = String(decoding: terminal.getBufferAsData(), as: UTF8.self)
            .components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.filter({ $0 == "before first mount" }).count == 1,
              lines.filter({ $0 == "while hidden" }).count == 1,
              lines.filter({ $0 == "fixture %" }).count == 1,
              !lines.contains("%"), terminal.terminalInputStateSnapshot()?.bracketedPasteMode == true else {
            return "the prompt, hidden output, or terminal mode changed across remounts"
        }
        return nil
    }

    private static func checkSFTPToggle() async -> String? {
        let fixture = Fixture()
        let bridge = fixture.bridge
        let terminal = bridge.prepare(settings: fixture.settings, columns: 100, rows: 30)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1240, height: 500),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        defer {
            window.contentView = nil
            bridge.close()
        }
        window.contentView = NSHostingView(rootView: SplitPane(fixture: fixture))
        guard await settle(window, until: { terminal.window === window && terminal.terminalDimensions.cols > 100 }),
              let host = terminal.superview as? TerminalViewHost else {
            return "full-height terminal did not mount"
        }

        let fullGrid = terminal.terminalDimensions
        let before = "prompt before SFTP %"
        let during = "output while SFTP is open"
        bridge.feed(Data((before + "\r\n\u{1b}[?2004h").utf8))

        fixture.showsSFTP = true
        guard await settle(window, until: {
            terminal.window === window && terminal.terminalDimensions.rows < fullGrid.rows
                && terminal.terminalDimensions.rows > 0 && !terminal.visibleRect.isEmpty
        }) else { return "terminal did not stay visible at split height" }
        let splitHost = terminal.superview
        guard terminal.terminalDimensions.cols == fullGrid.cols,
              visibleText(in: terminal) == [before] else { return "opening SFTP changed the terminal width or prompt" }
        bridge.feed(Data((during + "\r\n").utf8))

        fixture.showsSFTP = false
        let restored = await settle(window, until: {
            terminal.window === window && terminal.terminalDimensions == fullGrid && !terminal.visibleRect.isEmpty
        })
        guard restored, splitHost === host, terminal.superview === host else {
            return "terminal host changed or lost layout after toggling SFTP "
                + "(split reused original: \(splitHost === host), full height restored: \(restored), "
                + "original host in window: \(host.window === window), original host subviews: \(host.subviews.count))"
        }
        guard visibleText(in: terminal) == [before, during],
              terminal.terminalInputStateSnapshot()?.bracketedPasteMode == true else {
            return "closing SFTP lost visible terminal output or input mode"
        }
        return nil
    }

    private static func visibleText(in terminal: TaugeTerminalView) -> [String] {
        terminal.visibleRowsText(0..<terminal.terminalDimensions.rows)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private static func checkDirectoryReport() async -> String? {
        let host = SSHHost(name: "Fixture", hostname: "fixture.example")
        let tab = TerminalTab(host: host, localFiles: LocalFileService(), startRemoteDirectory: "/sftp")
        defer { tab.close() }
        var reported: [String] = []
        tab.onTerminalDirectoryChange = { reported.append($0) }
        tab.bridge.prepare(settings: AppSettings(), columns: 100, rows: 30)
        let validReport = "\u{1b}]7;file://fixture.example/srv/%E6%96%87%E4%BB%B6%20%27data%27\u{7}"
        tab.receive(Data(validReport.utf8))
        tab.receive(Data(validReport.utf8))
        tab.receive(Data("\u{1b}]7;https://fixture.example/invalid\u{7}\u{1b}]7;file:///invalid%00path\u{7}".utf8))
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        let directory = "/srv/文件 'data'"
        guard reported == [directory], tab.snapshot.terminalDirectory == directory,
              tab.snapshot.lastRemoteDirectory == "/sftp" else {
            return "expected one terminal report and an independent SFTP path, got \(reported), SFTP \(tab.remote.path)"
        }
        return nil
    }

    /// A SwiftUI update can create a replacement host before dismantling the
    /// old one. The terminal must never move into a host that is about to be
    /// torn down, and dismantling the owner must hand it to a surviving host.
    private static func checkHostOwnership() async -> String? {
        let bridge = TerminalBridge()
        let settings = AppSettings()
        let terminal = bridge.prepare(settings: settings, columns: 100, rows: 30)
        defer { bridge.close() }

        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 500),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let root = NSView(frame: CGRect(x: 0, y: 0, width: 800, height: 500))
        window.contentView = root

        let first = TerminalViewHost(frame: root.bounds)
        root.addSubview(first)
        first.connect(to: bridge)
        bridge.adoptHost(first)
        guard terminal.superview === first, bridge.view === terminal else {
            return "terminal did not mount in its first host"
        }

        let replacement = TerminalViewHost(frame: root.bounds)
        root.addSubview(replacement)
        replacement.connect(to: bridge)
        bridge.adoptHost(replacement)
        guard terminal.superview === first, bridge.view === terminal else {
            return "a replacement host stole the terminal from the live host"
        }

        first.dismantle()
        guard terminal.superview === replacement, bridge.view === terminal else {
            return "dismantling the owner did not hand the terminal to the surviving host"
        }

        let onscreen = TerminalViewHost(frame: root.bounds)
        root.addSubview(onscreen)
        onscreen.connect(to: bridge)
        bridge.adoptHost(onscreen)
        guard terminal.superview === replacement else {
            return "an additional on-screen host stole the terminal"
        }
        replacement.removeFromSuperview()
        guard terminal.superview === onscreen, bridge.view === terminal else {
            return "terminal did not follow the host that stayed in the window"
        }

        let other = TerminalBridge()
        let otherSettings = AppSettings()
        let otherTerminal = other.prepare(settings: otherSettings, columns: 100, rows: 30)
        defer { other.close() }
        onscreen.connect(to: other)
        _ = other.prepare(settings: otherSettings, columns: 100, rows: 30)
        other.adoptHost(onscreen)
        guard terminal.superview == nil, bridge.view == nil else {
            return "reusing a host left the previous bridge's terminal attached"
        }
        guard otherTerminal.superview === onscreen, other.view === otherTerminal else {
            return "a reused host did not mount the new bridge's terminal"
        }

        onscreen.dismantle()
        guard otherTerminal.superview == nil, other.view == nil else {
            return "dismantling the last host did not unmount the terminal"
        }
        return nil
    }

    /// The file panel's text view: the scroll view fills exactly the slot it is
    /// given, the gutter is a fixed strip beside the clip view, the text
    /// container follows the text view (never a stale scroll view size), and
    /// nothing is left in the hierarchy once the view goes away.
    private static func checkCodeViewerLayout() async -> String? {
        let source = (0..<400).map { "key\($0) = \($0) # comment \($0)" }.joined(separator: "\n") + "\n"
        var value = source
        let codeView = CodeTextView(text: Binding(get: { value }, set: { value = $0 }),
                                    language: .conf, fontSize: 12, wrap: true, tabWidth: 4, isEditable: false)
        let view = codeView.frame(width: 420, height: 300)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 420, height: 300),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: view)
        window.contentView = host

        func findScrollView() -> CodeScrollView? {
            var stack: [NSView] = [host]
            while let view = stack.popLast() {
                if let scroll = view as? CodeScrollView { return scroll }
                stack.append(contentsOf: view.subviews)
            }
            return nil
        }

        var ready = false
        for _ in 0..<100 {
            host.layoutSubtreeIfNeeded()
            if let scroll = findScrollView(), let text = scroll.documentView as? NSTextView,
               text.string == source, text.frame.width > 0, text.frame.height > 300 {
                ready = true
                break
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        guard ready, let scroll = findScrollView(), let textView = scroll.documentView as? NSTextView,
              let container = textView.textContainer else {
            return "the code viewer did not lay out its text"
        }

        guard abs(scroll.frame.width - host.bounds.width) < 0.5, abs(scroll.frame.height - host.bounds.height) < 0.5 else {
            return "the scroll view \(scroll.frame.size) does not fill its slot \(host.bounds.size)"
        }
        let gutter = scroll.gutter
        guard gutter.frame == NSRect(x: 0, y: 0, width: CodeScrollView.gutterWidth, height: scroll.bounds.height) else {
            return "the gutter sits at \(gutter.frame) in a \(scroll.bounds.size) scroll view"
        }
        // The document starts right after the gutter, however the clip view
        // achieves that (inset frame or scrolled bounds).
        let documentOrigin = textView.convert(NSPoint.zero, to: scroll)
        guard abs(documentOrigin.x - CodeScrollView.gutterWidth) < 0.5, abs(documentOrigin.y) < 0.5 else {
            return "the document starts at \(documentOrigin) instead of after the gutter "
                + "(clip \(scroll.contentView.frame), bounds \(scroll.contentView.bounds), text \(textView.frame))"
        }
        let expectedWidth = textView.frame.width - textView.textContainerInset.width * 2
        guard abs(container.containerSize.width - expectedWidth) < 0.5 else {
            return "the text container is \(container.containerSize.width) wide for a \(textView.frame.width) text view"
        }
        for subview in scroll.subviews
        where subview !== scroll.contentView && subview !== gutter && !(subview is NSScroller) {
            guard scroll.bounds.contains(subview.frame) else {
                return "a \(type(of: subview)) reaches outside the scroll view"
            }
        }

        let before = gutter.redrawRequests
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 400))
        for _ in 0..<20 where gutter.redrawRequests == before {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        guard gutter.redrawRequests > before else { return "scrolling did not reach the gutter" }
        guard gutter.frame.height == scroll.bounds.height else { return "the gutter changed size while scrolling" }

        // Tearing the host down takes the scroll view out of the window, and
        // dismantling detaches everything it owns.
        window.contentView = nil
        for _ in 0..<20 where scroll.window != nil {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        guard scroll.window == nil else { return "the code viewer is still in a window after its host went away" }
        CodeTextView.dismantleNSView(scroll, coordinator: codeView.makeCoordinator())
        guard scroll.superview == nil, scroll.documentView == nil, gutter.textView == nil else {
            return "dismantling left the code viewer attached"
        }
        return nil
    }

    /// With wrapping off the document grows sideways instead: the container is
    /// unbounded, the long line widens the text view, and the document still
    /// starts after the gutter.
    private static func checkCodeViewerWithoutWrapping() async -> String? {
        let source = String(repeating: "abcdefghij ", count: 200) + "\n"
        var value = source
        let codeView = CodeTextView(text: Binding(get: { value }, set: { value = $0 }),
                                    language: .plain, fontSize: 12, wrap: false, tabWidth: 4, isEditable: false)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: codeView.frame(width: 300, height: 200))
        window.contentView = host

        func findScrollView() -> CodeScrollView? {
            var stack: [NSView] = [host]
            while let view = stack.popLast() {
                if let scroll = view as? CodeScrollView { return scroll }
                stack.append(contentsOf: view.subviews)
            }
            return nil
        }

        var ready = false
        for _ in 0..<100 {
            host.layoutSubtreeIfNeeded()
            if let scroll = findScrollView(), let text = scroll.documentView as? NSTextView,
               text.string == source, text.frame.width > 300 {
                ready = true
                break
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        guard ready, let scroll = findScrollView(), let textView = scroll.documentView as? NSTextView,
              let container = textView.textContainer else {
            return "the long line did not widen the document"
        }
        guard textView.isHorizontallyResizable, container.containerSize.width > 1_000_000 else {
            return "the text container is \(container.containerSize.width) wide with wrapping off"
        }
        guard scroll.hasHorizontalScroller else { return "no horizontal scroller for a wide document" }
        let origin = textView.convert(NSPoint.zero, to: scroll)
        guard abs(origin.x - CodeScrollView.gutterWidth) < 0.5, abs(origin.y) < 0.5 else {
            return "the document starts at \(origin) instead of after the gutter"
        }
        guard scroll.gutter.frame == NSRect(x: 0, y: 0, width: CodeScrollView.gutterWidth, height: scroll.bounds.height) else {
            return "the gutter sits at \(scroll.gutter.frame)"
        }
        window.contentView = nil
        return nil
    }

    private static func settle(_ window: NSWindow, until condition: () -> Bool) async -> Bool {
        for _ in 0..<100 {
            window.contentView?.layoutSubtreeIfNeeded()
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return false
    }

    @MainActor
    private final class Fixture: ObservableObject {
        let bridge = TerminalBridge()
        let settings = AppSettings()
        @Published var isSelected = true
        @Published var showsSFTP = false
        @Published var splitFraction = 0.5
        var resizeCount = 0

        init() {
            bridge.onResize = { [weak self] _, _ in self?.resizeCount += 1 }
        }
    }

    private struct SplitPane: View {
        @ObservedObject var fixture: Fixture

        var body: some View {
            TerminalSFTPLayout(showsSFTP: fixture.showsSFTP,
                               fraction: $fixture.splitFraction,
                               onFractionCommitted: { _ in },
                               terminal: { Pane(fixture: fixture) },
                               browser: { Color.clear })
        }
    }

    private struct Pane: View {
        @ObservedObject var fixture: Fixture

        var body: some View {
            if fixture.isSelected {
                TerminalContainer(bridge: fixture.bridge, settings: fixture.settings,
                                  initialColumns: 100, initialRows: 30, onSend: { _ in })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
