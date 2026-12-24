import AppKit
import Testing

struct TableLayoutTests {
    private let regular = PaperTheme.mono(10)
    private let semibold = PaperTheme.mono(10, weight: .semibold)

    // MARK: - Measuring

    @Test func measuresASCIIByItsFixedAdvance() {
        let advance = ("0" as NSString).size(withAttributes: [.font: regular]).width

        #expect(abs(TableLayout.width(of: "plain ASCII", font: regular) - 11 * advance) < 0.01)
    }

    /// On a line of its own, a cell that ends in full-width punctuation would
    /// give up the blank half of that character. In a row it does not.
    @Test(arguments: ["项目进度", "结尾。", "中文，标点（测试）。", "✅ 完成", "👨‍👩‍👧 family 🇨🇳👍🏽", "かなカナ", "한글", "café ё"])
    func measuresACellAsWideAsItIsDrawn(text: String) throws {
        let table = LaidOutTable(row([text, "next"]))
        let cell = try #require(table.rows.first?.cells.first)

        #expect(cell.text == text)
        #expect(abs(TableLayout.width(of: text, font: regular) - (cell.end - cell.start)) < 0.01)
    }

    @Test func measuresMixedFontsRunByRun() {
        let cell = NSMutableAttributedString(string: "plain ", attributes: [.font: regular])
        cell.append(NSAttributedString(string: "bold", attributes: [.font: semibold]))
        #expect(abs(TableLayout.width(of: cell) - cell.size().width) < 0.01)

        cell.append(NSAttributedString(string: " 中文😀", attributes: [.font: regular]))
        #expect(abs(TableLayout.width(of: cell) - cell.size().width) < 0.01)
    }

    @Test func measuresAProportionalFontByItsGlyphs() {
        let cell = NSAttributedString(string: "Wide iiii", attributes: [.font: PaperTheme.serif(12)])

        #expect(abs(TableLayout.width(of: cell) - cell.size().width) < 0.01)
    }

    @Test func givesAnEmptyCellNoWidth() {
        #expect(TableLayout.width(of: "", font: regular) == 0)
        #expect(TableLayout.width(of: NSAttributedString()) == 0)
    }

    /// Thin characters take more of them to fill a column than others do.
    @Test func measuresACellOfThinCharactersToItsEnd() {
        let cell = String(repeating: "ｱ", count: 68)
        let one = TableLayout.width(of: "ｱ", font: regular)

        #expect(abs(TableLayout.width(of: cell, font: regular) - 68 * one) < 0.01)
    }

    @Test(arguments: ["长", "ا", "e\u{301}\u{302}", "👨‍👩‍👧", "ｱ"])
    func stopsMeasuringOnceACellIsWiderThanAColumnGets(character: String) {
        let cell = String(repeating: character, count: 20_000)
        let styled = NSAttributedString(string: cell, attributes: [.font: regular])

        for width in [TableLayout.width(of: cell, font: regular), TableLayout.width(of: styled)] {
            #expect(width > TableLayout.maximumCellWidth)
            #expect(width < 3 * TableLayout.maximumCellWidth)
        }
    }

    // MARK: - Cutting

    @Test(arguments: ["word ", "长", "长a", "👨‍👩‍👧", "ا", "ｱ", "नमस्ते ", "「注」", "e\u{301}"])
    func cutsALongCellAsLateAsItCan(repeated: String) {
        var cells = TableLayout.CellFitter(font: regular)
        let cell = String(repeating: repeated, count: 240)
        let cut = cells.fit(cell)

        #expect(cut.text.last == "…")
        #expect(cell.hasPrefix(String(cut.text.dropLast())))
        #expect(cut.width == TableLayout.maximumCellWidth)
        let drawn = TableLayout.width(of: cut.text, font: regular)
        #expect(drawn <= cut.width + 0.01)
        let widest = repeated.map { TableLayout.width(of: String($0), font: regular) }.max() ?? 0
        #expect(drawn > cut.width - widest - 0.01)
    }

    @Test(arguments: ["plain ASCII", "中文，标点。", "👨‍👩‍👧 family", ""])
    func leavesAShortCellWhole(cell: String) {
        var cells = TableLayout.CellFitter(font: regular)

        for _ in 1...2 {
            let fitted = cells.fit(cell)
            #expect(fitted.text == cell)
            #expect(abs(fitted.width - TableLayout.width(of: cell, font: regular)) < 0.01)
        }
    }

    /// Measured whole, these cells would take tens of seconds.
    /// The text of the last ones is only added up, which may leave more room
    /// than it needs but not less.
    @Test func keepsColumnsApartOnceThereIsTooMuchToShape() {
        var cells = TableLayout.CellFitter(font: regular)
        let time = processorTime {
            for number in 1...12_800 { _ = cells.fit("\(number)" + WorkbookRendererTests.manyScripts) }
        }
        #expect(time < 10)

        for text in ["项目进度，说明。", "「注」第3条", "한글 테스트", "Обычный текст", "مرحبا بالعالم", "ภาษาไทย", "✅ 完成", "e\u{301}"] {
            let fitted = cells.fit(text)
            #expect(fitted.text == text)
            #expect(fitted.width >= TableLayout.width(of: text, font: regular) - 0.01, "\(text)")
        }
        let cut = cells.fit(String(repeating: "长", count: 240))
        #expect(cut.text.last == "…")
        #expect(TableLayout.width(of: cut.text, font: regular) <= TableLayout.maximumCellWidth)
    }

    // MARK: - Columns

    @Test func startsEveryColumnAGapAfterTheWidestCellBeforeIt() {
        let stops = TableLayout.tabStops(columnWidths: [40, 60.2, 30]).map(\.location)
        let second = TableLayout.inset + 40 + TableLayout.columnGap

        #expect(stops == [second, second + 61 + TableLayout.columnGap])
    }

    @Test(arguments: [[], [CGFloat(10)]])
    func setsNoStopForFewerThanTwoColumns(widths: [CGFloat]) {
        #expect(TableLayout.tabStops(columnWidths: widths).isEmpty)
    }

    @Test func endsTheTableWithItsLastColumn() throws {
        let widths: [CGFloat] = [40, 60.2, 30]
        let lastStop = try #require(TableLayout.tabStops(columnWidths: widths).last)

        #expect(TableLayout.width(columnWidths: widths) == lastStop.location + 30)
    }

    @Test(arguments: [
        ["plain ASCII", "项目进度报告汇总", "✅❌⚠️", "👨‍👩‍👧 family 🇨🇳👍🏽"],
        ["かなカナ ｱｲｳ", "한글 테스트", "café ё", "全角标点，结尾。"],
        ["", "after an empty cell", "", "last"],
        ["مرحبا", "after Arabic", "ภาษาไทย", "after Thai"]
    ])
    func drawsEveryCellAtItsColumnsEdge(cells: [String]) {
        let table = LaidOutTable(row(cells))

        #expect(table.rows.map(\.lineCount) == [1])
        #expect(table.rows.flatMap(\.cells).map(\.text) == cells.filter { !$0.isEmpty })
        #expect(table.largestMisplacement < 0.01)
        #expect(table.smallestGap >= TableLayout.columnGap - 0.01)
    }

    @Test(arguments: [0, 1, 2])
    func keepsTheLinesOfAWrappedCellInItsColumn(column: Int) throws {
        var widths: [CGFloat] = [70, 90, 80]
        widths[column] = TableLayout.maximumCellWidth
        let style = TableLayout.paragraphStyle(columnWidths: widths, wrappingColumn: column)
        style.lineBreakMode = .byWordWrapping
        let cells = Array(repeating: "cell", count: column) + [String(repeating: "wrapped ", count: 40)]
        let storage = NSTextStorage(
            string: cells.joined(separator: "\t"), attributes: [.font: regular, .paragraphStyle: style]
        )
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 620, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        manager.ensureLayout(for: container)

        // Where each line begins, but for the first, which begins with the row.
        var starts: [CGFloat] = []
        manager.enumerateLineFragments(
            forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)
        ) { fragment, _, _, glyphs, _ in
            starts.append(fragment.minX + manager.location(forGlyphAt: glyphs.location).x)
        }
        let cell = manager.glyphIndexForCharacter(at: 5 * column)

        #expect(starts.count > 2)
        #expect(starts.dropFirst().allSatisfy { abs($0 - manager.location(forGlyphAt: cell).x) < 0.01 })
    }

    /// One row laid out as the renderers do it, in columns no wider than it.
    private func row(_ cells: [String]) -> NSAttributedString {
        let widths = cells.map { TableLayout.width(of: $0, font: regular) }
        return NSAttributedString(
            string: cells.joined(separator: "\t"),
            attributes: [
                .font: regular,
                .paragraphStyle: TableLayout.paragraphStyle(columnWidths: widths),
                .markdownTable: TableLayout.width(columnWidths: widths),
                .markdownTableRow: NSNumber(value: 0)
            ]
        )
    }
}

/// Where the text system draws the cells of a table, on lines wide enough for
/// all of it. Empty cells are left out.
struct LaidOutTable {
    struct Cell {
        let column: Int
        let text: String
        /// Where the cell is drawn, and where its column starts.
        let start: CGFloat
        let end: CGFloat
        let columnStart: CGFloat
        /// Where the next column starts, unless this is the last.
        let columnEnd: CGFloat?
        /// The top of the line that holds the cell.
        let line: CGFloat
    }

    struct Row {
        let index: Int
        let cells: [Cell]

        var lineCount: Int { Set(cells.map(\.line)).count }
    }

    /// The width the first table is marked with.
    let width: CGFloat
    let rows: [Row]

    /// How far the worst placed cell starts from the edge of its column.
    var largestMisplacement: CGFloat {
        rows.flatMap(\.cells).map { abs($0.start - $0.columnStart) }.max() ?? .infinity
    }

    /// The least room between a cell and the column after it.
    var smallestGap: CGFloat {
        rows.flatMap(\.cells).compactMap { cell in cell.columnEnd.map { $0 - cell.end } }.min() ?? .infinity
    }

    init(_ text: NSAttributedString) {
        let storage = NSTextStorage(attributedString: text)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 10_000, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        manager.ensureLayout(for: container)

        /// The cell with the extent of its characters, whatever their direction.
        func cell(_ range: NSRange, column: Int, style: NSParagraphStyle) -> Cell {
            let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let line = manager.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
            var bounds = NSRect.null
            let nothingSelected = NSRange(location: NSNotFound, length: 0)
            manager.enumerateEnclosingRects(
                forGlyphRange: glyphs, withinSelectedGlyphRange: nothingSelected, in: container
            ) { rect, _ in bounds = bounds.union(rect) }
            func edge(_ column: Int) -> CGFloat {
                (column == 0 ? style.firstLineHeadIndent : style.tabStops[column - 1].location)
                    + container.lineFragmentPadding
            }
            return Cell(
                column: column,
                text: (storage.string as NSString).substring(with: range),
                start: bounds.minX,
                end: bounds.maxX,
                columnStart: edge(column),
                columnEnd: column < style.tabStops.count ? edge(column + 1) : nil,
                line: line.minY
            )
        }

        var width: CGFloat = 0
        var rows: [Row] = []
        let whole = NSRange(location: 0, length: storage.length)
        storage.enumerateAttribute(.markdownTableRow, in: whole) { value, range, _ in
            guard let index = value as? Int,
                  let style = storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil)
                    as? NSParagraphStyle
            else { return }
            if rows.isEmpty {
                width = storage.attribute(.markdownTable, at: range.location, effectiveRange: nil) as? CGFloat ?? 0
            }

            // A tab leads to the next column, a line break back to the first.
            var cells: [Cell] = []
            var column = 0
            var start = range.location
            for position in range.location...NSMaxRange(range) {
                let unit = position < NSMaxRange(range) ? storage.mutableString.character(at: position) : 0x2028
                guard unit == 0x09 || unit == 0x0A || unit == 0x2028 else { continue }
                if position > start {
                    cells.append(cell(
                        NSRange(location: start, length: position - start), column: column, style: style
                    ))
                }
                column = unit == 0x09 ? column + 1 : 0
                start = position + 1
            }
            rows.append(Row(index: index, cells: cells))
        }
        self.width = width
        self.rows = rows
    }
}

/// The processor time that work takes on this thread, in seconds. Unlike the
/// clock, it does not count what else the machine is busy with.
func processorTime(of work: () -> Void) -> Double {
    let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    work()
    return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9
}
