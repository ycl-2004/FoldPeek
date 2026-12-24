import AppKit
import Testing

struct MarkdownRendererTests {
    // MARK: - Code blocks

    @Test func setsCodeLinesTightAndSpacesOnlyTheEdgesOfTheirBlock() throws {
        let page = try Page("intro\n\n```\none\ntwo\nthree\nfour\n```\n\nafter")
        let lines = try ["one", "two", "three", "four"].map { try page.paragraph(at: $0) }

        #expect(lines[0].paragraphSpacingBefore > 0)
        #expect(lines.dropFirst().allSatisfy { $0.paragraphSpacingBefore == 0 })
        #expect(lines.dropLast().allSatisfy { $0.paragraphSpacing == 0 })
        #expect(lines[3].paragraphSpacing > 0)
    }

    @Test func spacesACodeBlockOfOneLineOnBothSides() throws {
        let line = try Page("```\nonly\n```").paragraph(at: "only")

        #expect(line.paragraphSpacingBefore > 0)
        #expect(line.paragraphSpacing > 0)
    }

    @Test func endsACodeBlockOnItsLastLineOfText() throws {
        let page = try Page("```\n\na\nb\n\n \n```\nz")

        #expect(page.string == "\na\nb\nz\n")
        #expect(try page.paragraph(at: "b").paragraphSpacing > 0)
    }

    @Test func leavesNothingOfAnEmptyCodeBlock() throws {
        #expect(try Page("a\n\n```\n```\n\nb").string == "a\nb\n")
    }

    @Test(arguments: [
        // A shorter fence, a labelled one, or the other marker is code.
        ("````md\n```swift\nx\n```\n````\nafter", ["```swift\nx\n```"]),
        ("```\na\n``` swift\nb\n```\nafter", ["a\n``` swift\nb"]),
        ("~~~\n```\n~~~\nafter", ["```"]),
        ("```\na\n`````\nafter", ["a"]),
        ("```\na\nto the end", ["a\nto the end"]),
        // Neighbours stay two panels.
        ("```\na\n```\n```\nb\n```", ["a", "b"])
    ])
    func closesACodeBlockAtItsOwnFence(source: String, blocks: [String]) throws {
        #expect(try Page(source).runs(of: .markdownCodeBlock) == blocks)
    }

    @Test func readsBackticksClosedOnTheirOwnLineAsACodeSpan() throws {
        let page = try Page("```x``` is inline\nsecond")

        #expect(page.string == "x is inline second\n")
        #expect(page.runs(of: .markdownCodeBlock).isEmpty)
    }

    @Test func coloursACodeBlockByTheLanguageOnItsFence() throws {
        #expect(try Page("```swift\nfunc f() {}\n```").color(at: "func") == PaperTheme.Syntax.keyword)
        #expect(try Page("```\nfunc f() {}\n```").color(at: "func") == PaperTheme.Syntax.plain)
    }

    @Test(arguments: [
        ("  ```\n  code\n    more\n  ```", "code\n  more"),
        // A line set in by less gives up only what it has.
        ("   ~~~\n   a\n b\nc\n   ~~~", "a\nb\nc"),
        ("\t```\n\ttabs\n\t\tdeeper\n\t```", "tabs\n\tdeeper"),
        ("text\n\n      ```\n      deep\n      ```", "deep")
    ])
    func takesTheIndentationOfAFenceOffItsCode(source: String, code: String) throws {
        #expect(try Page(source).runs(of: .markdownCodeBlock) == [code])
    }

    @Test func showsIndentedLinesAsCode() throws {
        let page = try Page("""
            Run this:

                # install the tool
                pip install foo

                * not a list *
                  x = a[0](b)

            Done.
            """)

        #expect(page.string == """
            Run this:
            # install the tool
            pip install foo

            * not a list *
              x = a[0](b)
            Done.

            """)
        #expect(page.runs(of: .markdownCodeBlock).count == 1)
        #expect(!page.hasEmphasis)
        #expect(page.runs(of: .underlineStyle).isEmpty)
    }

    @Test(arguments: [
        ("\ta\n\t\tb", ["a\n\tb"]),
        ("  \ta", ["a"]),
        ("# Usage\n    foo --bar", ["foo --bar"]),
        ("Usage\n-----\n    foo --bar", ["foo --bar"]),
        ("    a\nb", ["a"]),
        ("> quoted\n>\n>     code", ["code"]),
        // Three columns are not enough, and a wrapped line is not set apart.
        ("text\n\n   three", []),
        ("text\n    goes on\n    # and on", [])
    ])
    func readsFourColumnsApartFromTextAsCode(source: String, blocks: [String]) throws {
        #expect(try Page(source).runs(of: .markdownCodeBlock) == blocks)
    }

    // MARK: - Emphasis

    @Test(arguments: [
        "my_file_name.txt", "MAX_SIZE and MIN_SIZE", "value_type_ end", "_private_name",
        "__dirname and __filename_x", "中文_下划线_中文",
        "rm *.log *.tmp", "*.log", "2*3*4", "x**2 + y**2", "a * b * c", "5 * 3 = 15",
        "姓名：______ 日期：______", "a **** b", "a ~ b ~ c", "**未闭合", "a ` b"
    ])
    func keepsMarkersThatAreNotEmphasis(source: String) throws {
        let page = try Page(source)

        #expect(page.string == source + "\n")
        #expect(!page.hasEmphasis)
    }

    @Test(arguments: [
        ("*word* end", "word", .italic), ("_word_ end", "word", .italic),
        ("**word** end", "word", .bold), ("__word__ end", "word", .bold),
        ("***word*** end", "word", [.bold, .italic]),
        ("the **API**s are", "API", .bold),
        ("*a `*` b* end", "b", .italic)
    ] as [(String, String, Style)])
    func appliesEmphasis(source: String, part: String, style: Style) throws {
        let page = try Page(source)

        #expect(try page.style(at: part) == style)
        #expect(!page.string.contains("**") && !page.string.contains("_"))
    }

    @Test func nestsItalicInsideBold() throws {
        let page = try Page("**one *two* three** four")

        #expect(page.string == "one two three four\n")
        #expect(try ["one", "two", "three", "four"].map { try page.style(at: $0) }
            == [.bold, [.bold, .italic], .bold, []])
    }

    @Test(arguments: [
        ("**注意：**后文", "注意：后文\n", "注意：", "后文"),
        ("__注意：__后文", "注意：后文\n", "注意：", "后文"),
        ("他说**“很好”**后来", "他说“很好”后来\n", "“很好”", "后来"),
        ("版本**v2**发布", "版本v2发布\n", "v2", "发布")
    ])
    func boldsChineseWithoutSpacesAroundTheMarkers(
        source: String, text: String, bold: String, plain: String
    ) throws {
        let page = try Page(source)

        #expect(page.string == text)
        #expect(try page.style(at: bold) == .bold)
        #expect(try page.style(at: plain) == [])
    }

    @Test(arguments: [
        (#"\*not\* and a\_b"#, "*not* and a_b\n"),
        (#"\[x\](y)"#, "[x](y)\n"),
        (#"\`not code\`"#, "`not code`\n"),
        (#"C:\Users\me"#, #"C:\Users\me"# + "\n"),
        (#"one \\ two"#, #"one \ two"# + "\n")
    ])
    func dropsABackslashOnlyInFrontOfPunctuation(source: String, text: String) throws {
        let page = try Page(source)

        #expect(page.string == text)
        #expect(!page.hasEmphasis)
        #expect(page.runs(of: .backgroundColor).isEmpty)
    }

    @Test(arguments: [
        (#"`a*b*c _x_ **y** \* [l](u)` end"#, #"a*b*c _x_ **y** \* [l](u)"#),
        ("``a`b`` end", "a`b"),
        ("` `` ` end", "``"),
        ("use `app_config.py` here", "app_config.py")
    ])
    func showsACodeSpanAsWritten(source: String, code: String) throws {
        let page = try Page(source)

        #expect(page.runs(of: .backgroundColor) == [code])
        #expect(try page.font(at: code).isFixedPitch)
        #expect(!page.hasEmphasis)
    }

    @Test func strikesThroughOnlyWhatIsBetweenTheMarkers() throws {
        let page = try Page("~~gone **bold**~~ kept")

        #expect(page.string == "gone bold kept\n")
        #expect(page.runs(of: .strikethroughStyle) == ["gone bold"])
        #expect(try page.color(at: "gone bold") == PaperTheme.inkSoft)
        #expect(try page.style(at: "bold") == .bold)
    }

    // MARK: - Links and images

    @Test func showsOnlyTheLabelOfALink() throws {
        let page = try Page("see [the **docs** (v2)](http://x.com/a_(b)) now")

        #expect(page.string == "see the docs (v2) now\n")
        #expect(page.runs(of: .underlineStyle) == ["the docs (v2)"])
        #expect(try page.style(at: "docs") == .bold)
        #expect(try page.color(at: "docs") == PaperTheme.denim)
        #expect(try page.color(at: "now") == PaperTheme.ink)
    }

    @Test func showsABadgeAsItsImageLabel() throws {
        let page = try Page("[![CI](https://img/x.svg)](https://ci) [![L](a.svg)](LICENSE) tail")

        #expect(page.string == "🖼 CI 🖼 L tail\n")
        #expect(try page.color(at: "tail") == PaperTheme.ink)
    }

    @Test func showsAnImageAsItsAlternativeText() throws {
        #expect(try Page("![alt *x*](p.png)").string == "🖼 alt x\n")
    }

    @Test(arguments: ["a [b] (c) [d][e] f](g)", "array[0] and f(x)", "[open", "![", "[a]("])
    func keepsBracketsThatAreNoLink(source: String) throws {
        let page = try Page(source)

        #expect(page.string == source + "\n")
        #expect(page.runs(of: .underlineStyle).isEmpty)
    }

    @Test func doesNotLetEmphasisCrossTheEdgeOfALink() throws {
        let page = try Page("[a *b](u) c*")

        #expect(page.string == "a *b c*\n")
        #expect(!page.hasEmphasis)
    }

    @Test func endsTheLinkStyleWhenBracketsCross() throws {
        #expect(try Page("[a [b](c] d)(url) after").color(at: "after") == PaperTheme.ink)
    }

    // MARK: - Nothing to click, load, or lose

    @Test(arguments: [
        "[label](https://example.invalid)", "![alt](https://example.invalid/p.png)",
        "[![badge](a.svg)](https://example.invalid)", "<https://example.invalid> https://example.invalid",
        "<a href=\"https://example.invalid\">x</a> <img src=\"file:///etc/passwd\">",
        "| [cell](https://example.invalid) |\n|---|\n| ![i](p.png) |",
        "> [quoted](javascript:x)", "# [heading](u)", "- [ ] [task](u)", "```\n[code](u)\n```"
    ])
    func producesNoLinksAndNoAttachments(source: String) throws {
        let page = try Page(source)

        #expect(page.runs(of: .link).isEmpty)
        #expect(page.runs(of: .attachment).isEmpty)
    }

    /// Random documents from the pieces that make up Markdown. Links, fences,
    /// and numbers are left out: their targets, labels, and digits are markup.
    @Test func losesNoLetterOfTheText() {
        let pieces = [
            "a", "b", "c", "中", "文", " ", " ", " ", "\n", "\n", "\r\n", "*", "**", "_", "__", "|", "|", ">",
            "> ", "#", "# ", "-", "- ", "---", "+ ", "=", "===", "\t", "<", "!", "\\", ".", ":", "。", "\"",
            "~~", "<a ", "<!--", "-->", "- [ ] ", "- [x] ", "|-|", "\n  ", "\n    ", "\n\n    ", "\n\n  "
        ]
        let letters: Set<Character> = ["a", "b", "c", "中", "文"]
        var random = SeededGenerator(state: 42)

        for _ in 0..<3_000 {
            let source = (0..<Int.random(in: 1...40, using: &random))
                .compactMap { _ in pieces.randomElement(using: &random) }
                .joined()
            // A line of `~~~` opens a code block, and its label is not shown.
            guard !source.contains("~~~"), let text = MarkdownRenderer.render(source)?.string else { continue }
            #expect(text.filter(letters.contains) == source.filter(letters.contains), "\(source.debugDescription)")
        }
    }

    // MARK: - HTML

    @Test func keepsHTMLTagsAndDimsThem() throws {
        let source = "Array<String> and <your-key> <br/> <!-- a *b* `c` --> end"
        let page = try Page(source)

        #expect(page.string == source + "\n")
        for tag in ["<String>", "<your-key>", "<br/>", "<!-- a *b* `c` -->"] {
            #expect(try page.color(at: tag) == PaperTheme.inkSoft, "\(tag)")
        }
        #expect(try page.color(at: "end") == PaperTheme.ink)
    }

    @Test func dimsACommentWithBlankLinesAsAWhole() throws {
        let page = try Page("Intro\n<!--\n# Hidden heading\n\n- hidden item\n--> tail\n\nAfter")
        let comment = "<!--\u{2028}# Hidden heading\u{2028}\u{2028}- hidden item\u{2028}-->"

        #expect(page.string == "Intro\n\(comment) tail\nAfter\n")
        #expect(try page.color(at: comment) == PaperTheme.inkSoft)
        #expect(try page.color(at: " tail") == PaperTheme.ink)
    }

    @Test(arguments: [
        ("<!-- never closed\n\n# Title", "<!-- never closed\nTitle\n"),
        ("text\n<!-- a -->\n---", "text\n<!-- a -->\n"),
        ("<p>\n<!-- a\n\nb -->\n</p>", "<p>\u{2028}<!-- a\u{2028}\u{2028}b -->\u{2028}</p>\n"),
        ("- a\n<!-- - b -->\n- c", "•  a\n\n<!-- - b -->\n•  c\n\n")
    ])
    func endsACommentWhereItCloses(source: String, text: String) throws {
        #expect(try Page(source).string.hasPrefix(text))
    }

    @Test(arguments: [
        ("Privacy &amp; security", "Privacy & security\n"),
        ("a&nbsp;b &lt;br&gt; &#8212; &#x4E2D;", "a\u{A0}b <br> — 中\n"),
        // What a reference stands for is text, not markup.
        ("&#42;a&#42; &#96;b&#96;", "*a* `b`\n"),
        ("AT&T; &unknown; & &amp", "AT&T; &unknown; & &amp\n"),
        ("&&amp; &1 < 2; &#; &#32;x", "&& &1 < 2; &#; \u{20}x\n"),
        ("a&#10;b&#9;c&#0010;", "a&#10;b&#9;c&#0010;\n"),
        ("`&amp;`", "&amp;\n")
    ])
    func readsCharacterReferences(source: String, text: String) throws {
        let page = try Page(source)

        #expect(page.string == text)
        #expect(!page.hasEmphasis)
    }

    @Test(arguments: ["a < b > c", "<http://x>", "<a@b.com>", "1 <2> 3"])
    func leavesOtherAngleBracketsAsText(source: String) throws {
        let page = try Page(source)

        #expect(page.string == source + "\n")
        #expect(try page.color(at: source) == PaperTheme.ink)
    }

    @Test func keepsTheLinesOfAnHTMLBlock() throws {
        let page = try Page("<p align=\"center\">\n  <img src=\"a_b_c.png\" alt=\"x\">\n</p>")

        #expect(page.string == "<p align=\"center\">\u{2028}<img src=\"a_b_c.png\" alt=\"x\">\u{2028}</p>\n")
    }

    // MARK: - Paragraphs

    @Test(arguments: [
        ("English\nwords", "English words\n"),
        ("中文第一行\n中文第二行，\n结束。", "中文第一行中文第二行，结束。\n"),
        ("中文\nEnglish\n中文", "中文 English 中文\n"),
        ("한글\n한글", "한글 한글\n"),
        ("It was released in the year\n2019. It was good, and\n3) was fine.",
         "It was released in the year 2019. It was good, and 3) was fine.\n")
    ])
    func joinsTheLinesOfAParagraph(source: String, text: String) throws {
        #expect(try Page(source).string == text)
    }

    @Test(arguments: [
        ("one  \ntwo\nthree", "one\u{2028}two three\n"),
        ("one\\\ntwo", "one\u{2028}two\n"),
        ("one\\\\\ntwo", "one\\ two\n"),
        ("end\\", "end\\\n")
    ])
    func keepsAHardLineBreak(source: String, text: String) throws {
        #expect(try Page(source).string == text)
    }

    // MARK: - Headings and rules

    @Test(arguments: 1...6)
    func readsAHeadingOfEveryLevel(level: Int) throws {
        let page = try Page(String(repeating: "#", count: level) + " Title\n\nbody")

        #expect(page.string.hasPrefix("Title\n"))
        #expect(try page.style(at: "Title") == .bold)
    }

    @Test(arguments: [
        ("## Title ##", "Title"), ("# Title #####  ", "Title"), ("# C#", "C#"), ("# a # b", "a # b"),
        ("## #", ""), ("#\tTitle\t#", "Title")
    ])
    func dropsTheClosingHashesOfAHeading(source: String, title: String) throws {
        #expect(try Page(source).string.hasPrefix(title + "\n"))
    }

    @Test(arguments: ["#hashtag", "####### seven", "\\# escaped"])
    func leavesOtherHashesAsText(source: String) throws {
        let page = try Page(source)

        #expect(page.string == source.replacingOccurrences(of: "\\", with: "") + "\n")
        #expect(!page.hasEmphasis)
    }

    @Test(arguments: [
        ("Title\n=====\n\nbody", "# Title"), ("Title\n---\n\nbody", "## Title"),
        ("Title\nlines\n---\n\nbody", "## Title lines")
    ])
    func readsAnUnderlinedParagraphAsAHeading(source: String, heading: String) throws {
        #expect(try Page(source).text == Page(heading + "\n\nbody").text)
    }

    @Test(arguments: ["para\n\n---\n\nafter", "- item\n---", "***", "* * *", "___", "---\n\ntext\n\n---"])
    func drawsARuleWhereNothingIsUnderlined(source: String) throws {
        let page = try Page(source)

        #expect(page.string.contains("───"))
        #expect(!page.hasEmphasis)
    }

    // MARK: - Front matter

    @Test func setsFrontMatterAsAQuietPanel() throws {
        let page = try Page("---\ntitle: 测试\ntags: [a, b]\n---\n\n# Heading")

        #expect(page.runs(of: .markdownCodeBlock) == ["title: 测试\ntags: [a, b]"])
        #expect(page.string.hasPrefix("title: 测试\ntags: [a, b]\nHeading\n"))
        #expect(try page.color(at: "title") == PaperTheme.inkSoft)
        #expect(try page.font(at: "title").isFixedPitch)
    }

    @Test(arguments: ["---\ntitle", "---\n\ntext\n\n---", "---\n---\nx"])
    func readsOtherOpeningDashesAsARule(source: String) throws {
        let page = try Page(source)

        #expect(page.string.hasPrefix("───"))
        #expect(page.runs(of: .markdownCodeBlock).isEmpty)
    }

    // MARK: - Lists

    @Test(arguments: [
        ("- a\n* b\n+ c", "•  a\n•  b\n•  c\n\n"),
        ("1. one\n2) two", "1. one\n2. two\n\n"),
        ("- [ ] 待办\n- [x] 完成\n* [X] C", "☐  待办\n☑\u{FE0E}  完成\n☑\u{FE0E}  C\n\n"),
        ("1. [ ] 一", "1. ☐  一\n\n"),
        ("- [y] no\n- [x](u) link", "•  [y] no\n•  x link\n\n"),
        ("-\tone\n1.\ttwo\n*\t[ ]\tthree", "•  one\n1. two\n☐  three\n\n"),
        ("1.\n2. b\n-\n- - -", "1. \n2. b\n•  \n\n" + String(repeating: "─", count: 240) + "\n")
    ])
    func marksListItemsAndTasks(source: String, text: String) throws {
        #expect(try Page(source).string == text)
    }

    @Test func indentsNestedListItems() throws {
        let page = try Page("- one\n  - two\n    - three")
        let indents = try ["one", "two", "three"].map { try page.paragraph(at: $0).firstLineHeadIndent }

        #expect(indents[0] < indents[1] && indents[1] < indents[2])
    }

    @Test(arguments: [
        ("- a\n  b\n- c", "•  a b\n•  c\n\n"),
        // From the margin, too, while the text goes on.
        ("1. 第一行\n第二行\n2. 完", "1. 第一行第二行\n2. 完\n\n"),
        ("- [ ] a\n      b", "☐  a b\n\n"),
        ("- a  \n  b\\\n  c", "•  a\u{2028}b\u{2028}c\n\n"),
        ("- a\n  - b\n    c\nd", "•  a\n•  b c d\n\n"),
        ("-\n  a", "•  a\n\n"),
        ("- released in\n  2019. It was good", "•  released in 2019. It was good\n\n"),
        ("> - a\n>   b", "•  a b\n\n")
    ])
    func joinsTheLinesOfAListItem(source: String, text: String) throws {
        #expect(try Page(source).string == text)
    }

    @Test func carriesEmphasisAndCodeOverTheLinesOfAListItem() throws {
        let page = try Page("- **bold item that is\n  wrapped** onto `a second\n  line`\n- second item")

        #expect(page.string == "•  bold item that is wrapped onto a second line\n•  second item\n\n")
        #expect(try page.style(at: "bold item that is wrapped") == .bold)
        #expect(page.runs(of: .backgroundColor) == ["a second line"])
    }

    @Test(arguments: [
        ("- a\n# b", "•  a\n\nb\n"), ("- a\n> b", "•  a\n\nb\n"), ("- a\n\nb", "•  a\n\nb\n"),
        ("- a\n</details>", "•  a\n\n</details>\n"), ("- a\n```\nb\n```", "•  a\n\nb\n")
    ])
    func endsAListAtALineThatIsNoPartOfIt(source: String, text: String) throws {
        // The gap under a list comes before what is outside it.
        #expect(try Page(source).string.hasPrefix(text))
    }

    @Test func keepsTheBlocksOfAnItemUnderItsText() throws {
        let page = try Page("""
            1. First

               More

               ```bash
               npm install
                 --force
               ```

               > note

               | a | b |
               |---|---|
               | c | d |
            2. Second
            """)
        let indents = try ["More", "Second"].map { try page.paragraph(at: $0).firstLineHeadIndent }

        #expect(page.string == """
            1. First
            More
            npm install
              --force
            note
            a\tb
            c\td

            2. Second


            """)
        #expect(indents[0] > 0 && indents[1] == 0)
        #expect(page.runs(of: .markdownCodeBlock) == ["npm install\n  --force"])
        #expect(page.runs(of: .markdownQuote) == ["note"])
        #expect(page.tableRows == [["a", "b"], ["c", "d"]])
    }

    @Test func setsATableOffFromTheTextOfItsItem() throws {
        let table = "| h |\n|---|\n| v |"
        let outside = try Page(table).paragraph(at: "h").paragraphSpacingBefore
        let inside = try Page("- a\n\n" + table.split(separator: "\n").map { "  " + $0 }.joined(separator: "\n"))

        #expect(try inside.paragraph(at: "h").paragraphSpacingBefore > outside)
        #expect(try inside.paragraph(at: "v").paragraphSpacingBefore == outside)
    }

    @Test(arguments: [
        ("- ```js\n  a\n\n  b\n  ```\n- c", "a\n\nb"),
        // Lines from the margin do not end the item before its fence closes.
        ("1. a\n   ```\nb\n\nc\n   ```\n2. d", "b\n\nc")
    ])
    func runsTheCodeOfAnItemToItsFence(source: String, code: String) throws {
        let page = try Page(source)

        #expect(page.runs(of: .markdownCodeBlock) == [code])
        #expect(page.string.hasSuffix(source.hasPrefix("-") ? "•  c\n\n" : "2. d\n\n"))
    }

    @Test func setsItemsWithABlankLineBetweenThemApart() throws {
        #expect(try Page("- a\n\n- b\n  - c\n\n  - d").string == "•  a\n\n•  b\n•  c\n\n•  d\n\n")
    }

    @Test(arguments: ["  ", "   ", "    ", "\t"])
    func indentsAListByItsLevelNotItsBlanks(blanks: String) throws {
        let page = try Page("1. one\n\(blanks)- two\n\(blanks)\(blanks)- three\n\(blanks)- four")
        let expected = try Page("- one\n  - two\n    - three\n  - four")

        for item in ["two", "three", "four"] {
            #expect(try page.paragraph(at: item) == expected.paragraph(at: item), "\(item)")
        }
    }

    @Test(arguments: [
        "text\n" + String(repeating: " ", count: 102),
        "text\n" + String(repeating: "\t", count: 12),
        (0..<40).map { String(repeating: "  ", count: $0) + "- a\n" }.joined() + String(repeating: "  ", count: 40)
    ])
    func keepsTheDeepestItemOnThePage(above: String) throws {
        // The text column of a narrow pane.
        let page = LaidOutText(try Page(above + "- a few words deep down").text, width: 340)

        #expect(page.lines.contains { $0.text.hasSuffix("a few words deep down\n") })
    }

    @Test func readsAListSetInUnderTheLineThatIntroducesIt() throws {
        #expect(try Page("Options:\n    - one\n    - two\n\nend").string == "Options:\n•  one\n•  two\n\nend\n")
    }

    @Test(arguments: ["- ", "1. ", "12. ", "- [ ] ", "3. [x] "])
    func startsTheLinesOfAnItemUnderEachOther(marker: String) throws {
        let page = LaidOutText(try Page(marker + String(repeating: "word ", count: 60)).text, width: 300)
        let first = try #require(page.start(of: "word"))
        let others = page.lines.dropFirst().filter { $0.text.hasPrefix("word") }.map(\.start)

        #expect(others.count > 4)
        #expect(others.allSatisfy { abs($0 - first) < 0.5 }, "\(first) \(others)")
    }

    // MARK: - Quotes

    @Test func nestsQuotesUnderOneBar() throws {
        let page = try Page("> 第一层\n> > 第二层\n> 又一层\n\nout")
        let indents = try ["第一层", "第二层", "又一层", "out"].map { try page.paragraph(at: $0).headIndent }

        #expect(page.string == "第一层\n第二层\n又一层\nout\n")
        #expect(indents[0] > 0)
        #expect(indents == [indents[0], indents[0] * 2, indents[0], 0])
        #expect(page.runs(of: .markdownQuote) == ["第一层\n第二层\n又一层"])
    }

    @Test func tellsHowFarTheBarOfAQuoteIsSetIn() throws {
        func bars(_ source: String) throws -> [CGFloat] {
            let text = try Page(source).text
            var bars: [CGFloat] = []
            text.enumerateAttribute(.markdownQuote, in: NSRange(location: 0, length: text.length)) { value, _, _ in
                if let value = value as? CGFloat { bars.append(value) }
            }
            return bars
        }
        let page = try Page("- a\n\n  b")

        #expect(try bars("> a\n> > b\n> - c\n>\n>   > d") == [0])
        #expect(try bars("- a\n  > b\n\n> c") == [page.paragraph(at: "b").headIndent, 0])
    }

    @Test func setsAQuoteInSofterInk() throws {
        let page = try Page("> quoted\n\nbody")

        #expect(try page.color(at: "quoted") == PaperTheme.inkSoft)
        #expect(try page.color(at: "body") == PaperTheme.ink)
    }

    @Test func readsTheBlocksInsideAQuote() throws {
        let page = try Page("> p1 line\n> more\n>\n> p2\n> - item\n> ```\n> code\n> ```")

        #expect(page.string == "p1 line more\np2\n•  item\n\ncode\n")
        #expect(page.runs(of: .markdownCodeBlock) == ["code"])
    }

    @Test func givesSeparateQuotesABarEach() throws {
        #expect(try Page("> a\n\n> b").runs(of: .markdownQuote) == ["a", "b"])
    }

    @Test func showsQuoteMarkersPastTheDepthLimitAsText() throws {
        let page = try Page(String(repeating: "> ", count: 9) + "deep")
        let deepest = try Page(String(repeating: "> ", count: 6) + "deep")

        #expect(page.string == "> > > deep\n")
        #expect(try page.paragraph(at: "deep").headIndent == deepest.paragraph(at: "deep").headIndent)
    }

    // MARK: - Line endings

    @Test(arguments: ["\r\n", "\r"])
    func readsEveryLineEndingAlike(lineEnding: String) throws {
        let source = "# Title\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n- x\n- y\n\n```\nc1\nc2\n```\n\nsoft\nwrap"

        let converted = source.replacingOccurrences(of: "\n", with: lineEnding)

        #expect(try Page(converted).text == Page(source).text)
    }

    @Test func skipsAByteOrderMark() throws {
        #expect(try Page("\u{FEFF}# Title\n\nbody").text == Page("# Title\n\nbody").text)
        #expect(try Page("\u{FEFF}").string == "")
    }

    // MARK: - Pipes that are no table

    @Test(arguments: [
        "|  Client  |\n     |\n   | v |   _x_ *y*\n|__________|",
        "| just a note", "|", "| a | b |\n| c | d |", "|\n|---|"
    ])
    func keepsLinesOfPipesAsWritten(source: String) throws {
        let page = try Page(source)

        #expect(page.string == source + "\n")
        #expect(try page.font(at: "|").isFixedPitch)
        #expect(page.tableRows.isEmpty)
        #expect(!page.hasEmphasis)
    }

    @Test func readsATableRightUnderALineOfPipes() throws {
        let page = try Page("| not a table |\n| h |\n|---|\n| v |")

        #expect(page.string.hasPrefix("| not a table |\n"))
        #expect(page.tableRows == [["h"], ["v"]])
    }

    @Test(arguments: [
        "a | b\nc | d", "cat a | grep b\n---", "a | b\n--- | --- | ---", "a\n-|-", "either \\| or\n-|-"
    ])
    func readsPipesInTextAsText(source: String) throws {
        #expect(try Page(source).tableRows.isEmpty)
    }

    // MARK: - Tables

    @Test(arguments: [
        ("| a | b |\n---|---\n| 1 | 2 |", [["a", "b"], ["1", "2"]]),
        ("| a | b\n|---|---|\n| one | two", [["a", "b"], ["one", "two"]]),
        ("| a | b |\n|:--|--:|\n| a\\|b | `c|d` |\n| `e\\|f` | \\*g |", [["a", "b"], ["a|b", "c|d"], ["e|f", "*g"]]),
        // Only the line under the header is a delimiter.
        ("| a | b |\n|---|---|\n| - | - |\n|---|---|", [["a", "b"], ["-", "-"], ["---", "---"]]),
        ("| a | b |\n|---|---|\n| x |  |\n|  | y |", [["a", "b"], ["x", ""], ["", "y"]]),
        // Every row gets as many cells as the widest one.
        ("| a |\n|---|\n| 1 | 2 | 3 |", [["a", "", ""], ["1", "2", "3"]]),
        // A tab inside a cell would jump into the next column.
        ("| a\tb | `c\td` |\n|---|---|\n| 1 |\t2\t|", [["a b", "c d"], ["1", "2"]]),
        // The outer pipes may be missing, under a line of text as well.
        ("Name | Value\n--- | ---\na | 1\nb | 2\n\nafter | it", [["Name", "Value"], ["a", "1"], ["b", "2"]]),
        ("text\na | b\n:-: | -\n| c | d |\n# e | f", [["a", "b"], ["c", "d"]]),
        ("a | b\n--|--\n1 | 2\n--|--\nno pipe", [["a", "b"], ["1", "2"], ["--", "--"]])
    ])
    func splitsTableRowsIntoCells(source: String, rows: [[String]]) throws {
        #expect(try Page(source).tableRows == rows)
    }

    @Test func setsTheHeaderOfATableApart() throws {
        let page = try Page("| Head |\n|---|\n| body |")

        #expect(try page.font(at: "Head") == PaperTheme.mono(10, weight: .semibold))
        #expect(try page.color(at: "Head") == PaperTheme.ink)
        #expect(try page.font(at: "body") == PaperTheme.mono(10))
        #expect(try page.color(at: "body") == PaperTheme.inkSoft)
    }

    @Test func keepsInlineStylesInsideCells() throws {
        let page = try Page("| h |\n|---|\n| **粗体** `code` ~~删除~~ [链接](u) MAX_SIZE |")

        #expect(page.tableRows.last == ["粗体 code 删除 链接 MAX_SIZE"])
        #expect(try page.font(at: "粗体") == PaperTheme.mono(10, weight: .semibold))
        #expect(page.runs(of: .backgroundColor) == ["code"])
        #expect(page.runs(of: .strikethroughStyle) == ["删除"])
        #expect(page.runs(of: .underlineStyle) == ["链接"])
    }

    @Test func linesUpColumnsOfMixedScripts() throws {
        let page = try Page("""
            | 名称 | Status | 说明 | n |
            |---|:---:|---|--:|
            | 项目进度报告汇总 | ✅ done | plain ASCII text | 1 |
            | abc | ❌ | 中文、全角标点（测试）。 | 22 |
            | 👨‍👩‍👧 family 🇨🇳👍🏽 | ⚠️ 待定 | **粗体** *斜体* `code` ~~删除~~ [链接](u) | 333 |
            | かなカナ 한글 ｱｲｳ | café ё | MAX_SIZE and a\\|b | 4444 |
            """)
        let table = LaidOutTable(page.text)

        #expect(table.rows.map(\.index) == [0, 1, 2, 3, 4])
        #expect(table.rows.allSatisfy { $0.cells.count == 4 && $0.lineCount == 1 })
        #expect(table.largestMisplacement < 0.01)
        #expect(table.smallestGap >= TableLayout.columnGap - 0.01)
    }

    @Test func movesTheCellsAfterALongOneToANewLineInTheirOwnColumns() throws {
        let long = String(repeating: "很长的中文说明", count: 12)
        let table = LaidOutTable(try Page("| a | b | c | d |\n|---|---|---|---|\n| x | \(long) | y | z |").text)
        let cells = table.rows[1].cells

        #expect(cells.map(\.text) == ["x", long, "y", "z"])
        #expect(cells[0].line == cells[1].line)
        #expect(cells[2].line > cells[1].line && cells[3].line == cells[2].line)
        #expect(table.largestMisplacement < 0.01)
    }

    @Test func breaksNoRowWhenNothingFollowsTheLongCell() throws {
        let long = String(repeating: "long words here ", count: 8).trimmingCharacters(in: .whitespaces)

        #expect(try Page("| a | b |\n|---|---|\n| x | \(long) |\n| \(long) | |").string.split(separator: "\n").count == 3)
    }

    @Test func movesATableInsideAQuoteInAsAWhole() throws {
        let source = "| 名称 | b |\n|---|---|\n| x | 说明 |"
        let outside = LaidOutTable(try Page(source).text)
        let inside = LaidOutTable(try Page("> " + source.replacingOccurrences(of: "\n", with: "\n> ")).text)
        let shifts = zip(inside.rows, outside.rows).flatMap { inner, outer in
            zip(inner.cells, outer.cells).map { $0.start - $1.start }
        }

        #expect(shifts.count == 4)
        #expect(shifts.allSatisfy { $0 > 0 && abs($0 - shifts[0]) < 0.01 })
        #expect(inside.width - outside.width == shifts[0])
    }

    @Test(arguments: [(32, 3), (10, 400)])
    func setsATableAtItsLimits(columns: Int, rows: Int) throws {
        #expect(try Page(Self.table(columns: columns, rows: rows)).tableRows.count == rows)
    }

    @Test(arguments: [(33, 3), (1, 401), (11, 400)])
    func showsATablePastItsLimitsAsSource(columns: Int, rows: Int) throws {
        let source = Self.table(columns: columns, rows: rows)
        let page = try Page(source)

        #expect(page.string == source + "\n")
        #expect(page.tableRows.isEmpty)
        #expect(try page.font(at: "h0").isFixedPitch)
    }

    @Test func sharesOneCellLimitAcrossTheDocument() throws {
        let table = Self.table(columns: 10, rows: 250)
        let page = try Page("\(table)\n\n\(table)\n\n| a |\n|---|\n| small |")

        #expect(page.tableRows.count == 250 + 2)
        #expect(page.string.contains(table))
    }

    // MARK: - Bounds

    @Test func declinesTextPastTheLimitAndEmptyText() {
        let limit = MarkdownRenderer.maximumRenderCharacters

        #expect(MarkdownRenderer.render(String(repeating: "a", count: limit)) != nil)
        #expect(MarkdownRenderer.render(String(repeating: "a", count: limit + 1)) == nil)
        #expect(MarkdownRenderer.render("") == nil)
    }

    @Test(arguments: [
        "\n", " ", "\\", "`", "*", "_", "~", "[", "!", "<", ">", "|", "#", "-", "=", "```", "---", "---\n", "> ",
        "- ", "1. ", "-", "1.", "- ```", "- >", "-\n\n  a", "\t", "    ", "&", "&;", "<!--", "<!--\n-->", "[](", "![](", "[]()", "![]()", "**", "****a****", "a\\\n", "  \n  ", "|\n|", "|-|",
        "|-|\n|-|", "> ```", "```\n\n\n", "e\u{301}*a*\u{301}", "\u{2028}", "👨‍👩‍👧**a**"
    ])
    func rendersFragmentsOfMarkup(source: String) {
        #expect(MarkdownRenderer.render(source) != nil)
    }

    @Test func drawsShortRulesOnceThereAreHundreds() throws {
        let page = try Page(String(repeating: "---\n", count: 10_000))

        // Full-width rules alone would take 2.4 million characters.
        #expect(page.text.length < 100_000)
    }

    /// Each of these took the renderer time quadratic in its length, or a
    /// scanner that restarts at every marker would. One runs at a time, because
    /// tests of other suites wait on threads that these would take up.
    @Test(.serialized, arguments: Pathological.all)
    func staysLinearOnHostileInput(input: Pathological) {
        var text: NSAttributedString?
        let elapsed = SuspendingClock().measure { text = MarkdownRenderer.render(input.source) }

        #expect(text != nil)
        #expect(elapsed < .seconds(20))
    }

    struct Pathological: CustomTestStringConvertible {
        let testDescription: String
        let source: String

        init(_ name: String, _ source: String) {
            testDescription = name
            self.source = source
        }

        /// `unit` repeated to the renderer's limit, or to `length`.
        init(repeating unit: String, length: Int = MarkdownRenderer.maximumRenderCharacters) {
            self.init(unit.debugDescription, String(repeating: unit, count: length / unit.utf16.count))
        }

        static let all = [
            Pathological(repeating: "["),
            Pathological(repeating: "[a]("),
            Pathological(
                "nested links",
                String(repeating: "[", count: 40_000) + "a" + String(repeating: "](x)", count: 39_000)
            ),
            Pathological(
                "openers, then closers",
                String(repeating: "*a ", count: 33_000) + String(repeating: "a* ", count: 33_000)
            ),
            Pathological(repeating: "*a **a _a __a ~~a a~~ a__ "),
            Pathological(
                "backticks, no two runs alike",
                (1...600).map { String(repeating: "`", count: $0) }.joined(separator: " ")
            ),
            Pathological(repeating: "<a "),
            Pathological(repeating: "<!--"),
            Pathological(repeating: "<!--\n"),
            Pathological(repeating: "<p>\n<!--\n\n-->\n"),
            Pathological(repeating: "&"),
            Pathological(repeating: ">"),
            Pathological(repeating: "- a\n"),
            Pathological(repeating: "- a\n\n"),
            Pathological(repeating: "- ```\n"),
            Pathological(repeating: "a|b\n-|-\n"),
            Pathological(repeating: String(repeating: " ", count: 500) + "- a\n"),
            Pathological("a list a level deeper on every line", (0..<440).map {
                String(repeating: "  ", count: $0) + "- a"
            }.joined(separator: "\n")),
            Pathological("lists and quotes by turns", (1..<300).map {
                String(repeating: "- > ", count: $0) + "a"
            }.joined(separator: "\n")),
            Pathological("one item over 199,000 blank lines", "- a" + String(repeating: "\n", count: 199_000) + "  b"),
            Pathological(
                "one row of 100,000 cells",
                String(repeating: "|", count: 100_000) + "\n|-|\n" + String(repeating: "||\n", count: 30_000)
            ),
            Pathological(
                "one cell of 100,000 characters",
                "|a|b|\n|-|-|\n|" + String(repeating: "a", count: 100_000) + "|b|\n"
                    + String(repeating: "|a|b|\n", count: 10_000)
            )
        ]
    }

    // MARK: - Helpers

    private static func table(columns: Int, rows: Int) -> String {
        func line(_ cell: (Int) -> String) -> String { "|" + (0..<columns).map(cell).joined(separator: "|") + "|" }
        return ([line { "h\($0)" }, line { _ in "-" }] + (1..<rows).map { row in line { "\(row).\($0)" } })
            .joined(separator: "\n")
    }

    struct Style: OptionSet {
        let rawValue: Int
        static let bold = Style(rawValue: 1)
        static let italic = Style(rawValue: 2)
    }

    /// A rendered document, asked about by the text that is on it.
    private struct Page {
        let text: NSAttributedString

        init(_ source: String) throws {
            text = try #require(MarkdownRenderer.render(source))
        }

        var string: String { text.string }

        func font(at part: String) throws -> NSFont { try attribute(.font, at: part) }
        func color(at part: String) throws -> NSColor { try attribute(.foregroundColor, at: part) }
        func paragraph(at part: String) throws -> NSParagraphStyle { try attribute(.paragraphStyle, at: part) }
        func style(at part: String) throws -> Style { Self.style(of: try font(at: part)) }

        /// True when any of the text is bold or italic.
        var hasEmphasis: Bool {
            var found = false
            text.enumerateAttribute(.font, in: whole) { value, _, _ in
                if let font = value as? NSFont, !Self.style(of: font).isEmpty { found = true }
            }
            return found
        }

        /// The stretches of text that carry an attribute, each at its longest.
        func runs(of key: NSAttributedString.Key) -> [String] {
            var runs: [String] = []
            text.enumerateAttribute(key, in: whole) { value, range, _ in
                if value != nil { runs.append((string as NSString).substring(with: range)) }
            }
            return runs
        }

        var tableRows: [[String]] {
            runs(of: .markdownTableRow).map { $0.components(separatedBy: "\t") }
        }

        private var whole: NSRange { NSRange(location: 0, length: text.length) }

        /// The attribute's value over the whole first occurrence of `part`.
        private func attribute<Value>(_ key: NSAttributedString.Key, at part: String) throws -> Value {
            let range = (string as NSString).range(of: part)
            try #require(range.location != NSNotFound, "\(part) is not in \(string.debugDescription)")
            var effective = NSRange()
            let value = text.attribute(key, at: range.location, longestEffectiveRange: &effective, in: range)
            #expect(effective == range, "\(key.rawValue) changes inside \(part)")
            return try #require(value as? Value)
        }

        private static func style(of font: NSFont) -> Style {
            let traits = font.fontDescriptor.symbolicTraits
            var style: Style = []
            if traits.contains(.bold) { style.insert(.bold) }
            if traits.contains(.italic) { style.insert(.italic) }
            return style
        }
    }
}

/// Where the text system sets the lines of a text.
private struct LaidOutText {
    struct Line {
        let text: String
        /// The left edge of its first character.
        let start: CGFloat
    }

    let lines: [Line]
    private let string: NSString
    private let storage: NSTextStorage
    private let manager = NSLayoutManager()

    init(_ text: NSAttributedString, width: CGFloat) {
        let storage = NSTextStorage(attributedString: text)
        let string = text.string as NSString
        let manager = manager
        let container = NSTextContainer(size: NSSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)

        var lines: [Line] = []
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { _, _, _, glyphs, _ in
            let characters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            lines.append(Line(
                text: string.substring(with: characters),
                start: manager.location(forGlyphAt: glyphs.location).x
            ))
        }
        self.lines = lines
        self.storage = storage
        self.string = string
    }

    /// The left edge of the first occurrence of `part` in its line.
    func start(of part: String) -> CGFloat? {
        let range = string.range(of: part)
        guard range.location != NSNotFound else { return nil }
        return manager.location(forGlyphAt: manager.glyphIndexForCharacter(at: range.location)).x
    }
}

/// SplitMix64, so that a failing document comes up again on the next run.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
