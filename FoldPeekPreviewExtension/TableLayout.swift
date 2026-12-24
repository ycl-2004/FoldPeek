import AppKit

/// Column layout for the ruled tables on the paper surface.
///
/// A row is its cells joined by tabs, and every column starts at a tab stop
/// placed after the widest cell before it, measured as it will be drawn.
/// Padding with spaces cannot line these tables up: the monospaced face has no
/// CJK or emoji glyphs, and the fonts that stand in for it do not advance by a
/// whole number of cells.
///
/// A renderer marks the table with its own width (`.markdownTable`), and
/// `CodeTextView` gives its rows at least that much room, scrolling sideways
/// when the pane has less. AppKit does not move to a tab stop that lies past
/// the edge of a line, so without that room the columns out there would bunch
/// up. What is left to the caller is that a cell holds no tab or line break.
enum TableLayout {
    /// Indent of a row from the left edge of its panel.
    static let inset: CGFloat = 16
    /// Blank space between the widest cell of a column and the next column.
    static let columnGap: CGFloat = 18
    /// The widest a column gets, so one long cell does not push its neighbours
    /// out of sight. What becomes of a longer cell is up to the renderer.
    static let maximumCellWidth: CGFloat = 360

    /// One advance per fixed-pitch font, so plain ASCII is never measured.
    private static let advances = NSCache<NSFont, NSNumber>()

    /// The drawn width of a cell set in one font. For a cell that is wider than
    /// `maximumCellWidth`, only that much is certain: measuring stops there.
    static func width(of text: String, font: NSFont) -> CGFloat {
        if isPrintableASCII(text), let advance = advance(of: font) {
            return CGFloat(text.utf8.count) * advance
        }
        return shape(NSAttributedString(string: text, attributes: [.font: font])).width
    }

    /// The same for a cell that carries its own inline styles.
    static func width(of cell: NSAttributedString) -> CGFloat {
        guard isPrintableASCII(cell.string) else { return shape(cell).width }

        var total: CGFloat = 0
        var isFixedPitch = true
        let whole = NSRange(location: 0, length: cell.length)
        cell.enumerateAttribute(.font, in: whole) { value, range, stop in
            if let font = value as? NSFont, let advance = advance(of: font) {
                total += CGFloat(range.length) * advance
            } else {
                isFixedPitch = false
                stop.pointee = true
            }
        }
        return isFixedPitch ? total : shape(cell).width
    }

    /// A cell as the text system sets it, or as much of its beginning as is
    /// wider than the cap.
    private struct Shape {
        let width: CGFloat
        /// Holds a tab, then the cell.
        let typesetter: CTTypesetter
        /// What the shaping cost. Text is set in pieces, one for every change of
        /// font, and a long piece costs as much as several short ones.
        let effort: Int
    }

    /// About as many characters as fill the widest column in the type tables are
    /// set in.
    private static let charactersShapedAtOnce = 60

    /// Shapes no more of a long cell than it takes to pass the cap. Thin or
    /// zero-width characters take more of them, so what is shaped doubles until
    /// it is wide enough or all there is.
    private static func shape(_ cell: NSAttributedString) -> Shape {
        let text = cell.string
        var count = charactersShapedAtOnce
        while true {
            let end = text.index(text.startIndex, offsetBy: count, limitedBy: text.endIndex) ?? text.endIndex
            let beginning = NSRange(text.startIndex..<end, in: text)
            let shape = shapeWhole(cell.attributedSubstring(from: beginning))
            if end == text.endIndex || shape.width > maximumCellWidth { return shape }
            count *= 2
        }
    }

    /// Measures a cell the way the text view will set it: between two tabs, and
    /// with stand-in fonts already chosen for what the cell's own font lacks. On
    /// its own it would come out short, because a line that ends in full-width
    /// punctuation gives up the blank half of that character and a row does not.
    private static func shapeWhole(_ cell: NSAttributedString) -> Shape {
        let slot = NSMutableAttributedString(attributedString: cell)
        slot.mutableString.insert("\t", at: 0)
        slot.mutableString.append("\t")
        let whole = NSRange(location: 0, length: slot.length)
        slot.addAttribute(.paragraphStyle, value: measuringStyle, range: whole)
        slot.fixAttributes(in: whole)

        let typesetter = CTTypesetterCreateWithAttributedString(slot)
        let line = CTTypesetterCreateLine(typesetter, CFRange(location: 0, length: 0))
        let end = CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)
        return Shape(
            width: max(0, CGFloat(end) - measuringStop),
            typesetter: typesetter,
            effort: CFArrayGetCount(CTLineGetGlyphRuns(line)) + slot.length / 16
        )
    }

    private static let measuringStop: CGFloat = 8
    private static let measuringStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.baseWritingDirection = .leftToRight
        style.tabStops = [NSTextTab(textAlignment: .left, location: measuringStop)]
        return style
    }()

    /// A stop at the left edge of every column after the first.
    static func tabStops(columnWidths: [CGFloat]) -> [NSTextTab] {
        var edge = inset
        return columnWidths.dropLast().map { width in
            edge += width.rounded(.up) + columnGap
            return NSTextTab(textAlignment: .left, location: edge)
        }
    }

    /// The width of a table from the left edge of its panel to the end of its
    /// last column.
    static func width(columnWidths: [CGFloat]) -> CGFloat {
        let columns = columnWidths.reduce(0) { $0 + $1.rounded(.up) }
        return inset + columns + columnGap * CGFloat(max(columnWidths.count - 1, 0))
    }

    /// The paragraph style of the rows of a table. A row is one line; a renderer
    /// that lets a long cell wrap changes the line break mode and names the
    /// column of that cell, which its other lines then stay in.
    static func paragraphStyle(columnWidths: [CGFloat], wrappingColumn: Int = 0) -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 6
        style.paragraphSpacing = 7
        style.lineBreakMode = .byClipping
        // The column order belongs to the table: a right-to-left cell must not
        // mirror its row.
        style.baseWritingDirection = .leftToRight
        style.firstLineHeadIndent = inset
        style.tabStops = tabStops(columnWidths: columnWidths)
        style.headIndent = wrappingColumn == 0 ? inset : style.tabStops[wrappingColumn - 1].location
        return style
    }

    private static func isPrintableASCII(_ text: String) -> Bool {
        text.utf8.allSatisfy { $0 >= 0x20 && $0 < 0x7F }
    }

    private static func advance(of font: NSFont) -> CGFloat? {
        guard font.isFixedPitch else { return nil }
        if let cached = advances.object(forKey: font) { return CGFloat(cached.doubleValue) }
        let advance = ("0" as NSString).size(withAttributes: [.font: font]).width
        advances.setObject(NSNumber(value: Double(advance)), forKey: font)
        return advance
    }

    // MARK: - Cutting

    /// Cuts the cells of one table that are wider than the cap, for a renderer
    /// that keeps every row on one line.
    ///
    /// A sheet can hold thousands of long cells, and shaping one that mixes many
    /// scripts takes most of a millisecond. So a cell that comes again is not
    /// shaped again, and past `maximumEffort` none is: a cell then counts as wide
    /// as its characters, each in whole columns the way a terminal sets them.
    /// That is seldom too narrow, and too wide costs no more than blank space.
    struct CellFitter {
        /// Enough for a full sheet of ordinary cells that all differ.
        private static let maximumEffort = 64_000
        /// More different characters than ordinary text has.
        private static let maximumMeasuredCharacters = 20_000
        private static let ellipsis = "…"

        let font: NSFont
        /// The room a cut cell has for its own text.
        private let room: CGFloat
        private var effort = 0
        private var fitted: [String: (text: String, width: CGFloat)] = [:]
        private var characterWidths: [Unicode.Scalar: CGFloat] = [:]

        init(font: NSFont) {
            self.font = font
            room = maximumCellWidth - TableLayout.width(of: Self.ellipsis, font: font)
        }

        /// The cell as drawn, cut with an ellipsis when wider than the cap, and
        /// the width to allow for it.
        mutating func fit(_ text: String) -> (text: String, width: CGFloat) {
            if let known = fitted[text] { return known }
            // Plain ASCII in a fixed-pitch font is exactly as wide as its characters.
            let addsUp = effort >= Self.maximumEffort || isPrintableASCII(text)
            let result = addsUp ? fitByCharacter(text) : fitByShape(text)
            fitted[text] = result
            return result
        }

        private mutating func fitByShape(_ text: String) -> (text: String, width: CGFloat) {
            let shape = shape(NSAttributedString(string: text, attributes: [.font: font]))
            effort += shape.effort
            guard shape.width > maximumCellWidth else { return (text, shape.width) }

            let fitting = CTTypesetterSuggestClusterBreak(shape.typesetter, 1, Double(room))
            // Never cuts inside a character that takes several code units.
            let whole = text as NSString
            let end = whole.rangeOfComposedCharacterSequence(at: min(fitting, whole.length - 1)).location
            return (whole.substring(to: end) + Self.ellipsis, maximumCellWidth)
        }

        private mutating func fitByCharacter(_ text: String) -> (text: String, width: CGFloat) {
            var width: CGFloat = 0
            var cut = text.startIndex
            for index in text.indices {
                if width <= room { cut = index }
                for scalar in text[index].unicodeScalars { width += self.width(of: scalar) }
                if width > maximumCellWidth { return (text[..<cut] + Self.ellipsis, maximumCellWidth) }
            }
            return (text, width)
        }

        private mutating func width(of character: Unicode.Scalar) -> CGFloat {
            if let known = characterWidths[character] { return known }
            let isMeasured = characterWidths.count < Self.maximumMeasuredCharacters
            // Two columns hold most characters.
            var width = TableLayout.width(of: isMeasured ? String(character) : "00", font: font)
            if let column = advance(of: font) {
                width = (width / column - 0.01).rounded(.up) * column
            }
            characterWidths[character] = width
            return width
        }
    }
}
