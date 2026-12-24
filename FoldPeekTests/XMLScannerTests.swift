import Foundation
import Testing

struct XMLScannerTests {
    @Test func decodesPredefinedEntitiesAndNumericReferences() {
        let tokens = scan("<t a=\"&lt;&amp;\">&amp;&lt;&gt;&quot;&apos;&#65;&#x42;</t>")

        #expect(tokens.first == .start("t", ["a": "<&"]))
        #expect(tokens.text == "&<>\"'AB")
    }

    // MARK: - Elements

    @Test func readsAttributesInEitherQuote() {
        #expect(
            scan("<a one=\"x>y/z\" two = '\"2\"' three=''>")
                == [.start("a", ["one": "x>y/z", "two": "\"2\"", "three": ""])]
        )
    }

    @Test func tellsASelfClosingElementFromAnOpenOne() {
        #expect(scan("<a><b c=\"1\"/><d /></a>") == [
            .start("a"), .selfClosing("b", ["c": "1"]), .selfClosing("d"), .end("a")
        ])
    }

    @Test func dropsOnlyTheRootPrefix() {
        #expect(scan("<x:root><x:row/><x14:row></x14:row></x:root>") == [
            .start("root"), .selfClosing("row"), .start("x14:row"), .end("x14:row"), .end("root")
        ])
        #expect(scan("<root><x:row/></root>") == [.start("root"), .selfClosing("x:row"), .end("root")])
    }

    @Test func skipsCommentsAndInstructions() {
        #expect(scan("<?xml version=\"1.0\"?><a>one<!-- <b> -- > two -->three</a>") == [
            .start("a"), .text("one"), .text("three"), .end("a")
        ])
    }

    @Test func keepsACappedNumberOfAttributesAndReadsOn() throws {
        let limit = XMLScanner.maximumAttributes
        let attributes = (1...(limit + 40)).map { "a\($0)='\($0)'" }.joined(separator: " ")
        let tokens = scan("<c \(attributes)>text</c>")

        #expect(tokens.dropFirst() == [.text("text"), .end("c")])
        guard case .start("c", let kept) = tokens.first else { Issue.record("no element"); return }
        #expect(kept == Dictionary(uniqueKeysWithValues: (1...limit).map { ("a\($0)", "\($0)") }))
    }

    // MARK: - Character data

    @Test func returnsCDATAVerbatim() {
        #expect(scan("<a><![CDATA[x<y>&amp;]]>z<![CDATA[]]></a>") == [
            .start("a"), .text("x<y>&amp;"), .text("z"), .end("a")
        ])
    }

    @Test func capsTheLengthOfOneRun() {
        let long = String(repeating: "x", count: XMLScanner.maximumTextLength + 10)

        #expect(scan("<a>\(long)</a>").text.utf8.count == XMLScanner.maximumTextLength)
        #expect(scan("<a><![CDATA[\(long)]]></a>").text.utf8.count == XMLScanner.maximumTextLength)
    }

    // MARK: - Entities

    @Test(arguments: [
        ("&#x4E2D;&#20013;", "中中"),
        ("&#000000065;", "A"),
        // One digit more than any reference needs.
        ("&#0000000065;", "&#0000000065;"),
        ("&nope;& &;&&", "&nope;& &;&&"),
        ("&amp;lt;", "&lt;"),
        // Not characters: a lone surrogate, one past the last, no digits, a sign.
        ("&#xD800;&#1114112;&#;&#x;&#x+41;", "&#xD800;&#1114112;&#;&#x;&#x+41;")
    ])
    func decodesOnlyReferencesItKnows(text: String, expected: String) {
        #expect(scan("<t a=\"\(text)\">\(text)</t>") == [.start("t", ["a": expected]), .text(expected), .end("t")])
    }

    /// Writers that spell an emoji as a number leave the selector or the joiner
    /// after it as it is.
    @Test(arguments: [
        ("&#127991;\u{FE0F} tag", "\u{1F3F7}\u{FE0F} tag"),
        ("&#128104;\u{200D}&#128105;", "\u{1F468}\u{200D}\u{1F469}"),
        ("a &amp;\u{301} b", "a &\u{301} b"),
        ("&quot;\u{E31}&quot;", "\"\u{E31}\"")
    ])
    func decodesAReferenceBeforeACombiningCharacter(text: String, expected: String) {
        let tokens = scan("<t a='\(text)'>\(text)</t>")

        // Compared by scalars: a `Character` hides what it is made of.
        guard case .start("t", let attributes) = tokens.first else { Issue.record("no element"); return }
        #expect(attributes["a"].map { Array($0.unicodeScalars) } == Array(expected.unicodeScalars))
        #expect(Array(tokens.text.unicodeScalars) == Array(expected.unicodeScalars))
    }

    @Test func neverExpandsAnEntityTheDocumentDeclares() {
        let document = """
            <!DOCTYPE t [<!ENTITY a "aaaaaaaaaa"><!ENTITY b "&a;&a;&a;"><!ENTITY f SYSTEM "file:///etc/hosts">]>
            <t c="&b;">&b;&f;</t>
            """

        #expect(scan(document).filter { $0 != .text("\n") } == [
            .start("t", ["c": "&b;"]), .text("&b;&f;"), .end("t")
        ])
    }

    @Test func readsALongRunOfBareAmpersandsInLinearTime() {
        let ampersands = String(repeating: "&", count: 50_000)
        var tokens: [Token] = []
        let elapsed = ContinuousClock().measure {
            tokens = scan("<t a=\"\(ampersands)\">\(ampersands)</t>")
        }

        // Compared outside the expectation, which would print them when it fails.
        let isUnchanged = tokens == [.start("t", ["a": ampersands]), .text(ampersands), .end("t")]
        #expect(isUnchanged)
        #expect(elapsed < .seconds(5))
    }

    // MARK: - Encodings

    @Test(arguments: [
        (String.Encoding.utf16LittleEndian, [0xFF, 0xFE] as [UInt8]), (.utf16BigEndian, [0xFE, 0xFF])
    ])
    func readsUTF16BehindAByteOrderMark(encoding: String.Encoding, mark: [UInt8]) throws {
        let document = "<?xml version=\"1.0\" encoding=\"UTF-16\"?><a b=\"中\">文&amp;\u{1F3F7}</a>"
        let data = Data(mark) + (try #require(document.data(using: encoding)))

        #expect(scan(data) == [.start("a", ["b": "中"]), .text("文&\u{1F3F7}"), .end("a")])
    }

    // MARK: - Ending early

    @Test func stopsAtTheBytesItIsGiven() {
        let document = Data("<a><b/><c/></a>".utf8)

        #expect(scan(document, maximumBytes: 7) == [.start("a"), .selfClosing("b")])
        #expect(XMLScanner(document, maximumBytes: document.count - 1).isCutShort)
        #expect(!XMLScanner(document, maximumBytes: document.count).isCutShort)
        #expect(!XMLScanner(document).isCutShort)
    }

    @Test func stopsWhenItsTaskIsCancelledPartWay() async {
        let count = 200_000
        let scanned = Task {
            var scanner = XMLScanner(Data(String(repeating: "<a/>", count: count).utf8))
            var tokens = 0
            while scanner.next() != nil {
                tokens += 1
                if tokens == 10 { withUnsafeCurrentTask { $0?.cancel() } }
            }
            return tokens
        }

        let tokens = await scanned.value
        #expect(tokens >= 10)
        #expect(tokens < count / 2)
    }

    // MARK: - Damaged documents

    @Test(arguments: [
        "", "<", "</", "</a", "<a", "<a b", "<a b=", "<a b=\"", "<a b=\"c", "<a /", "<a = = >", "<a b=c>",
        "< a>", "<>", "<!", "<!-", "<!--", "<!-- --", "<![CDATA[", "<![CDATA[x]]", "<!DOCTYPE a [", "<?xml", "&", "&#"
    ])
    func reachesTheEndOfUnfinishedMarkup(fragment: String) {
        // What it makes of the rest is open; that it gets past it is not.
        #expect(scan("<r/>" + fragment).first == .selfClosing("r"))
        #expect(scan("<r/>" + fragment + "<z q=\"1\">").first == .selfClosing("r"))
    }

    // MARK: - Helpers

    /// `XMLScanner.Token` in a form that can be compared.
    fileprivate enum Token: Equatable {
        case start(String, [String: String] = [:])
        case selfClosing(String, [String: String] = [:])
        case end(String)
        case text(String)
    }

    private func scan(_ xml: String) -> [Token] {
        scan(Data(xml.utf8))
    }

    private func scan(_ xml: Data, maximumBytes: Int = .max) -> [Token] {
        var scanner = XMLScanner(xml, maximumBytes: maximumBytes)
        var tokens: [Token] = []
        while let token = scanner.next() {
            switch token {
            case .start(let name, let attributes, true): tokens.append(.selfClosing(name, attributes))
            case .start(let name, let attributes, false): tokens.append(.start(name, attributes))
            case .end(let name): tokens.append(.end(name))
            case .text(let text): tokens.append(.text(text))
            }
        }
        return tokens
    }
}

private extension [XMLScannerTests.Token] {
    var text: String {
        compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
    }
}
