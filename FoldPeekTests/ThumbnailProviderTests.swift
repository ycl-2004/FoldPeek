import AppKit
import ImageIO
import Testing
import UniformTypeIdentifiers

/// Sample pictures are 200 × 100: red on the left half, blue on the right.
@MainActor
final class ThumbnailProviderTests {
    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FoldPeekTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - Drawing

    @Test(arguments: ["png", "jpg", "heic", "gif", "tiff", "webp"])
    func drawsAPictureAtTheRequestedSize(pathExtension: String) async throws {
        let entry = try entry(for: try writePicture("sample.\(pathExtension)"))

        let image = try #require(await thumbnail(for: entry, pointSize: 26, scale: 2, from: ThumbnailProvider()))

        #expect(image.size == NSSize(width: 26, height: 13))
        let picture = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(picture.width == 52)
        #expect(picture.height == 26)
        #expect(Self.color(of: picture, atX: 0.25, y: 0.5) == .red)
        #expect(Self.color(of: picture, atX: 0.75, y: 0.5) == .blue)
    }

    @Test func appliesTheOrientationTheFileRecords() async throws {
        // Orientation 6 is shown a quarter turn clockwise: left becomes top.
        let entry = try entry(for: try writePicture("turned.jpg", orientation: 6))

        let image = try #require(await thumbnail(for: entry, pointSize: 26, scale: 2, from: ThumbnailProvider()))

        #expect(image.size == NSSize(width: 13, height: 26))
        let picture = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(Self.color(of: picture, atX: 0.5, y: 0.25) == .red)
        #expect(Self.color(of: picture, atX: 0.5, y: 0.75) == .blue)
    }

    @Test func doesNotEnlargeASmallPicture() async throws {
        let entry = try entry(for: try writePicture("icon.png", width: 16, height: 8))

        let image = try #require(await thumbnail(for: entry, pointSize: 26, scale: 2, from: ThumbnailProvider()))

        #expect(image.size == NSSize(width: 16, height: 8))
    }

    // MARK: - Refusing

    @Test func refusesWhatIsNotAPictureFileWithoutDecoding() async throws {
        let picture = try writePicture("picture.png")
        let link = directory.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: picture)
        let folder = directory.appendingPathComponent("folder.png", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let refused = [
            link,
            folder,
            try write(Data("<svg xmlns=\"http://www.w3.org/2000/svg\"/>".utf8), named: "vector.svg"),
            try write(Self.pdf(), named: "page.pdf"),
            try write(Data("text".utf8), named: "notes.txt"),
            try write(Data("RAW is refused by its name".utf8), named: "camera.dng"),
            try write(Data(), named: "empty.png"),
            try writeOversizedPicture("oversized.png")
        ]
        let decoder = RecordingDecoder()
        let provider = ThumbnailProvider(decode: decoder.decode)

        for url in refused {
            let entry = try entry(for: url)
            #expect(await thumbnail(for: entry, from: provider) == nil, "\(url.lastPathComponent)")
        }

        #expect(decoder.started == 0)
    }

    /// The scan's word is not enough: a file can change after it was listed,
    /// and its name need not match its contents.
    @Test func decoderChecksTheFileItself() throws {
        let picture = try writePicture("picture.png")
        let link = directory.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: picture)
        let cameraRAW = try write(Self.cameraRAW(), named: "raw.tif")
        #expect(Self.imageIODraws(cameraRAW))
        let refused = [
            link,
            directory,
            directory.appendingPathComponent("missing.png"),
            try write(Self.pdf(), named: "pdf.png"),
            cameraRAW,
            try write(Data("not a picture".utf8), named: "text.png"),
            try writeOversizedPicture("oversized.png")
        ]

        #expect(ThumbnailDecoder.decode(url: picture, maximumPixelSize: 52) != nil)
        for url in refused {
            #expect(ThumbnailDecoder.decode(url: url, maximumPixelSize: 52) == nil, "\(url.lastPathComponent)")
        }
    }

    @Test func refusesAFrameThatDoesNotFitInMemory() throws {
        let header = TIFFHeader.data(8_000, 8_000, samples: 4, bits: 32, isFloat: true)
        #expect(ThumbnailDecoder.decode(url: try write(header, named: "float.tif"), maximumPixelSize: 52) == nil)
    }

    /// The failure would be remembered after the file has arrived.
    @Test func leavesAFileInTheCloudAlone() async throws {
        var entry = try entry(for: try writePicture("picture.png"))
        let decoder = RecordingDecoder()
        let provider = ThumbnailProvider(decode: decoder.decode)

        entry.isCloudPlaceholder = true
        #expect(await thumbnail(for: entry, from: provider) == nil)
        #expect(decoder.started == 0)

        entry.isCloudPlaceholder = false
        #expect(await thumbnail(for: entry, from: provider) != nil)
    }

    // MARK: - Caching

    @Test func answersFromTheCacheBeforeReturning() async throws {
        let url = try writePicture("picture.png")
        let scanned = try entry(for: url)
        let decoder = RecordingDecoder()
        let provider = ThumbnailProvider(decode: decoder.decode)
        #expect(await thumbnail(for: scanned, from: provider) != nil)
        #expect(decoder.started == 1)

        var answer: NSImage?
        let request = provider.requestThumbnail(for: scanned, pointSize: 26, scale: 2) { answer = $0 }

        #expect(request == nil)
        #expect(answer != nil)
        #expect(decoder.started == 1)

        // Another size, and another version of the file, are other pictures.
        #expect(await thumbnail(for: scanned, pointSize: 40, from: provider) != nil)
        #expect(decoder.started == 2)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceReferenceDate: 0)],
            ofItemAtPath: url.path
        )
        #expect(await thumbnail(for: try entry(for: url), from: provider) != nil)
        #expect(decoder.started == 3)
    }

    @Test func remembersThatAFileHasNoPicture() async throws {
        let entry = try entry(for: try write(Data("not a picture".utf8), named: "text.png"))
        let decoder = RecordingDecoder()
        let provider = ThumbnailProvider(decode: decoder.decode)

        #expect(await thumbnail(for: entry, from: provider) == nil)
        #expect(await thumbnail(for: entry, from: provider) == nil)

        #expect(decoder.started == 1)
    }

    // MARK: - Cancelling

    @Test(.timeLimit(.minutes(1)))
    func aCancelledRequestIsNeverAnswered() async throws {
        let limit = ThumbnailProvider.maximumConcurrentDecodes
        let entries = try (0..<(limit * 2 + 2)).map { try entry(for: try writePicture("\($0).png")) }
        let decoder = RecordingDecoder(allowed: 0)
        let provider = ThumbnailProvider(decode: decoder.decode)
        var answered: Set<String> = []
        func request(_ entry: IndexedEntry) -> ThumbnailProvider.Request? {
            provider.requestThumbnail(for: entry, pointSize: 26, scale: 2) { _ in answered.insert(entry.name) }
        }

        // Every slot is taken, then two more requests wait their turn.
        let running = entries[..<limit].map(request)
        let waiting = request(entries[limit])
        var released = request(entries[limit + 1])
        await decoder.waitUntilStarted(limit)
        #expect(released != nil)

        running.forEach { $0?.cancel() }
        waiting?.cancel()
        released = nil
        decoder.allow(limit)

        // Once later requests hold every slot, the cancelled ones are over.
        let later = entries[(limit + 2)...].map(request)
        await decoder.waitUntilStarted(limit * 2)
        decoder.allow(.max)
        while answered.count < later.count { await Task.yield() }

        #expect(answered == Set(entries[(limit + 2)...].map(\.name)))
        #expect(decoder.started == limit * 2)
    }

    enum Withdrawal: CaseIterable {
        case cancelling, releasing, askingForAnotherRow
    }

    /// The decode is over and its answer waits for the main thread, which gives
    /// the row to another file first. That one has no picture to put in place of
    /// a wrong one.
    @Test(.timeLimit(.minutes(1)), arguments: Withdrawal.allCases)
    func aRowThatMovedOnNeverReceivesTheOldPicture(withdrawal: Withdrawal) async throws {
        let picture = try entry(for: try writePicture("picture.png"))
        let notes = try entry(for: try write(Data("text".utf8), named: "notes.txt"))
        let slots = SlotFiller(count: ThumbnailProvider.maximumConcurrentDecodes)
        let provider = ThumbnailProvider(decode: slots.decode)
        let others = try slots.names.map { try entry(for: try writePicture($0)) }

        var shown: NSImage?
        var row = provider.requestThumbnail(for: picture, pointSize: 26, scale: 2) { shown = $0 }
        #expect(row != nil)
        // The last of these starts only in the slot the picture has left.
        let filling = others.map { provider.requestThumbnail(for: $0, pointSize: 26, scale: 2) { _ in } }
        slots.blockUntilAllStarted()

        switch withdrawal {
        case .cancelling:
            row?.cancel()
        case .releasing:
            row = nil
        case .askingForAnotherRow:
            row = provider.requestThumbnail(for: notes, pointSize: 26, scale: 2) { shown = $0 }
        }
        // The main queue is first in, first out.
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }

        #expect(shown == nil)
        slots.release()
        withExtendedLifetime((row, filling)) {}
    }

    // MARK: - Concurrency

    @Test func decodesAFewFilesAtATime() async throws {
        let picture = try writePicture("picture.png")
        let entries = try (0..<200).map { index in
            let copy = directory.appendingPathComponent("copy \(index).png")
            try FileManager.default.copyItem(at: picture, to: copy)
            return try entry(for: copy)
        }
        let decoder = RecordingDecoder()

        let images = await thumbnails(for: entries, from: ThumbnailProvider(decode: decoder.decode))

        #expect(images.count == 200)
        #expect(decoder.started == 200)
        #expect(decoder.peak <= ThumbnailProvider.maximumConcurrentDecodes)
    }

    @Test func decodesARepeatedFileAtMostOncePerSlot() async throws {
        let entry = try entry(for: try writePicture("picture.png"))
        let decoder = RecordingDecoder()

        let images = await thumbnails(
            for: Array(repeating: entry, count: 200),
            from: ThumbnailProvider(decode: decoder.decode)
        )

        #expect(images.count == 200)
        #expect(decoder.started <= ThumbnailProvider.maximumConcurrentDecodes)
    }

    // MARK: - Asking

    private func thumbnail(
        for entry: IndexedEntry,
        pointSize: CGFloat = 26,
        scale: CGFloat = 2,
        from provider: ThumbnailProvider
    ) async -> NSImage? {
        var request: ThumbnailProvider.Request?
        let image = await withCheckedContinuation { continuation in
            request = provider.requestThumbnail(for: entry, pointSize: pointSize, scale: scale) { image in
                MainActor.assertIsolated()
                continuation.resume(returning: image)
            }
        }
        // Held until here: letting go of a request cancels it.
        withExtendedLifetime(request) {}
        return image
    }

    /// Asks for all of them at once.
    private func thumbnails(for entries: [IndexedEntry], from provider: ThumbnailProvider) async -> [NSImage] {
        var images: [NSImage] = []
        var requests: [ThumbnailProvider.Request?] = []
        await withCheckedContinuation { continuation in
            var remaining = entries.count
            requests = entries.map { entry in
                provider.requestThumbnail(for: entry, pointSize: 26, scale: 2) { image in
                    if let image { images.append(image) }
                    remaining -= 1
                    if remaining == 0 { continuation.resume() }
                }
            }
        }
        withExtendedLifetime(requests) {}
        return images
    }

    private func entry(for url: URL) throws -> IndexedEntry {
        // A URL keeps the values it has read, and some files change here.
        var url = url
        url.removeAllCachedResourceValues()
        return IndexedEntry(url: url, values: try url.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey
        ]))
    }

    // MARK: - Sample files

    private func write(_ data: Data, named name: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func writePicture(
        _ name: String,
        width: Int = 200,
        height: Int = 100,
        orientation: Int = 1
    ) throws -> URL {
        let pathExtension = (name as NSString).pathExtension
        // ImageIO reads WebP and does not write it.
        if pathExtension == "webp" {
            return try write(try #require(Data(base64Encoded: Self.webP)), named: name)
        }

        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        return try write(
            try #require(context.makeImage()),
            named: name,
            type: try #require(UTType(filenameExtension: pathExtension)),
            properties: [kCGImagePropertyOrientation: orientation]
        )
    }

    /// A valid picture followed by a hole, which takes the file over the limit
    /// without taking up the disk.
    private func writeOversizedPicture(_ name: String) throws -> URL {
        let url = try writePicture(name)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(FilePreviewLoader.maximumImageFileBytes) + 1)
        return url
    }

    private func write(
        _ image: CGImage,
        named name: String,
        type: UTType,
        properties: [CFString: Any] = [:]
    ) throws -> URL {
        let url = directory.appendingPathComponent(name)
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        return url
    }

    private static func pdf() throws -> Data {
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 200, height: 100)
        let consumer = try #require(CGDataConsumer(data: data))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &page, nil))
        context.beginPDFPage(nil)
        context.fill(page)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// The least that ImageIO develops as camera RAW: a DNG with one flat frame.
    nonisolated static func cameraRAW() -> Data {
        let side: UInt32 = 256
        let samples = Data(repeating: 0x80, count: Int(side * side) * 2)
        let fieldCount: UInt16 = 8
        let samplesOffset = 8 + 2 + UInt32(fieldCount) * 12 + 4

        var file = Data()
        func append<Value: FixedWidthInteger>(_ value: Value) {
            withUnsafeBytes(of: value.littleEndian) { file.append(contentsOf: $0) }
        }
        func appendField(tag: UInt16, type: UInt16 = 4, count: UInt32 = 1, value: UInt32) {
            append(tag)
            append(type)
            append(count)
            append(value)
        }

        file.append(contentsOf: [0x49, 0x49, 0x2A, 0x00])
        append(UInt32(8))
        append(fieldCount)
        appendField(tag: 254, value: 0) // Full-resolution frame
        appendField(tag: 256, value: side) // Width
        appendField(tag: 257, value: side) // Height
        appendField(tag: 259, type: 3, value: 1) // Uncompressed
        appendField(tag: 262, type: 3, value: 32_803) // Colour filter array
        appendField(tag: 273, value: samplesOffset)
        appendField(tag: 279, value: UInt32(samples.count))
        appendField(tag: 50_706, type: 1, count: 4, value: 0x0401) // DNG 1.4
        append(UInt32(0))
        return file + samples
    }

    /// Whether a file is refused by choice rather than for being unreadable.
    private static func imageIODraws(_ url: URL) -> Bool {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true] as CFDictionary
        return CGImageSourceCreateWithURL(url as CFURL, nil)
            .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options) } != nil
    }

    // MARK: - Reading pixels

    private enum Ink {
        case red, blue, other
    }

    /// The colour at a position given as fractions from the top left corner.
    private static func color(of image: CGImage, atX x: CGFloat, y: CGFloat) -> Ink {
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { bytes in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return }
            let width = CGFloat(image.width)
            let height = CGFloat(image.height)
            context.draw(image, in: CGRect(x: -x * width, y: (y - 1) * height, width: width, height: height))
        }
        // Lossy formats and colour matching move the values a little.
        switch (pixel[0], pixel[2]) {
        case (200..., ...60): return .red
        case (...60, 200...): return .blue
        default: return .other
        }
    }

    private static let webP = "UklGRigAAABXRUJQVlA4TBwAAAAvx8AYABASJP7/bmb+57//E1CLuch//Md//Gcr"
}

/// The real decoder, counted, and held back on demand.
private final class RecordingDecoder: @unchecked Sendable {
    private let condition = NSCondition()
    private var allowedCount: Int
    private var startedCount = 0
    private var runningCount = 0
    private var peakCount = 0

    /// Decodes beyond the first `allowed` start, and then wait.
    init(allowed: Int = .max) {
        allowedCount = allowed
    }

    var started: Int { condition.withLock { startedCount } }
    /// The most decodes that ran at the same time.
    var peak: Int { condition.withLock { peakCount } }

    @Sendable func decode(url: URL, maximumPixelSize: Int) -> CGImage? {
        condition.withLock {
            startedCount += 1
            runningCount += 1
            peakCount = max(peakCount, runningCount)
            let position = startedCount
            while position > allowedCount { condition.wait() }
        }
        defer { condition.withLock { runningCount -= 1 } }
        return ThumbnailDecoder.decode(url: url, maximumPixelSize: maximumPixelSize)
    }

    func allow(_ count: Int) {
        condition.withLock {
            allowedCount = count
            condition.broadcast()
        }
    }

    func waitUntilStarted(_ count: Int) async {
        while started < count { await Task.yield() }
    }
}

/// Draws one file at once, and holds up as many others as there are slots.
private final class SlotFiller: @unchecked Sendable {
    let names: [String]
    private let started = DispatchSemaphore(value: 0)
    private let held = DispatchSemaphore(value: 0)

    init(count: Int) {
        names = (0..<count).map { "slot \($0).png" }
    }

    @Sendable func decode(url: URL, maximumPixelSize: Int) -> CGImage? {
        if names.contains(url.lastPathComponent) {
            started.signal()
            held.wait()
        }
        return ThumbnailDecoder.decode(url: url, maximumPixelSize: maximumPixelSize)
    }

    /// Keeps the calling thread from doing anything else in the meantime.
    func blockUntilAllStarted() {
        names.forEach { _ in started.wait() }
    }

    func release() {
        names.forEach { _ in held.signal() }
    }
}
