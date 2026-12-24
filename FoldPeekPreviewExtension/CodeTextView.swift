import AppKit

extension NSAttributedString.Key {
    /// Marks a fenced code block, so the view can paint one solid panel behind
    /// it. A background colour attribute paints per glyph run and leaves a
    /// ragged edge wherever a line is short.
    static let markdownCodeBlock = NSAttributedString.Key("foldpeek.markdown.codeBlock")
    /// Marks a block quote, so the view can draw its wine rule. The value is how
    /// far the rule is set in from the left edge of the text.
    static let markdownQuote = NSAttributedString.Key("foldpeek.markdown.quote")
    /// Marks a whole table, for its panel and border. The value is the table's
    /// own width, measured from the left edge of the text, so the view can give
    /// its rows the room their columns were laid out for.
    static let markdownTable = NSAttributedString.Key("foldpeek.markdown.table")
    /// Marks one table row, carrying its index so the header can be banded and
    /// every row ruled off.
    static let markdownTableRow = NSAttributedString.Key("foldpeek.markdown.tableRow")
    /// Marks what breaks a line for display and is not in the file. Copying
    /// leaves it out.
    static let displayOnly = NSAttributedString.Key("foldpeek.displayOnly")
}

/// A read-only text view that reads like an editor: indentation guides behind
/// the text, and line numbers in a gutter.
///
/// Text wraps to the visible width, or to the reading column where one is set.
/// A table that needs more than that keeps its own width: the page grows
/// sideways and scrolls, and the lines around the table stay in the column.
///
/// Everything drawn here is computed from the plain characters already loaded.
/// The view never re-reads the file and never interprets it as a document.
final class CodeTextView: NSTextView {
    /// Guides suit source, not prose; Markdown turns them off.
    var drawsIndentGuides = true {
        didSet { needsDisplay = true }
    }

    /// Caps the measure for prose and centres it. Source is left unbounded,
    /// because wrapping a long line is worse than a long line.
    var maximumReadingWidth: CGFloat? {
        didSet { fitPage() }
    }

    /// The inset used when no reading cap applies.
    var baseInset = NSSize(width: 10, height: 10) {
        didSet { fitPage() }
    }

    /// The multiple of its designed size the text is set at. What is drawn
    /// around the text keeps its distance from it.
    var textScale: CGFloat = 1

    /// Columns per indentation level, detected from the text itself.
    private(set) var indentUnit = 4

    /// The storage owns the layout manager and the container, and nothing but
    /// this view owns the storage.
    private let storage = NSTextStorage()
    private let page = PageContainer()
    private let manager = PageLayoutManager()
    /// The width the widest table in the text needs, or 0 without one.
    private var tableWidth: CGFloat = 0

    /// Indent of a code block's text from the left edge of its panel.
    static let codePanelInset: CGFloat = 14
    /// How far a code block's panel reaches above and below its text.
    private static let codePanelOutset: CGFloat = 8
    /// How many lines are read to detect the indentation unit.
    private static let sampledLines = 500
    /// How many leading characters of a line can carry guides.
    private static let maximumIndentLength = 256

    /// Builds the text system by hand, for the page container and for TextKit 1,
    /// which the gutter and everything drawn behind the text are written for.
    override init(frame frameRect: NSRect = .zero) {
        manager.addTextContainer(page)
        page.widthTracksTextView = true
        super.init(frame: frameRect, textContainer: page)
        // Comes last: with text to lay out, the view would resize itself while
        // it is still being set up, and move its origin doing so.
        storage.addLayoutManager(manager)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Replaces the text and gives its tables the room they need. The text is laid
    /// out later, as much of it at a time as is in sight.
    func show(_ text: NSAttributedString) {
        manager.coloredText = text
        storage.setAttributedString(text.withoutColors)

        tableWidth = 0
        text.enumerateAttribute(.markdownTable, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            guard let value = value as? CGFloat else { return }
            tableWidth = max(tableWidth, page.width(forTable: value))
        }
        fitPage()
    }

    /// Recomputes the metrics the guides depend on. Call after setting text.
    func refreshCodeMetrics() {
        indentUnit = Self.detectIndentUnit(in: string)
        needsDisplay = true
    }

    /// A page that wraps takes its width from the view. A wider one sets it:
    /// left alone, AppKit shrinks the view to its longest line and cuts off the
    /// rules drawn past it.
    override func setFrameSize(_ newSize: NSSize) {
        if page.columnWidth == nil {
            super.setFrameSize(newSize)
            fitPage()
        } else {
            let viewWidth = page.size.width + textContainerInset.width * 2
            super.setFrameSize(NSSize(width: viewWidth, height: newSize.height))
        }
    }

    /// Fits the page to the visible width. A page wider than that does not
    /// follow its scroll view, so the owner calls this when the width changes.
    func fitPage() {
        let visibleWidth = self.visibleWidth
        var inset = baseInset
        if let maximumReadingWidth {
            let measure = max(maximumReadingWidth, tableWidth)
            inset.width = max(baseInset.width, (visibleWidth - measure) / 2)
        }
        if textContainerInset != inset { textContainerInset = inset }

        let room = visibleWidth - inset.width * 2
        let column = min(room, maximumReadingWidth ?? room)
        if tableWidth > 0, tableWidth > column {
            widen(to: max(room, tableWidth), column: column)
        } else {
            wrap(at: visibleWidth)
        }
    }

    /// The width left for the text. The clip view reaches under the gutter and
    /// sets that part aside as an inset.
    private var visibleWidth: CGFloat {
        guard let clip = enclosingScrollView?.contentView else { return frame.width }
        return clip.frame.width - clip.contentInsets.left - clip.contentInsets.right
    }

    /// Sizes the page by hand. A tab stop past the edge of a line is ignored,
    /// so the lines of a table must be as wide as the table.
    private func widen(to width: CGFloat, column: CGFloat) {
        let viewWidth = width + textContainerInset.width * 2
        guard page.columnWidth != column || page.size.width != width || frame.width != viewWidth else { return }
        page.widthTracksTextView = false
        page.columnWidth = column
        page.size.width = width

        autoresizingMask = []
        isHorizontallyResizable = true
        enclosingScrollView?.hasHorizontalScroller = true
        setFrameSize(NSSize(width: viewWidth, height: frame.height))
    }

    /// Lets every line wrap to the view, and the view follow its scroll view.
    private func wrap(at width: CGFloat) {
        guard page.columnWidth != nil else { return }
        page.columnWidth = nil

        enclosingScrollView?.hasHorizontalScroller = false
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        setFrameSize(NSSize(width: width, height: frame.height))
        page.size.width = width - textContainerInset.width * 2
        page.widthTracksTextView = true
    }

    /// Lays out the text down to a screenful below `top`, and takes that height.
    /// The rest of a long file follows when there is time for it.
    func layOutPage(at top: CGFloat = 0) {
        guard let layoutManager, let clip = enclosingScrollView?.contentView else { return }
        let start = NSRect(x: 0, y: 0, width: page.size.width, height: top + clip.frame.height)
        layoutManager.ensureLayout(forBoundingRect: start, in: page)
        let height = layoutManager.usedRect(for: page).height + textContainerInset.height * 2
        if height > frame.height { setFrameSize(NSSize(width: frame.width, height: height)) }
    }

    /// The character at the top left of what is on show.
    var firstVisibleCharacter: Int {
        guard let layoutManager else { return 0 }
        let glyph = glyphs(under: visibleRect).location
        return glyph < layoutManager.numberOfGlyphs ? layoutManager.characterIndexForGlyph(at: glyph) : 0
    }

    /// Puts the line holding a character at the top; the first line brings its
    /// margin along.
    func scroll(toCharacter index: Int) {
        guard let layoutManager, index > 0, index < storage.length else {
            scroll(.zero)
            return
        }
        let glyph = layoutManager.glyphIndexForCharacter(at: index)
        let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        // The view cannot scroll past the height it has taken so far.
        layOutPage(at: line.minY)
        scroll(NSPoint(x: 0, y: line.minY + textContainerOrigin.y))
    }

    // MARK: - Copying

    /// Leaves out the breaks that are there for display. A selection without any
    /// is AppKit's to copy. Plain characters are all this view hands on, and
    /// AppKit asks for them by an older name than `.string`.
    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        let selected = selectedRanges.map { storage.attributedSubstring(from: $0.rangeValue) }
        let parts = selected.map(\.withoutDisplayOnlyText)
        guard !isRichText, parts != selected.map(\.string) else {
            return super.writeSelection(to: pboard, type: type)
        }
        return pboard.setString(parts.joined(separator: "\n"), forType: type)
    }

    // MARK: - No way out

    /// Copying is all the text offers. AppKit builds its own menu with the data
    /// detectors, whatever the view's checking settings are: over a phone number
    /// it opens the reader's contacts and offers to call, and over any text it
    /// offers a web search.
    override func menu(for event: NSEvent) -> NSMenu? {
        .commands([
            ("拷贝", #selector(copy(_:)), selectedRange().length > 0),
            ("全选", #selector(selectAll(_:)), storage.length > 0)
        ], target: self)
    }

    /// A force click would look the text up through the same detectors.
    override func quickLook(with event: NSEvent) {}

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        // Decorations first, so the text lands on top of them.
        drawMarkdownBlocks(in: dirtyRect)
        drawIndentGuides(in: dirtyRect)
        super.draw(dirtyRect)
    }

    /// Paints the panels behind fenced code and tables, the rules inside a
    /// table, and the bar beside a quote.
    private func drawMarkdownBlocks(in dirtyRect: NSRect) {
        // The marks are read from the text as it came. Asked for a range, the
        // storage first chooses stand-in fonts for all of it, and a block can be
        // the whole of a long file.
        let text = manager.coloredText
        guard let layoutManager, text.length > 0 else { return }

        let origin = textContainerOrigin
        let fullRange = NSRange(location: 0, length: text.length)
        let scale = textScale
        let codePanelOutset = Self.codePanelOutset * scale
        // A panel reaches past its text, so a band holding only that margin
        // still has to find it.
        let glyphRange = glyphs(under: dirtyRect.insetBy(dx: 0, dy: -codePanelOutset))
        let visibleRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        guard visibleRange.length > 0 else { return }

        /// Text past this is not laid out yet, and drawing must not ask for it.
        let laidOutEnd = layoutManager.firstUnlaidCharacterIndex()

        /// The lines of a block from the top of the first to the bottom of the
        /// last, or to somewhere out of sight while the last is not laid out.
        func lines(of range: NSRange) -> (top: CGFloat, bottom: CGFloat) {
            func line(at index: Int) -> NSRect {
                let glyph = layoutManager.glyphIndexForCharacter(at: index)
                return layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            }
            let isLaidOut = NSMaxRange(range) <= laidOutEnd
            return (
                origin.y + line(at: range.location).minY,
                isLaidOut ? origin.y + line(at: NSMaxRange(range) - 1).maxY : dirtyRect.maxY + dirtyRect.height
            )
        }

        /// The band a block's panel covers: the full measure of its lines, not
        /// just the longest of them. A block inside a quote is indented past
        /// its own `textInset`, and its panel moves in by the difference.
        func band(of range: NSRange, textInset: CGFloat) -> NSRect {
            let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            let indent = max(0, (style?.firstLineHeadIndent ?? 0) - textInset * scale)
            let lines = lines(of: range)
            return NSRect(
                x: origin.x + indent, y: lines.top,
                width: page.measure(at: range.location) - indent, height: lines.bottom - lines.top
            )
        }

        /// Walks the marked spans intersecting the dirty rect, handing back the
        /// span's *whole* range each time.
        ///
        /// AppKit redraws in horizontal bands, so a span crossing two bands is
        /// visited twice with two clipped ranges. Drawing those directly would
        /// stack one rounded panel per band. Expanding to the longest effective
        /// range and skipping repeats keeps every span a single shape.
        func forEachSpan(_ key: NSAttributedString.Key, _ body: (Any, NSRange) -> Void) {
            var seen = Set<Int>()
            text.enumerateAttribute(key, in: visibleRange) { value, range, _ in
                guard let value else { return }
                var effective = NSRange()
                _ = text.attribute(
                    key, at: range.location, longestEffectiveRange: &effective, in: fullRange
                )
                guard seen.insert(effective.location).inserted else { return }
                body(value, effective)
            }
        }

        forEachSpan(.markdownCodeBlock) { _, range in
            let rect = band(of: range, textInset: Self.codePanelInset)
                .insetBy(dx: 0, dy: -codePanelOutset)

            let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
            PaperTheme.surfaceMuted.withAlphaComponent(0.55).setFill()
            path.fill()
            PaperTheme.borderSubtle.setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        forEachSpan(.markdownTable) { _, range in
            let rect = band(of: range, textInset: TableLayout.inset)
                .insetBy(dx: 0, dy: -6 * scale)

            let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
            PaperTheme.paper.setFill()
            path.fill()
            PaperTheme.hairline.setStroke()
            path.lineWidth = 1
            path.stroke()
        }

        // Ruling every row is what makes a table with uneven columns scannable.
        forEachSpan(.markdownTableRow) { value, range in
            guard let index = (value as? NSNumber)?.intValue else { return }
            let rect = band(of: range, textInset: TableLayout.inset)

            if index == 0 {
                let header = rect.insetBy(dx: 0, dy: -4 * scale)
                PaperTheme.denimTint.setFill()
                header.fill()
                PaperTheme.denim.withAlphaComponent(0.30).setFill()
                NSRect(x: header.minX, y: header.maxY - 1, width: header.width, height: 1).fill()
            } else {
                PaperTheme.borderSubtle.setFill()
                NSRect(x: rect.minX + 8, y: rect.maxY + 3 * scale, width: rect.width - 16, height: 1).fill()
            }
        }

        forEachSpan(.markdownQuote) { value, range in
            guard let indent = value as? CGFloat else { return }
            let lines = lines(of: range)
            let bar = NSRect(x: origin.x + indent + 2, y: lines.top - 1, width: 3, height: lines.bottom - lines.top + 2)
            PaperTheme.wine.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
        }
    }

    private func drawIndentGuides(in dirtyRect: NSRect) {
        guard drawsIndentGuides,
              let layoutManager, let textContainer, let textStorage, textStorage.length > 0,
              let ruler = enclosingScrollView?.verticalRulerView as? LineNumberRulerView
        else { return }

        // The storage's own string: `string` bridges a copy of the whole file.
        let source = textStorage.mutableString
        // The layout measures from inside the padding; a guide sits that much
        // to the left of its column.
        let left = textContainerOrigin.x - textContainer.lineFragmentPadding
        let top = textContainerOrigin.y

        let guides = NSBezierPath()
        guides.lineWidth = 1

        layoutManager.enumerateLineFragments(forGlyphRange: glyphs(under: dirtyRect)) { _, usedRect, _, fragmentGlyphs, _ in
            // Wrapped fragments inherit the indent of their line.
            let character = layoutManager.characterIndexForGlyph(at: fragmentGlyphs.location)
            let lineStart = ruler.lineStart(containing: character)
            let indent = Self.indent(of: source, at: lineStart, unit: self.indentUnit)
            guard indent.levels > 1 else { return }

            for level in 1..<indent.levels {
                // Where the layout put that character is right for tabs too,
                // whose width is not a number of columns.
                let glyph = layoutManager.glyphIndexForCharacter(at: lineStart + level * indent.stride)
                let x = (left + layoutManager.location(forGlyphAt: glyph).x).rounded() + 0.5
                guides.move(to: NSPoint(x: x, y: usedRect.minY + top))
                guides.line(to: NSPoint(x: x, y: usedRect.maxY + top))
            }
        }

        PaperTheme.Syntax.guide.setStroke()
        guides.stroke()
    }

    // MARK: - Indentation

    /// How many guide columns a line sits behind, and how many characters of
    /// its indentation each one takes: one tab, or a unit of spaces.
    private static func indent(of source: NSString, at lineStart: Int, unit: Int) -> (levels: Int, stride: Int) {
        let none = (levels: 0, stride: 1)
        guard lineStart < source.length else { return none }
        let first = source.character(at: lineStart)
        guard first == 32 || first == 9 else { return none }

        let end = min(source.length, lineStart + maximumIndentLength)
        var index = lineStart
        var run = 0
        while index < end {
            let character = source.character(at: index)
            guard character == 32 || character == 9 else { break }
            if character == first, index == lineStart + run { run += 1 }
            index += 1
        }

        // A blank line carries no indent worth drawing.
        guard index < source.length else { return none }
        let next = source.character(at: index)
        guard next != 10, next != 13 else { return none }
        return first == 9 ? (run, 1) : (run / unit, unit)
    }

    /// The indent step the author used most. Counting steps, rather than taking
    /// the smallest indent, keeps a block comment's ` * ` lines and the odd
    /// aligned continuation from deciding it. Clamped so a one-space file does
    /// not draw a guide against every character.
    private static func detectIndentUnit(in text: String) -> Int {
        var steps: [Int: Int] = [:]
        var previous = 0

        // `isNewline`, because CR LF is a single `Character`.
        let lines = text.split(maxSplits: sampledLines, whereSeparator: \.isNewline).prefix(sampledLines)
        for line in lines {
            let spaces = line.prefix { $0 == " " }.count
            // Blank lines, tabbed lines, and comment continuations say nothing
            // about the step.
            guard let first = line.dropFirst(spaces).first, first != "\t", first != "*" else { continue }
            if spaces > previous { steps[spaces - previous, default: 0] += 1 }
            previous = spaces
        }

        // A tie goes to the smaller step.
        let common = steps.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        guard let common else { return 4 }
        return min(max(common, 2), 8)
    }
}

/// A text container that can be wider than the lines in it.
///
/// While `columnWidth` is set, a line ends at the column unless it belongs to a
/// table, which may run to the width the table was laid out for.
private final class PageContainer: NSTextContainer {
    var columnWidth: CGFloat? {
        didSet {
            if columnWidth != oldValue { layoutManager?.textContainerChangedGeometry(self) }
        }
    }

    init() {
        super.init(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The container width at which nothing of a table is cut off.
    func width(forTable tableWidth: CGFloat) -> CGFloat {
        tableWidth + lineFragmentPadding * 2
    }

    /// How wide the line holding a character may be.
    func measure(at characterIndex: Int) -> CGFloat {
        guard let columnWidth else { return size.width }
        guard let storage = layoutManager?.textStorage, characterIndex < storage.length,
              let table = storage.attribute(.markdownTable, at: characterIndex, effectiveRange: nil) as? CGFloat
        else { return columnWidth }
        return max(columnWidth, width(forTable: table))
    }

    override var isSimpleRectangularTextContainer: Bool { columnWidth == nil }

    override func lineFragmentRect(
        forProposedRect proposedRect: NSRect,
        at characterIndex: Int,
        writingDirection baseWritingDirection: NSWritingDirection,
        remaining remainingRect: UnsafeMutablePointer<NSRect>?
    ) -> NSRect {
        var rect = super.lineFragmentRect(
            forProposedRect: proposedRect,
            at: characterIndex,
            writingDirection: baseWritingDirection,
            remaining: remainingRect
        )
        if columnWidth != nil {
            rect.size.width = min(rect.width, max(0, measure(at: characterIndex) - rect.minX))
            remainingRect?.pointee = .zero
        }
        return rect
    }
}

/// Draws the text in its colours, which are no part of its layout, and keeps a
/// line inside the column the page gives it.
///
/// A line that clips rather than wraps, such as the rule under a heading, ends
/// at the edge of the container. On a page widened for a table that is the edge
/// of the table, not of the line.
private final class PageLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    /// The text of the storage with its colours, which the storage does without.
    var coloredText = NSAttributedString()

    override init() {
        super.init()
        delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldUseTemporaryAttributes attributes: [NSAttributedString.Key: Any] = [:],
        forDrawingToScreen toScreen: Bool,
        atCharacterIndex index: Int,
        effectiveRange: NSRangePointer?
    ) -> [NSAttributedString.Key: Any]? {
        guard index < coloredText.length else { return attributes }
        var range = NSRange()
        let color = coloredText.attribute(.foregroundColor, at: index, effectiveRange: &range)
        // Text without a colour ends where its neighbour's begins, just the same.
        if let effectiveRange { effectiveRange.pointee = NSIntersectionRange(effectiveRange.pointee, range) }
        guard let color else { return attributes }
        return attributes.merging([.foregroundColor: color]) { temporary, _ in temporary }
    }

    /// Draws the tint behind text around the characters. Left to itself AppKit
    /// fills the line down to the next one, and from there to the edge of the
    /// page where the text goes on below.
    override func fillBackgroundRectArray(
        _ rectArray: UnsafePointer<NSRect>,
        count rectCount: Int,
        forCharacterRange characters: NSRange,
        color: NSColor
    ) {
        // The mark over a selection comes through here too, and stays as it is.
        guard let textStorage, let page = textContainers.first, let origin = page.textView?.textContainerOrigin,
              textStorage.attribute(.backgroundColor, at: characters.location, effectiveRange: nil) as? NSColor == color
        else {
            super.fillBackgroundRectArray(rectArray, count: rectCount, forCharacterRange: characters, color: color)
            return
        }

        let style = textStorage.attribute(.paragraphStyle, at: characters.location, effectiveRange: nil)
        let spaceBelow = (style as? NSParagraphStyle)?.lineSpacing ?? 0
        let glyphs = glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
        var tints: [NSRect] = []
        enumerateLineFragments(forGlyphRange: glyphs) { _, line, _, lineGlyphs, _ in
            var tinted = NSIntersectionRange(glyphs, lineGlyphs)
            // The blank a line was broken at hangs over its end.
            while NSMaxRange(tinted) == NSMaxRange(lineGlyphs), tinted.length > 1,
                  self.propertyForGlyph(at: NSMaxRange(tinted) - 1).contains(.elastic) {
                tinted.length -= 1
            }
            self.enumerateEnclosingRects(
                forGlyphRange: tinted,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: page
            ) { rect, _ in
                tints.append(
                    NSRect(x: rect.minX, y: line.minY, width: rect.width, height: line.height - spaceBelow)
                        .offsetBy(dx: origin.x, dy: origin.y)
                )
            }
        }
        super.fillBackgroundRectArray(tints, count: tints.count, forCharacterRange: characters, color: color)
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let page = textContainers.first as? PageContainer, let columnWidth = page.columnWidth,
              let textStorage, let context = NSGraphicsContext.current
        else {
            super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
            return
        }

        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        textStorage.enumerateAttribute(.markdownTable, in: characters) { table, range, _ in
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            context.saveGraphicsState()
            if table == nil {
                let lines = boundingRect(forGlyphRange: glyphs, in: page)
                NSRect(x: 0, y: lines.minY, width: columnWidth, height: lines.height)
                    .offsetBy(dx: origin.x, dy: origin.y)
                    .clip()
            }
            super.drawGlyphs(forGlyphRange: glyphs, at: origin)
            context.restoreGraphicsState()
        }
    }
}

extension NSAttributedString {
    /// The same text as far as its layout goes. To the typesetter a change of
    /// colour is a change of style like any other, and a line of minified code has
    /// tens of thousands of them.
    var withoutColors: NSMutableAttributedString {
        let text = NSMutableAttributedString(attributedString: self)
        // From the end: every run taken out moves all of the runs behind it.
        enumerateAttribute(
            .foregroundColor, in: NSRange(location: 0, length: length),
            options: [.reverse, .longestEffectiveRangeNotRequired]
        ) { color, range, _ in
            if color != nil { text.removeAttribute(.foregroundColor, range: range) }
        }
        return text
    }
}

private extension NSAttributedString {
    /// The characters without those that are there for display only.
    var withoutDisplayOnlyText: String {
        let text = NSMutableString(string: string)
        enumerateAttribute(.displayOnly, in: NSRange(location: 0, length: length), options: .reverse) { value, range, _ in
            if value != nil { text.deleteCharacters(in: range) }
        }
        return text as String
    }
}

private extension NSTextView {
    /// The glyphs under a rectangle in this view's coordinates. The layout
    /// manager measures from the text container, which sits inside the inset.
    func glyphs(under rect: NSRect) -> NSRange {
        guard let layoutManager, let textContainer else { return NSRange() }
        let origin = textContainerOrigin
        return layoutManager.glyphRange(
            forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y),
            in: textContainer
        )
    }
}

// MARK: - Gutter

/// Line numbers down the left edge of the code card.
final class LineNumberRulerView: NSRulerView {
    /// Follows the scale of the text the numbers stand beside.
    var textScale: CGFloat = 1

    /// UTF-16 offsets where each line begins, so the line holding a character is
    /// found by binary search instead of counting newlines on every draw.
    private var lineStarts: [Int] = [0]

    init(textView: NSTextView, scrollView: NSScrollView) {
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 38
        // A view does not clip to its bounds by default since macOS 14, so the
        // numbers of lines scrolled partly out would paint over the pane above.
        clipsToBounds = true
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func refresh(for text: NSString) {
        var starts: [Int] = []
        text.enumerateSubstrings(
            in: NSRange(location: 0, length: text.length),
            options: [.byParagraphs, .substringNotRequired]
        ) { _, range, _, _ in
            starts.append(range.location)
        }
        lineStarts = starts.isEmpty ? [0] : starts

        let digits = max(2, String(lineStarts.count).count)
        ruleThickness = (CGFloat(digits) * 8 * textScale).rounded(.up) + 20
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView = clientView as? NSTextView,
              let layoutManager = textView.layoutManager,
              let visibleRect = scrollView?.contentView.bounds
        else { return }

        PaperTheme.hairline.setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()

        guard let textStorage = textView.textStorage, textStorage.length > 0 else { return }

        let origin = textView.textContainerOrigin
        let relative = convert(NSPoint.zero, from: textView)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: PaperTheme.mono(9 * textScale),
            .foregroundColor: PaperTheme.Syntax.gutterText
        ]

        layoutManager.enumerateLineFragments(forGlyphRange: textView.glyphs(under: visibleRect)) { _, usedRect, _, fragmentGlyphs, _ in
            let character = layoutManager.characterIndexForGlyph(at: fragmentGlyphs.location)
            let line = self.lineIndex(containing: character)

            // Only the fragment that starts a line gets a number; wrapped
            // continuations stay blank, the way an editor prints them.
            guard self.lineStarts[line] == character else { return }

            let label = "\(line + 1)" as NSString
            let size = label.size(withAttributes: attributes)
            let y = relative.y + origin.y + usedRect.minY + (usedRect.height - size.height) / 2
            label.draw(
                at: NSPoint(x: self.bounds.maxX - size.width - 9, y: y),
                withAttributes: attributes
            )
        }
    }

    /// Where the line holding `offset` begins.
    fileprivate func lineStart(containing offset: Int) -> Int {
        lineStarts[lineIndex(containing: offset)]
    }

    private func lineIndex(containing offset: Int) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lineStarts[middle] <= offset { low = middle } else { high = middle - 1 }
        }
        return low
    }
}
