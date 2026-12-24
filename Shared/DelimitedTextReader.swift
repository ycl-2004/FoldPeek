import Foundation

/// Reads the text of a CSV or TSV file as one table.
///
/// The text arrives decoded and capped by the loader, and nothing here touches
/// a file. The result is a `Workbook.Sheet`, held to the limits a worksheet is
/// held to, so the workbook renderer draws both the same way. A field is
/// characters and stays characters: no number, date, or formula is interpreted.
enum DelimitedTextReader {
    /// What a file's extension says about how its fields are kept apart.
    enum Separator {
        /// A comma, or a semicolon where the text shows that it was used.
        case comma
        case tab
    }

    private static let comma = UInt8(ascii: ",")
    private static let semicolon = UInt8(ascii: ";")
    private static let tab = UInt8(ascii: "\t")
    /// Records looked at to tell a semicolon-separated file from a comma one.
    private static let sampledRecords = 10

    /// The table in `text`, or nil when the source says more than a table
    /// would: fewer than two columns, or a quote that never closes and so
    /// swallows the records after it.
    ///
    /// `rowNumbers` holds record numbers counted from 1. A blank line is a
    /// record; a line break inside a quoted field does not start one.
    ///
    /// - Parameter isTextTruncated: true when the loader's byte cap cut the
    ///   text. The record the cut runs through is left out, and the sheet is
    ///   marked truncated.
    static func read(_ text: String, separatedBy separator: Separator, isTextTruncated: Bool) -> Workbook.Sheet? {
        let bytes = Array(text.utf8)
        let delimiter: UInt8
        switch separator {
        case .comma: delimiter = isSemicolonSeparated(bytes) ? semicolon : comma
        case .tab: delimiter = tab
        }

        var scanner = FieldScanner(bytes, delimiters: [delimiter])
        var sheet = Workbook.Sheet(name: "", isTruncated: isTextTruncated)
        var row: [String] = []
        var column = 0
        var recordNumber = 1
        var recordStart = 0

        while let ending = scanner.next() {
            let cell = scanner.content.isEmpty
                ? ""
                : WorkbookReader.cellLine(String(decoding: scanner.content, as: UTF8.self))

            // The first content past the row cap settles it: nothing after it
            // is shown.
            if !cell.isEmpty, sheet.rows.count == WorkbookReader.maximumRows {
                sheet.isTruncated = true
                break
            }

            if ending == .text {
                if isTextTruncated {
                    // Half a record must not pass for a whole one. When it is
                    // most of the text, one huge field or a stray quote, the
                    // table would leave out most of what the source shows.
                    guard recordStart > bytes.count / 2 else { return nil }
                    break
                }
                if scanner.isQuoteOpen { return nil }
            }

            // Only content that is actually left out counts as truncation.
            if !cell.isEmpty {
                if column < WorkbookReader.maximumColumns {
                    row.append(contentsOf: repeatElement("", count: column - row.count))
                    row.append(cell)
                } else {
                    sheet.isColumnTruncated = true
                }
            }
            column += 1
            if case .delimiter = ending { continue }

            if sheet.rows.count < WorkbookReader.maximumRows {
                sheet.rows.append(row)
                sheet.rowNumbers.append(recordNumber)
            }
            row = []
            column = 0
            recordNumber += 1
            recordStart = scanner.position
        }

        sheet.squareOff()
        guard let first = sheet.rows.first, first.count > 1 else { return nil }
        sheet.hasHeader = readsAsHeader(first)
        return sheet
    }

    /// Whether the first record names the columns. Nothing in the file says so,
    /// and drawing a record as a heading hides that it is data.
    ///
    /// The rule: every cell that holds anything holds a letter, and no two are
    /// the same. Numbers, dates, and amounts hold none. A blank cell is allowed
    /// because the column of row numbers often has no name. A record of
    /// nothing but blanks names no column.
    private static func readsAsHeader(_ record: [String]) -> Bool {
        let names = record.filter { !$0.isEmpty }
        return !names.isEmpty
            && names.allSatisfy { $0.contains(where: \.isLetter) } && Set(names).count == names.count
    }

    /// Spreadsheets in locales with a decimal comma separate the fields of a
    /// `.csv` with semicolons.
    ///
    /// The rule: of the first records that hold either separator outside
    /// quotes, every one holds a semicolon. The exception is a comma file whose
    /// text happens to hold semicolons throughout: there the commas are as many
    /// in every record and the semicolons are not.
    private static func isSemicolonSeparated(_ bytes: [UInt8]) -> Bool {
        var scanner = FieldScanner(bytes, delimiters: [comma, semicolon])
        var commaCounts: [Int] = []
        var semicolonCounts: [Int] = []
        var commas = 0
        var semicolons = 0

        while commaCounts.count < sampledRecords, let ending = scanner.next() {
            switch ending {
            case .delimiter(comma):
                commas += 1
            case .delimiter:
                semicolons += 1
            case .record, .text:
                if commas + semicolons > 0 {
                    commaCounts.append(commas)
                    semicolonCounts.append(semicolons)
                }
                commas = 0
                semicolons = 0
            }
        }

        guard let fewest = semicolonCounts.min(), fewest > 0 else { return false }
        return Set(semicolonCounts).count == 1 || Set(commaCounts).count > 1
    }

    // MARK: - Field scanner

    /// Walks the text once and yields one field at a time.
    ///
    /// Quoting follows RFC 4180: a field that opens with a quote runs to the
    /// matching one, holds separators and line breaks as text, and writes a
    /// quote as two. What the RFC leaves open is read as spreadsheets read it: a
    /// quote inside an unquoted field is a character, and text after a closing
    /// quote belongs to the field. Records end at CRLF, LF, or CR.
    ///
    /// Works on UTF-8 bytes: every byte that means something here is ASCII and
    /// never part of a longer character.
    private struct FieldScanner {
        /// What stands after a field.
        enum Ending: Equatable {
            case delimiter(UInt8)
            /// A line break.
            case record
            /// The end of the text, with no line break before it.
            case text
        }

        private static let quote = UInt8(ascii: "\"")
        private static let lineFeed = UInt8(ascii: "\n")
        private static let carriageReturn = UInt8(ascii: "\r")

        private let bytes: [UInt8]
        private let delimiters: [UInt8]
        /// A separator at the very end of the text still has a field after it.
        private var followsDelimiter = false

        private(set) var position = 0
        /// The field last read, without its quotes.
        private(set) var content: [UInt8] = []
        /// True when the text ended before the field's closing quote.
        private(set) var isQuoteOpen = false

        init(_ bytes: [UInt8], delimiters: [UInt8]) {
            self.bytes = bytes
            self.delimiters = delimiters
        }

        /// Reads the next field into `content`. Nil once the text is used up; a
        /// line break that ends the text does not open another record.
        mutating func next() -> Ending? {
            guard position < bytes.count || followsDelimiter else { return nil }
            followsDelimiter = false
            content.removeAll(keepingCapacity: true)
            readQuotedPart()

            while position < bytes.count {
                let byte = bytes[position]
                position += 1
                if delimiters.contains(byte) {
                    followsDelimiter = true
                    return .delimiter(byte)
                }
                if byte == Self.lineFeed { return .record }
                if byte == Self.carriageReturn {
                    if position < bytes.count, bytes[position] == Self.lineFeed { position += 1 }
                    return .record
                }
                content.append(byte)
            }
            return .text
        }

        private mutating func readQuotedPart() {
            isQuoteOpen = position < bytes.count && bytes[position] == Self.quote
            guard isQuoteOpen else { return }
            position += 1

            while position < bytes.count {
                let byte = bytes[position]
                position += 1
                if byte == Self.quote {
                    guard position < bytes.count, bytes[position] == Self.quote else {
                        isQuoteOpen = false
                        return
                    }
                    position += 1
                }
                content.append(byte)
            }
        }
    }
}
