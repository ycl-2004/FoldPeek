import AppKit
import PDFKit
import Testing

/// The text view and its gutter as the text surface puts them together, never in
/// a window: what they draw is read back from bitmaps and PDF pages.
@MainActor
struct CodeTextViewTests {
    // MARK: - Indentation step

    @Test(arguments: [
        ("a:\n  b:\n    c: 1\n", 2),
        ("a:\r\n  b:\r\n    c: 1\r\n", 2),
        ("a\n        b\n", 8),
        // The ` * ` lines of a comment say nothing about the step.
        ("/**\n * Adds.\n * @param a\n */\nf() {\n    return a\n}\n", 4),
        // Nor does a continuation lined up with the line above it.
        ("f() {\n    call(one,\n         two)\n    x = 1\n    g() {\n        y\n    }\n}\n", 4),
        ("a {\n\tb\n\t\tc\n  d\n}\n", 2),
        // No guide against every character, and four where nothing is indented.
        ("a\n b\n  c\n", 2),
        ("a\nb\n", 4),
        ("", 4)
    ])
    func detectsTheIndentationStepOfTheText(source: String, unit: Int) {
        let view = CodeTextView()
        view.show(NSAttributedString(string: source))
        view.refreshCodeMetrics()

        #expect(view.indentUnit == unit)
    }

    // MARK: - Indentation guides

    @Test(arguments: ["    ", "  ", "\t"])
    func drawsAGuideUnderTheTextOfEveryOuterLevel(step: String) throws {
        let pane = Pane(code: "a\n\(step)b\n\(step)\(step)c\n\(step)\(step)\(step)d\n")
        let b = try pane.guideColumn(under: "b")
        let c = try pane.guideColumn(under: "c")

        #expect(try pane.guides(beside: "a") == [])
        #expect(try pane.guides(beside: "b") == [])
        #expect(try pane.guides(beside: "c") == [b])
        #expect(try pane.guides(beside: "d") == [b, c])
    }

    @Test func carriesTheGuidesOfAWrappedLineDownItsWholeHeight() throws {
        let long = String(repeating: "word ", count: 60) + "end"
        let pane = Pane(code: "a\n    b\n        \(long)\n")

        #expect(try pane.line(of: "end").minY > pane.line(of: "word").maxY)
        #expect(try pane.guides(beside: "end") == [pane.guideColumn(under: "b")])
    }

    @Test(arguments: ["a\n    b\n        \nc", "a\r\n    b\r\n        \r\nc", "a\n    b\n        "])
    func drawsNoGuideOnABlankLine(source: String) {
        #expect(Pane(code: source).paintedColumns.isEmpty)
    }

    // MARK: - Line numbers

    @Test(arguments: [
        ("a\n\n\nb", 4), ("a\nb\n", 2), ("a\r\nb\r\n\r\nc\r\n", 4), ("a\rb\rc", 3), ("中😀\n👨‍👩‍👧\nx", 3),
        // A line separator breaks a line without starting a new one.
        ("a\u{2028}b\nc", 2)
    ])
    func numbersEveryLineOnce(source: String, count: Int) throws {
        #expect(try Pane(code: source).printedNumbers() == Array(1...count))
    }

    @Test func numbersNothingInAnEmptyFile() throws {
        #expect(try Pane(code: "").printedNumbers() == [])
    }

    @Test func numbersAWrappedLineOnlyWhereItStarts() throws {
        let pane = Pane(code: String(repeating: "word ", count: 60) + "end\nsecond")

        #expect(try pane.line(of: "end").minY > pane.line(of: "word").maxY)
        #expect(try pane.printedNumbers() == [1, 2])
    }

    @Test func keepsNumberingWhenTheTopOfThePaneIsInsideAWrappedLine() throws {
        let long = String(repeating: "word ", count: 200) + "end"
        let pane = Pane(code: long + "\n" + (2...40).map { "short \($0)" }.joined(separator: "\n"))
        pane.scroll(to: try pane.line(of: "end").minY)
        let numbers = try pane.printedNumbers()

        #expect(numbers.count > 4)
        #expect(numbers == Array(2..<(2 + numbers.count)))
    }

    @Test func keepsTheNumberOfALineThatIsPartlyScrolledOut() throws {
        let pane = Pane(code: (1...80).map { "line \($0)." }.joined(separator: "\n"))
        pane.scroll(to: try pane.line(of: "line 6.").maxY - 3)

        #expect(try pane.printedNumbers().first == 6)
    }

    @Test func widensTheGutterForMoreDigits() {
        func thickness(lines: Int) -> CGFloat {
            Pane(code: (1...lines).map(String.init).joined(separator: "\n")).ruler.ruleThickness
        }

        #expect(thickness(lines: 99) == thickness(lines: 1))
        #expect(thickness(lines: 100) > thickness(lines: 99))
    }

    /// Since macOS 14 a view draws past its bounds unless told not to, and the
    /// numbers of lines scrolled partly out would land on the header above.
    @Test func keepsTheGutterInsideItsBounds() {
        #expect(Pane(code: "a").ruler.clipsToBounds)
    }

    // MARK: - Wide tables

    @Test func scrollsSidewaysToTheEndOfAWideTable() throws {
        try expectSidewaysScrolling(of: Pane(markdown: Self.wideTable + "\n\n" + Self.prose))
    }

    @Test func scrollsSidewaysToTheEndOfAWideSheet() throws {
        let cells = (0..<10).map { "head\($0) and some more text" }
        let sheet = Workbook.Sheet(name: "Sheet", rows: [cells], rowNumbers: [1])

        try expectSidewaysScrolling(of: Pane(sheet: sheet))
    }

    private func expectSidewaysScrolling(of pane: Pane) throws {
        #expect(pane.scrollView.hasHorizontalScroller)
        #expect(pane.text.frame.width > pane.visibleWidth)
        // The last cell is on the header's own line, and inside the page.
        #expect(try pane.line(of: "head9").minY == pane.line(of: "head0").minY)
        #expect(try pane.extent(of: "head9 and some more text").upperBound < pane.text.frame.width)
    }

    @Test func keepsTheTextAroundAWideTableInTheVisibleColumn() throws {
        let pane = try Pane(markdown: Self.prose + "\n\n" + Self.wideTable)

        #expect(try pane.line(of: "last word").minY > pane.line(of: "First").minY)
        #expect(try pane.line(of: "First").maxX <= pane.visibleWidth)
    }

    @Test func wrapsALongTableCellInsteadOfCuttingItOff() throws {
        let long = "first " + String(repeating: "word ", count: 80) + "last"
        let pane = try Pane(markdown: "| a | b |\n|---|---|\n| x | \(long) |")

        #expect(try pane.line(of: "last").minY > pane.line(of: "first").minY)
        #expect(try pane.extent(of: "last").upperBound < pane.text.frame.width)
    }

    @Test func keepsTheLinesOfAWrappedCellInItsColumn() throws {
        let words = String(repeating: "word ", count: 80)
        let pane = try Pane(markdown: "| a | b | c | d |\n|---|---|---|---|\n| x | first \(words)last | second \(words)end | y |")
        #expect(try pane.line(of: "last").minY > pane.line(of: "first").minY)
        #expect(try abs(pane.start(ofLineWith: "last") - pane.extent(of: "first").lowerBound) < 0.01)
        #expect(try pane.line(of: "end").minY > pane.line(of: "second").minY)
        #expect(try abs(pane.start(ofLineWith: "end") - pane.extent(of: "second").lowerBound) < 0.01)
        #expect(try pane.extent(of: "second").lowerBound > pane.extent(of: "first").lowerBound + 100)
    }

    /// The lines of a wrapped cell are set in as far as its column, the panel is not.
    @Test func startsThePanelOfATableAtTheMarginWhicheverCellWraps() throws {
        func panelStart(heading: String) throws -> Int? {
            let pane = try Pane(markdown: "| a | \(heading) |\n|---|---|\n| x | y |", inkless: true)
            return pane.paintedColumns(at: try pane.line(of: "x").midY).first
        }

        #expect(try panelStart(heading: String(repeating: "word ", count: 80)) == panelStart(heading: "word"))
    }

    /// Laying out all of a sheet of many scripts takes seconds.
    @Test func laysOutOnlyTheTopOfALongSheet() throws {
        let rows = (0..<400).map { row in (0..<10).map { "row \(row) 第\($0)列" } }
        let sheet = Workbook.Sheet(name: "Sheet", rows: rows, rowNumbers: Array(1...400))
        let pane = Pane(sheet: sheet, isLaidOut: false)
        let manager = try #require(pane.text.layoutManager)
        #expect(manager.firstUnlaidCharacterIndex() < pane.text.string.utf16.count / 4)

        let top = try #require(pane.picture(of: pane.text.visibleRect))
        #expect(manager.firstUnlaidCharacterIndex() < pane.text.string.utf16.count / 4)

        pane.layOut()
        // The panel and the rules around the rows in sight do not change with
        // the rows below them, and the page grows to hold those.
        let same = try #require(pane.picture(of: pane.text.visibleRect))
        #expect((0..<top.pixelsHigh).allSatisfy { Self.row($0, of: top) == Self.row($0, of: same) })
        #expect(try pane.line(of: "row 399").maxY < pane.text.frame.height)
    }

    @Test func returnsToTheVisibleWidthAfterAWideTable() throws {
        let pane = try Pane(markdown: Self.wideTable)
        pane.show(code: "a\nb")

        #expect(!pane.scrollView.hasHorizontalScroller)
        #expect(pane.text.frame.width == pane.visibleWidth)
    }

    @Test func scrollsSidewaysOnlyWhileThePaneIsTooNarrow() throws {
        let pane = try Pane(markdown: Self.wideTable)
        let tableWidth = pane.text.frame.width

        pane.resize(width: tableWidth + 200)
        #expect(pane.text.frame.width == pane.visibleWidth)

        pane.resize(width: 400)
        #expect(pane.text.frame.width == tableWidth)
    }

    /// The rule clips instead of wrapping, and the page beside it is as wide as
    /// the table.
    @Test func endsTheRuleUnderAHeadingWhereTheColumnEnds() throws {
        let pane = try Pane(markdown: "# Title\n\n" + Self.wideTable)
        try #require(pane.text.frame.width > pane.visibleWidth + 100)

        let below = Int(try pane.line(of: "Title").maxY.rounded(.up))
        let table = Int(try pane.line(of: "head0").minY)
        let rule = try #require((below..<table).lazy.map { pane.paintedColumns(at: CGFloat($0)) }.first { !$0.isEmpty })
        #expect(try #require(rule.last) < Int(pane.visibleWidth))
        #expect(rule.count > Int(pane.visibleWidth) / 2)
    }

    @Test func centresProseInItsReadingWidth() throws {
        let pane = try Pane(markdown: Self.prose, width: 1_200)
        let line = try pane.line(of: "First")

        #expect(line.width <= PaperTheme.readingWidth)
        #expect(abs(line.midX - pane.visibleWidth / 2) < 1)
    }

    // MARK: - Panels

    @Test func drawsOnePanelBehindTheLinesOfACodeBlock() throws {
        let pane = try Pane(markdown: "```\nshort\na much longer line of code\n\nend\n```", inkless: true)
        let columns = pane.paintedColumns(at: try pane.line(of: "short").midY)

        #expect(columns.count > 200)
        #expect(try pane.paintedColumns(at: pane.line(of: "a much").midY) == columns)
        #expect(try pane.paintedColumns(at: pane.line(of: "end").minY - 4) == columns)
    }

    @Test(arguments: [1.0, 2.0])
    func drawsTheBarOfAQuoteBesideItsText(scale: Double) throws {
        func distance(_ source: String) throws -> CGFloat {
            let pane = try Pane(markdown: source, scale: scale, inkless: true)
            let bar = try #require(pane.paintedColumns(at: pane.line(of: "quoted").midY).first)
            return try pane.start(ofLineWith: "quoted") - CGFloat(bar)
        }
        let atTheMargin = try distance("> quoted")

        #expect(atTheMargin > 0)
        #expect(try abs(distance("- item\n\n  > quoted") - atTheMargin) <= 1)
        #expect(try abs(distance("- item\n  - item\n\n    > quoted") - atTheMargin) <= 1)
    }

    @Test(arguments: [1.0, 2.0])
    func tintsTheCharactersOfACodeSpanAndNotTheSpaceBelow(scale: Double) throws {
        let pane = try Pane(markdown: "a `span` b\n\nend", scale: scale, inkless: true)
        let line = try pane.usedLine(of: "span")
        let span = try pane.extent(of: "span")
        let index = (pane.text.string as NSString).range(of: "span").location
        let style = pane.text.textStorage?.attribute(.paragraphStyle, at: index, effectiveRange: nil) as? NSParagraphStyle
        let space = try #require(style).lineSpacing
        try #require(space >= 4)

        let columns = pane.paintedColumns(at: line.minY + 4)
        #expect(try abs(CGFloat(#require(columns.first)) - span.lowerBound) <= 1)
        #expect(try abs(CGFloat(#require(columns.last)) + 1 - span.upperBound) <= 1)
        #expect(!pane.paintedColumns(at: line.maxY - space - 2).isEmpty)
        #expect(pane.paintedColumns(at: line.maxY - space + 1).isEmpty)
    }

    @Test func endsTheTintOfAWrappedCodeSpanAtItsLastCharacter() throws {
        let pane = try Pane(markdown: "`\(String(repeating: "wide ", count: 60))end`", inkless: true)
        let line = try pane.line(of: "wide")
        try #require(try pane.line(of: "end").minY > line.minY)
        let letters = pane.lastLetter(ofLineAt: line.minY)

        #expect(try abs(CGFloat(#require(pane.paintedColumns(at: line.minY + 4).last)) + 1 - letters) <= 1)
    }

    /// The mark over a selection covers the lines without a gap between them.
    @Test func marksASelectionDownToTheNextLine() throws {
        let pane = try Pane(markdown: "a `span` b", inkless: true)
        pane.text.setSelectedRange((pane.text.string as NSString).range(of: "span"))

        #expect(try !pane.paintedColumns(at: pane.usedLine(of: "span").maxY - 1).isEmpty)
    }

    /// AppKit redraws a view in bands. A band that holds only the margin of a
    /// panel has to draw its part of the panel all the same.
    @Test func drawsTheSamePictureInBandsAsAtOnce() throws {
        let pane = try Pane(
            markdown: "intro\n\n```\na\nb\nc\nd\ne\n```\n\n> a\n>\n> b\n>\n> c\n\n| a |\n|---|\n| 1 |\n| 2 |\n| 3 |\n\nend"
        )
        let whole = try #require(pane.picture(of: pane.text.bounds))
        let height = 5

        for top in stride(from: 0, to: whole.pixelsHigh - height, by: height) {
            let band = NSRect(x: 0, y: CGFloat(top), width: pane.text.bounds.width, height: CGFloat(height))
            let part = try #require(pane.picture(of: band))
            #expect((0..<height).allSatisfy { Self.row($0, of: part) == Self.row(top + $0, of: whole) }, "at \(top)")
        }
    }

    // MARK: - Colours

    /// Each change of colour in the layout is one more piece of the line to
    /// measure, and a minified file has tens of thousands on one line.
    @Test func drawsColoursThatAreNoPartOfTheLayout() throws {
        let source = NSMutableAttributedString()
        // The tab has no colour, and must not pass that on to what follows.
        for (part, color) in [("█", NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)), ("\t", nil),
                              ("▉", NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1))] {
            source.append(NSAttributedString(string: part, attributes: [.font: PaperTheme.mono(20)]))
            guard let color else { continue }
            source.addAttribute(.foregroundColor, value: color, range: NSRange(location: source.length - 1, length: 1))
        }
        let pane = Pane(source: source)
        let storage = try #require(pane.text.textStorage)

        #expect(storage.length == source.length)
        storage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: storage.length)) { color, _, _ in
            #expect(color == nil)
        }
        #expect(try pane.solidColors(in: "█") == [[1, 0, 0]])
        #expect(try pane.solidColors(in: "▉") == [[0, 0, 1]])
    }

    // MARK: - Long lines

    private static let breakNote = "\u{2028}〔此行过长，在此换行显示，原文并未换行〕\u{2028}"

    /// AppKit takes time quadratic in the length of such a line.
    @Test(.serialized, arguments: ["שלום עולם ", "שלוםעולם", "မြန်မာစာ", "🇨🇳", "中文ab", "a\u{301}", "\t"])
    func breaksALineThatWouldHoldUpThePage(unit: String) throws {
        let line = String(repeating: unit, count: 40_000 / unit.utf16.count)
        let source = "first\n\(line)\nlast"
        let pane = Pane(code: source)
        let pieces = pane.text.string.components(separatedBy: Self.breakNote)

        #expect(pieces.count > 3)
        #expect(pieces.allSatisfy { $0.utf16.count < 10_000 })
        #expect(pieces.joined() == source)
        // Nothing the reader sees as one character is cut in two.
        #expect(pieces.map(\.count).reduce(0, +) == source.count)
        #expect(try pane.printedNumbers() == [1, 2])
    }

    @Test(arguments: [
        String(repeating: "שלום עולם ", count: 4_000),
        String(repeating: "`a` b ", count: 8_000),
        "| a | b |\n|---|---|\n| \(String(repeating: "שלום עולם ", count: 4_000)) | x |"
    ])
    func breaksACostlyLineOfProseWithoutANote(markdown: String) throws {
        let pane = try Pane(markdown: markdown)
        let lines = pane.text.string.split { $0 == "\n" || $0 == "\u{2028}" }

        #expect(lines.count > 3)
        #expect(lines.allSatisfy { $0.utf16.count < 10_000 })
        #expect(!pane.text.string.contains("〔"))
    }

    @Test func saysWhereALineOfFencedCodeIsBroken() throws {
        let code = String(repeating: "中文abc", count: 4_000)
        let pane = try Pane(markdown: "```\n\(code)\n```")

        #expect(pane.text.string.contains(Self.breakNote))
        #expect(pane.text.string.replacingOccurrences(of: Self.breakNote, with: "").contains(code))
    }

    /// The units are long enough together to be broken if they counted as costly.
    @Test(arguments: ["plain Latin text ", "中文段落没有空格，", "Кириллица и ", "\u{301}"])
    func keepsALongLineOfOrdinaryTextWhole(unit: String) {
        let source = String(repeating: unit, count: 100_000 / unit.utf16.count)

        #expect(Pane(code: source).text.string == source)
    }

    @Test func keepsALongLineWholeHoweverManyColoursItHas() throws {
        let source = String(repeating: "{\"id\":1,\"on\":true},", count: 4_000)
        let text = try #require(CodeHighlighter.highlight(text: source, language: .json, font: PaperTheme.mono(11)))

        #expect(Pane(source: text).text.string == source)
    }

    @Test func laysOutAPageOfRightToLeftTextInTime() {
        let source = String(repeating: "שלום עולם ", count: 19_000)
        let elapsed = SuspendingClock().measure { _ = Pane(code: source) }

        #expect(elapsed < .seconds(20))
    }

    // MARK: - Tab stops

    /// The default style ends its tab stops after the twelfth, and a tab past
    /// them breaks the line.
    @Test(arguments: ["", "> ", "  "], [1, 12, 13, 20])
    func setsCodeInByFourColumnsATab(prefix: String, tabs: Int) throws {
        let list = prefix == "  " ? "- item\n\n" : ""
        let code = ["```", "a", String(repeating: "\t", count: tabs) + "b", "```"]
        let pane = try Pane(markdown: list + code.map { prefix + $0 }.joined(separator: "\n"), width: 900)
        let columns = CGFloat(4 * tabs) * TableLayout.width(of: " ", font: PaperTheme.mono(10.5))

        #expect(try abs(pane.extent(of: "b").lowerBound - pane.extent(of: "a\n").lowerBound - columns) < 0.5)
        #expect(try pane.line(of: "\t").minY == pane.line(of: "b").minY)
    }

    // MARK: - Copying

    @Test func copiesALineAsTheFileHasIt() throws {
        let source = "first\n" + String(repeating: "中文abc", count: 4_000) + "\nlast"
        let pane = Pane(code: source)
        try #require(pane.text.string != source)

        #expect(try pane.copied(NSRange(location: 0, length: pane.text.string.utf16.count)) == source)
    }

    @Test func copiesARowOfATableAsOneLine() throws {
        let long = String(repeating: "word ", count: 80) + "end"
        let pane = try Pane(markdown: "| a | b | c | d |\n|---|---|---|---|\n| x | y | \(long) | z |")
        let row = "x\ty\t\(long)\tz\n"

        #expect(!pane.text.string.contains(row))
        #expect(try pane.copied(NSRange(location: 0, length: pane.text.string.utf16.count)).contains(row))
    }

    @Test func copiesWhatIsSelected() throws {
        let pane = Pane(code: "first\nlast")

        #expect(try pane.copied(NSRange(location: 2, length: 6)) == "rst\nla")
    }

    // MARK: - Context menu

    /// AppKit's own menu asks the reader's contacts about a phone number, calls
    /// it, and searches the web.
    @Test func offersNothingButCopyingAndSelecting() throws {
        let view = CodeTextView()
        view.show(NSAttributedString(string: "Call (408) 555-0126"))

        #expect(try commands(of: view) == ["拷贝": false, "全选": true])
        view.setSelectedRange(NSRange(location: 5, length: 14))
        #expect(try commands(of: view) == ["拷贝": true, "全选": true])
        view.show(NSAttributedString())
        #expect(try commands(of: view) == ["拷贝": false, "全选": false])
    }

    private func commands(of view: NSView) throws -> [String: Bool] {
        // Handed to the one method, and to nothing else.
        let click = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let menu = try #require(view.menu(for: click))
        #expect(!menu.allowsContextMenuPlugIns)
        return Dictionary(uniqueKeysWithValues: menu.items.map { ($0.title, $0.isEnabled) })
    }

    // MARK: - Helpers

    private static let prose = "First " + String(repeating: "word ", count: 80) + "last word"
    private static let wideTable = ["head", "----", "cell"].enumerated().map { row, text in
        "|" + (0..<10).map { row == 1 ? text : " \(text)\($0) and some more text " }.joined(separator: "|") + "|"
    }.joined(separator: "\n")

    private static func row(_ row: Int, of picture: NSBitmapImageRep) -> Data? {
        picture.bitmapData.map { Data(bytes: $0 + row * picture.bytesPerRow, count: picture.pixelsWide * 4) }
    }

    /// A text surface of a given width, taken apart.
    @MainActor
    private struct Pane {
        private let surface: TextSurface
        let scrollView: NSScrollView
        let text: CodeTextView
        let ruler: LineNumberRulerView

        /// Source with invisible characters, so that all a picture of it shows
        /// is what is drawn behind the text.
        init(code: String) {
            self.init(width: 320)
            show(code: code)
        }

        init(source: NSAttributedString) {
            self.init(width: 320)
            show(source, as: .source)
        }

        init(markdown: String, width: CGFloat = 400, scale: Double = 1, inkless: Bool = false) throws {
            self.init(width: width, scale: scale)
            let rendered = NSMutableAttributedString(attributedString: try #require(MarkdownRenderer.render(markdown)))
            if inkless {
                rendered.addAttribute(
                    .foregroundColor, value: NSColor.clear, range: NSRange(location: 0, length: rendered.length)
                )
            }
            show(rendered, as: .prose)
        }

        init(sheet: Workbook.Sheet, isLaidOut: Bool = true) {
            self.init(width: 400)
            surface.show(WorkbookRenderer.render(sheet), as: .table)
            if isLaidOut { layOut() }
        }

        private init(width: CGFloat, scale: Double = 1) {
            let preferences = Preferences(defaults: MemoryDefaults())
            preferences.textScale = scale
            surface = TextSurface(preferences: preferences)
            guard let scrollView = surface.view as? NSScrollView,
                  let text = scrollView.documentView as? CodeTextView,
                  let ruler = scrollView.verticalRulerView as? LineNumberRulerView
            else { fatalError("The surface is no text view with a gutter in a scroll view") }
            self.scrollView = scrollView
            self.text = text
            self.ruler = ruler
            resize(width: width)
        }

        func show(code: String) {
            show(
                NSAttributedString(
                    string: code, attributes: [.font: PaperTheme.mono(11), .foregroundColor: NSColor.clear]
                ),
                as: .source
            )
        }

        private func show(_ content: NSAttributedString, as mode: TextSurface.Mode) {
            surface.show(content, as: mode)
            layOut()
        }

        func resize(width: CGFloat) {
            scrollView.frame = NSRect(x: 0, y: 0, width: width, height: 240)
            layOut()
        }

        func scroll(to y: CGFloat) {
            scrollView.contentView.scroll(to: NSPoint(x: scrollView.contentView.bounds.minX, y: y))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        /// Lays out all of the text, not only what shows first.
        func layOut() {
            if let container = text.textContainer { text.layoutManager?.ensureLayout(for: container) }
        }

        // MARK: Where things are, in the coordinates of the text view

        /// The width of the pane that the gutter leaves to the text.
        var visibleWidth: CGFloat {
            let clip = scrollView.contentView
            return clip.bounds.width - clip.contentInsets.left - clip.contentInsets.right
        }

        /// The line that holds the first occurrence of `part`.
        func line(of part: String) throws -> NSRect {
            let manager = try #require(text.layoutManager)
            let rect = manager.lineFragmentRect(forGlyphAt: try glyphs(of: part).location, effectiveRange: nil)
            return rect.offsetBy(dx: text.textContainerOrigin.x, dy: text.textContainerOrigin.y)
        }

        /// The same line without the empty parts beside it and the space that sets
        /// its paragraph off.
        func usedLine(of part: String) throws -> NSRect {
            let manager = try #require(text.layoutManager)
            let rect = manager.lineFragmentUsedRect(forGlyphAt: try glyphs(of: part).location, effectiveRange: nil)
            return rect.offsetBy(dx: text.textContainerOrigin.x, dy: text.textContainerOrigin.y)
        }

        /// Where the text of the line that holds `part` begins.
        func start(ofLineWith part: String) throws -> CGFloat {
            let manager = try #require(text.layoutManager)
            var line = NSRange()
            _ = manager.lineFragmentRect(forGlyphAt: try glyphs(of: part).location, effectiveRange: &line)
            return text.textContainerOrigin.x + manager.location(forGlyphAt: line.location).x
        }

        /// The horizontal extent of the first occurrence of `part`.
        func extent(of part: String) throws -> ClosedRange<CGFloat> {
            let manager = try #require(text.layoutManager)
            let container = try #require(text.textContainer)
            let rect = manager.boundingRect(forGlyphRange: try glyphs(of: part), in: container)
                .offsetBy(dx: text.textContainerOrigin.x, dy: 0)
            return rect.minX...rect.maxX
        }

        /// The right edge of the last character of a line that is no blank.
        func lastLetter(ofLineAt y: CGFloat) -> CGFloat {
            guard let manager = text.layoutManager, let container = text.textContainer else { return 0 }
            let origin = text.textContainerOrigin
            let glyph = manager.glyphIndex(for: NSPoint(x: 0, y: y + 1 - origin.y), in: container)
            var line = NSRange()
            _ = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
            let characters = manager.characterRange(forGlyphRange: line, actualGlyphRange: nil)
            let words = (text.string as NSString).substring(with: characters).trimmingCharacters(in: .whitespaces)
            let glyphs = manager.glyphRange(
                forCharacterRange: NSRange(location: characters.location, length: words.utf16.count),
                actualCharacterRange: nil
            )
            return origin.x + manager.boundingRect(forGlyphRange: glyphs, in: container).maxX
        }

        /// The pixel column of the guide for the level that `part` starts.
        /// Guides stand clear of the text by the padding of its line.
        func guideColumn(under part: String) throws -> Int {
            let manager = try #require(text.layoutManager)
            let padding = try #require(text.textContainer).lineFragmentPadding
            let x = manager.location(forGlyphAt: try glyphs(of: part).location).x
            return Int((text.textContainerOrigin.x + x - padding).rounded())
        }

        private func glyphs(of part: String) throws -> NSRange {
            let range = (text.string as NSString).range(of: part)
            try #require(range.location != NSNotFound)
            return try #require(text.layoutManager).glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        }

        // MARK: What is drawn

        func guides(beside part: String) throws -> [Int] {
            paintedColumns(at: try line(of: part).midY)
        }

        /// The pixel columns with anything painted in them, at one height or at
        /// any.
        func paintedColumns(at y: CGFloat) -> [Int] {
            painted(in: NSRect(x: 0, y: y.rounded(.down), width: text.bounds.width, height: 1))
        }

        var paintedColumns: [Int] { painted(in: text.bounds) }

        private func painted(in rect: NSRect) -> [Int] {
            guard let picture = picture(of: rect) else { return [] }
            return (0..<picture.pixelsWide).filter { x in
                (0..<picture.pixelsHigh).contains { y in picture.colorAt(x: x, y: y)?.alphaComponent ?? 0 > 0 }
            }
        }

        /// The colours that cover pixels of `part` whole, in red, green, and blue.
        func solidColors(in part: String) throws -> Set<[Int]> {
            let extent = try extent(of: part)
            let line = try line(of: part)
            let rect = NSRect(x: extent.lowerBound, y: line.minY, width: extent.upperBound - extent.lowerBound, height: line.height)
            let picture = try #require(picture(of: rect.integral))
            var colors: Set<[Int]> = []
            for x in 0..<picture.pixelsWide {
                for y in 0..<picture.pixelsHigh {
                    guard let color = picture.colorAt(x: x, y: y), color.alphaComponent == 1 else { continue }
                    colors.insert([color.redComponent, color.greenComponent, color.blueComponent].map { Int($0.rounded()) })
                }
            }
            return colors
        }

        /// What copying a range puts on a pasteboard, which is not the reader's.
        func copied(_ range: NSRange) throws -> String {
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            text.setSelectedRange(range)
            try #require(text.writeSelection(to: pasteboard, types: text.writablePasteboardTypes))
            return try #require(pasteboard.string(forType: .string))
        }

        /// The text view on a clear ground, one pixel to a point.
        func picture(of rect: NSRect) -> NSBitmapImageRep? {
            guard let picture = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(rect.width), pixelsHigh: Int(rect.height), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0
            ) else { return nil }
            text.cacheDisplay(in: rect, to: picture)
            return picture
        }

        /// The numbers in the gutter from top to bottom, read from a PDF page.
        func printedNumbers() throws -> [Int] {
            let data = NSMutableData()
            var page = CGRect(origin: .zero, size: ruler.bounds.size)
            let consumer = try #require(CGDataConsumer(data: data))
            let context = try #require(CGContext(consumer: consumer, mediaBox: &page, nil))
            context.beginPDFPage(nil)
            context.translateBy(x: -ruler.bounds.minX, y: ruler.bounds.maxY)
            context.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            ruler.drawHashMarksAndLabels(in: ruler.bounds)
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
            context.closePDF()

            let document = try #require(PDFDocument(data: data as Data))
            let printed = try #require(document.page(at: 0)).string ?? ""
            return printed.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        }
    }
}
