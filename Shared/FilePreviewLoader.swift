import AppKit
import Foundation
import PDFKit
import UniformTypeIdentifiers

/// The rendered form of a file, or the reason no preview was produced.
enum FilePreviewContent {
    /// The file's characters, from its beginning.
    case text(String, isTruncated: Bool)
    /// The last lines of a longer file, whose earlier ones are not counted.
    case textEnd(String)
    /// The fields of a CSV or TSV file, and the text they were read from.
    case table(Workbook.Sheet, source: String, isTruncated: Bool)
    /// A binary property list, written out as XML. A partial one marks each
    /// place where something was left out.
    case propertyList(xml: String, isPartial: Bool)
    /// A word-processing document, re-typed onto the paper surface.
    case richText(NSAttributedString, isTruncated: Bool)
    case image(NSImage, pixelWidth: Int, pixelHeight: Int)
    case pdf(PDFDocument, pageCount: Int)
    /// A recording macOS can play. The surface opens the file itself.
    case media(MediaInfo)
    /// A single page drawn by the system for a format FoldPeek cannot read.
    case rendered(NSImage, note: String)
    /// A spreadsheet: the page image when one exists, plus the sheets as text.
    case workbook(Workbook, page: NSImage?, note: String?)
    case unavailable(String)
}

struct FilePreviewResult {
    let content: FilePreviewContent
    let byteSize: Int64?
    /// What the file is called; see `FileFormat.kind`.
    let typeDescription: String
    /// The encoding a text file was decoded with when it is not UTF-8, as a
    /// name for the metadata line. Nil for UTF-8 and for non-text content.
    var textEncodingName: String? = nil
    /// How many frames a picture has. More than one means the file is an
    /// animation, of which only the first frame is on show.
    var frameCount = 1
}

/// Reads a bounded preview of a single regular file.
///
/// Six renderers exist: word-processing documents through AppKit's own readers,
/// PDF through PDFKit, images through ImageIO at a capped pixel size, sound and
/// video through AVFoundation, text as characters in a non-editable text view,
/// and — for everything left — one page picture, taken from the file's own
/// container or drawn out of process by the system thumbnail service. An image
/// ImageIO will not take, SVG included, and a recording macOS cannot play go to
/// that last path too, and SVG falls back to its source.
///
/// Nothing here parses HTML, RTF-as-HTML, or SVG, no document reader is ever
/// chosen by sniffing a document's own bytes, and no file is read in full
/// beyond the caps below. Containers are opened only by the bounded ZIP reader,
/// and every file is opened as a `LocalFile`.
enum FilePreviewLoader {
    /// Caps the characters held in memory for a text preview.
    static let maximumTextBytes = 256 * 1024
    /// Refuses to hand very large files to ImageIO at all.
    static let maximumImageFileBytes: Int64 = 64 * 1024 * 1024
    /// Bounds decoded image memory regardless of the file's real dimensions.
    static let maximumImagePixelSize = 2_048
    /// Refuses to open a PDF above this size, all of which is mapped.
    static let maximumPDFFileBytes: Int64 = 512 * 1024 * 1024
    /// How much of a file is inspected before calling it text.
    private static let sniffByteCount = 8 * 1024

    private static let emptyFileReason = "此文件为空。"
    private static let unopenedReason = "此文件无法打开。"
    private static let cancelledReason = "已取消读取。"

    /// What the cheap, synchronous inspection decided to do with the file.
    private enum Route {
        case refused(String)
        case richDocument(NSAttributedString.DocumentType)
        case pdf
        case svg
        case image
        case media
        case text
        case systemRender
    }

    private struct Probe {
        let route: Route
        let byteSize: Int64?
        let typeDescription: String
        let format: FileFormat?
    }

    static func load(url: URL) async -> FilePreviewResult {
        let probe = inspect(url: url)

        // The caller cancels a load when the selection moves on, and discards
        // the result. Everything past this point decodes file contents.
        guard !Task.isCancelled else {
            return result(.unavailable(cancelledReason), probe)
        }

        switch probe.route {
        case let .refused(reason):
            return result(.unavailable(reason), probe)

        case .pdf:
            return result(loadPDF(url: url, byteSize: probe.byteSize), probe)

        case .text:
            return textResult(url: url, probe: probe)

        case .media:
            if let info = await MediaInfo.probe(url: url) {
                return result(.media(info), probe)
            }
            return result(await unplayableRendering(url: url, probe: probe), probe)

        case .image:
            // The system service takes formats and sizes this process will not.
            let headline: String
            var note = systemNote
            switch loadImage(url: url, byteSize: probe.byteSize) {
            case let .decoded(content, frameCount):
                return result(content, probe, frameCount: frameCount)
            case .fileTooLarge:
                headline = "此图片超过 \(formattedLimit(maximumImageFileBytes))，未直接解码。"
            case let .frameTooLarge(size):
                headline = "此图片有 \(size.width) × \(size.height) 像素，过大，未直接解码。"
                note = "\(size.width) × \(size.height)  ·  " + systemNote
            case .undecodable:
                headline = "此图片无法解码。"
            }
            let content = await systemRendering(
                url: url, probe: probe, headline: headline, renderedNote: note
            )
            return result(content, probe)

        case .svg:
            let content = await systemRendering(url: url, probe: probe, renderedNote: systemNote)
            // Undrawn, an SVG is still readable as the markup it is.
            if case .unavailable = content, !Task.isCancelled {
                return textResult(url: url, probe: probe)
            }
            return result(content, probe)

        case let .richDocument(documentType):
            if let document = await RichDocumentReader.read(
                url: url,
                type: documentType,
                byteSize: probe.byteSize
            ) {
                return result(.richText(document.text, isTruncated: document.isTruncated), probe)
            }
            // A reader that declined leaves the file to the system, which may
            // still be able to draw it.
            let headline = unreadHeadline(ofDocumentAt: url, type: documentType, byteSize: probe.byteSize)
            let content = await systemRendering(url: url, probe: probe, headline: headline)
            return result(content, probe)

        case .systemRender:
            return result(await systemRendering(url: url, probe: probe), probe)
        }
    }

    /// What kept `RichDocumentReader` from showing a document.
    static func unreadHeadline(
        ofDocumentAt url: URL,
        type: NSAttributedString.DocumentType,
        byteSize: Int64?
    ) -> String {
        if exceeds(byteSize, RichDocumentReader.maximumFileBytes) {
            return "此文档超过 \(formattedLimit(RichDocumentReader.maximumFileBytes))，未直接读取。"
        }
        if RichDocumentReader.inflatesTooFar(url: url, type: type) {
            let limit = formattedLimit(Int64(RichDocumentReader.maximumExpansion))
            return "此文档解压后比文件大出 \(limit) 以上，未直接读取。"
        }
        return "无法从此文档读出文字。"
    }

    /// The system's picture of a recording that turned out not to play after
    /// `load` had said it would.
    static func loadUnplayable(url: URL) async -> FilePreviewResult {
        let probe = inspect(url: url)
        if case let .refused(reason) = probe.route { return result(.unavailable(reason), probe) }
        return result(await unplayableRendering(url: url, probe: probe), probe)
    }

    private static func result(
        _ content: FilePreviewContent,
        _ probe: Probe,
        textEncodingName: String? = nil,
        frameCount: Int = 1
    ) -> FilePreviewResult {
        FilePreviewResult(
            content: content,
            byteSize: probe.byteSize,
            typeDescription: probe.typeDescription,
            textEncodingName: textEncodingName,
            frameCount: frameCount
        )
    }

    private static func exceeds(_ byteSize: Int64?, _ limit: Int64) -> Bool {
        (byteSize ?? 0) > limit
    }

    /// How much of a text file is read, as the metadata line prints it.
    static var formattedTextLimit: String { formattedLimit(Int64(maximumTextBytes)) }

    /// Limits are powers of two, so they are printed in binary units: "64 MB".
    private static func formattedLimit(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }

    // MARK: - Page pictures

    /// Beside a picture that shows all there is to see.
    private static let systemNote = "系统渲染"
    /// Beside a picture of the first page of several.
    private static let systemPageNote = systemNote + " · 首页"

    private enum PagePicture {
        case drawn(NSImage, note: String)
        case missing(reason: String)
    }

    /// A picture of a page FoldPeek cannot typeset, a workbook's sheets, or
    /// the reason there is neither. `headline` says what kept FoldPeek from
    /// showing the file itself and opens that message.
    private static func systemRendering(
        url: URL,
        probe: Probe,
        headline: String = "无法取得此文件的页面图像。",
        renderedNote: String = systemPageNote
    ) async -> FilePreviewContent {
        guard !Task.isCancelled else { return .unavailable(cancelledReason) }

        // A workbook's page image shows one sheet of however many it has, so
        // the sheets are read as well and the pane offers both. They are read
        // alongside the picture: the system service can take its full timeout.
        async let sheets = probe.format?.isWorkbook == true ? WorkbookReader.read(at: url) : nil
        let picture = await pagePicture(
            url: url,
            byteSize: probe.byteSize,
            isContainer: probe.format?.embedsPreview == true,
            renderedNote: renderedNote
        )
        let workbook = await sheets

        switch picture {
        case let .drawn(image, note):
            if let workbook { return .workbook(workbook, page: image, note: note) }
            return .rendered(image, note: note)

        case let .missing(reason):
            if let workbook { return .workbook(workbook, page: nil, note: nil) }
            if !Task.isCancelled {
                let category = FileCategory.of(fileName: url.lastPathComponent)
                PreviewLog.stage("allPathsFailed", outcome: String(describing: category))
            }
            return .unavailable(headline + "\n" + reason)
        }
    }

    private static func unplayableRendering(url: URL, probe: Probe) async -> FilePreviewContent {
        await systemRendering(
            url: url,
            probe: probe,
            headline: "macOS 无法播放此文件。",
            renderedNote: "无法播放，仅显示系统渲染的图像"
        )
    }

    /// Two ways to get the picture, tried in order of how much has to go right.
    ///
    /// The container's own embedded preview comes first: it is already an
    /// image, it is read in this process, and it works regardless of what the
    /// sandbox will let this extension hand to another process. Only when a
    /// file carries no such picture is the system thumbnail service asked —
    /// which is the path that fails when Quick Look's grant cannot be re-vended.
    private static func pagePicture(
        url: URL,
        byteSize: Int64?,
        isContainer: Bool,
        renderedNote: String
    ) async -> PagePicture {
        if isContainer, let image = ContainerPreviewReader.embeddedPreview(at: url) {
            return .drawn(image, note: "内嵌预览 · 首页")
        }

        let reason: String
        switch await SystemPageRenderer.render(url: url, byteSize: byteSize) {
        case let .page(page):
            let image = NSImage(cgImage: page, size: NSSize(width: page.width, height: page.height))
            return .drawn(image, note: renderedNote)
        case .noFile:
            reason = unopenedReason
        case .tooLarge:
            reason = "文件超过 \(formattedLimit(SystemPageRenderer.maximumFileBytes))，未请求系统渲染。"
        case .timedOut:
            reason = "系统渲染超过 \(SystemPageRenderer.timeoutSeconds) 秒仍无结果，已停止等待。"
        case .noPage:
            reason = "系统没有为它生成页面图像，这种类型可能没有渲染器。"
        case .serviceUnreachable:
            reason = "无法连接系统渲染服务。"
        case .cancelled:
            reason = cancelledReason
        }
        return .missing(reason: isContainer ? "它没有内嵌预览。" + reason : reason)
    }

    // MARK: - Routing

    private static func inspect(url: URL) -> Probe {
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey,
            .isSymbolicLinkKey,
            .isAliasFileKey,
            .fileSizeKey,
            .contentTypeKey,
            .localizedTypeDescriptionKey
        ]

        // The directory scan can leave values cached on the URL it handed out,
        // and the file may have changed since. The checks below need the file
        // as it is now.
        var current = url
        current.removeAllCachedResourceValues()
        guard let values = try? current.resourceValues(forKeys: keys), let status = stat(entryAt: url) else {
            return Probe(route: .refused("此条目无法读取。"), byteSize: nil, typeDescription: "项目", format: nil)
        }

        let fileName = url.lastPathComponent
        let format = FileFormat.of(fileName: fileName)
        let route: Route
        var isText: Bool?
        if let reason = refusal(of: values, status: status) {
            route = .refused(reason)
        } else if values.fileSize == 0 {
            route = .refused(emptyFileReason)
        } else {
            route = self.route(for: url, format: format, contentType: values.contentType)
            if case .text = route { isText = true } else { isText = false }
        }

        return Probe(
            route: route,
            byteSize: values.fileSize.map(Int64.init),
            // The name of a link says what it leads to, not what it is.
            typeDescription: values.isSymbolicLink == true ? "符号链接" : FileFormat.kind(
                ofFileNamed: fileName,
                contentType: values.contentType,
                systemDescription: values.localizedTypeDescription,
                isText: isText
            ),
            format: format
        )
    }

    /// Why an entry is not opened at all, whatever is in it: not here, not by
    /// the system on FoldPeek's behalf. Nil for a file that may be read.
    static func refusal(of values: URLResourceValues, status: stat) -> String? {
        // Links and aliases are listed but never followed, here as in the tree.
        // To the system a link counts as an alias too, so it comes first.
        if values.isSymbolicLink == true { return "不跟随符号链接。" }
        if values.isAliasFile == true { return "不跟随替身。" }
        // Directories, sockets, FIFOs, and device nodes.
        if values.isRegularFile != true { return "只有普通文件可以预览。" }
        if status.isDataless { return "此文件尚未下载到本机。\nFoldPeek 不会触发下载。" }
        return nil
    }

    /// Only ever called for a regular file that is not empty.
    private static func route(for url: URL, format: FileFormat?, contentType: UTType?) -> Route {
        // Word-processing formats are matched before the text branch on
        // purpose: RTF conforms to `public.text`, and showing its markup as
        // source is not what anyone means by previewing a document.
        if let documentType = format?.documentType { return .richDocument(documentType) }

        if let contentType {
            if contentType.conforms(to: .pdf) { return .pdf }
            // Ahead of images: SVG is declared as one, but ImageIO cannot read it.
            if contentType.conforms(to: .svg) { return .svg }
            if contentType.conforms(to: .image) { return .image }
            if contentType.conforms(to: .text) { return .text }
        }

        // Files without a text UTType (dotfiles, extension-less scripts) are
        // shown only when a byte sniff says they are plainly textual. It comes
        // before the recordings: macOS declares `.ts` as a video stream, and a
        // playlist would send the player to the addresses written in it.
        let opening = leadingBytes(of: url)
        if looksTextual(opening) { return .text }
        if contentType?.conforms(to: .propertyList) == true, opening.starts(with: PropertyListReader.signature) {
            return .text
        }

        let category = FileCategory.of(fileName: url.lastPathComponent)
        if category == .video || category == .audio { return .media }
        return contentType?.conforms(to: .audiovisualContent) == true ? .media : .systemRender
    }

    /// Enough of the file to tell what it is; empty when it cannot be read.
    private static func leadingBytes(of url: URL) -> Data {
        (try? LocalFile(url: url)?.read(upToCount: sniffByteCount)) ?? Data()
    }

    // MARK: - Text

    private struct ByteOrderMark {
        let bytes: [UInt8]
        let encoding: String.Encoding
        /// How many bytes a character takes at least, and is aligned to.
        let unitWidth: Int
        /// Nil for UTF-8, which the metadata line does not mention.
        let displayName: String?
    }

    /// The UTF-32 marks come first: the little-endian one begins with the
    /// UTF-16 one.
    private static let byteOrderMarks = [
        ByteOrderMark(bytes: [0x00, 0x00, 0xFE, 0xFF], encoding: .utf32BigEndian, unitWidth: 4, displayName: "UTF-32"),
        ByteOrderMark(bytes: [0xFF, 0xFE, 0x00, 0x00], encoding: .utf32LittleEndian, unitWidth: 4, displayName: "UTF-32"),
        ByteOrderMark(bytes: [0xEF, 0xBB, 0xBF], encoding: .utf8, unitWidth: 1, displayName: nil),
        ByteOrderMark(bytes: [0xFE, 0xFF], encoding: .utf16BigEndian, unitWidth: 2, displayName: "UTF-16"),
        ByteOrderMark(bytes: [0xFF, 0xFE], encoding: .utf16LittleEndian, unitWidth: 2, displayName: "UTF-16")
    ]

    /// Encodings Foundation's detector is told to expect, on top of those it
    /// considers by itself.
    private static let suggestedEncodings: [NSNumber] = [
        CFStringEncodings.GB_18030_2000, .big5, .dosKorean
    ].map {
        NSNumber(value: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding($0.rawValue)))
    }

    private static func textResult(url: URL, probe: Probe) -> FilePreviewResult {
        guard let file = LocalFile(url: url) else {
            return result(.unavailable(unopenedReason), probe)
        }

        let sample: TextSample
        do {
            sample = try (probe.format?.showsEnd == true ? readEnd(of: file) : nil) ?? readBeginning(of: file)
        } catch {
            return result(.unavailable("此文件无法读取。"), probe)
        }
        // A file holding only a byte-order mark is as empty as one holding nothing.
        if sample.bytes.isEmpty {
            return result(.unavailable(emptyFileReason), probe)
        }
        // Ordinary text can begin with the same letters as a binary property
        // list, the readme of a parser for one among them. Only what is not
        // text either is a list that cannot be read.
        var unreadList: FilePreviewResult?
        if sample.bytes.starts(with: PropertyListReader.signature) {
            let list = propertyListResult(file: file, probe: probe)
            if case .propertyList = list.content { return list }
            unreadList = list
        }
        guard let decoded = decodeText(sample) else {
            return unreadList ?? result(.unavailable("此文件不是文本内容。"), probe)
        }

        if sample.part == .end {
            return result(.textEnd(decoded.text), probe, textEncodingName: decoded.encodingName)
        }
        let isTruncated = sample.part == .beginning
        if let separator = probe.format?.separator,
           let sheet = DelimitedTextReader.read(
               decoded.text, separatedBy: separator, isTextTruncated: isTruncated
           ) {
            return result(
                .table(sheet, source: decoded.text, isTruncated: isTruncated),
                probe,
                textEncodingName: decoded.encodingName
            )
        }
        return result(
            .text(decoded.text, isTruncated: isTruncated),
            probe,
            textEncodingName: decoded.encodingName
        )
    }

    private static func propertyListResult(file: LocalFile, probe: Probe) -> FilePreviewResult {
        if exceeds(file.byteSize, PropertyListReader.maximumFileBytes) {
            let limit = formattedLimit(PropertyListReader.maximumFileBytes)
            return result(.unavailable("此二进制属性列表超过 \(limit)，未读取。"), probe)
        }
        guard let data = file.contents(upTo: PropertyListReader.maximumFileBytes),
              let list = PropertyListReader.xml(from: data, maximumCharacters: maximumTextBytes)
        else {
            return result(.unavailable("此属性列表无法读取。\n文件可能已损坏。"), probe)
        }
        return result(.propertyList(xml: list.text, isPartial: list.isPartial), probe)
    }

    /// The bytes a text preview is made from, without the byte-order mark that
    /// says how to read them.
    private struct TextSample {
        enum Part {
            case whole
            case beginning
            case end
        }

        let bytes: Data
        let mark: ByteOrderMark?
        let part: Part
    }

    private static func readBeginning(of file: LocalFile) throws -> TextSample {
        // Reads one byte past the cap purely to detect truncation.
        let data = try file.read(upToCount: maximumTextBytes + 1)
        let mark = byteOrderMark(of: data)
        return TextSample(
            bytes: data.prefix(maximumTextBytes).dropFirst(mark?.bytes.count ?? 0),
            mark: mark,
            part: data.count > maximumTextBytes ? .beginning : .whole
        )
    }

    /// The last lines of a file over the cap, from the start of the first whole
    /// one. Nil when the file fits, so there is no end to prefer.
    private static func readEnd(of file: LocalFile) throws -> TextSample? {
        let start = file.byteSize - Int64(maximumTextBytes)
        guard start > 0 else { return nil }

        // The encoding is stated at the beginning, if anywhere.
        let mark = byteOrderMark(of: try file.read(upToCount: 4))
        let unitWidth = mark?.unitWidth ?? 1

        let misalignment = Int(start) % unitWidth
        let aligned = start + Int64((unitWidth - misalignment) % unitWidth)
        let data = try file.read(from: aligned, upToCount: maximumTextBytes)
        return TextSample(
            bytes: droppingPartialLine(data, encoding: mark?.encoding ?? .utf8, unitWidth: unitWidth),
            mark: mark,
            part: .end
        )
    }

    /// Cuts what is left of the line the read started in. When that is all
    /// there is, only what is left of its first character goes.
    private static func droppingPartialLine(
        _ data: Data,
        encoding: String.Encoding,
        unitWidth: Int
    ) -> Data {
        guard let lineFeed = "\n".data(using: encoding) else { return data }
        var searched = data.startIndex
        while let found = data.range(of: lineFeed, in: searched..<data.endIndex), found.upperBound < data.endIndex {
            // The same bytes can also lie across two characters.
            if (found.lowerBound - data.startIndex).isMultiple(of: unitWidth) { return data[found.upperBound...] }
            searched = found.lowerBound + 1
        }
        guard unitWidth == 1 else { return data }
        let strays = data.prefix(3).prefix { $0 & 0xC0 == 0x80 }
        return data.dropFirst(strays.count)
    }

    /// A byte-order mark decides first, then strict UTF-8, and only then
    /// Foundation's encoding detector. Nil means the bytes are not text.
    private static func decodeText(_ sample: TextSample) -> (text: String, encodingName: String?)? {
        let body = sample.bytes
        let mark = sample.mark
        // The read limit can cut the last character, and so can a log that is
        // being written: its end is wherever the writer has got to.
        let isCutShort = sample.part != .whole
        guard mark != nil || looksTextual(body) else { return nil }

        if let text = decodeStrictly(body, as: mark?.encoding ?? .utf8, isCutShort: isCutShort) {
            return (text, mark?.displayName)
        }
        // A UTF-16 or UTF-32 mark that the bytes then contradict.
        if let mark, mark.encoding != .utf8 { return nil }

        // Text that is nearly all UTF-8 with a few damaged bytes stays UTF-8,
        // with U+FFFD for the damage: a legacy code page would accept those
        // bytes and garble everything else.
        let lossy = String(decoding: body, as: UTF8.self)
        if mark != nil || isMostlyUTF8(lossy) { return (lossy, nil) }
        return detectLegacyText(body, isCutShort: isCutShort) ?? (lossy, nil)
    }

    private static func byteOrderMark(of data: Data) -> ByteOrderMark? {
        byteOrderMarks.first { data.starts(with: $0.bytes) }
    }

    /// Strict decoding that forgives one thing: the read limit cutting the last
    /// character in half, which leaves at most three stray bytes.
    private static func decodeStrictly(
        _ data: Data,
        as encoding: String.Encoding,
        isCutShort: Bool
    ) -> String? {
        for stray in 0...(isCutShort ? 3 : 0) {
            if let text = String(data: data.dropLast(stray), encoding: encoding) { return text }
        }
        return nil
    }

    /// True when at least nine in ten non-ASCII characters of a lossy decoding
    /// came through intact. Text in a legacy encoding mostly does not.
    private static func isMostlyUTF8(_ lossy: String) -> Bool {
        var intact = 0
        var damaged = 0
        for scalar in lossy.unicodeScalars where !scalar.isASCII {
            if scalar == "\u{FFFD}" { damaged += 1 } else { intact += 1 }
        }
        return intact > damaged * 9
    }

    private static func detectLegacyText(
        _ data: Data,
        isCutShort: Bool
    ) -> (text: String, encodingName: String?)? {
        // The detector rejects a half character at the end. Spaces, line breaks,
        // and most punctuation sit below "0" and are never part of a multi-byte
        // character, so cutting after one cannot split a character.
        var whole = data
        if isCutShort, let boundary = data.lastIndex(where: { $0 < UInt8(ascii: "0") }) {
            whole = data[...boundary]
        }

        var converted: NSString?
        var usedLossyConversion: ObjCBool = false
        let encoding = NSString.stringEncoding(
            for: whole,
            encodingOptions: [.suggestedEncodingsKey: suggestedEncodings, .allowLossyKey: false],
            convertedString: &converted,
            usedLossyConversion: &usedLossyConversion
        )
        // A detector that gives up can still name an encoding, with no string.
        guard encoding != 0, !usedLossyConversion.boolValue,
              let converted, converted.length > 0
        else { return nil }

        let name = CFStringConvertEncodingToIANACharSetName(
            CFStringConvertNSStringEncodingToEncoding(encoding)
        ) as String?
        return (converted as String, name?.uppercased())
    }

    /// The one rule for telling text from binary: a byte-order mark vouches for
    /// the file; otherwise the leading bytes must hold no NUL and be mostly
    /// printable.
    private static func looksTextual(_ data: Data) -> Bool {
        if byteOrderMark(of: data) != nil { return true }
        let sample = data.prefix(sniffByteCount)
        if sample.isEmpty || sample.contains(0) { return false }

        let printable = sample.reduce(into: 0) { count, byte in
            // Tab, line feed, form feed, carriage return, escape (colour codes
            // in logs), printable ASCII, or any non-ASCII byte.
            if byte == 9 || byte == 10 || byte == 12 || byte == 13 || byte == 27
                || (byte >= 32 && byte < 127) || byte >= 128 {
                count += 1
            }
        }
        return Double(printable) / Double(sample.count) > 0.9
    }

    // MARK: - PDF

    private static func loadPDF(url: URL, byteSize: Int64?) -> FilePreviewContent {
        if exceeds(byteSize, maximumPDFFileBytes) {
            return .unavailable("此 PDF 过大，无法安全预览。")
        }
        // PDFKit would map the file too, but by its path.
        guard let contents = LocalFile(url: url)?.mappedContents(upTo: maximumPDFFileBytes),
              let document = PDFDocument(data: contents)
        else {
            return .unavailable("此 PDF 无法读取。\n文件可能已损坏。")
        }
        // An encrypted document opens, but every page draws blank until it is
        // unlocked, and FoldPeek never asks for a password.
        if document.isLocked {
            return .unavailable("此 PDF 已加密。\nFoldPeek 不会请求密码。")
        }
        guard document.pageCount > 0 else {
            return .unavailable("此 PDF 没有可显示的页面。")
        }
        return .pdf(document, pageCount: document.pageCount)
    }

    // MARK: - Image

    private enum ImageOutcome {
        case decoded(FilePreviewContent, frameCount: Int)
        case fileTooLarge
        /// More pixels than `PictureDecoder` takes in.
        case frameTooLarge(PictureDecoder.FrameSize)
        case undecodable
    }

    private static func loadImage(url: URL, byteSize: Int64?) -> ImageOutcome {
        if exceeds(byteSize, maximumImageFileBytes) { return .fileTooLarge }
        guard let source = PictureDecoder.source(url: url),
              let size = PictureDecoder.frameSize(of: source)
        else { return .undecodable }
        guard PictureDecoder.accepts(size, of: source) else { return .frameTooLarge(size) }
        guard let picture = PictureDecoder.decode(source, maximumPixelSize: maximumImagePixelSize) else {
            return .undecodable
        }

        let image = NSImage(cgImage: picture, size: NSSize(width: picture.width, height: picture.height))
        return .decoded(
            .image(image, pixelWidth: size.width, pixelHeight: size.height),
            frameCount: PictureDecoder.frameCount(of: source)
        )
    }
}
