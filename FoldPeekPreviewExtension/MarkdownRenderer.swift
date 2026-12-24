import AppKit

/// Renders a Markdown subset as styled text on the paper surface.
///
/// This is a scanner, not a document parser. It walks lines, recognises block
/// shapes, and applies the project's own typography. It never produces HTML,
/// never loads an image or a remote resource, and never attaches a `.link`
/// attribute — a link is shown as its coloured label and nothing more.
///
/// Every search is either a single pass or answered from an index built in one,
/// so the cost of a file follows its size, however its markers are arranged.
///
/// Colour follows the brand's roles rather than decoration: denim carries
/// structure and anything technical, wine carries identity and judgement, and
/// body text stays ink.
enum MarkdownRenderer {
    /// Beyond this the file is shown as plain source instead. Layout of a
    /// heavily attributed string is the cost being bounded.
    static let maximumRenderCharacters = 200_000

    /// A table past any of these limits is shown as its source lines. Every row
    /// gets as many cells as the widest one, so its cost grows with rows times
    /// columns rather than with the size of the file.
    private static let maximumTableColumns = 32
    private static let maximumTableRows = 400
    /// Counted across the whole document.
    private static let maximumTableCells = 4_000
    /// A three-character line draws a rule of a few hundred characters, so
    /// past this many the rules are drawn short.
    private static let maximumFullWidthRules = 200
    /// Quote markers nested deeper than this are shown as text.
    private static let maximumQuoteDepth = 6
    /// Lists nested deeper than this stay at the last level, so an item is
    /// never pushed past the edge of the page.
    private static let maximumListDepth = 8

    private static let quoteIndent: CGFloat = 18
    /// Where the text of a list item starts, and what the item holds is set in
    /// by. A marker that needs more room pushes only its own text along.
    private static let listIndent: CGFloat = 18
    /// The room above a paragraph or a table inside a list item. It is further
    /// from the text of its item than the next item is.
    private static let listBlockSpacing: CGFloat = 8

    /// A block set in by this many columns is code.
    private static let codeColumns = 4
    /// A line set in by this many columns more than a list marker belongs to
    /// the item. CommonMark asks for the full width of the marker, which is one
    /// more under `1. `, but two is what is often written.
    private static let nestingColumns = 2

    static func render(_ text: String) -> NSAttributedString? {
        guard !text.isEmpty, text.utf16.count <= maximumRenderCharacters else { return nil }

        // `\r\n` is a single Character, so a Windows file splits once per line.
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map(String.init)
        if lines[0].unicodeScalars.first == "\u{FEFF}" {
            lines[0].unicodeScalars.removeFirst()
        }

        let output = NSMutableAttributedString()
        var state = RenderState()
        let bodyStart = appendFrontMatter(lines, into: output)
        appendBlocks(Array(lines[bodyStart...]), state: &state, into: output)
        return output
    }

    /// What one block needs to know about the blocks around it.
    private struct RenderState {
        var quoteDepth = 0
        var listDepth = 0
        /// The drawn width of every list marker met so far.
        var markerWidths: [String: CGFloat] = [:]
        var tableCellsLeft = maximumTableCells
        var fullWidthRulesLeft = maximumFullWidthRules

        var textColor: NSColor { quoteDepth > 0 ? PaperTheme.inkSoft : PaperTheme.ink }
    }

    // MARK: - Type

    /// The faces inline markup switches between. Tables use a monospaced set.
    private struct FontSet {
        let regular: NSFont
        let bold: NSFont
        let italic: NSFont
        let boldItalic: NSFont
        let code: NSFont

        func face(bold isBold: Bool, italic isItalic: Bool) -> NSFont {
            if isBold { return isItalic ? boldItalic : bold }
            return isItalic ? italic : regular
        }
    }

    // Building a serif face costs far more than styling a short line with it,
    // so the prose faces are built once.
    private static let bodyFonts = proseFonts(12.5)
    private static let headingFonts = ([22, 17, 14.5, 13, 12.5, 12] as [CGFloat])
        .map { proseFonts($0, weight: .semibold) }

    /// The face of a code block.
    private static let codeFont = PaperTheme.mono(10.5)

    private static func proseFonts(_ size: CGFloat, weight: NSFont.Weight = .regular) -> FontSet {
        FontSet(
            regular: PaperTheme.serif(size, weight: weight),
            bold: PaperTheme.serif(size, weight: .semibold),
            italic: PaperTheme.serifItalic(size, weight: weight),
            boldItalic: PaperTheme.serifItalic(size, weight: .semibold),
            code: PaperTheme.mono(size - 1.5)
        )
    }

    private static func monoFonts(_ size: CGFloat, weight: NSFont.Weight = .regular) -> FontSet {
        FontSet(
            regular: PaperTheme.mono(size, weight: weight),
            bold: PaperTheme.mono(size, weight: .semibold),
            italic: PaperTheme.mono(size, weight: weight),
            boldItalic: PaperTheme.mono(size, weight: .semibold),
            code: PaperTheme.mono(size, weight: weight)
        )
    }

    // MARK: - Blocks

    /// `isUnderText` says that the first line follows the text of a paragraph
    /// without a blank line between them.
    private static func appendBlocks(
        _ lines: [String],
        from start: Int = 0,
        isUnderText: Bool = false,
        state: inout RenderState,
        into output: NSMutableAttributedString
    ) {
        var index = start
        var isUnderText = isUnderText
        var comments = CommentSearch(lines: lines)
        while index < lines.count {
            let line = lines[index]
            // A list is often set in under the line that introduces it. Only
            // apart from text does the blank space at its start make code.
            let isCode = !isUnderText && indentation(of: line) >= codeColumns
            isUnderText = false

            if isBlank(line) {
                index += 1
            } else if let fence = openingFence(line) {
                index = appendFencedCode(lines, from: index, fence: fence, into: output)
            } else if isCode {
                index = appendIndentedCode(lines, from: index, into: output)
            } else if isHorizontalRule(line) {
                output.append(rule(color: PaperTheme.hairline, state: &state))
                index += 1
            } else if let heading = headingLevel(line) {
                output.append(headingParagraph(text: heading.text, level: heading.level, state: &state))
                index += 1
            } else if state.quoteDepth < maximumQuoteDepth, quotedContent(line) != nil {
                index = appendQuote(lines, from: index, state: &state, into: output)
            } else if isPipeLine(line) {
                index = appendPipeLines(lines, from: index, state: &state, into: output)
            } else if listMarker(line) != nil {
                index = appendList(lines, from: index, state: &state, into: output)
            } else if startsTable(lines, at: index) {
                index = appendTable(lines, from: index, state: &state, into: output)
            } else {
                index = appendParagraph(lines, from: index, comments: &comments, state: &state, into: output)
                isUnderText = setextLevel(lines[index - 1]) == nil
            }
        }
    }

    /// YAML front matter is metadata, so it is set quietly and as written.
    /// Returns the index of the first line after it, or 0 when there is none.
    private static func appendFrontMatter(
        _ lines: [String],
        into output: NSMutableAttributedString
    ) -> Int {
        func trimmed(_ line: String) -> String { line.trimmingCharacters(in: .whitespaces) }

        // A blank second line means the opening `---` is a horizontal rule.
        guard lines.count > 2, lines[0].hasPrefix("---"), trimmed(lines[0]) == "---",
              !isBlank(lines[1]),
              let end = lines.dropFirst().firstIndex(where: { trimmed($0) == "---" || trimmed($0) == "..." }),
              end > 1
        else { return 0 }

        appendPanel(
            NSAttributedString(
                string: withoutTrailingBlankLines(lines[1..<end]).joined(separator: "\n"),
                attributes: [.font: PaperTheme.mono(10), .foregroundColor: PaperTheme.inkSoft]
            ),
            into: output
        )
        return end + 1
    }

    private static func headingLevel(_ line: String) -> (level: Int, text: String)? {
        guard indentation(of: line) < codeColumns else { return nil }
        let line = line.trimmingCharacters(in: .whitespaces)
        let level = line.prefix(6).prefix { $0 == "#" }.count
        guard level > 0, let rest = textAfterMarker(line.dropFirst(level)) else { return nil }

        // A closing run of `#` is markup too, once a blank sets it off.
        let text = rest.trimmingCharacters(in: .whitespaces)
        let body = text.dropLast(text.reversed().prefix { $0 == "#" }.count)
        guard body.last?.isWhitespace ?? true else { return (level, text) }
        return (level, body.trimmingCharacters(in: .whitespaces))
    }

    /// `===` or `---` under a paragraph turns it into a heading.
    private static func setextLevel(_ line: String) -> Int? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, trimmed.allSatisfy({ $0 == "=" }) { return 1 }
        if trimmed.count >= 2, trimmed.allSatisfy({ $0 == "-" }) { return 2 }
        return nil
    }

    private static func headingParagraph(
        text: String,
        level: Int,
        state: inout RenderState
    ) -> NSAttributedString {
        let fonts = headingFonts[min(level, headingFonts.count) - 1]
        let color = level <= 3 ? PaperTheme.ink : PaperTheme.inkSoft

        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = level == 1 ? 6 : 22
        style.paragraphSpacing = 5
        style.lineSpacing = 3

        let result = NSMutableAttributedString(
            attributedString: inline(text, fonts: fonts, color: color)
        )
        result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: result.length))
        result.append(newline)

        // The top level carries a wine rule — the document's identity mark.
        // The second carries a neutral hairline, which is structure.
        if level == 1 {
            result.append(rule(
                color: PaperTheme.wine.withAlphaComponent(0.55),
                spacingBefore: 1, spacingAfter: 16, state: &state
            ))
        } else if level == 2 {
            result.append(rule(color: PaperTheme.hairline, spacingBefore: 1, spacingAfter: 12, state: &state))
        }
        return result
    }

    private static func appendParagraph(
        _ lines: [String],
        from start: Int,
        comments: inout CommentSearch,
        state: inout RenderState,
        into output: NSMutableAttributedString
    ) -> Int {
        let isHTML = opensWithTag(lines[start])
        let commentEnd = comments.end(openedAt: start) ?? start
        // The first line always belongs to the paragraph, so no line is skipped.
        var index = max(commentEnd, start + 1)
        while index < lines.count {
            // Dashes right under a comment are a rule: there is no title above.
            if index > commentEnd, let level = setextLevel(lines[index]) {
                let text = joinedText(lines[start..<index])
                output.append(headingParagraph(text: text, level: level, state: &state))
                return index + 1
            }
            if isHTML, let end = comments.end(openedAt: index) {
                index = end
                continue
            }
            if interruptsParagraph(lines, at: index) { break }
            index += 1
        }

        let style = NSMutableParagraphStyle()
        if state.listDepth > 0 {
            applyListSpacing(to: style)
            style.paragraphSpacingBefore = listBlockSpacing
        } else {
            style.lineSpacing = 8
            style.paragraphSpacing = 13
        }

        let body = NSMutableAttributedString(
            attributedString: inline(
                joinedText(lines[start..<index]),
                fonts: bodyFonts,
                color: state.textColor
            )
        )
        body.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: body.length))
        output.append(body)
        output.append(newline)
        return index
    }

    private static func interruptsParagraph(_ lines: [String], at index: Int) -> Bool {
        startsBlock(lines[index]) || startsTable(lines, at: index)
    }

    /// Whether the line cannot be more text of the paragraph above it, as far as
    /// the line alone can tell. A blank line counts.
    private static func startsBlock(_ line: String) -> Bool {
        isBlank(line) || headingLevel(line) != nil || openingFence(line) != nil
            || quotedContent(line) != nil || isPipeLine(line) || isHorizontalRule(line)
            || opensComment(line) || listMarker(line)?.interruptsParagraph == true
    }

    /// Joins the source lines of one paragraph. A soft line break reads as a
    /// space, except between two CJK characters. Two trailing spaces or a
    /// trailing backslash keep the break, and so does every line of a paragraph
    /// that opens with an HTML tag.
    private static func joinedText(_ lines: ArraySlice<String>) -> String {
        let keepsEveryBreak = opensWithTag(lines.first ?? "")
        var text = ""
        var keepsBreak = false

        for index in lines.indices {
            var content = lines[index].trimmingCharacters(in: .whitespaces)
            if index > lines.startIndex {
                if keepsBreak || keepsEveryBreak {
                    // A line separator breaks the line inside one paragraph.
                    text.append("\u{2028}")
                } else if !(isCJK(text.last) && isCJK(content.first)) {
                    text.append(" ")
                }
            }

            keepsBreak = lines[index].hasSuffix("  ")
            let backslashes = content.reversed().prefix { $0 == "\\" }.count
            if backslashes % 2 == 1, index < lines.endIndex - 1 {
                content.removeLast()
                keepsBreak = true
            }
            text.append(content)
        }
        return text
    }

    /// The line with one `>` marker removed, or nil when it is not quoted.
    private static func quotedContent(_ line: String) -> String? {
        var rest = line.drop { $0.isWhitespace }
        guard rest.first == ">" else { return nil }
        rest = rest.dropFirst()
        if rest.first == " " { rest = rest.dropFirst() }
        return String(rest)
    }

    private static func appendQuote(
        _ lines: [String],
        from start: Int,
        state: inout RenderState,
        into output: NSMutableAttributedString
    ) -> Int {
        var index = start
        var content: [String] = []
        while index < lines.count, let quoted = quotedContent(lines[index]) {
            content.append(quoted)
            index += 1
        }

        // The quoted lines are Markdown in their own right, so they go through
        // the same block scanner and are then set in from the margin.
        let quote = NSMutableAttributedString()
        state.quoteDepth += 1
        appendBlocks(content, state: &state, into: quote)
        state.quoteDepth -= 1
        guard quote.length > 0 else { return index }

        setIn(quote, by: quoteIndent)
        adjustParagraphStyle(of: quote, at: 0) { $0.paragraphSpacingBefore += 6 }
        // The wine rule beside it is drawn by the text view; a character
        // stand-in would wrap with the text and break alignment. The last
        // newline stays unmarked, so a following quote gets a bar of its own.
        // The value is how far the bar itself is set in.
        quote.addAttribute(.markdownQuote, value: CGFloat(0), range: NSRange(location: 0, length: quote.length - 1))
        output.append(quote)
        return index
    }

    /// Moves a run of finished blocks in from the margin.
    private static func setIn(_ blocks: NSMutableAttributedString, by indent: CGFloat) {
        let whole = NSRange(location: 0, length: blocks.length)
        blocks.enumerateAttribute(.paragraphStyle, in: whole) { value, range, _ in
            let style = mutableCopy(of: value)
            style.firstLineHeadIndent += indent
            style.headIndent += indent
            style.tabStops = style.tabStops.map {
                NSTextTab(textAlignment: $0.alignment, location: $0.location + indent)
            }
            // A table moves in as a whole: its columns, and where it ends.
            if let width = blocks.attribute(.markdownTable, at: range.location, effectiveRange: nil) as? CGFloat {
                blocks.addAttribute(.markdownTable, value: width + indent, range: range)
            }
            blocks.addAttribute(.paragraphStyle, value: style, range: range)
        }
        blocks.enumerateAttribute(.markdownQuote, in: whole) { value, range, _ in
            guard let barIndent = value as? CGFloat else { return }
            blocks.addAttribute(.markdownQuote, value: barIndent + indent, range: range)
        }
    }

    // MARK: - Lists

    private static func appendList(
        _ lines: [String],
        from start: Int,
        state: inout RenderState,
        into output: NSMutableAttributedString
    ) -> Int {
        state.listDepth += 1
        defer { state.listDepth -= 1 }

        var index = start
        while let marker = listMarker(lines[index]) {
            let item = listItem(lines, from: index, marker: marker, nests: state.listDepth < maximumListDepth)
            appendListItem(marker, lines: item.lines, state: &state, into: output)
            index = item.end
            // Blank lines set the items of a list apart; they do not end it.
            guard let next = lines[index...].firstIndex(where: { !isBlank($0) }), listMarker(lines[next]) != nil
            else { break }
            if next > index { output.append(spacer(9)) }
            index = next
        }
        if state.listDepth == 1 { output.append(spacer(9)) }
        return index
    }

    /// The lines of the item that starts at `start`, without the marker and the
    /// blank space that sets them in, and the index of the first line after it.
    ///
    /// What is set in under the marker belongs to the item, and so does a line
    /// that goes on with its text from the margin. Without `nests`, every marker
    /// starts an item of the same list.
    private static func listItem(
        _ lines: [String],
        from start: Int,
        marker: ListMarker,
        nests: Bool
    ) -> (lines: [String], end: Int) {
        var content = [marker.content]
        var fence = openingFence(marker.content)
        /// Whether the last line is text that the next one may go on with.
        var endsInText = fence == nil && !isBlank(marker.content)
        /// How far the lines of the item are set in: under its text, or by less
        /// where they are written that way.
        var columns = marker.textColumn
        var end = start + 1

        for index in lines.indices[end...] {
            let line = lines[index]
            let isSetIn = indentation(of: line) >= marker.indentation + nestingColumns
            if let open = fence {
                // Code runs to its closing fence, wherever its lines start.
                if closes(open, line) { fence = nil }
            } else if isBlank(line) {
                // Part of the item only if more of it follows.
                endsInText = false
                continue
            } else if let next = listMarker(line) {
                // A number that cannot start a list there goes on with this one.
                guard nests, isSetIn, next.interruptsParagraph || next.indentation >= marker.textColumn
                else { break }
                columns = min(columns, next.indentation)
                fence = openingFence(next.content)
                endsInText = fence == nil && !isBlank(next.content)
            } else {
                let startsBlock = startsBlock(line)
                guard isSetIn || (endsInText && !startsBlock && !opensWithTag(line)) else { break }
                if isSetIn { columns = min(columns, indentation(of: line)) }
                fence = openingFence(line)
                endsInText = !startsBlock
            }
            content += lines[end...index].map { removingIndentation(from: $0, columns: columns) }
            end = index + 1
        }
        return (content, end)
    }

    private static func appendListItem(
        _ marker: ListMarker,
        lines: [String],
        state: inout RenderState,
        into output: NSMutableAttributedString
    ) {
        // The text may start on the line under the marker.
        let start = isBlank(lines[0]) && lines.count > 1 && !interruptsParagraph(lines, at: 1) ? 1 : 0
        var end = openingFence(lines[start]) == nil ? start + 1 : start
        while end < lines.count, !interruptsParagraph(lines, at: end) { end += 1 }
        var text = joinedText(lines[start..<end])

        // Denim marks structure, which is what a list marker is.
        let item = NSMutableAttributedString()
        func appendMarker(_ string: String, font: NSFont) {
            item.append(NSAttributedString(
                string: string,
                attributes: [.font: font, .foregroundColor: PaperTheme.denim]
            ))
        }
        if let label = marker.label { appendMarker("\(label) ", font: PaperTheme.mono(10.5)) }
        if let task = taskItem(text) {
            appendMarker("\(task.box)  ", font: bodyFonts.regular)
            text = task.text
        } else if marker.label == nil {
            appendMarker("•  ", font: bodyFonts.regular)
        }

        // The last space of the marker takes up what is missing to the column
        // of the text, so the lines of the item start under each other.
        let width = state.markerWidths[item.string] ?? item.size().width
        state.markerWidths[item.string] = width
        let textColumn = max(listIndent, width)
        item.addAttribute(.kern, value: textColumn - width, range: NSRange(location: item.length - 1, length: 1))

        let style = NSMutableParagraphStyle()
        applyListSpacing(to: style)
        style.headIndent = textColumn
        item.append(inline(text, fonts: bodyFonts, color: state.textColor))
        item.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: item.length))
        output.append(item)
        output.append(newline)

        // The rest is Markdown in its own right, set in under the text.
        let blocks = NSMutableAttributedString()
        appendBlocks(lines, from: end, isUnderText: true, state: &state, into: blocks)
        setIn(blocks, by: listIndent)
        output.append(blocks)
    }

    /// Text in a list is set a little closer than text on the page.
    private static func applyListSpacing(to style: NSMutableParagraphStyle) {
        style.lineSpacing = 7
        style.paragraphSpacing = 5
    }

    // MARK: - Code and lines as written

    private static func appendFencedCode(
        _ lines: [String],
        from start: Int,
        fence: Fence,
        into output: NSMutableAttributedString
    ) -> Int {
        let end = lines[(start + 1)...].firstIndex { closes(fence, $0) } ?? lines.count
        appendCode(
            // Code is set in along with its fence, which is not part of it.
            lines[(start + 1)..<end].map { removingIndentation(from: $0, columns: fence.indentation) },
            language: CodeLanguage(fenceInfo: fence.info),
            into: output
        )
        return min(end + 1, lines.count)
    }

    private static func appendIndentedCode(
        _ lines: [String],
        from start: Int,
        into output: NSMutableAttributedString
    ) -> Int {
        let end = lines[start...].firstIndex { !isBlank($0) && indentation(of: $0) < codeColumns } ?? lines.count
        appendCode(
            lines[start..<end].map { removingIndentation(from: $0, columns: codeColumns) },
            language: nil,
            into: output
        )
        return end
    }

    private static func appendCode(
        _ lines: [String],
        language: CodeLanguage?,
        into output: NSMutableAttributedString
    ) {
        let source = withoutTrailingBlankLines(lines[...]).joined(separator: "\n")
        let colored = CodeHighlighter.highlight(text: source, language: language, font: codeFont)
            ?? NSAttributedString(
                string: source,
                attributes: [.font: codeFont, .foregroundColor: PaperTheme.Syntax.plain]
            )
        appendPanel(colored, into: output)
    }

    /// A panel ends on its last line of text; blank lines after it would fall
    /// outside the panel and take its bottom spacing with them.
    private static func withoutTrailingBlankLines(_ lines: ArraySlice<String>) -> ArraySlice<String> {
        var lines = lines
        while let last = lines.last, isBlank(last) { lines.removeLast() }
        return lines
    }

    /// A block set on the solid panel that the text view draws behind it.
    private static func appendPanel(
        _ content: NSAttributedString,
        into output: NSMutableAttributedString
    ) {
        guard content.length > 0 else { return }
        let block = NSMutableAttributedString(attributedString: content)
        block.append(NSAttributedString(string: "\n", attributes: [.font: codeFont]))

        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = CodeTextView.codePanelInset
        style.headIndent = CodeTextView.codePanelInset
        style.setCodeTabStops(for: codeFont)
        style.lineSpacing = 3
        applyBlockStyle(style, to: block, spacingBefore: 16, spacingAfter: 20)
        // A background colour attribute paints per glyph run and leaves a
        // ragged edge. The last newline stays unmarked, so neighbouring panels
        // stay separate.
        block.addAttribute(.markdownCodeBlock, value: true, range: NSRange(location: 0, length: block.length - 1))
        output.append(block)
    }

    /// Lines shown exactly as written, in the monospaced face.
    private static func appendSourceLines(
        _ lines: ArraySlice<String>,
        color: NSColor,
        into output: NSMutableAttributedString
    ) {
        let font = PaperTheme.mono(10)
        let block = NSMutableAttributedString(
            string: lines.joined(separator: "\n") + "\n",
            attributes: [.font: font, .foregroundColor: color]
        )
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = 16
        style.headIndent = 16
        style.setCodeTabStops(for: font)
        style.lineSpacing = 3
        style.lineBreakMode = .byCharWrapping
        applyBlockStyle(style, to: block, spacingBefore: 0, spacingAfter: 13)
        output.append(block)
    }

    // MARK: - Tables

    /// Lines that open with `|` and start no table are kept as written, which is
    /// what keeps an ASCII diagram intact.
    private static func appendPipeLines(
        _ lines: [String],
        from start: Int,
        state: inout RenderState,
        into output: NSMutableAttributedString
    ) -> Int {
        if startsTable(lines, at: start) {
            return appendTable(lines, from: start, state: &state, into: output)
        }
        var index = start + 1
        while index < lines.count, isPipeLine(lines[index]), !startsTable(lines, at: index) {
            index += 1
        }
        appendSourceLines(lines[start..<index], color: state.textColor, into: output)
        return index
    }

    private static func isPipeLine(_ line: String) -> Bool {
        line.drop { $0.isWhitespace }.first == "|"
    }

    /// A table is a header with a delimiter row under it. A header that does not
    /// open with `|` could be any text, so it has to have as many cells as the
    /// row under it, and more than one.
    private static func startsTable(_ lines: [String], at index: Int) -> Bool {
        guard index + 1 < lines.count, isDelimiterRow(lines[index + 1]) else { return false }
        if isPipeLine(lines[index]) { return true }
        let columns = splitRow(lines[index]).count
        return columns > 1 && columns == splitRow(lines[index + 1]).count
    }

    private static func isTableRow(_ line: String) -> Bool {
        isPipeLine(line) || (line.contains("|") && !startsBlock(line))
    }

    private static func isDelimiterRow(_ line: String) -> Bool {
        line.contains("|") && line.contains("-") && line.allSatisfy { "|-: \t".contains($0) }
    }

    /// Each cell sits behind a tab, at a stop that `TableLayout` places after
    /// the widest cell before it, so Chinese text and emoji line up.
    private static func appendTable(
        _ lines: [String],
        from start: Int,
        state: inout RenderState,
        into output: NSMutableAttributedString
    ) -> Int {
        // Only the line under the header is a delimiter; a later row of dashes
        // is data.
        var index = start + 2
        while index < lines.count, isTableRow(lines[index]) { index += 1 }
        let rows = ([lines[start]] + lines[(start + 2)..<index]).map(splitRow)

        let columnCount = rows.map(\.count).max() ?? 0
        let cellCount = rows.count * columnCount
        guard columnCount > 0, columnCount <= maximumTableColumns,
              rows.count <= maximumTableRows, cellCount <= state.tableCellsLeft
        else {
            appendSourceLines(lines[start..<index], color: state.textColor, into: output)
            return index
        }
        state.tableCellsLeft -= cellCount

        // Render every cell first, so columns are measured on the visible text
        // rather than on the source with its markers still in it.
        var rendered: [[(text: NSAttributedString, width: CGFloat)]] = []
        var columnWidths = [CGFloat](repeating: 0, count: columnCount)
        for (rowIndex, row) in rows.enumerated() {
            var cells: [(text: NSAttributedString, width: CGFloat)] = []
            for column in 0..<columnCount {
                let source = column < row.count ? row[column] : ""
                let cell = inline(
                    source,
                    fonts: monoFonts(10, weight: rowIndex == 0 ? .semibold : .regular),
                    color: rowIndex == 0 ? PaperTheme.ink : PaperTheme.inkSoft
                )
                let width = TableLayout.width(of: cell)
                columnWidths[column] = max(columnWidths[column], min(width, TableLayout.maximumCellWidth))
                cells.append((cell, width))
            }
            rendered.append(cells)
        }

        // Only a cell past the width cap has to wrap: every other row fits the
        // width of the table, which scrolls when the pane has less.
        func style(wrapping column: Int, isLastLine: Bool) -> NSParagraphStyle {
            let style = TableLayout.paragraphStyle(columnWidths: columnWidths, wrappingColumn: column)
            style.lineBreakMode = .byWordWrapping
            if !isLastLine { style.paragraphSpacing = 0 }
            return style
        }
        // The same margin on the right as on the left. It is also the slack that
        // keeps a row measured a point short from wrapping its last cell.
        let width = TableLayout.width(columnWidths: columnWidths) + TableLayout.inset

        let table = NSMutableAttributedString()
        for (rowIndex, cells) in rendered.enumerated() {
            let rowStart = table.length
            var lineStart = rowStart
            var overflows = false
            var wrappingColumn = 0
            func endLine(isLast: Bool) {
                table.append(newline)
                table.addAttribute(
                    .paragraphStyle,
                    value: style(wrapping: wrappingColumn, isLastLine: isLast),
                    range: NSRange(location: lineStart, length: table.length - lineStart)
                )
                lineStart = table.length
            }
            for (column, cell) in cells.enumerated() {
                if column > 0 {
                    // Nothing fits beside a cell that runs past its column, so
                    // the rest of the row goes on a new line, each cell still in
                    // its own column. That line is a paragraph, because the lines
                    // of a wrapped cell take their indent from the paragraph.
                    let breaks = overflows && cells[column...].contains { $0.text.length > 0 }
                    if breaks { endLine(isLast: false) }
                    table.append(NSAttributedString(
                        string: String(repeating: "\t", count: breaks ? column : 1),
                        attributes: [.font: PaperTheme.mono(10)]
                    ))
                    if breaks {
                        // The break, and all but one of the tabs behind it.
                        table.addAttribute(
                            .displayOnly, value: true, range: NSRange(location: lineStart - 1, length: column)
                        )
                    }
                }
                table.append(cell.text)
                overflows = cell.width > TableLayout.maximumCellWidth
                if overflows { wrappingColumn = column }
            }
            // The row's index reaches the text view, which bands the header and
            // rules every row.
            table.addAttribute(
                .markdownTableRow,
                value: NSNumber(value: rowIndex),
                range: NSRange(location: rowStart, length: table.length - rowStart)
            )
            endLine(isLast: true)
        }
        table.addAttribute(.markdownTable, value: width, range: NSRange(location: 0, length: table.length))
        if state.listDepth > 0 {
            adjustParagraphStyle(of: table, at: 0) { $0.paragraphSpacingBefore = listBlockSpacing }
        }
        output.append(table)
        output.append(spacer(16))
        return index
    }

    /// Splits a row into cells. A pipe that is escaped or inside a code span is
    /// content, and the outer pipes are optional.
    private static func splitRow(_ line: String) -> [String] {
        let characters = Array(line)
        let spans = codeSpans(in: characters)
        var cells: [String] = []
        var cell = ""
        var index = 0

        while index < characters.count {
            if let span = spans[index] {
                cell += String(characters[index..<span.end]).replacingOccurrences(of: "\\|", with: "|")
                index = span.end
                continue
            }
            let character = characters[index]
            if character == "\\", index + 1 < characters.count {
                // Other escapes are left for the inline scanner.
                if characters[index + 1] != "|" { cell.append(character) }
                cell.append(characters[index + 1])
                index += 2
                continue
            }
            if character == "|" {
                cells.append(cell)
                cell = ""
            } else {
                cell.append(character)
            }
            index += 1
        }
        cells.append(cell)

        // A tab left inside a cell would jump into the next column.
        cells = cells.map {
            $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\t", with: " ")
        }
        if cells.first?.isEmpty == true { cells.removeFirst() }
        if cells.last?.isEmpty == true { cells.removeLast() }
        return cells
    }

    // MARK: - Inline

    private enum Emphasis {
        case bold, italic, strikethrough
    }

    private enum Token {
        case text(String)
        case code(String)
        /// An HTML tag or comment.
        case tag(String)
        case open(Emphasis)
        case close(Emphasis)
        case linkStart(isImage: Bool)
        case linkEnd
    }

    /// Emphasis, code spans, strikethrough, HTML tags, and link text. A link
    /// shows its label only and is never made clickable.
    private static func inline(_ text: String, fonts: FontSet, color: NSColor) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var bold = 0
        var italic = 0
        var struck = 0
        /// The links that are open, true for an image.
        var links: [Bool] = []

        func attributes() -> [NSAttributedString.Key: Any] {
            var attributes: [NSAttributedString.Key: Any] = [
                .font: fonts.face(bold: bold > 0, italic: italic > 0),
                .foregroundColor: color
            ]
            if let isImage = links.last {
                attributes[.foregroundColor] = PaperTheme.denim
                if !isImage {
                    attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    attributes[.underlineColor] = PaperTheme.denim.withAlphaComponent(0.4)
                }
            }
            if struck > 0 {
                attributes[.foregroundColor] = PaperTheme.inkSoft
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            return attributes
        }

        func append(_ string: String, _ attributes: [NSAttributedString.Key: Any]) {
            result.append(NSAttributedString(string: string, attributes: attributes))
        }

        func count(_ emphasis: Emphasis, by step: Int) {
            switch emphasis {
            case .bold: bold += step
            case .italic: italic += step
            case .strikethrough: struck += step
            }
        }

        for token in tokens(in: Array(text)) {
            switch token {
            case let .text(string):
                append(string, attributes())
            case let .code(string):
                // Denim is the brand's technical role; wine stays for identity.
                var code: [NSAttributedString.Key: Any] = [
                    .font: fonts.code,
                    .foregroundColor: PaperTheme.denimDeep,
                    .backgroundColor: PaperTheme.denimTint
                ]
                if struck > 0 { code[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                append(string, code)
            case let .tag(string):
                var dimmed = attributes()
                dimmed[.foregroundColor] = PaperTheme.inkSoft
                append(string, dimmed)
            case let .open(emphasis):
                count(emphasis, by: 1)
            case let .close(emphasis):
                count(emphasis, by: -1)
            case let .linkStart(isImage):
                links.append(isImage)
                if isImage { append("🖼 ", attributes()) }
            case .linkEnd:
                links.removeLast()
            }
        }
        return result
    }

    /// One marker that can open or close emphasis: `*`, `**`, `_`, `__`, `~~`.
    private struct Delimiter {
        let marker: Character
        let length: Int

        var emphasis: Emphasis {
            if marker == "~" { return .strikethrough }
            return length == 2 ? .bold : .italic
        }

        var stack: Int {
            (marker == "*" ? 0 : marker == "_" ? 2 : 4) + length - 1
        }
    }

    /// The openers still waiting for a closer, as token positions. Each marker
    /// has its own stack, so finding a partner never searches past the others.
    private struct Openers {
        private var stacks = [[Int]](repeating: [], count: 6)

        func latest(_ delimiter: Delimiter) -> Int? { stacks[delimiter.stack].last }

        mutating func push(_ position: Int, for delimiter: Delimiter) {
            stacks[delimiter.stack].append(position)
        }

        /// Forgets the openers at or after `position`, which nothing outside
        /// the span that starts there may close.
        mutating func discard(from position: Int) {
            for stack in stacks.indices {
                while let last = stacks[stack].last, last >= position { stacks[stack].removeLast() }
            }
        }
    }

    private static func tokens(in characters: [Character]) -> [Token] {
        let spans = codeSpans(in: characters)
        let pairs = bracketPairs(in: characters, skipping: spans)
        var tokens: [Token] = []
        var plain = ""
        var openers = Openers()
        var links: [(token: Int, labelEnd: Int, resume: Int)] = []
        /// Where the last search for the end of a comment stopped.
        var commentClose = 0
        var index = 0

        func flush() {
            guard !plain.isEmpty else { return }
            tokens.append(.text(plain))
            plain = ""
        }

        while index < characters.count {
            if let link = links.last, index >= link.labelEnd {
                flush()
                tokens.append(.linkEnd)
                openers.discard(from: link.token)
                links.removeLast()
                index = link.resume
                continue
            }
            // Nothing that starts inside a link label may end outside it.
            let limit = links.last?.labelEnd ?? characters.count

            if let span = spans[index] {
                flush()
                var code = characters[span.content]
                if code.first == " ", code.last == " ", code.contains(where: { $0 != " " }) {
                    code = code.dropFirst().dropLast()
                }
                tokens.append(.code(String(code)))
                index = span.end
                continue
            }

            let character = characters[index]
            switch character {
            case "\\":
                if index + 1 < characters.count, isEscapable(characters[index + 1]) {
                    plain.append(characters[index + 1])
                    index += 2
                    continue
                }

            case "&":
                if let reference = characterReference(characters, at: index) {
                    plain.append(reference.character)
                    index = reference.end
                    continue
                }

            case "<":
                var end: Int?
                if characters[index...].starts(with: "<!--") {
                    if commentClose < index + 4 {
                        commentClose = index + 4
                        while commentClose + 3 <= characters.count,
                              !characters[commentClose..<(commentClose + 3)].elementsEqual("-->") {
                            commentClose += 1
                        }
                    }
                    if commentClose + 3 <= characters.count { end = commentClose + 3 }
                } else {
                    end = tagEnd(characters, from: index)
                }
                if let end, end <= limit {
                    flush()
                    tokens.append(.tag(String(characters[index..<end])))
                    index = end
                    continue
                }

            case "*", "_", "~":
                var end = index + 1
                while end < characters.count, characters[end] == character { end += 1 }
                let length = end - index
                // A longer run is a fill-in blank or a divider, not emphasis.
                guard character == "~" ? length == 2 : length <= 3 else {
                    plain += String(characters[index..<end])
                    index = end
                    continue
                }
                flush()
                let side = flanking(
                    character,
                    before: index > 0 ? characters[index - 1] : nil,
                    after: end < characters.count ? characters[end] : nil
                )
                var parts = length == 3 ? [2, 1] : [length]
                // The innermost opener closes first.
                let single = Delimiter(marker: character, length: 1)
                let double = Delimiter(marker: character, length: 2)
                if length == 3, openers.latest(single) ?? -1 > openers.latest(double) ?? -1 {
                    parts = [1, 2]
                }
                for part in parts {
                    let delimiter = Delimiter(marker: character, length: part)
                    if side.closes, let opener = openers.latest(delimiter), opener > links.last?.token ?? -1 {
                        tokens[opener] = .open(delimiter.emphasis)
                        tokens.append(.close(delimiter.emphasis))
                        openers.discard(from: opener)
                    } else {
                        // Stays as written unless a later closer claims it.
                        if side.opens { openers.push(tokens.count, for: delimiter) }
                        tokens.append(.text(String(repeating: character, count: part)))
                    }
                }
                index = end
                continue

            // [label](target) and the ![alt](target) image form. A label may
            // itself hold an image, as a badge link does.
            case "!", "[":
                let isImage = character == "!"
                let bracket = isImage ? index + 1 : index
                if bracket < characters.count, characters[bracket] == "[",
                   let labelEnd = pairs[bracket],
                   labelEnd + 1 < characters.count, characters[labelEnd + 1] == "(",
                   let targetEnd = pairs[labelEnd + 1], targetEnd < limit {
                    flush()
                    links.append((token: tokens.count, labelEnd: labelEnd, resume: targetEnd + 1))
                    tokens.append(.linkStart(isImage: isImage))
                    index = bracket + 1
                    continue
                }

            default:
                break
            }

            plain.append(character)
            index += 1
        }

        flush()
        return tokens
    }

    private struct CodeSpan {
        let content: Range<Int>
        let end: Int
    }

    /// Every code span, keyed by where it opens. A run of backticks is closed
    /// by the next run of the same length.
    private static func codeSpans(in characters: [Character]) -> [Int: CodeSpan] {
        var runs: [(start: Int, length: Int, isEscaped: Bool)] = []
        var index = 0
        var backslashes = 0
        while index < characters.count {
            if characters[index] == "`" {
                var end = index + 1
                while end < characters.count, characters[end] == "`" { end += 1 }
                runs.append((index, end - index, backslashes % 2 == 1))
                backslashes = 0
                index = end
                continue
            }
            backslashes = characters[index] == "\\" ? backslashes + 1 : 0
            index += 1
        }

        // Walking backwards finds every run's partner in one pass. An escaped
        // backtick cannot open a span, though it can close one.
        var nextOfLength: [Int: Int] = [:]
        var partners = [Int?](repeating: nil, count: runs.count)
        for run in runs.indices.reversed() {
            partners[run] = nextOfLength[runs[run].length - (runs[run].isEscaped ? 1 : 0)]
            nextOfLength[runs[run].length] = run
        }

        var spans: [Int: CodeSpan] = [:]
        var run = 0
        while run < runs.count {
            guard let partner = partners[run] else {
                run += 1
                continue
            }
            let opener = runs[run]
            let closer = runs[partner]
            spans[opener.start + (opener.isEscaped ? 1 : 0)] = CodeSpan(
                content: (opener.start + opener.length)..<closer.start,
                end: closer.start + closer.length
            )
            run = partner + 1
        }
        return spans
    }

    /// Maps each `[` and `(` to the bracket that balances it.
    private static func bracketPairs(
        in characters: [Character],
        skipping spans: [Int: CodeSpan]
    ) -> [Int: Int] {
        var pairs: [Int: Int] = [:]
        var squares: [Int] = []
        var rounds: [Int] = []
        var index = 0
        while index < characters.count {
            if let span = spans[index] {
                index = span.end
                continue
            }
            switch characters[index] {
            case "\\": index += 1
            case "[": squares.append(index)
            case "]": if let open = squares.popLast() { pairs[open] = index }
            case "(": rounds.append(index)
            case ")": if let open = rounds.popLast() { pairs[open] = index }
            default: break
            }
            index += 1
        }
        return pairs
    }

    /// The index just past the HTML tag that starts at `start`, if one does.
    /// The search stops at the next `<`, so no character is visited twice.
    private static func tagEnd(_ characters: [Character], from start: Int) -> Int? {
        var index = start + 1
        if index < characters.count, characters[index] == "/" { index += 1 }
        guard index < characters.count, characters[index].isASCII, characters[index].isLetter else {
            return nil
        }
        while index < characters.count, isASCIIAlphanumeric(characters[index]) || characters[index] == "-" {
            index += 1
        }
        guard index < characters.count,
              characters[index] == ">" || characters[index] == "/" || characters[index].isWhitespace
        else { return nil }

        while index < characters.count {
            if characters[index] == ">" { return index + 1 }
            if characters[index] == "<" || characters[index] == "`" { return nil }
            index += 1
        }
        return nil
    }

    /// The character that a reference such as `&amp;` stands for, and the index
    /// just past it. HTML has thousands of names; the ones XML shares and the
    /// space are what prose is written with, and the rest stay as written.
    private static func characterReference(
        _ characters: [Character],
        at start: Int
    ) -> (character: Character, end: Int)? {
        // None is longer than this, so a run of bare `&` stays linear.
        guard let last = characters[start...].prefix(11).firstIndex(of: ";"),
              characters[(start + 1)..<last].allSatisfy({ $0 == "#" || $0.isLetter || $0.isNumber })
        else { return nil }
        let source = String(characters[start...last])
        if source == "&nbsp;" { return ("\u{A0}", last + 1) }

        // On its own it is an XML text of one character, or of itself when it
        // stands for nothing.
        var scanner = XMLScanner(Data(source.utf8))
        guard case .text(let decoded)? = scanner.next(), decoded != source, decoded.count == 1,
              // A line break would end the paragraph, and a tab would leave its cell.
              let character = decoded.first, !character.isNewline, character != "\t"
        else { return nil }
        return (character, last + 1)
    }

    private static func opensWithTag(_ line: String) -> Bool {
        let content = line.drop { $0.isWhitespace }
        return content.hasPrefix("<!--") || (content.hasPrefix("<") && tagEnd(Array(content), from: 0) != nil)
    }

    private static func opensComment(_ line: String) -> Bool {
        line.drop { $0.isWhitespace }.hasPrefix("<!--")
    }

    /// Finds where a comment ends that starts a line. The end found for one is
    /// remembered for every other that starts before it, so however many there
    /// are, no line is searched twice.
    private struct CommentSearch {
        let lines: [String]
        /// A line that holds `-->`, the first one after the last search began.
        private var closer = 0

        init(lines: [String]) { self.lines = lines }

        /// The index of the first line after the comment, or nil when no comment
        /// starts at `index` or nothing ends it.
        mutating func end(openedAt index: Int) -> Int? {
            guard opensComment(lines[index]) else { return nil }
            if lines[index].drop(while: { $0.isWhitespace }).dropFirst(4).contains("-->") { return index + 1 }
            if closer <= index {
                closer = lines[(index + 1)...].firstIndex { $0.contains("-->") } ?? lines.count
            }
            return closer < lines.count ? closer + 1 : nil
        }
    }

    // MARK: - Characters

    private enum CharacterClass {
        case space, punctuation, cjk, word
    }

    private static func characterClass(_ character: Character?) -> CharacterClass {
        guard let character, !character.isWhitespace else { return .space }
        if character.isPunctuation || character.isSymbol { return .punctuation }
        return isCJK(character) ? .cjk : .word
    }

    /// Whether a delimiter run between `before` and `after` may open or close
    /// emphasis. These are CommonMark's flanking rules, with a CJK neighbour
    /// accepted where a space would be: Chinese puts none around `**注意：**`.
    private static func flanking(
        _ marker: Character,
        before: Character?,
        after: Character?
    ) -> (opens: Bool, closes: Bool) {
        let previous = characterClass(before)
        let next = characterClass(after)
        if marker == "~" { return (next != .space, previous != .space) }

        let left = next != .space && (next != .punctuation || previous != .word)
        let right = previous != .space && (previous != .punctuation || next != .word)

        if marker == "*" {
            // Between two ASCII letters or digits it is arithmetic or a
            // pattern, as in `2*3` or `x**2`, and opens nothing.
            let isWedged = isASCIIAlphanumeric(before) && isASCIIAlphanumeric(after)
            return (left && !isWedged, right)
        }
        // An underscore inside a word is part of the word, as in `snake_case`.
        let opens = left && (!right || previous == .punctuation || (next == .punctuation && previous == .cjk))
        let closes = right && (!left || next == .punctuation || (previous == .punctuation && next == .cjk))
        return (opens, closes)
    }

    private static func isASCIIAlphanumeric(_ character: Character?) -> Bool {
        guard let character, character.isASCII else { return false }
        return character.isLetter || character.isNumber
    }

    /// Characters that a backslash turns into plain text.
    private static func isEscapable(_ character: Character) -> Bool {
        character.isASCII && (character.isPunctuation || character.isSymbol)
    }

    private static func isCJK(_ character: Character?) -> Bool {
        character?.unicodeScalars.first?.isCJK ?? false
    }

    // MARK: - Line shapes

    private static func isBlank(_ line: String) -> Bool {
        line.allSatisfy(\.isWhitespace)
    }

    /// The columns of blank space a line starts with. A tab goes on to the next
    /// multiple of four.
    private static func indentation(of line: String) -> Int {
        var column = 0
        for character in line {
            guard let next = nextColumn(after: character, at: column) else { break }
            column = next
        }
        return column
    }

    /// The line without its first `columns` columns of blank space, or without
    /// what it has of them. What is left of a tab cut in two becomes spaces.
    private static func removingIndentation(from line: String, columns: Int) -> String {
        var column = 0
        var rest = Substring(line)
        while column < columns, let first = rest.first, let next = nextColumn(after: first, at: column) {
            column = next
            rest.removeFirst()
        }
        return String(repeating: " ", count: max(column - columns, 0)) + rest
    }

    private static func nextColumn(after character: Character, at column: Int) -> Int? {
        switch character {
        case " ": return column + 1
        case "\t": return column + 4 - column % 4
        default: return nil
        }
    }

    /// What follows the marker of a heading or a list item. The marker is only
    /// that with a space or a tab behind it, or nothing at all.
    private static func textAfterMarker(_ rest: Substring) -> Substring? {
        guard let first = rest.first else { return rest }
        return first == " " || first == "\t" ? rest.dropFirst() : nil
    }

    private struct Fence {
        let marker: Character
        let length: Int
        let info: String
        let indentation: Int
    }

    private static func openingFence(_ line: String) -> Fence? {
        let content = line.drop { $0.isWhitespace }
        guard let marker = content.first, marker == "`" || marker == "~" else { return nil }
        let length = content.prefix { $0 == marker }.count
        guard length >= 3 else { return nil }
        let info = content.dropFirst(length).trimmingCharacters(in: .whitespaces)
        // Backticks further along make it a code span written on one line.
        if marker == "`", info.contains("`") { return nil }
        return Fence(marker: marker, length: length, info: info, indentation: indentation(of: line))
    }

    /// A closing fence is at least as long as the opening one and carries
    /// nothing else, so a shorter or labelled fence inside the block is code.
    private static func closes(_ fence: Fence, _ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count >= fence.length && trimmed.allSatisfy { $0 == fence.marker }
    }

    private static func isHorizontalRule(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.count >= 3, let marker = line.first, "-*_".contains(marker) else { return false }
        return line.allSatisfy { $0 == marker || $0 == " " }
    }

    private struct ListMarker {
        /// The columns of blank space in front of it.
        let indentation: Int
        /// The column the text after it starts at.
        let textColumn: Int
        /// The number as it is shown, or nil for a bullet.
        let label: String?
        /// The text on the same line, with any blanks at its end.
        let content: String
        /// Whether it starts a list right under a line of text. A number has to
        /// be 1 for that, because a wrapped line may well start with a year.
        let interruptsParagraph: Bool
    }

    private static func listMarker(_ line: String) -> ListMarker? {
        let text = line.drop { $0.isWhitespace }
        guard let first = text.first else { return nil }

        let digits = text.prefix(4).prefix { $0.isNumber }
        let isBullet = "-*+".contains(first)
        guard isBullet || (!digits.isEmpty && [".", ")"].contains(text.dropFirst(digits.count).first)),
              let rest = textAfterMarker(text.dropFirst(digits.count + 1)),
              !isBullet || !isHorizontalRule(line)
        else { return nil }

        let content = String(rest.drop { $0.isWhitespace })
        let indentation = indentation(of: line)
        let markerEnd = indentation + digits.count + 1
        // The first blank belongs to the marker. More than four make no wider
        // marker, and neither does a line with nothing else on it.
        var textColumn = markerEnd
        for character in text.dropFirst(digits.count + 1) {
            guard let next = nextColumn(after: character, at: textColumn) else { break }
            textColumn = next
        }
        if content.isEmpty || textColumn > markerEnd + 4 { textColumn = markerEnd + 1 }

        let number = digits.reduce(0) { $0 * 10 + ($1.wholeNumberValue ?? 0) }
        return ListMarker(
            indentation: indentation,
            textColumn: textColumn,
            label: isBullet ? nil : "\(digits).",
            content: content,
            interruptsParagraph: !content.isEmpty && (isBullet || number == 1)
        )
    }

    /// Splits a task list item into its box and its text.
    private static func taskItem(_ content: String) -> (box: String, text: String)? {
        // The variation selector keeps the ticked box from being drawn as emoji,
        // so both boxes come out as the same kind of glyph.
        let ticked = "☑\u{FE0E}"
        for (token, box) in [("[ ]", "☐"), ("[x]", ticked), ("[X]", ticked)] where content.hasPrefix(token) {
            let rest = content.dropFirst(token.count)
            return textAfterMarker(rest).map { (box, $0.trimmingCharacters(in: .whitespaces)) }
        }
        return nil
    }

    // MARK: - Pieces

    private static func mutableCopy(of style: Any?) -> NSMutableParagraphStyle {
        (style as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
    }

    /// Changes the style of the one paragraph that holds `location`.
    private static func adjustParagraphStyle(
        of text: NSMutableAttributedString,
        at location: Int,
        _ change: (NSMutableParagraphStyle) -> Void
    ) {
        let range = text.mutableString.paragraphRange(for: NSRange(location: location, length: 0))
        let style = mutableCopy(of: text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil))
        change(style)
        text.addAttribute(.paragraphStyle, value: style, range: range)
    }

    /// Styles a block whose lines are separate paragraphs. The outer spacing
    /// goes to its first and last line only; on every line it would pull the
    /// lines apart.
    private static func applyBlockStyle(
        _ style: NSParagraphStyle,
        to block: NSMutableAttributedString,
        spacingBefore: CGFloat,
        spacingAfter: CGFloat
    ) {
        block.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: block.length))
        adjustParagraphStyle(of: block, at: 0) { $0.paragraphSpacingBefore = spacingBefore }
        adjustParagraphStyle(of: block, at: block.length - 1) { $0.paragraphSpacing = spacingAfter }
    }

    private static let newline = NSAttributedString(string: "\n", attributes: [.font: bodyFonts.regular])

    private static func spacer(_ points: CGFloat) -> NSAttributedString {
        NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: points)])
    }

    private static func rule(
        color: NSColor,
        spacingBefore: CGFloat = 10,
        spacingAfter: CGFloat = 16,
        state: inout RenderState
    ) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = spacingBefore
        style.paragraphSpacing = spacingAfter
        // Clipping keeps the rule on one line instead of wrapping into a block.
        style.lineBreakMode = .byClipping

        let width = state.fullWidthRulesLeft > 0 ? 240 : 3
        state.fullWidthRulesLeft -= 1
        let line = NSMutableAttributedString(
            string: String(repeating: "─", count: width),
            attributes: [
                .font: PaperTheme.mono(9),
                .foregroundColor: color,
                .paragraphStyle: style
            ]
        )
        line.append(newline)
        return line
    }
}
