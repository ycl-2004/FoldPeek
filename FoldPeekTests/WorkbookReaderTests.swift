import Foundation
import Testing

struct WorkbookReaderTests {
    // MARK: - Dates, times, and percentages

    @Test(arguments: [
        (14, "45658", "2025-01-01"),
        (22, "45658.5", "2025-01-01 12:00"),
        (21, "0.5625", "13:30"),
        (45, "0.0017824074", "00:02:34"),
        (46, "1.25", "30:00:00"),
        (9, "0.15", "15%"),
        (10, "0.1234", "12.34%"),
        (10, "1", "100.00%")
    ])
    func showsBuiltInFormats(id: Int, value: String, expected: String) throws {
        #expect(try shown(value, formatID: id) == expected)
    }

    /// Whether these mean a date or a time depends on the language of the
    /// edition that wrote the file, so the value decides.
    @Test(arguments: [
        (31, "45658", "2025-01-01"), (32, "0.5", "12:00"), (27, "45658.25", "2025-01-01 06:00"),
        (36, "45658", "2025-01-01"), (50, "45658", "2025-01-01"), (58, "45658", "2025-01-01")
    ])
    func readsEastAsianBuiltInFormatsByTheirValue(id: Int, value: String, expected: String) throws {
        #expect(try shown(value, formatID: id) == expected)
    }

    @Test(arguments: [
        ("yyyy\"年\"m\"月\"d\"日\"", "45658", "2025-01-01"),
        ("[$-409]d\\-mmm\\-yy\\ h:mm\\ AM/PM;@", "45658.75", "2025-01-01 18:00"),
        ("[$-F800]dddd\\,\\ mmmm\\ dd\\,\\ yyyy", "45658", "2025-01-01"),
        ("mmmm", "45658", "2025-01-01"),
        ("ge.m.d", "45658", "2025-01-01"),
        ("h:mm", "0.5625", "13:30"),
        ("mm:ss", "0.0017824074", "00:02:34"),
        ("[h]:mm:ss", "1.5", "36:00:00"),
        ("0.0%", "0.125", "12.5%"),
        ("[>=1]0.00%;General", "1.5", "150.00%")
    ])
    func classifiesCustomFormats(code: String, value: String, expected: String) throws {
        #expect(try shown(value, formatCode: code) == expected)
    }

    @Test(arguments: [
        ("0.00E+00", "12345.678"),
        ("[Red]#,##0.00 \"days\";\\(0\\)", "3.5"),
        ("_(\"$\"* #,##0.00_);_(* h\\)", "1234.5"),
        ("0\\%", "12"),
        ("0;-0;;@\" h\"", "7"),
        ("General", "45658"),
        ("@", "45658")
    ])
    func keepsLiteralTextInAFormatFromMakingItADate(code: String, value: String) throws {
        #expect(try shown(value, formatCode: code) == value)
    }

    @Test func readsOnlyTheBeginningOfAnEndlessFormatCode() throws {
        #expect(try shown("0.5", formatCode: "0" + String(repeating: "#", count: 200_000) + "%") == "0.5")
    }

    @Test func takesFormatsOnlyFromTheCellStyleTable() throws {
        let styles = """
            <styleSheet><numFmts><numFmt numFmtId="164" formatCode="0.0"/></numFmts>\
            <cellStyleXfs><xf numFmtId="14"/><xf numFmtId="14"/></cellStyleXfs>\
            <cellXfs><xf numFmtId="0"/><xf numFmtId="164"/></cellXfs>\
            <dxfs><dxf><numFmt numFmtId="164" formatCode="0%"/></dxf></dxfs></styleSheet>
            """
        let rows = "<row><c><v>45658</v></c><c s=\"1\"><v>0.5</v></c></row>"

        #expect(try sheet(rows, styles: styles).rows == [["45658", "0.5"]])
    }

    @Test(arguments: [
        ("0", "1900-01-00"), ("1", "1900-01-01"), ("59", "1900-02-28"),
        // The 1900 system counts a leap day that never was.
        ("60", "1900-02-29"), ("61", "1900-03-01"),
        ("2958465", "9999-12-31")
    ])
    func followsThe1900Calendar(serial: String, expected: String) throws {
        #expect(try shown(serial, formatID: 14) == expected)
    }

    @Test func followsThe1904Calendar() throws {
        let rows = ["0", "59", "44196"].map { "<row><c s=\"1\"><v>\($0)</v></c></row>" }.joined()
        let dates = try sheet(
            rows,
            styles: Self.styles(formatID: 14),
            workbookProperties: "<workbookPr date1904=\"1\"/>"
        )

        #expect(dates.rows == [["1904-01-01"], ["1904-02-29"], ["2025-01-01"]])
    }

    @Test(arguments: ["-1", "2958466", "3000000", "abc"])
    func leavesAValueThatIsNoDateAsWritten(value: String) throws {
        #expect(try shown(value, formatID: 14) == value)
    }

    @Test func roundsATimeUpToTheNextDay() throws {
        #expect(try shown("0.999999999", formatID: 22) == "1900-01-01 00:00")
    }

    @Test(arguments: [("0.145", "15%"), ("0.125", "13%"), ("-0.125", "-13%"), ("0.285", "29%")])
    func roundsHalfAPercentAwayFromZero(value: String, expected: String) throws {
        #expect(try shown(value, formatID: 9) == expected)
    }

    /// Past the digits a spreadsheet keeps, a percentage is zeros or nothing.
    @Test(arguments: [("9e12", "900000000000000.00%"), ("1e13", "10000000000000"), ("1e300", "1e+300"), ("-1e307", "-1e+307")])
    func showsAPercentageTooLargeToSpellOutAsAPlainNumber(value: String, expected: String) throws {
        #expect(try shown(value, formatID: 10) == expected)
        #expect(try shown(value, formatCode: "0.0000000000%").count < 40)
    }

    // MARK: - Plain numbers and other values

    @Test(arguments: [
        ("0.30000000000000004", "0.3"), ("1E-3", "0.001"), ("100.50", "100.5"), ("-42", "-42"),
        ("12345678901234567890", "12345678901234567890"),
        ("1.2345678901234567E+20", "1.23456789012346e+20")
    ])
    func hidesBinaryNoiseInPlainNumbers(value: String, expected: String) throws {
        #expect(try shown(value, formatID: 0) == expected)
    }

    @Test func showsBooleansAndErrors() throws {
        let rows = """
            <row><c t="b"><v>1</v></c><c t="b"><v>0</v></c><c t="e"><v>#DIV/0!</v></c></row>
            <row><c t="b"><v>true</v></c><c t="b"><v>false</v></c><c t="b"><v>maybe</v></c></row>
            """

        #expect(try sheet(rows).rows == [["TRUE", "FALSE", "#DIV/0!"], ["TRUE", "FALSE", "maybe"]])
    }

    @Test func showsTheSourceOfAFormulaWithoutAResult() throws {
        let rows = """
            <row><c><f>SUM(B3:B9)</f></c><c><f>A2*2</f><v></v></c><c t="str"><f>LONG()</f></c></row>
            <row><c t="str"><f>IF(1&gt;0,"y")</f><v>y</v></c><c><f>1+1</f><v>2</v></c><c/></row>
            """

        #expect(try sheet(rows).rows == [["=SUM(B3:B9)", "=A2*2", "=LONG()"], ["y", "2", ""]])
    }

    @Test func marksASharedFormulaThatHasNeitherResultNorSource() throws {
        #expect(try sheet("<row><c><f t=\"shared\" si=\"0\"/></c></row>").rows == [["（公式）"]])
    }

    @Test func keepsAnEmptyTextResultBlank() throws {
        let rows = "<row><c t=\"str\"><f>\"\"</f><v></v></c><c><v>1</v></c></row>"

        #expect(try sheet(rows).rows == [["", "1"]])
    }

    // MARK: - Text

    @Test(arguments: [
        // Reading aids printed above the text are not part of it.
        ("<t>東京</t><rPh sb=\"0\" eb=\"2\"><t>トウキョウ</t></rPh><phoneticPr fontId=\"1\"/>", "東京"),
        ("<r><t>ri</t></r><r><rPr><b/></rPr><t>ch</t></r>", "rich"),
        ("<t>a_x000D_\nb</t>", "a b"),
        ("<t>x&#13;&#10;y&#9;z</t>", "x y z"),
        ("<t>_x005F_x000D_</t>", "_x000D_"),
        ("<t>_xD83D__xDE00_</t>", "😀"),
        ("<t>_x+1F_ _xZZZZ_ _x41_</t>", "_x+1F_ _xZZZZ_ _x41_"),
        ("<t><![CDATA[<cdata> &amp; raw]]></t>", "<cdata> &amp; raw"),
        ("<t>&amp;lt; &#x4E2D; &unknown; &&&;</t>", "&lt; 中 &unknown; &&&;"),
        ("<t>&#127991;\u{FE0F}</t>", "\u{1F3F7}\u{FE0F}")
    ])
    func readsStoredText(item: String, expected: String) throws {
        let shared = try sheet("<row><c t=\"s\"><v>0</v></c></row>", sharedStrings: "<si>\(item)</si>")
        let inline = try sheet("<row><c t=\"inlineStr\"><is>\(item)</is></c></row>")

        #expect(shared.rows == [[expected]])
        #expect(inline.rows == [[expected]])
    }

    @Test func decodesEscapesInAFormulaResult() throws {
        #expect(try sheet("<row><c t=\"str\"><v>r_x0041_</v></c></row>").rows == [["rA"]])
    }

    @Test func countsAnEmptySharedString() throws {
        let rows = "<row><c t=\"s\"><v>0</v></c><c t=\"s\"><v>1</v></c><c t=\"s\"><v>2</v></c></row>"
        let strings = "<si><t>a</t></si><si/><si><t>b</t></si>"

        #expect(try sheet(rows, sharedStrings: strings).rows == [["a", "", "b"]])
    }

    @Test func shortensLongText() throws {
        let limit = WorkbookReader.maximumCellLength
        let full = String(repeating: "长", count: limit)

        #expect(try sheet(Self.inlineRow(full)).rows == [[full]])
        #expect(try sheet(Self.inlineRow(full + "长")).rows == [[full + "…"]])
    }

    @Test func boundsACharacterBuiltFromCombiningMarks() throws {
        let marks = String(repeating: "\u{301}", count: 100_000)
        let rows = try sheet(Self.inlineRow("a" + marks)).rows

        #expect(rows.count == 1)
        #expect(rows[0][0].unicodeScalars.count < 1_000)
    }

    // MARK: - Rows and columns

    @Test func labelsRowsWithTheNumbersInTheFile() throws {
        let sheet = try sheet(
            Self.inlineRow("one", number: "1") + "<row r=\"3\" ht=\"30\"/>"
                + Self.inlineRow("five", number: "5") + Self.inlineRow("ten", number: "10")
        )

        #expect(sheet.rowNumbers == [1, 3, 5, 10])
        #expect(sheet.rows == [["one"], [""], ["five"], ["ten"]])
    }

    @Test(arguments: [nil, "", "x", "0", "-4", "1048577", "99999999999999999999"])
    func countsOnFromTheLastRowWhenTheNumberIsImpossible(number: String?) throws {
        let sheet = try sheet(Self.inlineRow("a", number: "7") + Self.inlineRow("b", number: number))

        #expect(sheet.rowNumbers == [7, 8])
    }

    @Test func leavesOutEmptyRowsAtTheEnd() throws {
        let sheet = try sheet(
            Self.inlineRow("a", number: "1") + "<row r=\"2\"><c r=\"A2\" s=\"1\"/></row><row r=\"3\"/>"
        )

        #expect(sheet.rows == [["a"]])
        #expect(sheet.rowNumbers == [1])
    }

    @Test func placesCellsByTheirReference() throws {
        let rows = """
            <row r="1"><c r="B1"><v>1</v></c><c><v>2</v></c><c r="F1"><v>3</v></c></row>
            <row r="2"><c><v>4</v></c></row>
            """

        #expect(try sheet(rows).rows == [["", "1", "2", "", "", "3"], ["4", "", "", "", "", ""]])
    }

    @Test func stopsAtTheRowCap() throws {
        let limit = WorkbookReader.maximumRows
        let rows = (1...(limit + 200)).map { Self.inlineRow("row \($0)", number: "\($0)") }.joined()
        let sheet = try sheet(rows)

        #expect(sheet.rows.count == limit)
        #expect(sheet.rowNumbers.last == limit)
        #expect(sheet.isTruncated)
        #expect(!sheet.isColumnTruncated)
    }

    @Test func doesNotReadOnPastTheRowCap() throws {
        let rows = String(repeating: "<row><c><v>7</v></c></row>", count: 700_000)
        var truncated = false
        let elapsed = try ContinuousClock().measure {
            truncated = try sheet(rows).isTruncated
        }

        #expect(truncated)
        #expect(elapsed < .seconds(4))
    }

    @Test func countsOnlyContentPastACapAsTruncation() throws {
        let limit = WorkbookReader.maximumRows
        let full = (1...limit).map {
            "<row r=\"\($0)\"><c r=\"A\($0)\"><v>1</v></c><c r=\"AH\($0)\" s=\"1\"/></row>"
        }.joined()
        let empty = """
            <row r="\(limit + 1)"><c r="A\(limit + 1)" s="1"/><c t="s"><v>0</v></c></row><row r="\(limit + 2)"/>
            """
        let sheet = try sheet(full + empty, sharedStrings: "<si><t></t></si>")

        #expect(sheet.rows.count == limit)
        #expect(!sheet.isTruncated)
        #expect(!sheet.isColumnTruncated)
    }

    @Test func stopsAtTheColumnCap() throws {
        let limit = WorkbookReader.maximumColumns
        let sheet = try sheet(Self.inlineRow(Array(repeating: "x", count: limit + 1)))

        #expect(sheet.rows == [Array(repeating: "x", count: limit)])
        #expect(sheet.isColumnTruncated)
        #expect(!sheet.isTruncated)
    }

    @Test func tellsASheetWithContentOnlyPastTheColumnCapFromAnEmptyOne() throws {
        let far = try sheet("<row r=\"1\"><c r=\"AH1\"><v>1</v></c></row>")
        #expect(far.isEmpty)
        #expect(far.isColumnTruncated)

        let styled = try sheet("<row r=\"1\"><c r=\"AH1\" s=\"1\"/></row>")
        #expect(styled.isEmpty)
        #expect(!styled.isColumnTruncated)
    }

    @Test func passesOverTheRestOfAWideRow() throws {
        let limit = WorkbookReader.maximumColumns
        let sheet = try sheet(
            Self.inlineRow(Array(repeating: "x", count: limit * 100)) + Self.inlineRow("next", number: "2")
        )

        #expect(sheet.rows.map(\.count) == [limit, limit])
        #expect(sheet.rows[1][0] == "next")
        #expect(sheet.isColumnTruncated)
    }

    // MARK: - Budget

    @Test func opensNoMoreSheetsThanTheBudgetInflates() throws {
        let rows = Self.inlineRow(String(repeating: "x", count: 1_000))
        let package = SampleWorkbook(sheets: [
            .init(name: "a", rows: rows), .init(name: "b", rows: rows), .init(name: "small")
        ]).archive
        let overhead = package.entries.prefix(2).map(\.contents.count).reduce(0, +)
        let book = try #require(try read(package, budget: .init(inflatedBytes: overhead + 1_500)))

        #expect(book.sheets.map(\.name) == ["a", "b", "small"])
        #expect(book.sheets.map(\.isEmpty) == [false, true, false])
        #expect(book.sheets.map(\.readFailure) == [nil, .budgetSpent, nil])
    }

    /// Records with different names can share one payload, so a few kilobytes can
    /// list any number of large sheets.
    @Test func keepsNoMoreTextThanTheBudgetHoweverManySheetsShareIt() throws {
        let rows = Self.inlineRow(Array(repeating: String(repeating: "字", count: 200), count: 10))
        var package = SampleWorkbook(sheets: (1...20).map { .init(name: "S\($0)", rows: rows) }).archive
        let offset = package.entries[..<2].map { 30 + $0.name.utf8.count + $0.contents.count }.reduce(0, +)
        for index in 3..<package.entries.count {
            package.entries[index].payload = Data()
            package.entries[index].listedOffset = UInt32(offset)
            package.entries[index].listedPayloadSize = UInt32(package.entries[2].contents.count)
        }
        let limit = 20_000
        let book = try #require(try read(package, budget: .init(textBytes: limit)))

        let kept = book.sheets.map { $0.rows.joined().map(\.utf8.count).reduce(0, +) }
        #expect(book.sheets.count == 20)
        #expect(kept.first == 6_000)
        #expect(kept.reduce(0, +) <= limit)
        #expect(book.sheets.last?.isTruncated == true)
        #expect(!book.sheets.contains { $0.readFailure != nil })
    }

    @Test func leavesOutTheRowTheBudgetRunsOutIn() throws {
        let rows = (1...50).map { Self.inlineRow(["row", "\($0)"]) }.joined()
        let whole = try #require(try read(SampleWorkbook(rows: rows).archive)?.sheets.first)
        #expect(whole.rows.count == 50)
        #expect(!whole.isTruncated)

        for budget in [WorkbookReader.Budget(scannedBytes: 2_000), .init(textBytes: 700)] {
            let sheet = try #require(try read(SampleWorkbook(rows: rows).archive, budget: budget)?.sheets.first)
            #expect((1..<50).contains(sheet.rows.count))
            #expect(sheet.rows == Array(whole.rows.prefix(sheet.rows.count)))
            #expect(sheet.isTruncated)
        }
    }

    @Test func saysOnTheSheetThatTheBudgetRanOut() throws {
        let package = SampleWorkbook(rows: Self.inlineRow("a")).archive
        let overhead = package.entries.prefix(2).map(\.contents.count).reduce(0, +)
        let sheet = try #require(try read(package, budget: .init(inflatedBytes: overhead))?.sheets.first)

        #expect(WorkbookRenderer.render(sheet).string == "工作簿内容过多，已达读取上限，此工作表未读取。\n")
    }

    /// The default budget is no limit for a workbook as large as the other caps
    /// allow, as long as its cells are short.
    @Test func keepsAFullSetOfFullSheets() throws {
        let row = "<row>" + String(repeating: "<c><v>12345678</v></c>", count: WorkbookReader.maximumColumns) + "</row>"
        let rows = String(repeating: row, count: 40)
        let names = (1...WorkbookReader.maximumSheets).map { "S\($0)" }
        let package = SampleWorkbook(sheets: names.map { .init(name: $0, rows: rows) }).archive
        // A tenth of the rows, on a tenth of the text budget.
        let budget = WorkbookReader.Budget(textBytes: WorkbookReader.Budget().textBytes / 10)
        let book = try #require(try read(package, budget: budget))

        #expect(book.sheets.allSatisfy { $0.rows.count == 40 && !$0.isTruncated })
    }

    // MARK: - Strings that were not read

    @Test func marksTextCellsWithoutASharedStringTable() throws {
        let rows = "<row><c t=\"s\"><v>0</v></c><c><v>7</v></c></row>"
        let sheet = try sheet(rows)

        #expect(sheet.rows == [[WorkbookReader.missingTextPlaceholder, "7"]])
        #expect(sheet.missingText == .tableIncomplete)
    }

    @Test func marksTextCellsPastTheEndOfTheTable() throws {
        let rows = "<row><c t=\"s\"><v>0</v></c><c t=\"s\"><v>1</v></c><c t=\"s\"><v>-1</v></c></row>"
        let sheet = try sheet(rows, sharedStrings: "<si><t>only</t></si>")
        let placeholder = WorkbookReader.missingTextPlaceholder

        #expect(sheet.rows == [["only", placeholder, placeholder]])
        #expect(sheet.missingText == .tableIncomplete)
    }

    @Test func saysWhenTheSharedStringTableIsTooLarge() throws {
        var package = SampleWorkbook(rows: "<row><c t=\"s\"><v>0</v></c></row>").archive
        package.entries.append(Self.oversized("xl/sharedStrings.xml"))
        let sheet = try #require(try read(package)?.sheets.first)

        #expect(sheet.rows == [[WorkbookReader.missingTextPlaceholder]])
        #expect(sheet.missingText == .tableTooLarge)
    }

    @Test func stopsAtTheSharedStringCap() throws {
        let limit = WorkbookReader.maximumSharedStrings
        let rows = "<row><c t=\"s\"><v>\(limit - 1)</v></c><c t=\"s\"><v>\(limit)</v></c></row>"
        let sheet = try sheet(rows, sharedStrings: String(repeating: "<si><t>x</t></si>", count: limit + 5))

        #expect(sheet.rows == [["x", WorkbookReader.missingTextPlaceholder]])
        #expect(sheet.missingText == .tableOverCapacity)
    }

    @Test func doesNotReportAMissingTableNoCellRefersTo() throws {
        #expect(try sheet("<row><c><v>7</v></c></row>").missingText == nil)
    }

    // MARK: - Sheets

    @Test func keepsHiddenSheetsAndSaysSo() throws {
        let book = try #require(try read(SampleWorkbook(sheets: [
            .init(name: "深藏", state: "veryHidden"),
            .init(name: "藏起来", state: "hidden"),
            .init(name: "可见", state: "visible"),
            .init(name: "也可见")
        ]).archive))

        #expect(book.sheets.map(\.name) == ["深藏", "藏起来", "可见", "也可见"])
        #expect(book.sheets.map(\.visibility) == [.veryHidden, .hidden, .visible, .visible])
        #expect(book.sheets.allSatisfy { !$0.isEmpty })
        #expect(book.firstVisibleSheet == 2)
    }

    @Test func opensOnTheFirstSheetWhenAllAreHidden() throws {
        let book = try #require(try read(SampleWorkbook(sheets: [
            .init(name: "a", state: "hidden"), .init(name: "b", state: "hidden")
        ]).archive))

        #expect(book.firstVisibleSheet == 0)
    }

    @Test func capsTheNumberOfSheets() throws {
        let limit = WorkbookReader.maximumSheets
        let names = (1...(limit + 6)).map { "S\($0)" }
        let book = try #require(try read(SampleWorkbook(sheets: names.map { .init(name: $0) }).archive))

        #expect(book.sheets.map(\.name) == Array(names.prefix(limit)))
        #expect(book.omittedSheetCount == 6)
    }

    @Test func readsAnEntryNamedByTwoSheetsForBoth() throws {
        let book = try #require(try read(SampleWorkbook(sheets: [
            .init(name: "a", target: "worksheets/one.xml"),
            .init(name: "b", target: "/xl/worksheets/one.xml", state: "hidden")
        ]).archive))

        #expect(book.sheets.map(\.name) == ["a", "b"])
        #expect(book.sheets.map(\.visibility) == [.visible, .hidden])
        #expect(book.sheets[0].rows == [["1"]])
        #expect(book.sheets[1].rows == [["1"]])
    }

    @Test func keepsThePlaceOfASheetItCannotRead() throws {
        var package = SampleWorkbook(sheets: [
            .init(name: "ok"), .init(name: "huge", rows: nil), .init(name: "gone", rows: nil)
        ]).archive
        package.entries.append(Self.oversized("xl/worksheets/sheet2.xml"))
        let book = try #require(try read(package))

        #expect(book.sheets.map(\.name) == ["ok", "huge", "gone"])
        #expect(book.sheets.map(\.readFailure) == [nil, .tooLarge, .unreadable])
    }

    @Test func keepsThePlaceOfASheetWithoutARelationship() throws {
        var package = SampleWorkbook(sheets: [.init(name: "a"), .init(name: "b")]).archive
        package.entries[1] = .text("xl/_rels/workbook.xml.rels", """
            <Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>
            """)
        let book = try #require(try read(package))

        #expect(book.sheets.map(\.name) == ["a", "b"])
        #expect(book.sheets.map(\.readFailure) == [nil, .unreadable])
    }

    /// One wrong bit makes a different number, not an error.
    @Test func doesNotShowASheetWhoseBytesChanged() throws {
        var package = SampleWorkbook(sheets: [.init(name: "damaged"), .init(name: "sound")]).archive
        var bytes = package.entries[2].contents
        let digit = try #require(bytes.range(of: Data("<v>1".utf8))?.last)
        bytes[digit] ^= 1
        package.entries[2].payload = bytes
        let book = try #require(try read(package))

        #expect(book.sheets.map(\.readFailure) == [.unreadable, nil])
        #expect(book.sheets.map(\.isEmpty) == [true, false])
    }

    @Test func tellsAnEmptySheetFromOneThatHoldsNoTable() throws {
        var package = SampleWorkbook(sheets: [
            .init(name: "empty", rows: ""), .init(name: "chart", rows: nil), .init(name: "no XML", rows: nil)
        ]).archive
        package.entries.append(.text("xl/worksheets/sheet2.xml", """
            <chartsheet><sheetPr/><sheetViews><sheetView workbookViewId="0"/></sheetViews><drawing r:id="rId1"/></chartsheet>
            """))
        package.entries.append(.text("xl/worksheets/sheet3.xml", "nothing"))
        let book = try #require(try read(package))

        #expect(book.sheets.map(\.readFailure) == [nil, .chart, .unreadable])
        #expect(book.sheets.map(\.isEmpty) == [true, true, true])
    }

    @Test func readsASheetStoredAsUTF16() throws {
        var package = SampleWorkbook(sheets: [.init(name: "a", rows: nil)]).archive
        let sheet = "<?xml version=\"1.0\" encoding=\"UTF-16\"?><worksheet><sheetData>\(Self.inlineRow("中文"))</sheetData></worksheet>"
        package.entries.append(SampleArchive.Entry(
            name: "xl/worksheets/sheet1.xml",
            contents: Data([0xFF, 0xFE]) + (try #require(sheet.data(using: .utf16LittleEndian)))
        ))

        #expect(try read(package)?.sheets.first?.rows == [["中文"]])
    }

    // MARK: - Producers and packages

    /// The relationships say what the tables are called, in either edition of
    /// the format, and names do not tell case apart.
    @Test(arguments: [
        "http://schemas.openxmlformats.org/officeDocument/2006/relationships",
        "http://purl.oclc.org/ooxml/officeDocument/relationships"
    ])
    func findsTheTablesWhereTheRelationshipsPoint(types: String) throws {
        var workbook = SampleWorkbook(rows: "<row><c t=\"s\"><v>0</v></c><c s=\"1\"><v>45000</v></c></row>")
        // Under the usual names, and not the ones in use.
        workbook.sharedStrings = "<si><t>stale</t></si>"
        workbook.styles = Self.styles(formatID: 0)
        var package = workbook.archive
        package.entries[1] = .text("xl/_rels/workbook.xml.rels", """
            <Relationships>\
            <Relationship Id="rId1" Type="\(types)/worksheet" Target="worksheets/sheet1.xml"/>\
            <Relationship Id="rId2" Type="\(types)/sharedStrings" Target="Tables/Strings.xml"/>\
            <Relationship Id="rId3" Type="\(types)/styles" Target="/xl/styles2.xml"/></Relationships>
            """)
        package.entries.append(.text("xl/tables/strings.xml", "<sst><si><t>Name</t></si></sst>"))
        package.entries.append(.text("xl/styles2.xml", Self.styles(formatID: 14)))

        let sheet = try #require(try read(package)?.sheets.first)
        #expect(sheet.rows == [["Name", "2023-03-15"]])
        #expect(sheet.missingText == nil)
    }

    @Test(arguments: ["./worksheets/sheet1.xml", "../xl/worksheets/sheet1.xml", "/xl/./worksheets//sheet1.xml", "Worksheets/Sheet1.xml"])
    func followsATargetHoweverItIsWritten(target: String) throws {
        var package = SampleWorkbook(rows: "<row><c><v>1</v></c></row>").archive
        package.entries[1] = .text("xl/_rels/workbook.xml.rels", """
            <Relationships><Relationship Id="rId1" Target="\(target)"/></Relationships>
            """)

        #expect(try read(package)?.sheets.first?.rows == [["1"]])
    }

    @Test(arguments: ["../../../../etc/hosts", "", "/", "worksheets/sheet1.xml\" TargetMode=\"External"])
    func readsNothingForATargetOutsideThePackage(target: String) throws {
        var package = SampleWorkbook(rows: "<row><c><v>1</v></c></row>").archive
        package.entries[1] = .text("xl/_rels/workbook.xml.rels", """
            <Relationships><Relationship Id="rId1" Target="\(target)"/></Relationships>
            """)

        #expect(try read(package)?.sheets.map(\.readFailure) == [.unreadable])
    }

    /// Some exporters give every element a prefix, and name the relationship
    /// attribute as they like.
    @Test func readsAWorkbookWhoseElementsArePrefixed() throws {
        let book = try #require(try read(SampleArchive([
            .text("xl/workbook.xml", """
                <x:workbook xmlns:x="m" xmlns:d="r"><x:sheets>\
                <x:sheet name="前缀表" sheetId="1" d:id="rId1"/></x:sheets></x:workbook>
                """),
            .text("xl/_rels/workbook.xml.rels", """
                <Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/></Relationships>
                """),
            .text("xl/sharedStrings.xml", "<x:sst xmlns:x=\"m\"><x:si><x:t>前缀</x:t></x:si></x:sst>"),
            .text("xl/styles.xml", """
                <x:styleSheet xmlns:x="m"><x:cellXfs><x:xf numFmtId="0"/><x:xf numFmtId="9"/></x:cellXfs></x:styleSheet>
                """),
            .text("xl/worksheets/sheet1.xml", """
                <x:worksheet xmlns:x="m"><x:sheetData>\
                <x:row r="1"><x:c r="A1" t="s"><x:v>0</x:v></x:c><x:c r="B1"><x:v>42</x:v></x:c></x:row>\
                <x:row r="3"><x:c r="A3" t="inlineStr"><x:is><x:t>inline</x:t></x:is></x:c>\
                <x:c r="B3" s="1"><x:v>1</x:v></x:c></x:row></x:sheetData>\
                <x:extLst><x14:row r="9"><x14:c r="A9"><x14:v>999</x14:v></x14:c></x14:row></x:extLst></x:worksheet>
                """)
        ])))

        #expect(book.sheets.map(\.name) == ["前缀表"])
        #expect(book.sheets[0].rows == [["前缀", "42"], ["inline", "100%"]])
        #expect(book.sheets[0].rowNumbers == [1, 3])
    }

    @Test func declinesAPackageThatIsNoWorkbook() throws {
        #expect(try read(SampleArchive([.text("word/document.xml", "<document/>")])) == nil)
        #expect(try read(SampleArchive([.text("xl/workbook.xml", "not XML")])) == nil)
        #expect(try read(SampleWorkbook(sheets: []).archive) == nil)
    }

    @Test func stopsWhenItsTaskIsCancelled() async throws {
        let package = SampleWorkbook(rows: Self.inlineRow("a")).archive
        let reading = Task {
            while !Task.isCancelled { await Task.yield() }
            return try read(package)
        }
        reading.cancel()

        #expect(try await reading.value == nil)
    }

    // MARK: - Reading a sample

    private func read(
        _ package: SampleArchive,
        budget: WorkbookReader.Budget = .init()
    ) throws -> Workbook? {
        try withTemporaryDirectory { root in
            let url = root.appendingPathComponent("sample.xlsx")
            try package.data.write(to: url)
            return WorkbookReader.read(at: url, budget: budget)
        }
    }

    /// The only sheet of a workbook, given its `<row>` elements.
    private func sheet(
        _ rows: String,
        sharedStrings: String? = nil,
        styles: String? = nil,
        workbookProperties: String = ""
    ) throws -> Workbook.Sheet {
        var workbook = SampleWorkbook(rows: rows)
        workbook.sharedStrings = sharedStrings
        workbook.styles = styles
        workbook.properties = workbookProperties
        return try #require(try read(workbook.archive)?.sheets.first)
    }

    /// What a number shows in a cell with the given format.
    private func shown(_ value: String, formatID: Int, formatCode: String? = nil) throws -> String {
        let sheet = try sheet(
            "<row><c s=\"1\"><v>\(value)</v></c></row>",
            styles: Self.styles(formatID: formatID, formatCode: formatCode)
        )
        return try #require(sheet.rows.first?.first)
    }

    private func shown(_ value: String, formatCode: String) throws -> String {
        try shown(value, formatID: 164, formatCode: formatCode)
    }

    // MARK: - Sample XML

    /// Style 0 is General and style 1 has the given format.
    private static func styles(formatID: Int, formatCode: String? = nil) -> String {
        let custom = formatCode.map { code in
            let escaped = code
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: ">", with: "&gt;")
            return "<numFmts><numFmt numFmtId=\"\(formatID)\" formatCode=\"\(escaped)\"/></numFmts>"
        }
        return """
            <styleSheet>\(custom ?? "")<cellXfs><xf numFmtId="0"/><xf numFmtId="\(formatID)"/></cellXfs></styleSheet>
            """
    }

    private static func inlineRow(_ text: String, number: String?) -> String {
        "<row\(number.map { " r=\"\($0)\"" } ?? "")><c t=\"inlineStr\"><is><t>\(text)</t></is></c></row>"
    }

    private static func inlineRow(_ text: String) -> String {
        inlineRow(text, number: nil)
    }

    private static func inlineRow(_ cells: [String]) -> String {
        "<row>" + cells.map { "<c t=\"inlineStr\"><is><t>\($0)</t></is></c>" }.joined() + "</row>"
    }

    /// Listed as larger than the archive reader takes, without being so.
    private static func oversized(_ name: String) -> SampleArchive.Entry {
        var entry = SampleArchive.Entry.text(name, "")
        entry.listedSize = UInt32(ZipArchive.maximumEntryBytes) + 1
        return entry
    }
}

/// The parts of an XLSX package that `WorkbookReader` looks at.
private struct SampleWorkbook {
    struct Sheet {
        let name: String
        /// Relative to `xl/`; nil takes the usual name for the sheet's position.
        var target: String?
        var state: String?
        /// The `<row>` elements; nil leaves the worksheet out of the package.
        var rows: String? = "<row><c><v>1</v></c></row>"
    }

    var sheets: [Sheet]
    /// The `<si>` elements.
    var sharedStrings: String?
    var styles: String?
    var properties = ""

    init(sheets: [Sheet]) {
        self.sheets = sheets
    }

    init(rows: String) {
        sheets = [Sheet(name: "sheet", rows: rows)]
    }

    var archive: SampleArchive {
        let targets = sheets.enumerated().map { $1.target ?? "worksheets/sheet\($0 + 1).xml" }
        let list = sheets.enumerated().map { index, sheet in
            let state = sheet.state.map { " state=\"\($0)\"" } ?? ""
            return "<sheet name=\"\(sheet.name)\" sheetId=\"\(index + 1)\" r:id=\"rId\(index + 1)\"\(state)/>"
        }
        let relationships = targets.enumerated().map { index, target in
            "<Relationship Id=\"rId\(index + 1)\" Target=\"\(target)\"/>"
        }

        var entries: [SampleArchive.Entry] = [
            .text("xl/workbook.xml", """
                <?xml version="1.0" encoding="UTF-8"?><workbook>\(properties)<sheets>\(list.joined())</sheets></workbook>
                """),
            .text("xl/_rels/workbook.xml.rels", "<Relationships>\(relationships.joined())</Relationships>")
        ]
        for (sheet, target) in zip(sheets, targets) {
            guard let rows = sheet.rows, !target.hasPrefix("/") else { continue }
            entries.append(.text("xl/" + target, "<worksheet><sheetData>\(rows)</sheetData></worksheet>"))
        }
        if let sharedStrings { entries.append(.text("xl/sharedStrings.xml", "<sst>\(sharedStrings)</sst>")) }
        if let styles { entries.append(.text("xl/styles.xml", styles)) }
        return SampleArchive(entries)
    }
}
