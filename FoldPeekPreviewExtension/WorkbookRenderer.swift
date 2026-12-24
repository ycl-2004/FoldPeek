import AppKit

/// Sets one worksheet, or the records of a text file, as a ruled table on the
/// paper surface.
///
/// The layout is the same one `MarkdownRenderer` uses for its tables: columns
/// placed by `TableLayout`, and the `.markdownTable` / `.markdownTableRow`
/// attributes that `CodeTextView` reads to band the header and rule each row.
/// Reusing those attributes is deliberate — a spreadsheet and a Markdown table
/// are the same thing on the page, and they should not be drawn by two sets of
/// rules.
///
/// Cell text arrives as characters and is set as characters. Nothing here reads
/// a cell as markup, a formula, or a reference.
enum WorkbookRenderer {
    /// Stacks several notes inside one paragraph, without paragraph spacing.
    private static let lineSeparator = "\u{2028}"

    static func render(_ sheet: Workbook.Sheet) -> NSAttributedString {
        let output = NSMutableAttributedString()

        // What changes how the whole sheet should be read goes above it.
        let above = headerNotes(for: sheet)
        if !above.isEmpty {
            output.append(note(above.joined(separator: lineSeparator) + "\n"))
        }

        if !sheet.isEmpty {
            output.append(table(for: sheet))
        } else if sheet.readFailure == nil, !sheet.isTruncated, !sheet.isColumnTruncated {
            output.append(NSAttributedString(
                string: "此工作表为空。",
                attributes: [
                    .font: PaperTheme.serif(12),
                    .foregroundColor: PaperTheme.inkSoft
                ]
            ))
        }

        let below = truncationNotes(for: sheet)
        if !below.isEmpty {
            output.append(note("\n" + below.joined(separator: lineSeparator)))
        }
        return output
    }

    /// One paragraph per row: the sheet's own row number, then the cells, each
    /// behind a tab. Row 0 is the header, so a sheet without one starts at 1.
    private static func table(for sheet: Workbook.Sheet) -> NSAttributedString {
        let gutterFont = PaperTheme.mono(9)
        let digits = String(sheet.rowNumbers.max() ?? 0).count
        let columnCount = sheet.rows.map(\.count).max() ?? 0
        var widths = [CGFloat](repeating: 0, count: columnCount + 1)
        widths[0] = TableLayout.width(of: String(repeating: "0", count: digits), font: gutterFont)

        let table = NSMutableAttributedString()
        var header = TableLayout.CellFitter(font: PaperTheme.mono(10, weight: .semibold))
        var body = TableLayout.CellFitter(font: PaperTheme.mono(10))
        let firstRow = sheet.hasHeader ? 0 : 1
        for (offset, (number, row)) in zip(sheet.rowNumbers, sheet.rows).enumerated() {
            let rowIndex = firstRow + offset
            let isHeader = rowIndex == 0
            var cells = ""
            for (column, cell) in row.enumerated() {
                let drawn = isHeader ? header.fit(cell) : body.fit(cell)
                widths[column + 1] = max(widths[column + 1], drawn.width)
                cells += "\t" + drawn.text
            }

            let rowStart = table.length
            let label = String(number)
            table.append(NSAttributedString(
                string: String(repeating: " ", count: digits - label.count) + label,
                attributes: [
                    .font: gutterFont,
                    .foregroundColor: PaperTheme.Syntax.gutterText
                ]
            ))
            table.append(NSAttributedString(
                string: cells,
                attributes: [
                    .font: isHeader ? header.font : body.font,
                    .foregroundColor: isHeader ? PaperTheme.ink : PaperTheme.inkSoft
                ]
            ))
            table.addAttribute(
                .markdownTableRow,
                value: NSNumber(value: rowIndex),
                range: NSRange(location: rowStart, length: table.length - rowStart)
            )
            table.append(NSAttributedString(
                string: "\n",
                attributes: [.font: body.font]
            ))
        }

        table.addAttribute(
            .paragraphStyle,
            value: TableLayout.paragraphStyle(columnWidths: widths),
            range: NSRange(location: 0, length: table.length)
        )
        // The line break after the last row stays outside: where the text ends
        // with it, another line begins, and the panel would reach around that.
        table.addAttribute(
            .markdownTable,
            value: TableLayout.width(columnWidths: widths),
            range: NSRange(location: 0, length: table.length - 1)
        )
        return table
    }

    private static func headerNotes(for sheet: Workbook.Sheet) -> [String] {
        let entryLimit = ByteCountFormatter.string(
            fromByteCount: Int64(ZipArchive.maximumEntryBytes),
            countStyle: .memory
        )
        var notes: [String] = []

        switch sheet.visibility {
        case .visible: break
        case .hidden: notes.append("此工作表在原文件中是隐藏的。")
        case .veryHidden: notes.append("此工作表在原文件中是深度隐藏的。")
        }

        if sheet.omittedSheetCount > 0 {
            notes.append(
                "工作簿超过 \(WorkbookReader.maximumSheets) 张工作表，另有 \(sheet.omittedSheetCount) 张未读取。"
            )
        }

        switch sheet.readFailure {
        case .tooLarge: notes.append("此工作表过大（解压后超过 \(entryLimit)），未读取。")
        case .unreadable: notes.append("无法读取此工作表。")
        case .chart: notes.append("此工作表只有图表，没有单元格可显示。")
        case .budgetSpent: notes.append("工作簿内容过多，已达读取上限，此工作表未读取。")
        case nil: break
        }

        if let missingText = sheet.missingText {
            let cause: String
            switch missingText {
            case .tableTooLarge: cause = "共享字符串表过大（解压后超过 \(entryLimit)）"
            case .tableOverCapacity: cause = "共享字符串超过 \(WorkbookReader.maximumSharedStrings) 条"
            case .tableIncomplete: cause = "共享字符串表缺失或不完整"
            }
            notes.append("\(cause)，部分文字单元格显示为\(WorkbookReader.missingTextPlaceholder)。")
        }
        return notes
    }

    private static func truncationNotes(for sheet: Workbook.Sheet) -> [String] {
        var notes: [String] = []
        if sheet.isTruncated {
            let extent = sheet.rowNumbers.last.map { "第 \($0) 行之后的内容未显示" } ?? "部分内容未显示"
            // A long text file can run out of its byte limit before its rows.
            let limit = sheet.rows.count < WorkbookReader.maximumRows
                ? "内容超出读取上限"
                : "行数超出上限（\(WorkbookReader.maximumRows) 行）"
            notes.append("\(limit)，\(extent)。")
        }
        if sheet.isColumnTruncated {
            notes.append("列数超出上限，仅显示前 \(WorkbookReader.maximumColumns) 列。")
        }
        return notes
    }

    private static func note(_ text: String) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 12
        style.paragraphSpacing = 10
        style.firstLineHeadIndent = TableLayout.inset
        style.headIndent = TableLayout.inset
        return NSAttributedString(
            string: text,
            attributes: [
                .font: PaperTheme.mono(9),
                .foregroundColor: PaperTheme.inkSoft,
                .paragraphStyle: style
            ]
        )
    }
}
