import AppKit
import SwiftUI
import TaugeKit

/// A lightweight code view: NSTextView with a line-number gutter, syntax
/// colours, undo and the standard Find bar. Used read-only for previews and
/// editable for the file editor.
struct CodeTextView: NSViewRepresentable {
    @Binding var text: String
    var language: HighlightLanguage
    var fontSize: Int
    var wrap: Bool
    var tabWidth: Int
    var isEditable: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        scroll.borderType = .noBorder

        let textView = NSTextView()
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

        let ruler = LineNumberRulerView(textView: textView, fontSize: CGFloat(fontSize))
        ruler.scrollView = scroll
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true

        context.coordinator.textView = textView
        context.coordinator.ruler = ruler
        context.coordinator.apply(text: text, language: language, fontSize: fontSize,
                                  wrap: wrap, tabWidth: tabWidth, isEditable: isEditable)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply(text: text, language: language, fontSize: fontSize,
                                  wrap: wrap, tabWidth: tabWidth, isEditable: isEditable)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeTextView
        weak var textView: NSTextView?
        weak var ruler: LineNumberRulerView?
        private var isApplying = false
        private var lastKey = ""
        private var lastTextLength = -1

        init(_ parent: CodeTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView, !isApplying else { return }
            let value = textView.string
            if parent.text != value { parent.text = value }
            if parent.isEditable {
                applyHighlight(to: textView)
            }
            ruler?.needsDisplay = true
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
            configureWrapping(scroll: textView.enclosingScrollView, textView: textView, wrap: wrap)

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
            ruler?.fontSize = CGFloat(fontSize)
            ruler?.needsDisplay = true
            lastKey = styleKey
            lastTextLength = textView.string.utf16.count
        }

        private func configureWrapping(scroll: NSScrollView?, textView: NSTextView, wrap: Bool) {
            guard let scroll, let container = textView.textContainer else { return }
            if wrap {
                textView.isHorizontallyResizable = false
                textView.autoresizingMask = [.width]
                container.widthTracksTextView = true
                container.containerSize = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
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
            ruler?.needsDisplay = true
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

final class LineNumberRulerView: NSRulerView {
    var fontSize: CGFloat = 12

    init(textView: NSTextView, fontSize: CGFloat) {
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        self.clientView = textView
        self.fontSize = fontSize
        self.ruleThickness = 42
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // NSTextView is flipped; the ruler has to match so line offsets line up.
    override var isFlipped: Bool { true }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView = clientView as? NSTextView,
              let layoutManager = textView.layoutManager,
              let container = textView.textContainer else { return }
        NSColor.textBackgroundColor.setFill()
        rect.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.width - 1, y: rect.minY, width: 1, height: rect.height).fill()

        let visibleRect = textView.visibleRect
        let text = textView.string as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: max(9, fontSize - 2), weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: container)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let originY = textView.textContainerOrigin.y - (scrollView?.contentView.bounds.minY ?? 0)

        var lineNumber = 1 + countNewlines(in: text, upTo: charRange.location)
        var charIndex = charRange.location
        let maxY = bounds.height
        while charIndex < text.length {
            let lineRange = text.lineRange(for: NSRange(location: charIndex, length: 0))
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: lineRange.location)
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
            let y = fragment.minY + originY
            if y > maxY { break }
            if y + fragment.height >= 0 {
                let label = String(lineNumber) as NSString
                let size = label.size(withAttributes: attributes)
                label.draw(at: NSPoint(x: bounds.width - size.width - 8, y: y + 2), withAttributes: attributes)
            }
            lineNumber += 1
            let next = NSMaxRange(lineRange)
            if next <= charIndex { break }
            charIndex = next
        }
    }

    private func countNewlines(in text: NSString, upTo location: Int) -> Int {
        let limit = min(max(0, location), text.length)
        guard limit > 0 else { return 0 }
        var count = 0
        var index = 0
        while index < limit {
            let range = text.lineRange(for: NSRange(location: index, length: 0))
            count += 1
            let next = NSMaxRange(range)
            if next <= index { break }
            index = next
        }
        return count
    }
}
