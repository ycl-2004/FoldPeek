import AppKit

/// Shows characters: a source file, running prose, or a table.
///
/// The text arrives set at its designed size. The reader's text scale is applied
/// here, to a copy, so changing it never reads or parses the file again.
@MainActor
final class TextSurface: PreviewSurface {
    /// How the text is meant to be read. Each wants its own treatment, and
    /// everything around the text follows from this one choice.
    enum Mode {
        /// A file as written: line numbers, indentation guides, ruled paper.
        case source
        /// The last lines of a longer file, opened at the very end. Counting
        /// them from 1 would number them wrongly, so they carry no numbers.
        case sourceEnd
        /// Running text, held to a reading measure instead of filling a wide
        /// panel edge to edge. Ruled paper behind it is what makes a long
        /// document hard to read, so it gets none.
        case prose
        /// One table on the full width of the card. A reading measure would
        /// only make it scroll sooner.
        case table

        var isSource: Bool { self == .source || self == .sourceEnd }
    }

    private let textView = CodeTextView()
    private let scrollView = NSScrollView()
    private let lineRuler: LineNumberRulerView
    private let preferences: Preferences

    private var mode = Mode.source
    /// The text at its designed size.
    private var text = NSAttributedString()

    var view: NSView { scrollView }
    var showsGrain: Bool { mode.isSource }

    init(preferences: Preferences) {
        self.preferences = preferences
        // The view goes into its scroll view before anything can resize it.
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        textView.isEditable = false
        textView.isSelectable = true
        // Plain characters only: no RTF, no attributed payloads, and nothing that
        // reads the text for spelling, links, or data.
        textView.isRichText = false
        textView.importsGraphics = false
        textView.enabledTextCheckingTypes = 0
        textView.font = PaperTheme.mono(11)
        textView.textColor = PaperTheme.ink
        textView.drawsBackground = false
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        // A new text view's maximum width is zero, which would pin a wide table.
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )

        lineRuler = LineNumberRulerView(textView: textView, scrollView: scrollView)
        scrollView.hasVerticalRuler = true
        scrollView.verticalRulerView = lineRuler

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(visibleWidthDidChange),
            name: NSView.frameDidChangeNotification,
            object: scrollView.contentView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(preferencesDidChange),
            name: Preferences.didChangeNotification,
            object: preferences
        )
        setText()
    }

    /// - Parameter text: set at its designed size. The lines of a source bring
    ///   no paragraph style and get the one that belongs to source.
    func show(_ text: NSAttributedString, as mode: Mode) {
        self.mode = mode
        self.text = (mode.isSource ? text.withSourceTabs : text).withCostlyLinesBroken(isSource: mode.isSource)
        setText()
        settle()
        if mode == .sourceEnd {
            textView.scrollToEndOfDocument(nil)
        } else {
            textView.scroll(.zero)
        }
    }

    /// Lets the scroll bars come in before a position is chosen. Bars that take
    /// up room narrow the page, and the text wraps again beside them.
    private func settle() {
        textView.layOutPage()
        scrollView.tile()
    }

    func unload() {
        text = NSAttributedString()
        textView.show(text)
    }

    /// Prepares everything around the text. The page must be empty by then:
    /// each of these can change its width, and with text on it that means laying
    /// all of the text out again.
    private func setPage() {
        textView.drawsIndentGuides = mode.isSource
        scrollView.rulersVisible = mode == .source
        textView.baseInset = mode == .prose
            ? NSSize(width: 30, height: 26)
            : NSSize(width: 10, height: 10)
        textView.maximumReadingWidth = mode == .prose ? PaperTheme.readingWidth : nil

        let scale = CGFloat(preferences.textScale)
        textView.textScale = scale
        lineRuler.textScale = scale
        if mode.isSource { lineRuler.refresh(for: text.string as NSString) }
        // The gutter only takes its new width when the scroll view tiles.
        scrollView.tile()
    }

    /// Sets the text at the reader's scale. The reading measure and the margins
    /// stay as they are: they belong to the page, not to the type.
    private func setText() {
        textView.show(NSAttributedString())
        setPage()
        textView.show(text.scaled(by: textView.textScale))
        if mode.isSource { textView.refreshCodeMetrics() }
    }

    @objc private func visibleWidthDidChange() {
        textView.fitPage()
    }

    @objc private func preferencesDidChange(_ notification: Notification) {
        guard Preferences.changedKey(in: notification) == .textScale, text.length > 0 else { return }
        let reading = textView.firstVisibleCharacter
        setText()
        textView.scroll(toCharacter: reading)
    }
}

extension NSMutableParagraphStyle {
    /// How many columns a tab takes in code.
    private static let columnsPerTab: CGFloat = 4

    /// Puts a tab stop every few columns of `font`, all the way across. The
    /// default style has twelve stops, and a tab past the last of them breaks
    /// the line.
    func setCodeTabStops(for font: NSFont) {
        let interval = Self.columnsPerTab * TableLayout.width(of: " ", font: font)
        defaultTabInterval = interval
        // The interval counts from the edge of the page. Lines that are set in
        // need stops of their own, as far as a line can go.
        tabStops = firstLineHeadIndent == 0 ? [] : stride(
            from: firstLineHeadIndent + interval, to: PaperTheme.readingWidth, by: interval
        ).map { NSTextTab(textAlignment: .left, location: $0) }
    }
}

private extension NSAttributedString {
    /// The same text with the tab stops of code.
    var withSourceTabs: NSAttributedString {
        guard length > 0, let font = attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return self }
        let style = NSMutableParagraphStyle()
        style.setCodeTabStops(for: font)

        let copy = NSMutableAttributedString(attributedString: self)
        copy.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: length))
        return copy
    }

    /// The same text at a multiple of its size. Whatever was measured against
    /// the type grows with it: spacing, indents, the tab stops and width of a
    /// table, and where the rule beside a quote stands.
    func scaled(by scale: CGFloat) -> NSAttributedString {
        guard scale != 1 else { return self }
        let copy = NSMutableAttributedString(attributedString: self)
        let whole = NSRange(location: 0, length: length)

        copy.beginEditing()
        enumerateAttribute(.font, in: whole) { value, range, _ in
            guard let font = value as? NSFont else { return }
            copy.addAttribute(.font, value: PaperTheme.scaled(font, by: scale), range: range)
        }
        // Text without a style of its own has the default one, tab stops and all.
        enumerateAttribute(.paragraphStyle, in: whole) { value, range, _ in
            let style = (value as? NSParagraphStyle ?? .default).scaled(by: scale)
            copy.addAttribute(.paragraphStyle, value: style, range: range)
        }
        for key in [NSAttributedString.Key.markdownTable, .markdownQuote, .baselineOffset, .kern] {
            enumerateAttribute(key, in: whole) { value, range, _ in
                guard let length = value as? CGFloat else { return }
                copy.addAttribute(key, value: length * scale, range: range)
            }
        }
        copy.endEditing()
        return copy
    }
}

private extension NSParagraphStyle {
    func scaled(by scale: CGFloat) -> NSParagraphStyle {
        guard let style = mutableCopy() as? NSMutableParagraphStyle else { return self }
        style.lineSpacing *= scale
        style.paragraphSpacing *= scale
        style.paragraphSpacingBefore *= scale
        style.firstLineHeadIndent *= scale
        style.headIndent *= scale
        style.tailIndent *= scale
        style.minimumLineHeight *= scale
        style.maximumLineHeight *= scale
        style.defaultTabInterval *= scale
        style.tabStops = tabStops.map {
            NSTextTab(textAlignment: $0.alignment, location: $0.location * scale, options: $0.options)
        }
        return style
    }
}

// MARK: - Long lines

private extension NSAttributedString {
    /// How much one line may ask of the text system, in the units of `costlyPlaces`.
    /// Text of ordinary make never comes near it.
    static let maximumLineCost = 4_000

    /// Stands where a line of a file is broken for display, so that nobody takes
    /// the break for one of the file's own.
    static let breakNote = "〔此行过长，在此换行显示，原文并未换行〕"

    /// The same text with a break in every line that would hold up the page. What
    /// is put in is marked as `.displayOnly`, and in text shown as it is written
    /// it comes with a note.
    func withCostlyLinesBroken(isSource: Bool) -> NSAttributedString {
        var breaks: [Int] = []
        (string as NSString).enumerateSubstrings(
            in: NSRange(location: 0, length: length), options: [.byLines, .substringNotRequired]
        ) { _, line, _, _ in
            // A character costs two at the most: itself, and a change of style.
            guard line.length > Self.maximumLineCost / 2 else { return }
            breaks += self.attributedSubstring(from: line).costlyPlaces.map { line.location + $0 }
        }
        guard !breaks.isEmpty else { return self }

        let text = NSMutableAttributedString(attributedString: self)
        // From the end, so that the places before a break stay where they are.
        for location in breaks.reversed() {
            var attributes = self.attributes(at: location - 1, effectiveRange: nil)
            attributes[.displayOnly] = true
            let lineBreak = NSMutableAttributedString(string: "\u{2028}", attributes: attributes)
            if isSource || attributes[.markdownCodeBlock] != nil {
                attributes[.font] = PaperTheme.mono(9)
                attributes[.foregroundColor] = PaperTheme.Syntax.gutterText
                attributes[.languageIdentifier] = "zh-Hans"
                lineBreak.append(NSAttributedString(string: Self.breakNote + "\u{2028}", attributes: attributes))
            }
            text.insert(lineBreak, at: location)
        }
        return text
    }

    /// Where this line has to be broken.
    ///
    /// The time AppKit takes to lay out a line, up to the next break, grows with
    /// the square of its length when it is written from right to left, in
    /// Burmese or in flags, and with the square of how often its style changes. A
    /// change of font is one: Chinese and English in turns change it at every
    /// turn, because another font stands in for what the first one lacks. So each
    /// character of a script that is not known to be cheap counts, and so do each
    /// tab and each change of style. Latin, Greek, Cyrillic, and CJK text of one style is
    /// laid out in time that follows its length, and stays whole. So does a pile
    /// of Latin accents on one letter, which cutting slows down.
    var costlyPlaces: [Int] {
        let line = withoutColors
        let whole = NSRange(location: 0, length: length)
        // Chooses the stand-in fonts.
        line.fixAttributes(in: whole)

        let units = Array(string.utf16)
        var breaks: [Int] = []
        var cost = 0
        /// The place after the last space, and the cost up to there.
        var space = (location: 0, cost: 0)

        line.enumerateAttributes(in: whole) { _, range, _ in
            cost += 1
            for index in range.location..<NSMaxRange(range) {
                let unit = units[index]
                if cost >= Self.maximumLineCost, !UTF16.isTrailSurrogate(unit) {
                    if space.cost > Self.maximumLineCost / 2 {
                        breaks.append(space.location)
                        cost -= space.cost
                    } else {
                        // A character of thousands of joined parts is cut.
                        let character = line.mutableString.rangeOfComposedCharacterSequence(at: index).location
                        breaks.append(character > breaks.last ?? 0 ? character : index)
                        cost = 0
                    }
                    space.cost = 0
                }
                let isPiledAccent = Self.isAccent(unit) && index > 0 && Self.isAccent(units[index - 1])
                if !Self.isCheap(unit), !isPiledAccent { cost += 1 }
                if unit == 0x20 { space = (index + 1, cost) }
            }
        }
        return breaks
    }

    /// Whether a UTF-16 unit belongs to a script AppKit lays out quickly at any
    /// length. A tab does not: it is measured against everything before it.
    static func isCheap(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x20..<0x300, 0x370..<0x530, 0x2010..<0x2C00: return true
        default: return Unicode.Scalar(unit)?.isCJK ?? false
        }
    }

    /// The combining marks of Latin, Greek, and Cyrillic letters.
    static func isAccent(_ unit: UInt16) -> Bool {
        (0x300..<0x370).contains(unit)
    }
}

extension Unicode.Scalar {
    /// Chinese and Japanese text, and its full-width punctuation. Hangul is not
    /// included, because Korean separates its words with spaces.
    var isCJK: Bool {
        switch value {
        case 0x2E80...0x312F, 0x3190...0x9FFF, 0xF900...0xFAFF, 0xFE30...0xFE4F,
             0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x20000...0x3FFFF:
            return true
        default:
            return false
        }
    }
}
