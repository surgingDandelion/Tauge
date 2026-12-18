import AppKit
import SwiftUI
import TaugeKit

/// A lightweight code view: NSTextView with a line-number gutter, syntax
/// colours, undo and the standard Find bar. Used read-only for previews and
/// editable for the file editor.
///
/// Two rules keep the panel from painting outside its slot, whatever order
/// SwiftUI lays things out in:
/// * the text container's width follows the text view itself, never the scroll
///   view's content size (zero before the first layout, stale during a
///   transition);
/// * the line numbers live in a plain clipped view beside the clip view instead
///   of an NSRulerView, whose private content view is as tall as the whole
///   document.
struct CodeTextView: NSViewRepresentable {
    @Binding var text: String
    var language: HighlightLanguage
    var fontSize: Int
    var wrap: Bool
    var tabWidth: Int
    var isEditable: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> CodeScrollView {
        let scroll = CodeScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        scroll.borderType = .noBorder

        // A real initial size: laying text out in a zero-width container puts
        // every glyph on its own line until the first resize.
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isVerticallyResizable = true
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.textColor = .textColor
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.delegate = context.coordinator
        scroll.documentView = textView
        scroll.gutter.textView = textView
        scroll.gutter.fontSize = CGFloat(fontSize)

        context.coordinator.textView = textView
        context.coordinator.gutter = scroll.gutter
        context.coordinator.observe(scroll: scroll)
        context.coordinator.apply(text: text, language: language, fontSize: fontSize,
                                  wrap: wrap, tabWidth: tabWidth, isEditable: isEditable)
        return scroll
    }

    func updateNSView(_ scroll: CodeScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply(text: text, language: language, fontSize: fontSize,
                                  wrap: wrap, tabWidth: tabWidth, isEditable: isEditable)
    }

    /// SwiftUI removes the host view afterwards; doing it here as well makes
    /// sure no scroll view or gutter outlives the panel it belonged to.
    static func dismantleNSView(_ scroll: CodeScrollView, coordinator: Coordinator) {
        coordinator.teardown()
        scroll.documentView = nil
        scroll.gutter.textView = nil
        scroll.removeFromSuperview()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeTextView
        weak var textView: NSTextView?
        weak var gutter: LineNumberGutterView?
        private var isApplying = false
        private var lastKey = ""
        private var lastTextLength = -1
        private var scrollObserver: NSObjectProtocol?

        init(_ parent: CodeTextView) {
            self.parent = parent
        }

        /// Redraws the gutter whenever the document scrolls.
        func observe(scroll: NSScrollView) {
            let clip = scroll.contentView
            clip.postsBoundsChangedNotifications = true
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: clip, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.gutter?.requestRedraw() }
            }
        }

        func teardown() {
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
            scrollObserver = nil
            textView?.delegate = nil
        }

        func textDidChange(_ notification: Notification) {
            guard let textView, !isApplying else { return }
            let value = textView.string
            if parent.text != value { parent.text = value }
            if parent.isEditable {
                applyHighlight(to: textView)
            }
            gutter?.invalidate()
            lastKey = key(for: parent)
            lastTextLength = value.utf16.count
        }

        private func key(for parent: CodeTextView) -> String {
            "\(parent.language.rawValue)|\(parent.fontSize)|\(parent.wrap)|\(parent.tabWidth)|\(parent.isEditable)"
        }

        func apply(text: String, language: HighlightLanguage, fontSize: Int,
                   wrap: Bool, tabWidth: Int, isEditable: Bool) {
            guard let textView else { return }
            let styleKey = key(for: parent)
            let externalChange = textView.string != text
            if !externalChange, styleKey == lastKey, text.utf16.count == lastTextLength, lastTextLength >= 0 {
                return
            }
            isApplying = true
            defer { isApplying = false }

            let font = NSFont.monospacedSystemFont(ofSize: CGFloat(fontSize), weight: .regular)
            let paragraph = NSMutableParagraphStyle()
            let spaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width
            paragraph.defaultTabInterval = spaceWidth * CGFloat(max(1, tabWidth))
            paragraph.tabStops = []
            paragraph.lineBreakMode = wrap ? .byCharWrapping : .byClipping

            if externalChange {
                textView.string = text
            }
            textView.isEditable = isEditable
            textView.font = font
            textView.defaultParagraphStyle = paragraph
            textView.typingAttributes = [.font: font, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph]
            configureWrapping(textView: textView, wrap: wrap)

            if let storage = textView.textStorage {
                storage.beginEditing()
                let full = NSRange(location: 0, length: storage.length)
                storage.setAttributes([.font: font, .foregroundColor: NSColor.textColor, .paragraphStyle: paragraph],
                                      range: full)
                applyHighlight(to: textView, storage: storage, language: language)
                storage.endEditing()
            }
            if externalChange || styleKey != lastKey {
                textView.setSelectedRange(NSRange(location: 0, length: 0))
                textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
            }
            gutter?.fontSize = CGFloat(fontSize)
            gutter?.invalidate()
            lastKey = styleKey
            lastTextLength = textView.string.utf16.count
        }

        /// The documented NSTextView-in-NSScrollView arrangement: a wrapping
        /// container has no width of its own and follows the text view, a
        /// clipping one is unbounded. Neither reads the scroll view's size.
        private func configureWrapping(textView: NSTextView, wrap: Bool) {
            guard let container = textView.textContainer, let scroll = textView.enclosingScrollView else { return }
            if wrap {
                textView.isHorizontallyResizable = false
                textView.autoresizingMask = [.width]
                container.widthTracksTextView = true
                container.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
                scroll.hasHorizontalScroller = false
            } else {
                textView.isHorizontallyResizable = true
                textView.autoresizingMask = []
                container.widthTracksTextView = false
                container.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
                scroll.hasHorizontalScroller = true
            }
        }

        private func applyHighlight(to textView: NSTextView) {
            guard let storage = textView.textStorage, storage.length <= 120_000 else { return }
            storage.beginEditing()
            let full = NSRange(location: 0, length: storage.length)
            let font = textView.font ?? NSFont.monospacedSystemFont(ofSize: CGFloat(parent.fontSize), weight: .regular)
            storage.addAttribute(.font, value: font, range: full)
            storage.addAttribute(.foregroundColor, value: NSColor.textColor, range: full)
            applyHighlight(to: textView, storage: storage, language: parent.language)
            storage.endEditing()
            gutter?.needsDisplay = true
        }

        private func applyHighlight(to textView: NSTextView, storage: NSTextStorage, language: HighlightLanguage) {
            guard language != .plain, storage.length <= 400_000 else { return }
            let spans = SyntaxHighlighter.highlight(text: storage.string, language: language)
            for span in spans {
                guard span.range.location >= 0, NSMaxRange(span.range) <= storage.length else { continue }
                let color: NSColor
                switch span.kind {
                case .keyword: color = .systemPink
                case .string: color = .systemGreen
                case .comment: color = .secondaryLabelColor
                case .number: color = .systemOrange
                case .type: color = .systemBlue
                }
                storage.addAttribute(.foregroundColor, value: color, range: span.range)
            }
        }
    }
}

/// Scroll view with a fixed line-number gutter on its leading edge. Tiling
/// keeps the clip view (and with it the document) to the right of the gutter,
/// the way a ruler would, but with no document-sized subview: the gutter is a
/// sibling of the clip view that never scrolls and never grows.
final class CodeScrollView: NSScrollView {
    static let gutterWidth: CGFloat = 42

    let gutter = LineNumberGutterView(frame: NSRect(x: 0, y: 0, width: CodeScrollView.gutterWidth, height: 0))

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        gutter.autoresizingMask = [.height]
        addSubview(gutter)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        tile()
    }

    override func tile() {
        super.tile()
        let width = Self.gutterWidth
        gutter.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        let clip = contentView.frame
        // Whatever super.tile() reserved on the trailing edge for the scroller.
        let reserved = max(0, bounds.maxX - clip.maxX)
        let target = NSRect(x: width, y: clip.minY,
                            width: max(0, bounds.width - width - reserved), height: clip.height)
        if clip != target { contentView.frame = target }
        // A wrapping text view is exactly as wide as the clip view. Autoresizing
        // alone cannot guarantee that: the margins are fixed the first time the
        // clip view is resized, and the text view starts out wider than a
        // zero-sized scroll view.
        if let textView = documentView as? NSTextView, !textView.isHorizontallyResizable,
           textView.frame.width != contentView.bounds.width {
            var frame = textView.frame
            frame.size.width = contentView.bounds.width
            textView.frame = frame
        }
        if let horizontal = horizontalScroller, !horizontal.isHidden {
            var frame = horizontal.frame
            frame.origin.x = width
            frame.size.width = target.width
            horizontal.frame = frame
        }
        gutter.needsDisplay = true
    }
}

/// Line numbers for the logical lines visible in the text view. Draws only
/// inside its own bounds and keeps a cached index of line starts so a redraw
/// costs the lines on screen, not the whole document.
final class LineNumberGutterView: NSView {
    weak var textView: NSTextView?
    var fontSize: CGFloat = 12 { didSet { needsDisplay = true } }

    private var lineStarts: [Int] = [0]
    private var indexedLength = -1
    /// How often a redraw was asked for; lets the self-check see that
    /// scrolling reaches the gutter.
    private(set) var redrawRequests = 0

    override var isFlipped: Bool { true }

    /// Call when the text or its layout changed.
    func invalidate() {
        indexedLength = -1
        requestRedraw()
    }

    /// Call when the document scrolled.
    func requestRedraw() {
        redrawRequests += 1
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.width - 1, y: bounds.minY, width: 1, height: bounds.height).fill()

        guard let textView, let layoutManager = textView.layoutManager,
              let container = textView.textContainer else { return }
        let string = textView.string as NSString
        let starts = lineStarts(for: string)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: max(9, fontSize - 2), weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let origin = textView.textContainerOrigin

        func drawLabel(_ number: Int, at y: CGFloat) {
            let label = String(number) as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(at: NSPoint(x: bounds.width - size.width - 8, y: y), withAttributes: attributes)
        }

        guard string.length > 0 else {
            drawLabel(1, at: origin.y)
            return
        }

        // The first logical line that starts inside the visible part.
        let top = convert(NSPoint(x: 0, y: bounds.minY), to: textView)
        let point = NSPoint(x: max(0, top.x - origin.x), y: top.y - origin.y)
        let hit = layoutManager.characterIndex(for: point, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        let character = min(max(hit, 0), string.length - 1)
        var line = line(containing: character, in: starts)
        while line < starts.count {
            let start = starts[line]
            guard start < string.length else { break }
            let glyph = layoutManager.glyphIndexForCharacter(at: start)
            guard glyph != NSNotFound else { break }
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            guard !fragment.isEmpty else { break }
            let rect = textView.convert(fragment.offsetBy(dx: origin.x, dy: origin.y), to: self)
            if rect.minY > bounds.maxY { break }
            if rect.maxY >= bounds.minY { drawLabel(line + 1, at: rect.minY + 2) }
            line += 1
        }
    }

    private func lineStarts(for string: NSString) -> [Int] {
        if indexedLength == string.length { return lineStarts }
        var starts = [0]
        let length = string.length
        let chunk = 1 << 16
        var buffer = [unichar](repeating: 0, count: chunk)
        var location = 0
        while location < length {
            let count = min(chunk, length - location)
            string.getCharacters(&buffer, range: NSRange(location: location, length: count))
            for index in 0..<count {
                let unit = buffer[index]
                guard unit == 0x0A || unit == 0x0D || unit == 0x2029 else { continue }
                let next = index + 1 < count ? buffer[index + 1] : (location + count < length ? string.character(at: location + count) : 0)
                // CRLF is one break, counted at the line feed.
                if unit == 0x0D, next == 0x0A { continue }
                starts.append(location + index + 1)
            }
            location += count
        }
        lineStarts = starts
        indexedLength = length
        return starts
    }

    private func line(containing character: Int, in starts: [Int]) -> Int {
        var low = 0
        var high = starts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= character { low = middle } else { high = middle - 1 }
        }
        return low
    }
}
