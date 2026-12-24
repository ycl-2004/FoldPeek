import AppKit
import Testing

struct RichDocumentReaderTests {
    private static let readableTypes: [NSAttributedString.DocumentType] = [
        .rtf, .docFormat, .officeOpenXML, .openDocument
    ]

    // MARK: - Re-typing

    @Test(arguments: readableTypes)
    func keepsTheTextAndItsEmphasisInFoldPeeksFaces(type: NSAttributedString.DocumentType) async throws {
        let document = try #require(try await read(sample(as: type), as: type))
        let string = document.text.string

        #expect(string.trimmingCharacters(in: .newlines) == "标题 bold italic code plain")
        #expect(!document.isTruncated)
        #expect(font(of: "bold", in: document.text) == PaperTheme.serif(14, weight: .semibold))
        #expect(font(of: "italic", in: document.text) == PaperTheme.serifItalic(14))
        #expect(font(of: "code", in: document.text) == PaperTheme.mono(14))
        #expect(font(of: "plain", in: document.text) == PaperTheme.serif(14))
    }

    @Test func keepsSizesWithinAReadableRange() async throws {
        let document = try await read(rtf: "{\\fs200 huge} {\\fs2 tiny} {\\fs36 heading}")

        #expect(font(of: "huge", in: document)?.pointSize == 28)
        #expect(font(of: "tiny", in: document)?.pointSize == 9)
        #expect(font(of: "heading", in: document)?.pointSize == 18)
    }

    @Test(arguments: readableTypes)
    func leavesNoLinkToClick(type: NSAttributedString.DocumentType) async throws {
        let source = NSAttributedString(string: "go there", attributes: [
            .link: try #require(URL(string: "https://example.invalid/")),
            .toolTip: "tip",
            .cursor: NSCursor.pointingHand
        ])
        let document = try #require(try await read(data(source, as: type), as: type)).text

        #expect(document.string.contains("go there"))
        document.enumerateAttributes(in: NSRange(location: 0, length: document.length)) { attributes, _, _ in
            #expect(attributes[.link] == nil)
            #expect(attributes[.toolTip] == nil)
            #expect(attributes[.cursor] == nil)
        }
    }

    @Test func drawsTextTooLightForPaperInInk() async throws {
        let colors = "{\\colortbl;\\red255\\green255\\blue255;\\red250\\green240\\blue120;\\red160\\green20\\blue20;}"
        let document = try await read(rtf: colors + "{\\cf1 white} {\\cf2 yellow} {\\cf3 red} plain")

        #expect(color(of: "white", in: document) == PaperTheme.ink)
        #expect(color(of: "yellow", in: document) == PaperTheme.ink)
        #expect(color(of: "plain", in: document) == PaperTheme.ink)
        let red = try #require(color(of: "red", in: document))
        #expect(red.redComponent > 0.5)
        #expect(red.blueComponent < 0.2)
    }

    /// Tables with a dark first row and light type are the everyday style of
    /// Word's table gallery.
    @Test(arguments: [NSAttributedString.DocumentType.rtf, .docFormat])
    func drawsALightOnDarkTableHeaderAsInkOnATint(type: NSAttributedString.DocumentType) async throws {
        let document = try #require(try await read(data(darkHeaderedTable(), as: type), as: type)).text

        for word in ["Region", "Total"] {
            #expect(color(of: word, in: document) == PaperTheme.ink)
            #expect(fills(behind: word, in: document) == [PaperTheme.surfaceMuted])
        }
        #expect(color(of: "North", in: document) == PaperTheme.ink)
        #expect(fills(behind: "North", in: document) == [])
    }

    @Test(arguments: [NSAttributedString.DocumentType.rtf, .docFormat, .openDocument])
    func drawsAHighlightedRunAsInkOnATint(type: NSAttributedString.DocumentType) async throws {
        let source = NSMutableAttributedString(string: "plain ")
        for (word, fill) in [("inverted", NSColor.black), ("marked", .yellow), ("pasted", .white)] {
            source.append(NSAttributedString(string: word, attributes: [.backgroundColor: fill]))
            source.append(NSAttributedString(string: " "))
        }
        source.addAttribute(.foregroundColor, value: NSColor.white, range: (source.string as NSString).range(of: "inverted"))
        let document = try #require(try await read(data(source, as: type), as: type)).text

        for word in ["inverted", "marked"] {
            #expect(color(of: word, in: document) == PaperTheme.ink)
            #expect(attribute(.backgroundColor, of: word, in: document) as? NSColor == PaperTheme.surfaceMuted)
        }
        // A white fill is the page as the document sees it.
        for word in ["plain", "pasted"] {
            #expect(color(of: word, in: document) == PaperTheme.ink)
            #expect(attribute(.backgroundColor, of: word, in: document) == nil)
        }
    }

    /// An outline is drawn in its own colour, and hollow letters have no other.
    @Test func drawsOutlinedAndShadowedTextPlainly() async throws {
        let colors = "{\\colortbl;\\red255\\green255\\blue255;}"
        let document = try await read(rtf: colors + """
            {\\outl\\strokec1 hollow} {\\shad shaded} {\\ul\\ulc1 lined} {\\strike\\strikec1 struck}
            """)

        for key in [NSAttributedString.Key.strokeWidth, .strokeColor, .shadow, .underlineColor, .strikethroughColor] {
            for word in ["hollow", "shaded", "lined", "struck"] {
                #expect(attribute(key, of: word, in: document) == nil, "\(key.rawValue) of \(word)")
            }
        }
        #expect(attribute(.underlineStyle, of: "lined", in: document) != nil)
        #expect(attribute(.strikethroughStyle, of: "struck", in: document) != nil)
    }

    /// The readers of this system leave pictures out by themselves.
    @Test func leavesOutAPictureAReaderDoesReturn() {
        let source = NSMutableAttributedString(string: "before ")
        source.append(NSAttributedString(attachment: NSTextAttachment(data: Data([1]), ofType: "public.png")))
        source.append(NSAttributedString(string: " after"))
        let text = RichDocumentReader.restyle(source)

        #expect(!text.containsAttachments(in: NSRange(location: 0, length: text.length)))
        #expect(text.string.hasPrefix("before "))
        #expect(text.string.hasSuffix(" after"))
    }

    // MARK: - Refusing

    /// Guessing from the bytes would hand these to the HTML reader, which can
    /// load what a page refers to.
    @Test(arguments: readableTypes)
    func neverReadsHTMLUnderAnotherName(type: NSAttributedString.DocumentType) async throws {
        let page = "<!DOCTYPE html><html><head><title>t</title></head><body><h1>Title</h1><p>text</p></body></html>"

        #expect(try await read(Data(page.utf8), as: type) == nil)
    }

    @Test func declinesADocumentWithNothingToRead() async throws {
        #expect(try await read(Data(), as: .rtf) == nil)
        #expect(try await read(Data("{\\rtf1 }".utf8), as: .rtf) == nil)
        #expect(try await read(Data("{\\rtf1  \\par\\tab\\par }".utf8), as: .rtf) == nil)
        #expect(try await read(Data("not a package".utf8), as: .officeOpenXML) == nil)
        let missing = URL(fileURLWithPath: "/nowhere/missing")
        #expect(await RichDocumentReader.read(url: missing, type: .rtf, byteSize: 9) == nil)
        #expect(await RichDocumentReader.read(url: missing, type: .officeOpenXML, byteSize: 9) == nil)
    }

    @Test func declinesAFileOverTheSizeLimit() async throws {
        let limit = RichDocumentReader.maximumFileBytes
        let document = Data("{\\rtf1 text}".utf8)

        #expect(try await read(document, as: .rtf, byteSize: limit) != nil)
        #expect(try await read(document, as: .rtf, byteSize: limit + 1) == nil)
    }

    @Test func stopsAtTheCharacterCap() async throws {
        let limit = RichDocumentReader.maximumCharacters
        func document(length: Int) -> Data {
            Data("{\\rtf1 ".utf8) + Data(repeating: UInt8(ascii: "a"), count: length) + Data("}".utf8)
        }

        let full = try #require(try await read(document(length: limit), as: .rtf))
        #expect(full.text.length == limit)
        #expect(!full.isTruncated)

        let long = try #require(try await read(document(length: limit + 1), as: .rtf))
        #expect(long.text.length == limit)
        #expect(long.isTruncated)
    }

    @Test func readsNothingOnceItsTaskIsCancelled() async throws {
        let url = try writeSample(Data("{\\rtf1 text}".utf8))
        defer { try? FileManager.default.removeItem(at: url) }

        let reading = Task {
            while !Task.isCancelled { await Task.yield() }
            return await RichDocumentReader.read(url: url, type: .rtf, byteSize: nil) == nil
        }
        reading.cancel()

        #expect(await reading.value)
        #expect(await RichDocumentReader.read(url: url, type: .rtf, byteSize: nil) != nil)
    }

    /// AppKit takes its time over some documents, and the panel must not wait.
    @MainActor @Test(arguments: readableTypes)
    func readsWithoutTheMainThread(type: NSAttributedString.DocumentType) throws {
        let url = try writeSample(try sample(as: type))
        defer { try? FileManager.default.removeItem(at: url) }

        let finished = DispatchSemaphore(value: 0)
        Task.detached {
            if await RichDocumentReader.read(url: url, type: type, byteSize: nil) != nil { finished.signal() }
        }

        // The main thread is held here until the read is over.
        #expect(finished.wait(timeout: .now() + 10) == .success)
    }

    // MARK: - Packages

    @Test(arguments: packagedTypes)
    func declinesAPackageThatInflatesTooFar(type: NSAttributedString.DocumentType) async throws {
        /// The package with one more part, which says it inflates to `size` but
        /// takes no room in the file.
        func enlarged(to size: Int) -> Data {
            var package = package(as: type)
            var part = SampleArchive.Entry.text("more.xml", "")
            part.listedSize = UInt32(size)
            package.entries.append(part)
            return package.data
        }
        // Everything but the added part is under a kilobyte or two.
        let limit = RichDocumentReader.maximumExpansion

        #expect(try await read(enlarged(to: limit - 10_000), as: type)?.text.string == "text\n")
        #expect(try await read(enlarged(to: limit + 10_000), as: type) == nil)
    }

    /// Pictures are as large zipped as they are inflated.
    @Test(arguments: packagedTypes)
    func readsAPackageFullOfPictures(type: NSAttributedString.DocumentType) async throws {
        var package = package(as: type)
        package.entries.append(SampleArchive.Entry(
            name: "media/photo.jpeg",
            contents: Data(count: RichDocumentReader.maximumExpansion + 10_000)
        ))

        #expect(try await read(package.data, as: type) != nil)
    }

    /// AppKit takes the last of two parts with one name.
    @Test(arguments: packagedTypes)
    func declinesAPackageThatHidesALargePartBehindASmallOne(type: NSAttributedString.DocumentType) async throws {
        var package = package(as: type)
        var hidden = try #require(package.entries.last)
        hidden.listedSize = UInt32(RichDocumentReader.maximumExpansion) + 10_000
        package.entries.append(hidden)

        #expect(try await read(package.data, as: type) == nil)
    }

    @Test(arguments: packagedTypes)
    func declinesAPackageThatDoesNotTellItsSizes(type: NSAttributedString.DocumentType) async throws {
        var package = package(as: type)
        var unknown = SampleArchive.Entry.text("more.xml", "a")
        unknown.listedSize = .max
        package.entries.append(unknown)

        #expect(try await read(package.data, as: type) == nil)
    }

    // MARK: - Reading a sample

    private static let packagedTypes: [NSAttributedString.DocumentType] = [.officeOpenXML, .openDocument]

    private func writeSample(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FoldPeekTests-\(UUID().uuidString)")
        try data.write(to: url)
        return url
    }

    private func read(
        _ data: Data,
        as type: NSAttributedString.DocumentType,
        byteSize: Int64? = nil
    ) async throws -> (text: NSAttributedString, isTruncated: Bool)? {
        let url = try writeSample(data)
        defer { try? FileManager.default.removeItem(at: url) }
        return await RichDocumentReader.read(url: url, type: type, byteSize: byteSize)
    }

    /// The fewest parts that make a document whose text is "text", with the
    /// document itself last.
    private func package(as type: NSAttributedString.DocumentType) -> SampleArchive {
        guard type == .officeOpenXML else {
            let namespace = "urn:oasis:names:tc:opendocument:xmlns"
            return SampleArchive([
                .text("mimetype", "application/vnd.oasis.opendocument.text"),
                .text("META-INF/manifest.xml", """
                    <manifest:manifest xmlns:manifest="\(namespace):manifest:1.0">\
                    <manifest:file-entry manifest:full-path="/" \
                    manifest:media-type="application/vnd.oasis.opendocument.text"/>\
                    <manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>\
                    </manifest:manifest>
                    """),
                .text("content.xml", """
                    <office:document-content xmlns:office="\(namespace):office:1.0" xmlns:text="\(namespace):text:1.0" \
                    office:version="1.2"><office:body><office:text><text:p>text</text:p></office:text></office:body>\
                    </office:document-content>
                    """)
            ])
        }
        let office = "http://schemas.openxmlformats.org"
        return SampleArchive([
            .text("[Content_Types].xml", """
                <Types xmlns="\(office)/package/2006/content-types">\
                <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
                <Override PartName="/word/document.xml" \
                ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>
                """),
            .text("_rels/.rels", """
                <Relationships xmlns="\(office)/package/2006/relationships"><Relationship Id="rId1" \
                Type="\(office)/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
                """),
            .text("word/document.xml", """
                <w:document xmlns:w="\(office)/wordprocessingml/2006/main"><w:body>\
                <w:p><w:r><w:t>text</w:t></w:r></w:p></w:body></w:document>
                """)
        ])
    }

    private func read(rtf body: String) async throws -> NSAttributedString {
        try #require(try await read(Data("{\\rtf1\\ansi \(body)}".utf8), as: .rtf)).text
    }

    /// One word in each kind of emphasis, in faces FoldPeek does not use.
    private func sample(as type: NSAttributedString.DocumentType) throws -> Data {
        let source = NSMutableAttributedString()
        for (text, face) in [
            ("标题 ", "Helvetica"), ("bold", "Helvetica-Bold"), (" ", "Helvetica"), ("italic", "Helvetica-Oblique"),
            (" ", "Helvetica"), ("code", "Menlo-Regular"), (" plain", "Helvetica")
        ] {
            let font = try #require(NSFont(name: face, size: 14))
            source.append(NSAttributedString(string: text, attributes: [.font: font]))
        }
        return try data(source, as: type)
    }

    private func data(_ source: NSAttributedString, as type: NSAttributedString.DocumentType) throws -> Data {
        try source.data(
            from: NSRange(location: 0, length: source.length),
            documentAttributes: [.documentType: type]
        )
    }

    /// Two columns under a dark header in white type, one word of it bold.
    private func darkHeaderedTable() throws -> NSAttributedString {
        let table = NSTextTable()
        table.numberOfColumns = 2
        let text = NSMutableAttributedString()
        for (index, word) in ["Region", "Total amount", "North", "South"].enumerated() {
            let isHeader = index < 2
            let cell = NSTextTableBlock(
                table: table, startingRow: index / 2, rowSpan: 1, startingColumn: index % 2, columnSpan: 1
            )
            if isHeader { cell.backgroundColor = NSColor(srgbRed: 0.12, green: 0.22, blue: 0.39, alpha: 1) }
            let style = NSMutableParagraphStyle()
            style.textBlocks = [cell]
            let paragraph = NSMutableAttributedString(string: word + "\n", attributes: [.paragraphStyle: style])
            if isHeader {
                let whole = NSRange(location: 0, length: paragraph.length)
                paragraph.addAttribute(.foregroundColor, value: NSColor.white, range: whole)
            }
            text.append(paragraph)
        }
        let bold = try #require(NSFont(name: "Helvetica-Bold", size: 12))
        text.addAttribute(.font, value: bold, range: (text.string as NSString).range(of: "Total"))
        return text
    }

    /// The colours of the table cells a word lies in.
    private func fills(behind word: String, in text: NSAttributedString) -> [NSColor]? {
        (attribute(.paragraphStyle, of: word, in: text) as? NSParagraphStyle)?.textBlocks.compactMap(\.backgroundColor)
    }

    private func font(of word: String, in text: NSAttributedString) -> NSFont? {
        attribute(.font, of: word, in: text) as? NSFont
    }

    private func color(of word: String, in text: NSAttributedString) -> NSColor? {
        attribute(.foregroundColor, of: word, in: text) as? NSColor
    }

    private func attribute(_ key: NSAttributedString.Key, of word: String, in text: NSAttributedString) -> Any? {
        let range = (text.string as NSString).range(of: word)
        return range.location == NSNotFound ? nil : text.attribute(key, at: range.location, effectiveRange: nil)
    }
}
