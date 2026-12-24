import AppKit
import Testing

struct WorkbookRendererTests {
    // MARK: - Rows

    @Test func labelsRowsWithTheSheetsOwnNumbers() {
        let text = WorkbookRenderer.render(sheet([["one"], ["five"], ["ten"]], numbers: [1, 5, 10]))

        // Labels are padded to the widest, so the numbers end on one line.
        #expect(text.string == " 1\tone\n 5\tfive\n10\tten\n")
    }

    @Test func makesTheGutterWideEnoughForTheLargestNumber() {
        func firstColumn(lastRow: Int) -> CGFloat? {
            LaidOutTable(WorkbookRenderer.render(sheet([["a"], ["b"]], numbers: [1, lastRow])))
                .rows.first?.cells.last?.start
        }

        #expect(firstColumn(lastRow: 9) == firstColumn(lastRow: 2))
        #expect(firstColumn(lastRow: 100_000) ?? 0 > firstColumn(lastRow: 9) ?? .infinity)
    }

    @Test func drawsEveryColumnThatWasRead() {
        let cells = (1...WorkbookReader.maximumColumns).map { "c\($0)" }
        let table = LaidOutTable(WorkbookRenderer.render(sheet([cells])))

        #expect(table.rows.first?.cells.map(\.text) == ["1"] + cells)
    }

    @Test func keepsTheTabsOfEmptyCells() {
        #expect(WorkbookRenderer.render(sheet([["a", "b", "c"], ["", "", "last"]])).string
            == "1\ta\tb\tc\n2\t\t\tlast\n")
    }

    @Test func setsTheFirstRowApart() throws {
        let text = WorkbookRenderer.render(sheet([["head"], ["body"]]))
        func font(of part: String) -> NSFont? {
            text.attribute(.font, at: (text.string as NSString).range(of: part).location, effectiveRange: nil) as? NSFont
        }

        #expect(font(of: "head") == PaperTheme.mono(10, weight: .semibold))
        #expect(font(of: "body") == PaperTheme.mono(10))
        #expect(LaidOutTable(text).rows.map(\.index) == [0, 1])
    }

    /// The panel is drawn around all that is marked as the table, down to the
    /// line after it if a line begins inside the mark.
    @Test(arguments: [false, true])
    func endsThePanelWithTheLastRow(hasNoteBelow: Bool) throws {
        var sheet = sheet([["head"], ["body"], ["last"]])
        sheet.isColumnTruncated = hasNoteBelow
        let storage = NSTextStorage(attributedString: WorkbookRenderer.render(sheet))
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)

        var table = NSRange()
        _ = storage.attribute(
            .markdownTable, at: 0, longestEffectiveRange: &table, in: NSRange(location: 0, length: storage.length)
        )
        let panel = manager.boundingRect(
            forGlyphRange: manager.glyphRange(forCharacterRange: table, actualCharacterRange: nil), in: container
        )
        let last = manager.glyphIndexForCharacter(at: (storage.string as NSString).range(of: "last").location)
        let line = manager.lineFragmentRect(forGlyphAt: last, effectiveRange: nil)
        #expect(panel.maxY > line.minY && panel.maxY <= line.maxY)
    }

    @Test func linesUpColumnsOfMixedScripts() {
        let table = LaidOutTable(WorkbookRenderer.render(sheet(
            [
                ["姓名", "Status", "说明，标点。", "n"],
                ["项目进度报告汇总", "✅", "plain ASCII text", "1"],
                ["👨‍👩‍👧 family", "한글", "かなカナ", "22"],
                ["", "", "", "only last"]
            ],
            numbers: [1, 2, 30, 1_001]
        )))

        #expect(table.rows.map(\.lineCount) == [1, 1, 1, 1])
        #expect(table.largestMisplacement < 0.01)
        #expect(table.smallestGap >= TableLayout.columnGap - 0.01)
    }

    // MARK: - Long cells

    @Test(arguments: [
        String(repeating: "word ", count: 48), String(repeating: "长", count: 240), String(repeating: "👨‍👩‍👧", count: 60)
    ])
    func cutsACellWiderThanTheLimitWithAnEllipsis(long: String) throws {
        let table = LaidOutTable(WorkbookRenderer.render(sheet([[long, "next"]])))
        let cells = try #require(table.rows.first?.cells)
        let drawn = try #require(cells.dropFirst().first)

        #expect(cells.map(\.text).last == "next")
        #expect(drawn.end - drawn.start <= TableLayout.maximumCellWidth + 1)
        // Cut between whole characters, and no shorter than it has to be.
        #expect(drawn.text.last == "…")
        #expect(long.hasPrefix(String(drawn.text.dropLast())))
        #expect(drawn.end - drawn.start > TableLayout.maximumCellWidth - 40)
    }

    @Test func leavesACellWithinTheLimitWhole() {
        let cell = String(repeating: "长", count: 30)

        #expect(TableLayout.width(of: cell, font: PaperTheme.mono(10)) < TableLayout.maximumCellWidth)
        #expect(WorkbookRenderer.render(sheet([[cell]])).string == "1\t\(cell)\n")
    }

    /// As much text as `WorkbookReader` lets through, in more scripts than any
    /// real file mixes. Measured in full, either sheet takes tens of seconds.
    @Test(arguments: [true, false])
    func rendersAFullSheetOfLongCellsInModerateTime(isOneString: Bool) {
        let rows = (0..<WorkbookReader.maximumRows).map { row in
            (0..<WorkbookReader.maximumColumns).map { column in
                isOneString ? Self.manyScripts : "\(row).\(column)" + Self.manyScripts
            }
        }
        var text = NSAttributedString()
        let time = processorTime { text = WorkbookRenderer.render(sheet(rows)) }

        #expect(time < (isOneString ? 3 : 10))
        #expect(text.string.filter { $0 == "…" }.count == WorkbookReader.maximumRows * WorkbookReader.maximumColumns)
    }

    // MARK: - Characters only

    @Test func setsCellsAsPlainCharacters() {
        let cells = ["=HYPERLINK(\"https://example.invalid\")", "**bold** [a](b)", "<b>x</b>", "https://example.invalid"]
        let text = WorkbookRenderer.render(sheet([cells]))
        var marks = 0
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, _, _ in
            if attributes[.link] != nil || attributes[.attachment] != nil { marks += 1 }
        }

        #expect(text.string == "1\t" + cells.joined(separator: "\t") + "\n")
        #expect(marks == 0)
    }

    // MARK: - Notes above the table

    @Test func addsNoNoteToAnOrdinarySheet() {
        #expect(WorkbookRenderer.render(sheet([["data"]])).string == "1\tdata\n")
    }

    @Test(arguments: [
        (Workbook.Sheet.Visibility.hidden, "此工作表在原文件中是隐藏的。"),
        (.veryHidden, "此工作表在原文件中是深度隐藏的。")
    ])
    func saysThatASheetIsHiddenInTheFile(visibility: Workbook.Sheet.Visibility, note: String) {
        var sheet = sheet([["data"]])
        sheet.visibility = visibility

        #expect(WorkbookRenderer.render(sheet).string == note + "\n1\tdata\n")
    }

    @Test func countsTheSheetsLeftUnread() {
        var sheet = sheet([["data"]])
        sheet.omittedSheetCount = 6

        #expect(WorkbookRenderer.render(sheet).string
            == "工作簿超过 \(WorkbookReader.maximumSheets) 张工作表，另有 6 张未读取。\n1\tdata\n")
    }

    @Test(arguments: [
        (Workbook.Sheet.MissingText.tableTooLarge, "共享字符串表过大"),
        (.tableOverCapacity, "共享字符串超过 \(WorkbookReader.maximumSharedStrings) 条"),
        (.tableIncomplete, "共享字符串表缺失或不完整")
    ])
    func explainsThePlaceholderOfMissingText(reason: Workbook.Sheet.MissingText, cause: String) {
        let placeholder = WorkbookReader.missingTextPlaceholder
        var sheet = sheet([[placeholder]])
        sheet.missingText = reason
        let text = WorkbookRenderer.render(sheet).string

        #expect(text.hasPrefix(cause))
        #expect(text.hasSuffix("显示为\(placeholder)。\n1\t\(placeholder)\n"))
    }

    // MARK: - Sheets without rows

    @Test func saysThatASheetIsEmpty() {
        #expect(WorkbookRenderer.render(sheet([])).string == "此工作表为空。")
    }

    @Test(arguments: [
        (Workbook.Sheet.ReadFailure.tooLarge, "此工作表过大"), (.unreadable, "无法读取此工作表。"),
        (.chart, "此工作表只有图表"), (.budgetSpent, "工作簿内容过多")
    ])
    func saysWhyASheetWasNotRead(failure: Workbook.Sheet.ReadFailure, note: String) {
        var sheet = sheet([])
        sheet.readFailure = failure
        let text = WorkbookRenderer.render(sheet).string

        #expect(text.hasPrefix(note))
        #expect(!text.contains("为空"))
    }

    @Test func doesNotCallASheetEmptyWhenItsContentIsPastTheLimits() {
        var sheet = sheet([])
        sheet.isColumnTruncated = true
        let text = WorkbookRenderer.render(sheet).string

        #expect(text.contains("列数超出上限"))
        #expect(!text.contains("为空"))
    }

    // MARK: - Notes below the table

    @Test func saysAfterWhichRowTheSheetIsCut() {
        let text = WorkbookRenderer.render(sheetCutAtTheRowLimit(lastRow: 450)).string

        #expect(text.hasSuffix(
            "\n450\tcell\n\n行数超出上限（\(WorkbookReader.maximumRows) 行），第 450 行之后的内容未显示。"
        ))
    }

    @Test func saysHowManyColumnsAreShown() {
        var sheet = sheet([["a"]])
        sheet.isColumnTruncated = true

        #expect(WorkbookRenderer.render(sheet).string
            == "1\ta\n\n列数超出上限，仅显示前 \(WorkbookReader.maximumColumns) 列。")
    }

    @Test func putsBothTruncationNotesInOneParagraph() throws {
        var sheet = sheetCutAtTheRowLimit(lastRow: 450)
        sheet.isColumnTruncated = true
        let last = try #require(WorkbookRenderer.render(sheet).string.components(separatedBy: "\n").last)

        #expect(last.components(separatedBy: "\u{2028}").map { $0.prefix(2) } == ["行数", "列数"])
    }

    // MARK: - Helpers

    /// A cell that changes font at every character, which is what makes setting
    /// one slow.
    static let manyScripts = String(String(repeating: "漢ひشĐשҨअກབမខꀀܐ߀ಅ", count: 20).prefix(230))

    private func sheetCutAtTheRowLimit(lastRow: Int) -> Workbook.Sheet {
        let limit = WorkbookReader.maximumRows
        var sheet = sheet(Array(repeating: ["cell"], count: limit), numbers: Array(1..<limit) + [lastRow])
        sheet.isTruncated = true
        return sheet
    }

    private func sheet(_ rows: [[String]], numbers: [Int]? = nil) -> Workbook.Sheet {
        Workbook.Sheet(name: "Sheet", rows: rows, rowNumbers: numbers ?? rows.indices.map { $0 + 1 })
    }
}
