import Foundation

/// One spreadsheet, read as text.
struct Workbook {
    struct Sheet {
        enum Visibility {
            case visible, hidden, veryHidden
        }

        /// Why a sheet the workbook lists has no rows to show.
        enum ReadFailure {
            case tooLarge, unreadable
            /// A tab that holds a chart instead of cells.
            case chart
            /// The workbook's budget ran out before this sheet.
            case budgetSpent
        }

        /// Why text cells show `WorkbookReader.missingTextPlaceholder`: what
        /// happened to the shared string table they refer to.
        enum MissingText {
            case tableTooLarge, tableOverCapacity, tableIncomplete
        }

        var name: String
        var visibility = Visibility.visible
        /// Rows of cells, already padded to a common width.
        var rows: [[String]] = []
        /// The sheet's own row number for each entry of `rows`. Rows the file
        /// does not record are not filled in.
        var rowNumbers: [Int] = []
        /// Whether the first row names the columns, and is drawn to say so.
        var hasHeader = true
        /// True when content past the last row read was left out.
        var isTruncated = false
        /// True when content past the last column read was left out.
        var isColumnTruncated = false
        var readFailure: ReadFailure?
        var missingText: MissingText?
        /// Sheets of the same workbook left unread by
        /// `WorkbookReader.maximumSheets`.
        var omittedSheetCount = 0

        var isEmpty: Bool { rows.isEmpty }

        /// Drops the empty rows at the end, which carry no information and only
        /// lengthen the table, and pads the others to one width. Each row ends
        /// at its last cell holding text, so the widest row is the used width;
        /// empty cells further right do not count.
        mutating func squareOff() {
            while let last = rows.last, last.isEmpty {
                rows.removeLast()
                rowNumbers.removeLast()
            }
            let width = rows.map(\.count).max() ?? 0
            rows = rows.map { $0 + Array(repeating: "", count: width - $0.count) }
        }
    }

    let sheets: [Sheet]

    /// The index of the first sheet the author left showing, or of the first
    /// sheet when all of them are hidden.
    var firstVisibleSheet: Int {
        sheets.firstIndex { $0.visibility == .visible } ?? 0
    }

    /// Sheets the file has beyond `WorkbookReader.maximumSheets`.
    var omittedSheetCount: Int { sheets.first?.omittedSheetCount ?? 0 }
}

/// Reads the sheets of an Office Open XML workbook.
///
/// This exists because a spreadsheet is the one document kind where the
/// system's single page image is nearly useless: a twenty-sheet workbook has
/// nineteen sheets that no picture of the first one will ever show.
///
/// Only five kinds of entry are ever read: the workbook, its relationships, and
/// the shared string table, style table, and worksheets that those name. All
/// draw on one `Budget`. Cells are turned into strings and nothing else — no
/// formula is evaluated, no reference is followed, and a cell's text is never
/// treated as markup.
enum WorkbookReader {
    /// Sheets read per workbook.
    static let maximumSheets = 64
    /// Rows kept per sheet. Beyond this the sheet is marked truncated.
    static let maximumRows = 400
    /// Columns kept per row.
    static let maximumColumns = 32
    /// Characters kept per cell.
    static let maximumCellLength = 240
    /// One character can carry any number of combining marks, so the character
    /// cap alone does not bound a cell.
    private static let maximumCellScalars = maximumCellLength * 4
    /// Entries in the shared string table.
    static let maximumSharedStrings = 200_000
    /// Entries kept of each table in the styles, about as many cell formats as a
    /// spreadsheet can have.
    private static let maximumStyles = 65_536
    /// Characters kept of a number format's code, far more than a real one has.
    private static let maximumFormatCodeLength = 256
    /// The last row a spreadsheet can have.
    private static let maximumRowNumber = 1_048_576

    /// Stands in for a text cell whose string was not read.
    static let missingTextPlaceholder = "（未读取）"
    /// Stands in for a formula with neither a cached result nor its own source.
    private static let formulaPlaceholder = "（公式）"

    /// What one workbook may cost in all. The caps on an entry and on a sheet
    /// alone would let a small file with many sheets ask for them many times.
    struct Budget {
        /// Bytes the entries may inflate to. An entry is inflated whole, to
        /// check that it is undamaged, though a sheet is rarely read to its end.
        var inflatedBytes = 512 * 1024 * 1024
        /// Bytes of XML read through.
        var scannedBytes = 64 * 1024 * 1024
        /// Bytes of cell text kept, each cell counted with `cellOverhead`.
        var textBytes = 32 * 1024 * 1024
    }
    /// What a cell costs besides its text, in memory and in the work of reading
    /// it. A full set of full sheets of short cells still fits the budget.
    private static let cellOverhead = 32

    static func read(at url: URL, budget: Budget = Budget()) -> Workbook? {
        guard let archive = ZipArchive(url: url) else { return nil }
        let package = Package(archive: archive, budget: budget)
        guard let manifest = try? package.read("xl/workbook.xml", parseManifest) else { return nil }

        let relationships = (try? package.read("xl/_rels/workbook.xml.rels") { scanner in
            parseRelationships(&scanner, ofSheets: manifest.sheets)
        }) ?? Relationships()
        let context = CellContext(
            sharedStrings: readSharedStrings(relationships.sharedStrings, from: package),
            formats: (try? package.read(relationships.styles, parseStyles)) ?? [],
            uses1904Dates: manifest.uses1904Dates
        )

        var sheets: [Workbook.Sheet] = []
        // Several sheets may name one entry; it is inflated and parsed once.
        var parsed: [String: Workbook.Sheet] = [:]
        for descriptor in manifest.sheets {
            var sheet = Workbook.Sheet(name: "", readFailure: .unreadable)
            if let entry = relationships.sheets[descriptor.relationshipID] {
                sheet = parsed[entry] ?? readSheet(entry, from: package, context: context)
                parsed[entry] = sheet
            }
            // Scans end early once the task is cancelled, so what they found is
            // not the whole of it.
            guard !Task.isCancelled else { return nil }

            sheet.name = descriptor.name
            sheet.visibility = descriptor.visibility
            sheet.omittedSheetCount = manifest.omittedSheetCount
            sheets.append(sheet)
        }

        guard !sheets.isEmpty else { return nil }
        return Workbook(sheets: sheets)
    }

    /// A sheet that cannot be read keeps its place and says why.
    private static func readSheet(
        _ entry: String,
        from package: Package,
        context: CellContext
    ) -> Workbook.Sheet {
        do {
            return try package.read(entry) { scanner in
                parseSheet(&scanner, context: context, textBudget: &package.budget.textBytes)
            }
        } catch Package.Refusal.tooLarge {
            return Workbook.Sheet(name: "", readFailure: .tooLarge)
        } catch Package.Refusal.budgetSpent {
            return Workbook.Sheet(name: "", readFailure: .budgetSpent)
        } catch {
            return Workbook.Sheet(name: "", readFailure: .unreadable)
        }
    }

    // MARK: - Package

    /// The entries of one workbook, read on one budget.
    private final class Package {
        enum Refusal: Error {
            case unreadable, tooLarge, budgetSpent
        }

        var budget: Budget
        private let archive: ZipArchive

        init(archive: ZipArchive, budget: Budget) {
            self.archive = archive
            self.budget = budget
        }

        func read<Content>(_ entry: String, _ parse: (inout XMLScanner) -> Content) throws -> Content {
            guard let size = archive.listedSize(of: entry) else {
                throw archive.isOversized(entry) ? Refusal.tooLarge : Refusal.unreadable
            }
            guard size <= budget.inflatedBytes, budget.scannedBytes > 0 else { throw Refusal.budgetSpent }
            budget.inflatedBytes -= size
            guard let data = archive.data(for: entry) else { throw Refusal.unreadable }

            var scanner = XMLScanner(data, maximumBytes: budget.scannedBytes)
            let content = parse(&scanner)
            budget.scannedBytes -= scanner.index
            return content
        }
    }

    // MARK: - workbook.xml

    private struct SheetDescriptor {
        let name: String
        let relationshipID: String
        let visibility: Workbook.Sheet.Visibility
    }

    private struct Manifest {
        var sheets: [SheetDescriptor] = []
        var omittedSheetCount = 0
        var uses1904Dates = false
    }

    private static func parseManifest(_ scanner: inout XMLScanner) -> Manifest {
        var manifest = Manifest()

        while let token = scanner.next() {
            guard case let .start(name, attributes, _) = token else { continue }
            if name == "workbookPr" {
                manifest.uses1904Dates = boolean(attributes["date1904"] ?? "") == true
            }
            guard name == "sheet" else { continue }
            // The relationship id is the prefixed `id` attribute, whatever
            // prefix the producer chose.
            guard let relationship = attributes.first(where: { $0.key.hasSuffix(":id") })?.value
                    ?? attributes["id"]
            else { continue }
            guard manifest.sheets.count < maximumSheets else {
                manifest.omittedSheetCount += 1
                continue
            }

            let visibility: Workbook.Sheet.Visibility
            switch attributes["state"] {
            case "hidden": visibility = .hidden
            case "veryHidden": visibility = .veryHidden
            default: visibility = .visible
            }
            manifest.sheets.append(SheetDescriptor(
                name: attributes["name"].map(storedText) ?? "Sheet \(manifest.sheets.count + 1)",
                relationshipID: relationship,
                visibility: visibility
            ))
        }
        return manifest
    }

    /// XML writes a boolean as a digit or as a word.
    private static func boolean(_ text: String) -> Bool? {
        switch text {
        case "1", "true": return true
        case "0", "false": return false
        default: return nil
        }
    }

    // MARK: - workbook.xml.rels

    /// The archive entries the workbook names. The two tables have the names
    /// nearly every producer gives them until a relationship says otherwise.
    private struct Relationships {
        /// By relationship id.
        var sheets: [String: String] = [:]
        var sharedStrings = "xl/sharedStrings.xml"
        var styles = "xl/styles.xml"
    }

    private static func parseRelationships(
        _ scanner: inout XMLScanner,
        ofSheets sheets: [SheetDescriptor]
    ) -> Relationships {
        let sheetIDs = Set(sheets.map(\.relationshipID))
        var relationships = Relationships()

        while let token = scanner.next() {
            guard case let .start(name, attributes, _) = token, name == "Relationship",
                  let target = attributes["Target"], attributes["TargetMode"] != "External"
            else { continue }

            // The type is a URL whose beginning differs between the two editions
            // of the format.
            let type = attributes["Type"] ?? ""
            if type.hasSuffix("/sharedStrings") {
                relationships.sharedStrings = entryName(forTarget: target)
            } else if type.hasSuffix("/styles") {
                relationships.styles = entryName(forTarget: target)
            } else if let id = attributes["Id"], sheetIDs.contains(id) {
                relationships.sheets[id] = entryName(forTarget: target)
            }
        }
        return relationships
    }

    /// Relationship targets are relative to the xl/ directory, and the leading
    /// slash form is absolute within the package. Neither is resolved as a
    /// filesystem path; it only selects an archive entry.
    private static func entryName(forTarget target: String) -> String {
        var path: [Substring] = target.hasPrefix("/") ? [] : ["xl"]
        for part in target.split(separator: "/") {
            switch part {
            case ".": break
            case "..": _ = path.popLast()
            default: path.append(part)
            }
        }
        return path.joined(separator: "/")
    }

    // MARK: - sharedStrings.xml

    private struct SharedStrings {
        var strings: [String] = []
        /// What to report when a cell asks for a string that is not here.
        var gap = Workbook.Sheet.MissingText.tableIncomplete
    }

    private static func readSharedStrings(_ entry: String, from package: Package) -> SharedStrings {
        do {
            let strings = try package.read(entry, parseSharedStrings)
            return SharedStrings(
                strings: strings,
                gap: strings.count == maximumSharedStrings ? .tableOverCapacity : .tableIncomplete
            )
        } catch Package.Refusal.tooLarge {
            return SharedStrings(gap: .tableTooLarge)
        } catch {
            return SharedStrings(gap: .tableIncomplete)
        }
    }

    /// Each `<si>` is one string, but rich text splits it across several `<t>`
    /// runs, so the runs inside an item are joined. Phonetic runs (`<rPh>`) are
    /// reading aids printed above the text, not part of it.
    private static func parseSharedStrings(_ scanner: inout XMLScanner) -> [String] {
        var strings: [String] = []
        var current = ""
        var insideItem = false
        var insideText = false
        var insidePhonetic = false

        while strings.count < maximumSharedStrings, let token = scanner.next() {
            switch token {
            case let .start(name, _, isSelfClosing):
                switch name {
                case "si":
                    // A self-closing item still holds its index.
                    if isSelfClosing { strings.append("") }
                    insideItem = !isSelfClosing
                    current = ""
                case "rPh":
                    insidePhonetic = !isSelfClosing
                case "t":
                    insideText = insideItem && !insidePhonetic && !isSelfClosing
                default:
                    break
                }
            case let .end(name):
                switch name {
                case "t":
                    insideText = false
                case "rPh":
                    insidePhonetic = false
                case "si" where insideItem:
                    strings.append(storedText(current))
                    insideItem = false
                default:
                    break
                }
            case let .text(value):
                if insideText { current += value }
            }
        }
        return strings
    }

    // MARK: - worksheet

    /// One `<c>` element, as gathered from the scanner.
    private struct Cell {
        var column = 0
        var type = ""
        var style = 0
        /// The `<v>` text, and whether the element was there at all.
        var value = ""
        var hasValue = false
        var inlineText = ""
        /// The `<f>` text; nil when the cell holds no formula.
        var formula: String?
    }

    private enum CellPart {
        case value, inlineText, formula
    }

    /// What a cell's text depends on besides the cell itself.
    private struct CellContext {
        let sharedStrings: SharedStrings
        /// The number format of each cell style, indexed by a cell's `s`.
        let formats: [NumberFormat]
        let uses1904Dates: Bool
    }

    private static func parseSheet(
        _ scanner: inout XMLScanner,
        context: CellContext,
        textBudget: inout Int
    ) -> Workbook.Sheet {
        var sheet = Workbook.Sheet(name: "")
        var hasTable = false
        var isChart = false
        var currentRow: [String] = []
        var rowNumber = 0
        var nextColumn = 0
        var cell = Cell()
        var collecting: CellPart?
        var insidePhonetic = false

        func finishCell() {
            // One cell past the last column is enough to know there are some.
            if cell.column >= maximumColumns, sheet.isColumnTruncated { return }
            let resolved = resolve(cell, context: context)
            let text = resolved ?? missingTextPlaceholder
            guard !text.isEmpty else { return }
            // Only content that is actually left out counts as truncation.
            guard sheet.rows.count < maximumRows else {
                sheet.isTruncated = true
                return
            }
            guard cell.column < maximumColumns else {
                sheet.isColumnTruncated = true
                return
            }
            let cost = text.utf8.count + cellOverhead
            guard cost <= textBudget else {
                sheet.isTruncated = true
                return
            }
            textBudget -= cost
            if resolved == nil { sheet.missingText = context.sharedStrings.gap }
            if currentRow.count <= cell.column {
                currentRow.append(contentsOf: repeatElement("", count: cell.column - currentRow.count + 1))
            }
            currentRow[cell.column] = text
        }

        func finishRow() {
            guard sheet.rows.count < maximumRows else { return }
            sheet.rows.append(currentRow)
            sheet.rowNumbers.append(rowNumber)
        }

        // Stops at the first content that is left out: nothing after it is shown.
        while !sheet.isTruncated, let token = scanner.next() {
            switch token {
            case let .start(name, attributes, isSelfClosing):
                switch name {
                case "sheetData":
                    hasTable = true
                case "chartsheet":
                    isChart = true
                case "row":
                    currentRow = []
                    nextColumn = 0
                    // Rows the file leaves out stay left out, so the file's own
                    // number is what keeps the labels right.
                    if let number = attributes["r"].flatMap(Int.init),
                       (1...maximumRowNumber).contains(number) {
                        rowNumber = number
                    } else {
                        rowNumber += 1
                    }
                    if isSelfClosing { finishRow() }
                case "c":
                    cell = Cell(
                        column: column(fromReference: attributes["r"] ?? "", fallback: nextColumn),
                        type: attributes["t"] ?? "",
                        style: attributes["s"].flatMap(Int.init) ?? 0
                    )
                    nextColumn = cell.column + 1
                    collecting = nil
                    insidePhonetic = false
                    if isSelfClosing { finishCell() }
                case "v":
                    cell.hasValue = true
                    collecting = isSelfClosing ? nil : .value
                case "f":
                    cell.formula = ""
                    collecting = isSelfClosing ? nil : .formula
                case "rPh":
                    insidePhonetic = !isSelfClosing
                case "t":
                    collecting = isSelfClosing || insidePhonetic ? nil : .inlineText
                default:
                    break
                }
            case let .end(name):
                switch name {
                case "v", "f", "t":
                    collecting = nil
                case "rPh":
                    insidePhonetic = false
                case "c":
                    finishCell()
                case "row":
                    finishRow()
                default:
                    break
                }
            case let .text(value):
                switch collecting {
                case .value: cell.value += value
                case .inlineText: cell.inlineText += value
                case .formula: cell.formula? += value
                case nil: break
                }
            }
        }

        // A row the scan ended in is left out whole.
        if scanner.isCutShort { sheet.isTruncated = true }
        // Only a table without cells is an empty sheet.
        if !hasTable, sheet.rows.isEmpty, !sheet.isTruncated { sheet.readFailure = isChart ? .chart : .unreadable }
        sheet.squareOff()
        return sheet
    }

    /// What one cell shows, or nil when it names a shared string that was not
    /// read. A formula is never evaluated: without a cached result it shows its
    /// own source.
    private static func resolve(_ cell: Cell, context: CellContext) -> String? {
        if !cell.inlineText.isEmpty { return storedText(cell.inlineText) }

        if cell.value.isEmpty {
            // An empty cached result is a real one only for a text formula.
            guard let formula = cell.formula, !(cell.hasValue && cell.type == "str") else { return "" }
            return formula.isEmpty ? formulaPlaceholder : cellLine("=" + formula)
        }

        switch cell.type {
        case "s":
            let strings = context.sharedStrings.strings
            guard let index = Int(cell.value), strings.indices.contains(index) else { return nil }
            return strings[index]
        case "b":
            return boolean(cell.value).map { $0 ? "TRUE" : "FALSE" } ?? cellLine(cell.value)
        case "", "n":
            return numberText(
                cell.value,
                format: context.formats.indices.contains(cell.style) ? context.formats[cell.style] : .general,
                uses1904Dates: context.uses1904Dates
            )
        default:
            return storedText(cell.value)
        }
    }

    /// "AB12" names column 27. A reference that is missing or unreadable falls
    /// back to the next free slot in the row.
    private static func column(fromReference reference: String, fallback: Int) -> Int {
        var value = 0
        var sawLetter = false
        for character in reference.uppercased() {
            guard let ascii = character.asciiValue else { break }
            guard ascii >= 65, ascii <= 90 else { break }
            value = value * 26 + Int(ascii - 64)
            sawLetter = true
            // Three letters reach column 18,278, far past the column cap.
            if value > 1 << 20 { return fallback }
        }
        return sawLetter ? value - 1 : fallback
    }

    // MARK: - Cell text

    /// Text as the file stores it, turned into what a cell shows.
    private static func storedText(_ raw: String) -> String {
        cellLine(decodingEscapes(raw))
    }

    /// One cell of any table read from a file, as a single line: tabs and line
    /// breaks become spaces, and the length is capped.
    static func cellLine(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        var count = 0
        var isCut = false
        var previous: Unicode.Scalar?
        for scalar in text.unicodeScalars {
            // A carriage return and the line feed after it are one line break.
            let endsLineBreak = scalar == "\n" && previous == "\r"
            previous = scalar
            if endsLineBreak { continue }
            guard count < maximumCellScalars else {
                isCut = true
                break
            }
            count += 1
            switch scalar.value {
            case 0x09...0x0D, 0x85, 0x2028, 0x2029: scalars.append(" ")
            default: scalars.append(scalar)
            }
        }

        let line = String(scalars).trimmingCharacters(in: .whitespaces)
        // Counting characters is slow, and there are never more than scalars.
        guard isCut || (count > maximumCellLength && line.count > maximumCellLength) else { return line }
        return String(line.prefix(maximumCellLength)) + "…"
    }

    /// OOXML writes a character that XML cannot carry as `_xHHHH_`, one UTF-16
    /// code unit each, and protects a literal underscore as `_x005F_`.
    private static func decodingEscapes(_ text: String) -> String {
        guard text.contains("_x") else { return text }

        let units = Array(text.utf16)
        let underscore = UInt16(UInt8(ascii: "_"))
        let marker = UInt16(UInt8(ascii: "x"))
        var decoded: [UInt16] = []
        decoded.reserveCapacity(units.count)
        var index = 0
        while index < units.count {
            if index + 6 < units.count,
               units[index] == underscore,
               units[index + 1] == marker,
               units[index + 6] == underscore {
                let digits = String(decoding: units[(index + 2)..<(index + 6)], as: UTF16.self)
                if digits.allSatisfy(\.isHexDigit), let unit = UInt16(digits, radix: 16) {
                    decoded.append(unit)
                    index += 7
                    continue
                }
            }
            decoded.append(units[index])
            index += 1
        }
        return String(decoding: decoded, as: UTF16.self)
    }

    // MARK: - styles.xml and number formats

    private enum NumberFormat {
        case general, date, time, dateTime
        /// Hours that keep counting past a day.
        case elapsed
        case percent(decimals: Int)
        /// Built-ins whose meaning depends on the edition's language: a date in
        /// some and a time in others, so the value decides.
        case localized
    }

    /// The number format of each cell style, in the order cells refer to them.
    private static func parseStyles(_ scanner: inout XMLScanner) -> [NumberFormat] {
        var codes: [Int: String] = [:]
        var styles: [Int] = []
        // `<numFmt>` and `<xf>` also occur in other tables, so each is taken
        // only from its own.
        var table = ""

        while styles.count < maximumStyles, let token = scanner.next() {
            switch token {
            case let .start(name, attributes, isSelfClosing):
                switch name {
                case "numFmts", "cellXfs":
                    if !isSelfClosing { table = name }
                case "numFmt" where table == "numFmts" && codes.count < maximumStyles:
                    if let id = attributes["numFmtId"].flatMap(Int.init) {
                        codes[id] = attributes["formatCode"].map { String($0.prefix(maximumFormatCodeLength)) }
                    }
                case "xf" where table == "cellXfs":
                    styles.append(attributes["numFmtId"].flatMap(Int.init) ?? 0)
                default:
                    break
                }
            case let .end(name):
                if name == table { table = "" }
            case .text:
                break
            }
        }

        let custom = codes.mapValues(format(forCode:))
        return styles.map { custom[$0] ?? builtInFormat($0) }
    }

    private static func builtInFormat(_ id: Int) -> NumberFormat {
        switch id {
        case 9: return .percent(decimals: 0)
        case 10: return .percent(decimals: 2)
        case 14...17: return .date
        case 18...21, 45, 47: return .time
        case 22: return .dateTime
        case 27...36, 50...58: return .localized
        case 46: return .elapsed
        default: return .general
        }
    }

    /// Classifies a format code by the placeholders in its first section. Quoted
    /// text, escaped characters, and bracketed colours, conditions, or locales
    /// are not placeholders.
    private static func format(forCode code: String) -> NumberFormat {
        var rest = Substring(code.lowercased())
        var hasDate = false
        var hasClock = false
        var hasMonthOrMinute = false
        var isElapsed = false
        var isPercent = false
        var isPastPoint = false
        var decimals = 0

        scan: while let character = rest.popFirst() {
            switch character {
            case "\"":
                rest = rest.drop { $0 != "\"" }.dropFirst()
            case "\\", "_", "*":
                rest = rest.dropFirst()
            case "[":
                let content = rest.prefix { $0 != "]" }
                if let unit = content.first, "hms".contains(unit), content.allSatisfy({ $0 == unit }) {
                    isElapsed = true
                }
                rest = rest.dropFirst(content.count + 1)
            case ";":
                break scan
            case "y", "d", "b":
                hasDate = true
            case "e":
                // "E+00" is scientific notation; a lone "e" is an era year.
                if rest.first != "+", rest.first != "-" { hasDate = true }
            case "g":
                if rest.hasPrefix("eneral") { return .general }
            case "h", "s":
                hasClock = true
            case "m":
                hasMonthOrMinute = true
            case "%":
                isPercent = true
            case ".":
                isPastPoint = true
            case "0", "#", "?":
                if isPastPoint, !isPercent { decimals += 1 }
            default:
                break
            }
        }

        if isPercent { return .percent(decimals: min(decimals, 10)) }
        if isElapsed { return .elapsed }
        // "m" is a month unless it sits beside hours or seconds.
        if hasDate || (hasMonthOrMinute && !hasClock) { return hasClock ? .dateTime : .date }
        return hasClock ? .time : .general
    }

    /// A stored number as its style shows it. One that cannot be shown that way,
    /// such as a date outside the calendar, is shown as a plain number.
    private static func numberText(
        _ value: String,
        format: NumberFormat,
        uses1904Dates: Bool
    ) -> String {
        guard let number = Double(value), number.isFinite else { return cellLine(value) }

        switch format {
        case .general:
            break
        case let .percent(decimals):
            if let text = percentText(number, decimals: decimals) { return text }
        case .date, .time, .dateTime, .elapsed, .localized:
            if let text = calendarText(number, format: format, uses1904Dates: uses1904Dates) {
                return text
            }
        }

        // An integer keeps every digit written. Anything else is rounded to the
        // 15 significant digits a spreadsheet keeps, which hides binary noise
        // such as 0.30000000000000004.
        let digits = value.hasPrefix("-") ? value.dropFirst() : value[...]
        if digits.allSatisfy(\.isNumber) { return cellLine(value) }
        return String(format: "%.15g", number)
    }

    /// Nil when the percentage has more digits than a spreadsheet keeps, which
    /// would be spelled out as zeros that mean nothing.
    private static func percentText(_ number: Double, decimals: Int) -> String? {
        let percent = number * 100
        guard abs(percent) < 1e15 else { return nil }
        // Rounds as a spreadsheet does: on the 15-digit decimal value, with
        // halves going away from zero.
        let decimal = Double(String(format: "%.15g", percent)) ?? percent
        let scale = pow(10, Double(decimals))
        return String(format: "%.*f%%", Int32(decimals), (decimal * scale).rounded() / scale)
    }

    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        if let utc = TimeZone(secondsFromGMT: 0) { calendar.timeZone = utc }
        return calendar
    }()

    /// A serial number as a date, a time of day, or both. Nil when it is not a
    /// moment the calendar can show.
    private static func calendarText(
        _ serial: Double,
        format: NumberFormat,
        uses1904Dates: Bool
    ) -> String? {
        // The serial of 31 December 9999 in each date system.
        let lastDay = uses1904Dates ? 2_957_003 : 2_958_465
        guard serial >= 0, serial < Double(lastDay + 1) else { return nil }

        let total = Int((serial * 86_400).rounded())
        let (day, second) = total.quotientAndRemainder(dividingBy: 86_400)
        var clock = String(format: "%02ld:%02ld", second / 3_600, second / 60 % 60)
        if second % 60 != 0 { clock += String(format: ":%02ld", second % 60) }

        switch format {
        case .elapsed:
            return String(format: "%ld:%02ld:%02ld", total / 3_600, total / 60 % 60, total % 60)
        case .time:
            return clock
        case .localized where serial < 1:
            return clock
        case .date:
            return dayText(day, uses1904Dates: uses1904Dates)
        case .localized where second == 0:
            return dayText(day, uses1904Dates: uses1904Dates)
        default:
            return dayText(day, uses1904Dates: uses1904Dates).map { $0 + " " + clock }
        }
    }

    /// A serial day as `yyyy-MM-dd`. The 1900 system counts a 29 February 1900
    /// that never happened, so the days before it are numbered one behind the
    /// rest, and its day 0 is "0 January".
    private static func dayText(_ day: Int, uses1904Dates: Bool) -> String? {
        if !uses1904Dates {
            if day == 0 { return "1900-01-00" }
            if day == 60 { return "1900-02-29" }
        }
        let epoch = uses1904Dates
            ? DateComponents(year: 1904, month: 1, day: 1)
            : DateComponents(year: 1899, month: 12, day: day < 60 ? 31 : 30)
        guard let start = utcCalendar.date(from: epoch),
              let date = utcCalendar.date(byAdding: .day, value: day, to: start)
        else { return nil }

        let parts = utcCalendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let dayOfMonth = parts.day else {
            return nil
        }
        return String(format: "%04ld-%02ld-%02ld", year, month, dayOfMonth)
    }
}
