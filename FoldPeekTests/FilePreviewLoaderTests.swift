import AppKit
import AVFoundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers

/// No test here waits for the system thumbnail service. Where the loader would
/// ask it for a page, the file is larger than the loader offers the service,
/// with a hole in it instead of data.
final class FilePreviewLoaderTests {
    private let folder: TemporaryDirectory
    private var directory: URL { folder.url }

    init() throws { folder = try TemporaryDirectory() }

    // MARK: - Encodings

    @Test(arguments: [
        ("UTF-8", Data("中文 café 😀\n".utf8), nil, "中文 café 😀\n"),
        ("UTF-8 with a mark", Data([0xEF, 0xBB, 0xBF]) + Data("# 标题\n".utf8), nil, "# 标题\n"),
        ("UTF-16 LE", encoded("第一行\nSecond line.\n", .utf16LittleEndian, mark: [0xFF, 0xFE]), "UTF-16",
         "第一行\nSecond line.\n"),
        ("UTF-16 BE", encoded("大端 UTF-16\n", .utf16BigEndian, mark: [0xFE, 0xFF]), "UTF-16", "大端 UTF-16\n"),
        ("UTF-32 LE", encoded("四字节编码\n", .utf32LittleEndian, mark: [0xFF, 0xFE, 0, 0]), "UTF-32", "四字节编码\n"),
        ("UTF-32 BE", encoded("四字节编码\n", .utf32BigEndian, mark: [0, 0, 0xFE, 0xFF]), "UTF-32", "四字节编码\n")
    ] as [(String, Data, String?, String)])
    func decodesUnicodeText(label: String, bytes: Data, encoding: String?, expected: String) async throws {
        let result = await load(try write(bytes, named: "sample.txt"))

        #expect(text(result) == expected, "\(label)")
        #expect(encodingName(result) == encoding, "\(label)")
    }

    @Test(arguments: [
        (CFStringEncodings.GB_18030_2000, "GB18030", "姓名,城市,备注\n张伟,北京,喜欢读书\n王芳,上海,经常出差\n"),
        (.big5, "BIG5", "姓名,城市,備註\n張偉,台北,喜歡讀書\n王芳,高雄,經常出差\n"),
        (.dosJapanese, "CP932", "これは日本語のテキストファイルです。文字コードはシフトJISです。\n"),
        (.dosKorean, "CP949", "이것은 한국어 텍스트 파일입니다. 문자 인코딩은 EUC-KR입니다.\n")
    ])
    func recognisesLegacyEastAsianText(encoding: CFStringEncodings, name: String, expected: String) async throws {
        let bytes = try #require(expected.data(using: Self.stringEncoding(encoding)))
        let result = await load(try write(bytes, named: "sample.txt"))

        #expect(text(result) == expected)
        #expect(encodingName(result) == name)
    }

    @Test func recognisesWesternText() async throws {
        let expected = "name,city\nRené,Montréal\n"
        let bytes = try #require(expected.data(using: .windowsCP1252))
        let result = await load(try write(bytes, named: "sample.txt"))

        #expect(text(result) == expected)
        #expect(encodingName(result) == "WINDOWS-1252")
    }

    /// A legacy code page would accept the damaged byte and garble the rest.
    @Test func keepsUTF8ThatHasADamagedByte() async throws {
        let line = "中文内容的日志行，正常的 UTF-8。\n"
        let bytes = Data(line.utf8) + [0xFF] + Data(line.utf8)
        let result = await load(try write(bytes, named: "sample.txt"))

        #expect(text(result) == line + "\u{FFFD}" + line)
        #expect(encodingName(result) == nil)
    }

    // MARK: - The read limit

    @Test func readsAFileOfExactlyTheLimitWhole() async throws {
        let whole = String(repeating: "a", count: FilePreviewLoader.maximumTextBytes)

        let full = await load(try write(Data(whole.utf8), named: "full.txt"))
        #expect(holds(full, whole))
        #expect(!isTruncated(full))

        let long = await load(try write(Data(whole.utf8) + Data("b".utf8), named: "long.txt"))
        #expect(holds(long, whole))
        #expect(isTruncated(long))
        #expect(long.byteSize == Int64(whole.utf8.count) + 1)
    }

    /// A repeated line, behind a start that puts the limit inside a character.
    @Test(arguments: [
        ("a", "中文内容行，带标点。\n", String.Encoding.utf8, nil),
        ("ab", "汉", .utf8, nil),
        ("abc", "中文内容行，带标点。\n", stringEncoding(.GB_18030_2000), "GB18030"),
        ("{\"key\":", "汉字内容,", stringEncoding(.GB_18030_2000), "GB18030"),
        ("", "繁體中文內容行，帶標點。\n", stringEncoding(.big5), "BIG5")
    ] as [(String, String, String.Encoding, String?)])
    func leavesOutACharacterTheLimitCuts(
        start: String,
        line: String,
        encoding: String.Encoding,
        name: String?
    ) async throws {
        let limit = FilePreviewLoader.maximumTextBytes
        let lineSize = try #require(line.data(using: encoding)).count
        let whole = start + String(repeating: line, count: limit / lineSize + 2)
        let bytes = try #require(whole.data(using: encoding))
        try #require(String(data: bytes.prefix(limit), encoding: encoding) == nil)

        let result = await load(try write(bytes, named: "sample.txt"))
        let shown = try #require(text(result)?.count)

        #expect(holds(result, String(whole.prefix(shown))))
        #expect(whole.count - shown < line.count * 4)
        #expect(encodingName(result) == name)
        #expect(isTruncated(result))
    }

    @Test func leavesOutASurrogatePairTheLimitCuts() async throws {
        let units = (FilePreviewLoader.maximumTextBytes - 2) / 2
        let before = String(repeating: "a", count: units - 1)
        let bytes = Self.encoded(before + "😀" + "zzz", .utf16LittleEndian, mark: [0xFF, 0xFE])
        let result = await load(try write(bytes, named: "sample.txt"))

        #expect(holds(result, before))
        #expect(encodingName(result) == "UTF-16")
        #expect(isTruncated(result))
    }

    // MARK: - The end of a log

    @Test func showsALogUnderTheLimitWhole() async throws {
        let log = "started\nstopped\n"

        #expect(text(await load(try write(Data(log.utf8), named: "short.log"))) == log)
    }

    @Test(arguments: [
        ("UTF-8", String.Encoding.utf8, [], nil), ("UTF-16", .utf16LittleEndian, [0xFF, 0xFE], "UTF-16")
    ] as [(String, String.Encoding, [UInt8], String?)])
    func showsTheLastWholeLinesOfALongLog(
        label: String,
        encoding: String.Encoding,
        mark: [UInt8],
        name: String?
    ) async throws {
        let log = (1...30_000).map { "\($0) 服务 ready\n" }.joined()
        let result = await load(try write(Self.encoded(log, encoding, mark: mark), named: "long.log"))
        guard case .textEnd(let end) = result.content else {
            Issue.record("\(label): not the end of a log")
            return
        }
        let first = try #require(end.split(separator: " ").first.flatMap { Int($0) }, "\(label)")
        let expected = (first...30_000).map { "\($0) 服务 ready\n" }.joined()

        #expect(end == expected, "\(label)")
        #expect(encodingName(result) == name, "\(label)")
        // No more is left out than the line the read starts in.
        let size = try #require(end.data(using: encoding)).count
        #expect((FilePreviewLoader.maximumTextBytes - 60...FilePreviewLoader.maximumTextBytes).contains(size), "\(label)")
    }

    @Test func startsALogOfOneLineAtAWholeCharacter() async throws {
        let limit = FilePreviewLoader.maximumTextBytes
        let bytes = Data(String(repeating: "长", count: limit).utf8) + Data("ab".utf8)
        guard case .textEnd(let end) = await load(try write(bytes, named: "line.log")).content else {
            Issue.record("Not the end of a log")
            return
        }

        #expect(end.hasSuffix("长ab"))
        #expect(!end.contains("\u{FFFD}"))
        #expect(end.utf8.count > limit - 3)
    }

    /// A log that is being written ends wherever the writer has got to, which
    /// can be inside a character.
    @Test(arguments: [
        ("GB18030", stringEncoding(.GB_18030_2000), [], "GB18030"),
        ("Big5", stringEncoding(.big5), [], "BIG5"),
        ("UTF-16", .utf16LittleEndian, [0xFF, 0xFE], "UTF-16")
    ] as [(String, String.Encoding, [UInt8], String?)])
    func leavesOutACharacterTheWriterHasNotFinished(
        label: String,
        encoding: String.Encoding,
        mark: [UInt8],
        name: String?
    ) async throws {
        let isTraditional = encoding == Self.stringEncoding(.big5)
        let line = isTraditional ? "服務已經啟動，等待連線。\n" : "服务已经启动，等待连接。\n"
        let log = String(repeating: line, count: 30_000)
        // All of a last character but its final byte. In UTF-16 that is the
        // first half of a pair and half of the second.
        let last = encoding == .utf16LittleEndian ? "😀" : isTraditional ? "漢" : "汉"
        let unfinished = try #require(last.data(using: encoding)).dropLast()
        let result = await load(try write(Self.encoded(log, encoding, mark: mark) + unfinished, named: "live.log"))
        guard case .textEnd(let end) = result.content else {
            Issue.record("\(label): not the end of a log")
            return
        }

        #expect(end.hasSuffix(line + line), "\(label)")
        #expect(!end.contains("\u{FFFD}"), "\(label)")
        #expect(encodingName(result) == name, "\(label)")
    }

    // MARK: - Tables

    @Test(arguments: [
        ("grid.csv", "id,name\n1,x\n", true), ("grid.tsv", "id\tname\n1\tx\n", true),
        ("grid.tab", "id\tname\n1\tx\n", true), ("bare.csv", "1,x\n2,y\n", false)
    ])
    func readsDelimitedTextAsATable(name: String, source: String, hasHeader: Bool) async throws {
        let result = await load(try write(Data(source.utf8), named: name))
        guard case .table(let sheet, let shown, isTruncated: false) = result.content else {
            Issue.record("\(name) is not a table: \(result.content)")
            return
        }

        #expect(sheet.rows.count == 2)
        #expect(sheet.hasHeader == hasHeader)
        #expect(shown == source)
    }

    @Test func showsTextThatOnlyClaimsToBeATableAsText() async throws {
        let prose = "just a line\nand another\n"

        #expect(text(await load(try write(Data(prose.utf8), named: "notes.csv"))) == prose)
    }

    @Test func namesTheEncodingOfATable() async throws {
        let bytes = Self.encoded("姓名,城市\n张伟,北京\n", .utf16LittleEndian, mark: [0xFF, 0xFE])

        #expect(encodingName(await load(try write(bytes, named: "names.csv"))) == "UTF-16")
    }

    // MARK: - Property lists

    @Test func writesOutABinaryPropertyList() async throws {
        let list: [String: Any] = ["CFBundleName": "FoldPeek", "count": 3, "tags": ["a", "乙"]]
        let result = await load(try write(try Self.binary(list), named: "Info.plist"))
        guard case .propertyList(let xml, isPartial: false) = result.content else {
            Issue.record("Not a whole property list: \(result.content)")
            return
        }

        let read = try PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil)
        #expect(NSDictionary(dictionary: list).isEqual(read))
    }

    @Test func marksWhatALongPropertyListLeavesOut() async throws {
        let list = ["items": (1...50_000).map { "item \($0)" }]
        guard case .propertyList(let xml, isPartial: true) =
                await load(try write(try Self.binary(list), named: "long.plist")).content
        else {
            Issue.record("Not a partial property list")
            return
        }

        #expect(xml.contains("<string>item 1</string>"))
        #expect(xml.contains("项未显示"))
        #expect(xml.utf8.count < FilePreviewLoader.maximumTextBytes * 2)
    }

    @Test func showsAPropertyListInXMLAsItIsWritten() async throws {
        let source = "<?xml version=\"1.0\"?>\n<plist version=\"1.0\"><string>a</string></plist>\n"

        #expect(text(await load(try write(Data(source.utf8), named: "Info.plist"))) == source)
    }

    @Test func saysWhyABinaryPropertyListIsNotShown() async throws {
        let damaged = try write(Data("bplist00".utf8) + Data(repeating: 0, count: 64), named: "damaged.plist")
        #expect(reason(await load(damaged))?.hasPrefix("此属性列表无法读取。") == true)

        let large = try write(try Self.binary(["a": 1]), named: "large.plist")
        try enlarge(large)
        #expect(reason(await load(large)) == "此二进制属性列表超过 16 MB，未读取。")
    }

    /// The readme of a parser for the format begins with the same letters.
    @Test(arguments: [
        "bplist-parser\n=============\n", "bplist00 is the magic number.\n", "bplist = open(path).read()\n"
    ])
    func showsTextThatBeginsLikeABinaryPropertyList(source: String) async throws {
        #expect(text(await load(try write(Data(source.utf8), named: "README.md"))) == source)
    }

    // MARK: - Sound and video

    @Test func recognisesASoundAndAVideo() async throws {
        let sound = await load(try SampleRecording.sound(in: directory))
        guard case .media(let info) = sound.content else {
            Issue.record("Not a recording: \(sound.content)")
            return
        }
        #expect(info.duration == 1)
        #expect(info.pixelSize == nil)

        let video = await load(try await SampleRecording.video(in: directory))
        guard case .media(let info) = video.content else {
            Issue.record("Not a recording: \(video.content)")
            return
        }
        #expect(info.pixelSize == CGSize(width: 64, height: 48))
        #expect(!info.hasAudio)
    }

    /// The bytes decide what a `.ts` file is, so a stream is not read as text.
    @Test(arguments: ["broken.mp4", "broken.mp3", "broken.ts"])
    func saysThatARecordingCannotBePlayed(name: String) async throws {
        let url = try write(Data((0..<4_096).map { UInt8(truncatingIfNeeded: $0 &* 7) }), named: name)
        try enlarge(url)

        #expect(reason(await load(url))?.hasPrefix("macOS 无法播放此文件。") == true)
        #expect(reason(await FilePreviewLoader.loadUnplayable(url: url))?.hasPrefix("macOS 无法播放此文件。") == true)
    }

    // MARK: - What counts as text

    @Test(arguments: [
        Data((0..<4_096).map { UInt8(truncatingIfNeeded: $0 &* 7) }),
        Data(repeating: 1, count: 512),
        // Without a mark, UTF-16 cannot be told from binary data.
        encoded("plain ascii in utf-16\n", .utf16LittleEndian, mark: [])
    ])
    func refusesBinaryDataInATextFile(bytes: Data) async throws {
        #expect(reason(await load(try write(bytes, named: "sample.txt"))) == "此文件不是文本内容。")
    }

    @Test func showsTerminalColoursAndPageBreaksAsText() async throws {
        let log = String(repeating: "\u{1B}[32mOK\u{1B}[0m step finished\n", count: 100) + "\u{0C}"

        #expect(text(await load(try write(Data(log.utf8), named: "sample.txt"))) == log)
    }

    @Test(arguments: ["notes", ".hidden", "file.unheardof", "Makefile"])
    func readsTextOfNoDeclaredType(name: String) async throws {
        #expect(text(await load(try write(Data("line one\n".utf8), named: name))) == "line one\n")
    }

    /// macOS declares the extension as a video stream.
    @Test func readsTypeScriptAsText() async throws {
        let source = "export const a: number = 1;\n"
        let result = await load(try write(Data(source.utf8), named: "index.ts"))

        #expect(text(result) == source)
        #expect(result.typeDescription == "TypeScript")
    }

    /// A player would go to the addresses written in it.
    @Test(arguments: ["list.m3u", "list.m3u8"])
    func readsAPlaylistAsText(name: String) async throws {
        let playlist = "#EXTM3U\n#EXTINF:10,\nhttps://example.invalid/a.ts\n"

        #expect(text(await load(try write(Data(playlist.utf8), named: name))) == playlist)
    }

    @Test func showsTheSourceOfAPageRatherThanThePage() async throws {
        let source = "<!DOCTYPE html><html><body><h1>Title</h1><script>1</script></body></html>\n"

        #expect(text(await load(try write(Data(source.utf8), named: "page.html"))) == source)
    }

    // MARK: - Empty and refused files

    @Test(arguments: ["empty.txt", "empty", "empty.png", "empty.pdf", "empty.docx", "empty.xlsx", "empty.svg"])
    func saysThatAnEmptyFileIsEmpty(name: String) async throws {
        let result = await load(try write(Data(), named: name))

        #expect(reason(result) == "此文件为空。")
        #expect(result.byteSize == 0)
    }

    @Test func treatsAFileWithOnlyAByteOrderMarkAsEmpty() async throws {
        #expect(reason(await load(try write(Data([0xEF, 0xBB, 0xBF]), named: "mark.txt"))) == "此文件为空。")
    }

    @Test func readsATableWithoutItsByteOrderMark() async throws {
        let marked = Data([0xEF, 0xBB, 0xBF]) + Data("\"id\",name\n1,x\n".utf8)

        guard case .table(let sheet, _, _) = await load(try write(marked, named: "marked.csv")).content else {
            Issue.record("A CSV file with a byte-order mark was not read as a table.")
            return
        }
        #expect(sheet.rows == [["id", "name"], ["1", "x"]])
    }

    @Test func doesNotFollowASymbolicLink() async throws {
        let target = try write(Data("target".utf8), named: "target.txt")
        for (name, destination) in [("link.txt", target), ("broken.txt", directory.appendingPathComponent("nowhere"))] {
            let link = directory.appendingPathComponent(name)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: destination)

            let result = await load(link)
            #expect(reason(result) == "不跟随符号链接。", "\(name)")
            // Its name says what it leads to, not what it is.
            #expect(result.typeDescription == "符号链接")
        }
    }

    @Test(arguments: ["alias", "alias.txt", "alias.png", "alias.pdf", "alias.docx", "alias.xlsx", "alias.mp4", "alias.key"])
    func doesNotFollowAnAlias(name: String) async throws {
        let target = try write(Data("target".utf8), named: "target")
        let bookmark = try target.bookmarkData(options: .suitableForBookmarkFile)
        let alias = directory.appendingPathComponent(name)
        try URL.writeBookmarkData(bookmark, to: alias)

        #expect(reason(await load(alias)) == "不跟随替身。")
    }

    /// The system alone may set the flag on a file, so this one is made up.
    @Test func leavesAFileInTheCloudWhereItIs() throws {
        let url = try write(Data("text".utf8), named: "a.txt")
        let link = directory.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey]
        let values = try url.resourceValues(forKeys: keys)
        var status = try #require(stat(entryAt: url))

        #expect(FilePreviewLoader.refusal(of: values, status: status) == nil)
        status.st_flags |= UInt32(SF_DATALESS)
        #expect(FilePreviewLoader.refusal(of: values, status: status) == "此文件尚未下载到本机。\nFoldPeek 不会触发下载。")
        #expect(FilePreviewLoader.refusal(of: try link.resourceValues(forKeys: keys), status: status) == "不跟随符号链接。")
    }

    /// A link can take the place of a file after the loader has looked at it.
    @Test func hasNoReaderThatOpensAnythingButAFile() async throws {
        let picture = SampleArchive.Entry(name: "docProps/thumbnail.jpeg", contents: try pictureData())
        let book = try write(SampleArchive(Self.workbookEntries + [picture]).data, named: "book.xlsx")
        let document = try write(Data("{\\rtf1 text}".utf8), named: "document.rtf")
        let photo = try writePicture("photo.png", width: 12, height: 8)
        let sound = try SampleRecording.sound(in: directory)
        func isReadable(_ kind: String, _ url: URL) async -> Bool {
            switch kind {
            case "archive": return ZipArchive(url: url) != nil
            case "workbook": return WorkbookReader.read(at: url) != nil
            case "container": return ContainerPreviewReader.embeddedPreview(at: url) != nil
            case "document": return await RichDocumentReader.read(url: url, type: .rtf, byteSize: nil) != nil
            case "picture": return PictureDecoder.source(url: url) != nil
            default: return MediaInfo.localAsset(at: url) != nil
            }
        }

        for (kind, file) in [
            ("archive", book), ("workbook", book), ("container", book), ("document", document),
            ("picture", photo), ("recording", sound)
        ] {
            let link = directory.appendingPathComponent("link-" + kind).appendingPathExtension(file.pathExtension)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
            let pipe = directory.appendingPathComponent("pipe-" + kind).appendingPathExtension(file.pathExtension)
            try #require(mkfifo(pipe.path, 0o600) == 0)

            #expect(await isReadable(kind, file), "\(kind)")
            #expect(await !isReadable(kind, link), "\(kind)")
            #expect(await !isReadable(kind, pipe), "\(kind)")
        }
    }

    /// The service opens the path itself, and follows links.
    @Test func asksTheSystemForNoPageOfALink() async throws {
        let link = directory.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: try writePicture("photo.png", width: 12, height: 8)
        )

        for url in [link, directory.appendingPathComponent("missing.png"), directory] {
            guard case .noFile = await SystemPageRenderer.render(url: url, byteSize: 1) else {
                Issue.record("The service was asked for \(url.lastPathComponent)")
                continue
            }
        }
    }

    @Test func refusesAFolder() async throws {
        #expect(reason(await load(directory)) == "只有普通文件可以预览。")
    }

    @Test func refusesAPipeWithoutOpeningIt() async throws {
        let pipe = directory.appendingPathComponent("pipe.txt")
        try #require(mkfifo(pipe.path, 0o600) == 0)
        // Opening a pipe blocks until its other end is open too. This end lets
        // go of a reader at once, so a loader that opens the pipe fails the
        // test instead of hanging it.
        Thread.detachNewThread { close(open(pipe.path, O_WRONLY)) }
        defer { close(open(pipe.path, O_RDONLY | O_NONBLOCK)) }

        #expect(reason(await load(pipe)) == "只有普通文件可以预览。")
    }

    @Test func saysWhenAFileIsGone() async {
        let result = await load(directory.appendingPathComponent("missing.txt"))
        #expect(reason(result) == "此条目无法读取。")
        #expect(result.typeDescription == "项目")
    }

    // MARK: - Files that changed after the folder was listed

    /// All that the loader checks, which a URL can hold on to from earlier.
    private static let cachedKeys: Set<URLResourceKey> = [
        .isRegularFileKey, .isSymbolicLinkKey, .isAliasFileKey, .fileSizeKey, .contentTypeKey,
        .localizedTypeDescriptionKey
    ]

    @Test func readsTheSizeAgain() async throws {
        let url = try write(Data("0123456789".utf8), named: "grows.txt")
        #expect(try url.resourceValues(forKeys: Self.cachedKeys).fileSize == 10)
        // By its path, because writing through the URL would clear the cache.
        try #require(FileManager.default.createFile(atPath: url.path, contents: Data(repeating: 65, count: 100)))
        try #require(try url.resourceValues(forKeys: Self.cachedKeys).fileSize == 10)

        #expect(await load(url).byteSize == 100)
    }

    @Test func noticesAFileReplacedByALink() async throws {
        let target = try write(Data("target".utf8), named: "target.txt")
        let url = try write(Data("plain".utf8), named: "swapped.txt")
        #expect(try url.resourceValues(forKeys: Self.cachedKeys).isSymbolicLink == false)
        try FileManager.default.removeItem(atPath: url.path)
        try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: target.path)
        try #require(try url.resourceValues(forKeys: Self.cachedKeys).isSymbolicLink == false)

        #expect(reason(await load(url)) == "不跟随符号链接。")
    }

    // MARK: - Pictures

    @Test(arguments: ["jpg", "heic"], [1, 3, 5, 6, 7, 8])
    func reportsAPicturesSizeAsItIsShown(pathExtension: String, orientation: Int) async throws {
        let url = try writePicture("sample.\(pathExtension)", width: 120, height: 80, orientation: orientation)
        let picture = try #require(picture(await load(url)))

        // Orientations 5 to 8 turn the picture a quarter turn.
        let expected = orientation < 5 ? NSSize(width: 120, height: 80) : NSSize(width: 80, height: 120)
        #expect(picture.image.size == expected)
        #expect(picture.pixels == expected)
    }

    @Test func decodesALargePictureNoLargerThanTheLimit() async throws {
        let limit = Int(FilePreviewLoader.maximumImagePixelSize)
        let url = try writePicture("large.png", width: limit * 2, height: 100)
        let picture = try #require(picture(await load(url)))

        #expect(picture.image.size == NSSize(width: limit, height: 50))
        #expect(picture.pixels == NSSize(width: limit * 2, height: 100))
    }

    /// Several pictures in a TIFF are pages, not an animation.
    @Test(arguments: [("moves.gif", 3, 3), ("moves.png", 2, 2), ("still.gif", 1, 1), ("pages.tiff", 2, 1)])
    func countsTheFramesOfAnAnimation(name: String, pictures: Int, frames: Int) async throws {
        let result = await load(try writePicture(name, width: 12, height: 8, count: pictures))

        #expect(picture(result)?.pixels == NSSize(width: 12, height: 8))
        #expect(result.frameCount == frames)
    }

    @Test func doesNotDecodeAPictureOverTheSizeLimit() async throws {
        let url = try writePicture("large.png", width: 120, height: 80)
        try enlarge(url)
        let reason = try #require(reason(await load(url)))

        #expect(reason.hasPrefix("此图片超过 64 MB"))
        #expect(reason.contains("512 MB"))
    }

    @Test func showsTheSourceOfAnSVGNoOneDraws() async throws {
        let source = "<svg xmlns=\"http://www.w3.org/2000/svg\">"
            + String(repeating: "<path d=\"M0 0\"/>\n", count: 20_000)
        let url = try write(Data(source.utf8), named: "drawing.svg")
        try enlarge(url)
        let result = await load(url)

        #expect(holds(result, String(source.prefix(FilePreviewLoader.maximumTextBytes))))
        #expect(isTruncated(result))
    }

    // MARK: - PDF

    @Test func opensAPDF() async throws {
        let result = await load(try write(Self.pdf(pageCount: 3), named: "sample.pdf"))

        guard case .pdf(let document, let pageCount) = result.content else {
            Issue.record("Not a PDF: \(result.content)")
            return
        }
        #expect(document.pageCount == 3)
        #expect(pageCount == 3)
    }

    @Test func saysWhyAPDFIsNotShown() async throws {
        let damaged = try write(Data("%PDF-1.4 and nothing else".utf8), named: "damaged.pdf")
        #expect(reason(await load(damaged))?.hasPrefix("此 PDF 无法读取。") == true)

        let locked = directory.appendingPathComponent("locked.pdf")
        let document = try #require(PDFDocument(data: Self.pdf(pageCount: 1)))
        try #require(document.write(to: locked, withOptions: [.userPasswordOption: "u", .ownerPasswordOption: "o"]))
        #expect(reason(await load(locked))?.hasPrefix("此 PDF 已加密。") == true)

        let large = try write(Self.pdf(pageCount: 1), named: "large.pdf")
        try enlarge(large)
        #expect(reason(await load(large))?.hasPrefix("此 PDF 过大") == true)
    }

    /// Both methods are optional, so a misspelt one compiles and is never
    /// called, and PDFKit then opens the link itself.
    @MainActor
    @Test(arguments: ["PDFViewWillClickOnLink:withURL:", "PDFViewOpenPDF:forRemoteGoToAction:"])
    func claimsClicksOnPDFLinks(selector: String) throws {
        let view = PaperPDFView()
        view.frame = NSRect(x: 0, y: 0, width: 400, height: 500)
        view.showDocument(try #require(PDFDocument(data: Self.pdf(pageCount: 1))))

        let delegate = try #require(view.delegate as? NSObject)
        #expect(delegate.responds(to: NSSelectorFromString(selector)))
    }

    // MARK: - Documents and containers

    @Test func readsAWordProcessingDocumentRatherThanItsMarkup() async throws {
        let result = await load(try write(Data("{\\rtf1\\ansi plain {\\b bold}}".utf8), named: "sample.rtf"))

        guard case .richText(let text, isTruncated: false) = result.content else {
            Issue.record("Not a document: \(result.content)")
            return
        }
        #expect(text.string == "plain bold")
    }

    @Test(arguments: [
        ("sample.pages", "preview.jpg"), ("sample.key", "QuickLook/Thumbnail.jpg"),
        ("sample.numbers", "preview-web.jpg"), ("sample.pptx", "docProps/thumbnail.jpeg"),
        // Declined by the document reader, for want of a document.
        ("sample.docx", "docProps/thumbnail.jpeg")
    ])
    func showsThePictureAContainerCarries(name: String, entry: String) async throws {
        let picture = SampleArchive.Entry(name: entry, contents: try pictureData())
        let url = try write(SampleArchive([.text("other.xml", "<a/>"), picture]).data, named: name)
        let result = await load(url)

        guard case .rendered(let image, _) = result.content else {
            Issue.record("Not a page picture: \(result.content)")
            return
        }
        #expect(image.size == NSSize(width: 120, height: 80))
    }

    @Test func offersAWorkbooksSheetsBesideItsPagePicture() async throws {
        let picture = SampleArchive.Entry(name: "docProps/thumbnail.jpeg", contents: try pictureData())
        let url = try write(SampleArchive(Self.workbookEntries + [picture]).data, named: "sample.xlsx")

        guard case .workbook(let workbook, let page?, _) = await load(url).content else {
            Issue.record("Not a workbook with a page")
            return
        }
        #expect(workbook.sheets.map(\.rows) == [[["7"]]])
        #expect(page.size == NSSize(width: 120, height: 80))
    }

    @Test func showsAWorkbooksSheetsWithoutAPagePicture() async throws {
        let url = directory.appendingPathComponent("sample.xlsx")
        try SampleArchive(Self.workbookEntries)
            .write(to: url, directoryAt: UInt32(SystemPageRenderer.maximumFileBytes) + 1)

        guard case .workbook(let workbook, page: nil, _) = await load(url).content else {
            Issue.record("Not a workbook without a page")
            return
        }
        #expect(workbook.sheets.map(\.rows) == [[["7"]]])
    }

    @Test func saysWhichLimitKeptADocumentFromBeingRead() async throws {
        let url = try write(Data("{\\rtf1 text}".utf8), named: "large.rtf")
        try enlarge(url)
        let reason = try #require(reason(await load(url)))

        #expect(reason.hasPrefix("此文档超过 32 MB"))
        #expect(reason.contains("512 MB"))
    }

    @Test func saysThatADocumentInflatesTooFar() async throws {
        let contents = Data(count: RichDocumentReader.maximumExpansion + 1 << 20)
        let large = try write(
            SampleArchive([try .deflated(name: "word/document.xml", contents: contents)]).data, named: "large.docx"
        )
        let small = try write(SampleArchive([.text("word/document.xml", "<a/>")]).data, named: "small.docx")
        func headline(_ url: URL, _ type: NSAttributedString.DocumentType) -> String {
            FilePreviewLoader.unreadHeadline(ofDocumentAt: url, type: type, byteSize: 1)
        }

        for type in [NSAttributedString.DocumentType.officeOpenXML, .openDocument] {
            #expect(await RichDocumentReader.read(url: large, type: type, byteSize: nil) == nil)
            #expect(headline(large, type) == "此文档解压后比文件大出 16 MB 以上，未直接读取。")
            #expect(headline(small, type) == "无法从此文档读出文字。")
        }
        #expect(headline(large, .rtf) == "无法从此文档读出文字。")
    }

    // MARK: - Cancellation

    @Test(arguments: ["sample.txt", "sample.png", "sample.pdf", "sample.rtf", "sample.xlsx"])
    func readsNothingOnceItsTaskIsCancelled(name: String) async throws {
        let url = directory.appendingPathComponent(name)
        switch url.pathExtension {
        case "png": _ = try writePicture(name, width: 120, height: 80)
        case "pdf": try Self.pdf(pageCount: 1).write(to: url)
        case "xlsx": try SampleArchive(Self.workbookEntries).data.write(to: url)
        case "rtf": try Data("{\\rtf1 text}".utf8).write(to: url)
        default: try Data("text".utf8).write(to: url)
        }

        let loading = Task {
            while !Task.isCancelled { await Task.yield() }
            return await FilePreviewLoader.load(url: url)
        }
        loading.cancel()

        #expect(reason(await loading.value) == "已取消读取。")
    }

    // MARK: - Reading a result

    private func load(_ url: URL) async -> FilePreviewResult {
        await FilePreviewLoader.load(url: url)
    }

    private func text(_ result: FilePreviewResult) -> String? {
        if case .text(let text, _) = result.content { text } else { nil }
    }

    /// Compares long texts, which a failed expectation would print in full.
    private func holds(_ result: FilePreviewResult, _ expected: String) -> Bool {
        text(result) == expected
    }

    private func encodingName(_ result: FilePreviewResult) -> String? {
        result.textEncodingName
    }

    private func isTruncated(_ result: FilePreviewResult) -> Bool {
        if case .text(_, isTruncated: true) = result.content { true } else { false }
    }

    private func reason(_ result: FilePreviewResult) -> String? {
        if case .unavailable(let reason) = result.content { reason } else { nil }
    }

    /// The decoded picture, and the size in pixels reported for the file.
    private func picture(_ result: FilePreviewResult) -> (image: NSImage, pixels: NSSize)? {
        guard case .image(let image, let width, let height) = result.content else { return nil }
        return (image, NSSize(width: width, height: height))
    }

    // MARK: - Sample files

    private func write(_ data: Data, named name: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// Ends the file in a hole that takes it past every limit, without taking
    /// up the disk.
    private func enlarge(_ url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(SystemPageRenderer.maximumFileBytes) + 1)
    }

    private func pictureData() throws -> Data {
        try Data(contentsOf: writePicture("picture.jpg", width: 120, height: 80))
    }

    private func writePicture(
        _ name: String,
        width: Int,
        height: Int,
        orientation: Int = 1,
        count: Int = 1
    ) throws -> URL {
        let url = directory.appendingPathComponent(name)
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let type = try #require(UTType(filenameExtension: url.pathExtension))
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, count, nil)
        )
        for _ in 0..<count {
            CGImageDestinationAddImage(
                destination,
                try #require(context.makeImage()),
                [kCGImagePropertyOrientation: orientation] as CFDictionary
            )
        }
        try #require(CGImageDestinationFinalize(destination))
        return url
    }

    private static func binary(_ list: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: list, format: .binary, options: 0)
    }

    private static func pdf(pageCount: Int) throws -> Data {
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 200, height: 100)
        let consumer = try #require(CGDataConsumer(data: data))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &page, nil))
        for _ in 0..<pageCount {
            context.beginPDFPage(nil)
            context.fill(page.insetBy(dx: 20, dy: 20))
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// A workbook of one sheet with a 7 in it.
    private static let workbookEntries: [SampleArchive.Entry] = [
        .text("xl/workbook.xml", "<workbook><sheets><sheet name=\"a\" r:id=\"rId1\"/></sheets></workbook>"),
        .text("xl/_rels/workbook.xml.rels",
              "<Relationships><Relationship Id=\"rId1\" Target=\"worksheets/sheet1.xml\"/></Relationships>"),
        .text("xl/worksheets/sheet1.xml", "<worksheet><row><c><v>7</v></c></row></worksheet>")
    ]

    private static func encoded(_ text: String, _ encoding: String.Encoding, mark: [UInt8]) -> Data {
        Data(mark) + (text.data(using: encoding) ?? Data())
    }

    private static func stringEncoding(_ encoding: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
    }
}

/// Recordings one second long: silence, and a blank picture without sound.
enum SampleRecording {
    static func sound(in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("sound.wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let silence = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_000))
        silence.frameLength = silence.frameCapacity
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: silence)
        return url
    }

    static func video(in directory: URL) async throws -> URL {
        let url = directory.appendingPathComponent("video.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.jpeg, AVVideoWidthKey: 64, AVVideoHeightKey: 48
        ])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        var picture: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_32BGRA, nil, &picture)
        try #require(frames.append(try #require(picture), withPresentationTime: .zero))
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        await writer.finishWriting()
        try #require(writer.status == .completed)
        return url
    }
}

struct LocalFileTests {
    @Test func readsAFileInPartsAndWhole() throws {
        try withTemporaryDirectory { directory in
            let url = directory.appendingPathComponent("file")
            try Data("0123456789".utf8).write(to: url)
            let file = try #require(LocalFile(url: url))

            #expect(file.byteSize == 10)
            #expect(try file.read(upToCount: 4) == Data("0123".utf8))
            #expect(try file.read(from: 7, upToCount: 100) == Data("789".utf8))
            #expect(try file.read(from: 50, upToCount: 4).isEmpty)
            #expect(file.contents(upTo: 10) == Data("0123456789".utf8))
            #expect(file.mappedContents(upTo: 10) == Data("0123456789".utf8))
            #expect(file.contents(upTo: 9) == nil)
            #expect(file.mappedContents(upTo: 9) == nil)
        }
    }

    @Test func opensNothingButAFile() throws {
        try withTemporaryDirectory { directory in
            let file = directory.appendingPathComponent("file")
            try Data("text".utf8).write(to: file)
            let link = directory.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
            let pipe = directory.appendingPathComponent("pipe")
            try #require(mkfifo(pipe.path, 0o600) == 0)
            let remote = try #require(URL(string: "https://example.invalid" + file.path))

            #expect(LocalFile(url: file) != nil && LocalFile.isPresent(at: file))
            for url in [
                link, pipe, directory, directory.appendingPathComponent("missing"),
                URL(fileURLWithPath: "/dev/null"), remote
            ] {
                #expect(LocalFile(url: url) == nil, "\(url)")
                #expect(!LocalFile.isPresent(at: url), "\(url)")
            }
        }
    }

    /// Reading a file that a cloud service has evicted downloads it.
    @Test func tellsAFileOnThisDiskFromOthers() {
        var status = stat()
        status.st_mode = S_IFREG | 0o644
        #expect(status.isRegularLocalFile)
        status.st_flags = UInt32(SF_DATALESS)
        #expect(!status.isRegularLocalFile)

        for type in [S_IFLNK, S_IFDIR, S_IFIFO, S_IFSOCK, S_IFCHR, S_IFBLK] {
            var status = stat()
            status.st_mode = type | 0o644
            #expect(!status.isRegularLocalFile)
        }
    }

    /// The checks were made on the file that was opened, at the size it had.
    @Test func keepsToTheFileItOpened() throws {
        try withTemporaryDirectory { directory in
            let url = directory.appendingPathComponent("file")
            try Data("checked".utf8).write(to: url)
            let file = try #require(LocalFile(url: url))
            let end = try FileHandle(forWritingTo: url)
            try end.seekToEnd()
            try end.write(contentsOf: Data(" and grown".utf8))
            try end.close()
            #expect(file.contents(upTo: 7) == Data("checked".utf8))
            #expect(file.mappedContents(upTo: 7) == Data("checked".utf8))

            let other = directory.appendingPathComponent("other")
            try Data("foreign".utf8).write(to: other)
            try FileManager.default.removeItem(at: url)
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: other)
            #expect(file.contents(upTo: 7) == Data("checked".utf8))
        }
    }

    /// In an ordinary mapping, looking past the end of the file ends the
    /// process.
    @Test func mapsAFileThatWasCutShortAfterItWasOpened() throws {
        try withTemporaryDirectory { directory in
            let url = directory.appendingPathComponent("file")
            try Data(repeating: 1, count: 1 << 20).write(to: url)
            let file = try #require(LocalFile(url: url))
            try #require(truncate(url.path, 100) == 0)

            let contents = try #require(file.mappedContents(upTo: 1 << 20))
            #expect(contents[0] == 1)
            #expect(contents[1 << 19] == 0)
        }
    }

    @Test func closesTheFileWhenItIsLetGo() throws {
        try withTemporaryDirectory { directory in
            let url = directory.appendingPathComponent("file")
            try Data("text".utf8).write(to: url)
            var file = LocalFile(url: url)
            #expect(file != nil && url.isOpenInThisProcess)

            file = nil
            #expect(!url.isOpenInThisProcess)
        }
    }
}
