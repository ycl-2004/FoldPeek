import Foundation
import Testing

struct DelimitedTextReaderTests {
    // MARK: - Quoting and text

    @Test func readsQuotedSeparatorsAndDoubledQuotes() {
        #expect(rows("a,b\n\"1,5\",\"x \"\"y\"\" z\"\n") == [["a", "b"], ["1,5", "x \"y\" z"]])
        #expect(rows("a,b\n\"\",\"\"\"\"\n") == [["a", "b"], ["", "\""]])
        #expect(rows("a,b\n\"x,y\",\"last\"") == [["a", "b"], ["x,y", "last"]])
        #expect(rows("id\tname\n1\t\"a\tb\"\n", "tsv") == [["id", "name"], ["1", "a b"]])
    }

    @Test func readsMisplacedQuotesAsSpreadsheetsDo() {
        #expect(rows("a,b\n5\" pipe,\"x\"y\n") == [["a", "b"], ["5\" pipe", "xy"]])
    }

    @Test func numbersRecordsRatherThanLines() throws {
        let sheet = try #require(read("a,b\n\"one\ntwo\r\nthree\",2\n\n3,4\n"))

        #expect(sheet.rows == [["a", "b"], ["one two three", "2"], ["", ""], ["3", "4"]])
        #expect(sheet.rowNumbers == [1, 2, 3, 4])
    }

    @Test func keepsCJKAndEmoji() {
        #expect(
            rows("姓名,备注\n张三,\"你好，世界\"\n👨‍👩‍👧,café\n")
                == [["姓名", "备注"], ["张三", "你好，世界"], ["👨‍👩‍👧", "café"]]
        )
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func endsRecordsAtEveryLineBreak(lineBreak: String) {
        let text = ["a,b", "1,2", "3,4"].joined(separator: lineBreak)
        let expected = [["a", "b"], ["1", "2"], ["3", "4"]]

        #expect(rows(text) == expected)
        #expect(rows(text + lineBreak) == expected)
        #expect(rows(text + lineBreak + lineBreak + lineBreak) == expected)
    }

    // MARK: - Shape and limits

    @Test func padsRaggedRows() {
        #expect(
            rows("a,b,c\n1\n1,2,3,4\n,,3\n")
                == [["a", "b", "c", ""], ["1", "", "", ""], ["1", "2", "3", "4"], ["", "", "3", ""]]
        )
        #expect(rows("a,b,\n1,2,\n") == [["a", "b"], ["1", "2"]])
    }

    @Test func stopsAtTheRowCap() throws {
        let limit = WorkbookReader.maximumRows
        let sheet = try #require(read(numberedRows(limit + 200)))

        #expect(sheet.rows.count == limit)
        #expect(sheet.rowNumbers.last == limit)
        #expect(sheet.rows.last == ["\(limit)", "v"])
        #expect(sheet.isTruncated)
        #expect(!sheet.isColumnTruncated)
    }

    @Test func countsOnlyContentPastTheRowCapAsTruncation() {
        let full = numberedRows(WorkbookReader.maximumRows)

        #expect(read(full)?.isTruncated == false)
        #expect(read(full + "\n\n ,\n,,\n")?.isTruncated == false)
        #expect(read(full + "\n\n,x\n")?.isTruncated == true)
        // A quote left open past the cap does not undo the table before it.
        #expect(read(full + "\n\"open")?.rows.count == WorkbookReader.maximumRows)
        #expect(read(full + "\n\"open", isTextTruncated: true)?.rows.count == WorkbookReader.maximumRows)
    }

    @Test func stopsAtTheColumnCap() throws {
        let limit = WorkbookReader.maximumColumns
        let record = (1...(limit + 18)).map(String.init).joined(separator: ",")
        let sheet = try #require(read(record + "\n" + record))

        #expect(sheet.rows.map(\.count) == [limit, limit])
        #expect(sheet.rows[0].last == "\(limit)")
        #expect(sheet.isColumnTruncated)
        #expect(!sheet.isTruncated)

        let emptyBeyond = (1...limit).map(String.init).joined(separator: ",") + ",,,,"
        #expect(read(emptyBeyond)?.isColumnTruncated == false)
    }

    @Test func shortensALongCell() {
        let limit = WorkbookReader.maximumCellLength
        let long = String(repeating: "长", count: limit * 4)

        #expect(rows("a,b\n1,\(long)\n")?.last == ["1", String(repeating: "长", count: limit) + "…"])
    }

    // MARK: - Headings

    @Test(arguments: [
        "id,name\n1,x\n", "姓名,城市\n张三,北京\n", ",Q1 2026,Q2 2026\nrent,1,2\n", "id;name\n1;x\n"
    ])
    func takesAFirstRecordOfNamesForAHeading(text: String) {
        #expect(read(text)?.hasHeader == true)
    }

    /// A number, a date, an amount, the same word twice, or nothing at all
    /// names no column.
    @Test(arguments: [
        "1,x\n2,y\n", "2026-03-01,rent\n2026-03-02,food\n", "rent,-1.50\nfood,2.75\n", "yes,yes\nno,yes\n",
        "\nid,name\n1,x\n", ",,\nid,name,age\n1,x,2\n"
    ])
    func takesAFirstRecordOfValuesForData(text: String) {
        #expect(read(text)?.hasHeader == false)
    }

    // MARK: - Text cut by the loader

    @Test func leavesOutTheRecordTheCutRunsThrough() throws {
        let filler = String(repeating: "x, ", count: 600)
        let whole = "id,text\n" + (1...200).map { "\($0),\"\(filler)\nend \($0)\"\n" }.joined()
        let text = String(decoding: whole.utf8.prefix(256 * 1024), as: UTF8.self)
        let complete = text.components(separatedBy: "end ").count - 1
        let sheet = try #require(read(text, isTextTruncated: true))

        #expect(!text.hasSuffix("\n"))
        #expect(sheet.rows.count == complete + 1)
        #expect(sheet.rows.last?.first == "\(complete)")
        #expect(sheet.isTruncated)
    }

    @Test func marksEveryCutAsTruncated() throws {
        let midRecord = try #require(read("a,b\n1,2\n3,4", isTextTruncated: true))
        #expect(midRecord.rows == [["a", "b"], ["1", "2"]])
        #expect(midRecord.isTruncated)

        let betweenRecords = try #require(read("a,b\n1,2\n3,4\n", isTextTruncated: true))
        #expect(betweenRecords.rows.count == 3)
        #expect(betweenRecords.isTruncated)

        let uncut = try #require(read("a,b\n1,2\n3,4"))
        #expect(uncut.rows.count == 3)
        #expect(!uncut.isTruncated)
    }

    // MARK: - Semicolons

    @Test func recognisesSemicolonSeparatedFiles() {
        #expect(
            rows("Name;Betrag\nMeier, Hans;1,50\nKunz;2,75\n")
                == [["Name", "Betrag"], ["Meier, Hans", "1,50"], ["Kunz", "2,75"]]
        )
        #expect(rows("1,5;2,5;3,5\n4,5;5,5;6,5\n") == [["1,5", "2,5", "3,5"], ["4,5", "5,5", "6,5"]])
        #expect(
            rows("Konto;123\n\nDatum;Betrag;Text\n1.1.;-1,50;a, b\n")?.last == ["1.1.", "-1,50", "a, b"]
        )
        #expect(rows("\"a,b\";c\n\"d,e\";f\n") == [["a,b", "c"], ["d,e", "f"]])
    }

    @Test func keepsSemicolonsThatAreText() {
        #expect(rows("id,tags\n1,a;b;c\n2,d;e\n") == [["id", "tags"], ["1", "a;b;c"], ["2", "d;e"]])
        #expect(rows("1,a;b\n2,c;d;e\n3,f;g\n") == [["1", "a;b"], ["2", "c;d;e"], ["3", "f;g"]])
        #expect(rows("\"a;b\",c\n\"d;e\",f\n") == [["a;b", "c"], ["d;e", "f"]])
        #expect(rows("id\tname\n1\ta, b; c\n", "TAB") == [["id", "name"], ["1", "a, b; c"]])
    }

    // MARK: - Not a table

    @Test(arguments: [
        "", "\n\n", ",,\n,,",
        "just a line\nand another\n",
        "a,\nb,\n",
        "a,b\n1,\"open\n2,3\n"
    ])
    func declinesTextThatIsNoTable(text: String) {
        #expect(read(text) == nil)
    }

    @Test func declinesWhenTheCutRecordIsMostOfTheText() {
        #expect(read("a,b\n1,\"" + String(repeating: "x", count: 5_000), isTextTruncated: true) == nil)
    }

    @Test func declinesOtherExtensions() {
        #expect(read("a,b\n1,2\n", "txt") == nil)
        #expect(read("one\ntwo\n", "tsv") == nil)
    }

    // MARK: - Hostile input

    @Test func readsTwoHundredThousandQuotesInLinearTime() throws {
        let quotes = String(repeating: "\"", count: 200_000)
        var sheet: Workbook.Sheet?
        let elapsed = ContinuousClock().measure {
            #expect(read(quotes) == nil)
            #expect(read(quotes + "\"") == nil)
            sheet = read("a,b\n1," + quotes + "\n2,3\n")
        }

        let shortened = String(repeating: "\"", count: WorkbookReader.maximumCellLength) + "…"
        #expect(sheet?.rows == [["a", "b"], ["1", shortened], ["2", "3"]])
        #expect(elapsed < .seconds(2))
    }

    // MARK: - Helpers

    private func read(
        _ text: String,
        _ pathExtension: String = "csv",
        isTextTruncated: Bool = false
    ) -> Workbook.Sheet? {
        // The format table says which extensions hold a table, as it does for the loader.
        guard let separator = FileFormat.of(fileName: "table." + pathExtension)?.separator else { return nil }
        return DelimitedTextReader.read(text, separatedBy: separator, isTextTruncated: isTextTruncated)
    }

    private func rows(_ text: String, _ pathExtension: String = "csv") -> [[String]]? {
        read(text, pathExtension)?.rows
    }

    private func numberedRows(_ count: Int) -> String {
        (1...count).map { "\($0),v" }.joined(separator: "\n")
    }
}
