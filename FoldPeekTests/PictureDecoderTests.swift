import ImageIO
import Testing
import UniformTypeIdentifiers
import zlib

/// Most large pictures here are only headers: how much a frame would take is
/// decided before any of it is read.
@Suite(.timeLimit(.minutes(1)))
struct PictureDecoderTests {
    // MARK: - Limits

    @Test func boundsAFrameByItsBytes() throws {
        // At most 256 MiB, counted at the depth and the channels of the header.
        #expect(try accepts(Self.png(8_192, 8_192, depth: 8, colorType: .rgb)))
        #expect(try !accepts(Self.png(8_192, 8_193, depth: 8, colorType: .rgb)))
        #expect(try accepts(Self.png(8_192, 4_096, depth: 16, colorType: .rgb)))
        #expect(try !accepts(Self.png(8_192, 4_097, depth: 16, colorType: .rgb)))
        #expect(try accepts(Self.png(11_585, 11_585, depth: 16, colorType: .gray)))
        #expect(try !accepts(Self.png(11_585, 11_586, depth: 16, colorType: .gray)))
        #expect(try accepts(TIFFHeader.data(4_096, 4_096, samples: 4, bits: 32, isFloat: true)))
        #expect(try !accepts(TIFFHeader.data(4_096, 4_097, samples: 4, bits: 32, isFloat: true)))
        // Half floats are widened to 32 bits.
        #expect(try !accepts(TIFFHeader.data(4_096, 4_097, samples: 4, bits: 16, isFloat: true)))
    }

    /// Two files of 1 MB that take 1 GB each, or 2 GB when they are one strip.
    @Test(arguments: [16, 8_000])
    func refusesASmallFileThatUnpacksToGigabytes(rowsPerStrip: Int) throws {
        let data = TIFFHeader.data(8_000, 8_000, samples: 4, bits: 32, isFloat: true, rowsPerStrip: rowsPerStrip)

        #expect(try !accepts(data))
        let source = try #require(PictureDecoder.source(data: data))
        #expect(PictureDecoder.decode(source, maximumPixelSize: 52) == nil)
    }

    @Test func boundsThePixelsOfFramesThatTakeLittleMemory() throws {
        #expect(try accepts(Self.png(16_000, 16_000, depth: 1, colorType: .gray)))
        #expect(try !accepts(Self.png(16_000, 16_001, depth: 1, colorType: .gray)))
        // A JPEG is decoded a strip at a time. Phones take 200 megapixels.
        #expect(try accepts(Self.jpeg(claiming: 16_320, 12_240)))
        #expect(try accepts(Self.jpeg(claiming: 16_000, 16_000)))
        #expect(try !accepts(Self.jpeg(claiming: 16_000, 16_001)))
    }

    /// A HEIC is held a row of tiles at a time, so what counts is the tile.
    @Test func boundsAHEICByItsTiles() throws {
        let tiled = try Self.blankPicture(.heic, 8_192, 8_200)
        #expect(try size(of: tiled) == .init(width: 8_192, height: 8_200))
        #expect(try accepts(tiled))

        let single = try Self.heic(claiming: 8_192, 8_200)
        #expect(try size(of: single) == .init(width: 8_192, height: 8_200))
        #expect(try !accepts(single))
    }

    @Test func survivesASizeThatOverflows() throws {
        let source = try #require(PictureDecoder.source(data: Self.png(16, 16, depth: 8, colorType: .rgb)))
        #expect(!PictureDecoder.accepts(.init(width: .max, height: .max), of: source))
    }

    /// ImageIO keeps every channel of a TIFF in memory and reports four.
    @Test(arguments: TIFFHeader.Layout.allCases)
    func countsTheChannelsATIFFDoesNotShow(layout: TIFFHeader.Layout) throws {
        // Masks beside the colours, as Photoshop saves them.
        let masks = TIFFHeader.data(3_000, 2_000, samples: 6, bits: 8, layout: layout)
        #expect(try accepts(masks))
        let bands = TIFFHeader.data(5_000, 5_000, samples: 16, bits: 16, layout: layout)
        #expect(PictureDecoder.source(data: bands) == nil)
        // The same frame without them.
        #expect(try accepts(TIFFHeader.data(5_000, 5_000, samples: 4, bits: 16, layout: layout)))
    }

    @Test func refusesATIFFThatHidesItsChannelCount() {
        let data = TIFFHeader.data(5_000, 5_000, samples: 16, bits: 16, countsSamplesInLongs: true)

        #expect(CGImageSourceCreateWithData(data as CFData, nil) != nil)
        #expect(PictureDecoder.source(data: data) == nil)
    }

    // MARK: - Taking turns

    enum Demanding: CaseIterable {
        /// Large by its header.
        case largeFrame
        /// Small, but developed from what a sensor saw.
        case cameraRAW

        func source() throws -> CGImageSource {
            let data = switch self {
            case .largeFrame: try PictureDecoderTests.blankPicture(.png, 5_000, 4_000)
            case .cameraRAW: ThumbnailProviderTests.cameraRAW()
            }
            return try #require(PictureDecoder.source(data: data))
        }
    }

    @Test(arguments: Demanding.allCases)
    func decodesWhatTakesMuchMemoryOneAtATime(kind: Demanding) throws {
        let small = try #require(PictureDecoder.source(data: Self.blankPicture(.png, 64, 64)))
        let demanding = try kind.source()
        let isDone = DispatchSemaphore(value: 0)

        // While another one has its turn, a small frame is drawn and this one
        // waits, well beyond the time it takes.
        let whileBusy = PictureDecoder.largeFrames.sync {
            #expect(PictureDecoder.decode(small, maximumPixelSize: 52) != nil)
            Thread.detachNewThread {
                #expect(PictureDecoder.decode(demanding, maximumPixelSize: 52) != nil)
                isDone.signal()
            }
            return isDone.wait(timeout: .now() + 1)
        }
        try #require(whileBusy == .timedOut)
        #expect(isDone.wait(timeout: .now() + 30) == .success)
    }

    @Test func passesOverALargeFrameWhoseTaskIsCancelledBeforeItsTurn() async throws {
        let source = try Demanding.largeFrame.source()
        #expect(await Task { PictureDecoder.decode(source, maximumPixelSize: 52) }.value != nil)

        PictureDecoder.largeFrames.suspend()
        let waiting = Task { PictureDecoder.decode(source, maximumPixelSize: 52) }
        waiting.cancel()
        PictureDecoder.largeFrames.resume()
        #expect(await waiting.value == nil)
    }

    // MARK: - Ordinary pictures

    @Test(arguments: [UTType.png, .tiff])
    func decodesSixteenBitsAChannel(type: UTType) throws {
        let source = try #require(PictureDecoder.source(data: Self.picture(type, 600, 400, bits: 16)))
        #expect(PictureDecoder.frameSize(of: source) == .init(width: 600, height: 400))

        let picture = try #require(PictureDecoder.decode(source, maximumPixelSize: 300))
        #expect(picture.width == 300)
        #expect(picture.height == 200)
        #expect(picture.bitsPerComponent == 16)
    }

    @Test func countsTheFramesOfAnAnimationAndDecodesTheFirst() throws {
        let animation = try #require(PictureDecoder.source(data: Self.picture(.gif, 60, 40, count: 3)))
        #expect(PictureDecoder.frameCount(of: animation) == 3)
        #expect(PictureDecoder.decode(animation, maximumPixelSize: 52) != nil)

        let pages = try #require(PictureDecoder.source(data: Self.picture(.tiff, 60, 40, count: 3)))
        #expect(PictureDecoder.frameCount(of: pages) == 1)
        #expect(PictureDecoder.decode(pages, maximumPixelSize: 52) != nil)
    }

    // MARK: - Opening

    @Test func opensOnlyRegularFilesOfAnAcceptedSize() throws {
        try withTemporaryDirectory { directory in
            let picture = directory.appendingPathComponent("picture.png")
            try Self.picture(.png, 60, 40).write(to: picture)
            #expect(PictureDecoder.source(url: picture) != nil)

            let link = directory.appendingPathComponent("link.png")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: picture)
            let empty = directory.appendingPathComponent("empty.png")
            try Data().write(to: empty)
            let oversized = directory.appendingPathComponent("oversized.png")
            try FileManager.default.copyItem(at: picture, to: oversized)
            let handle = try FileHandle(forWritingTo: oversized)
            try handle.truncate(atOffset: UInt64(FilePreviewLoader.maximumImageFileBytes) + 1)
            try handle.close()

            for url in [link, directory, empty, oversized, directory.appendingPathComponent("missing.png")] {
                #expect(PictureDecoder.source(url: url) == nil, "\(url.lastPathComponent)")
            }
        }
    }

    @Test func doesNotWaitForAPipe() throws {
        try withTemporaryDirectory { directory in
            let pipe = directory.appendingPathComponent("pipe.png")
            try #require(mkfifo(pipe.path, 0o600) == 0)
            let isDone = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                #expect(PictureDecoder.source(url: pipe) == nil)
                isDone.signal()
            }

            #expect(isDone.wait(timeout: .now() + 10) == .success)
            // Lets go of a reader that does wait.
            close(open(pipe.path, O_WRONLY | O_NONBLOCK))
        }
    }

    /// The name can point at something else between one look and the next.
    @Test func neverDrawsALinkSwappedInWhileOpening() throws {
        try withTemporaryDirectory { directory in
            let own = directory.appendingPathComponent("own.png")
            try Self.picture(.png, 20, 20).write(to: own)
            let foreign = directory.appendingPathComponent("foreign.png")
            try Self.picture(.png, 40, 10).write(to: foreign)
            let link = directory.appendingPathComponent("link.png")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: foreign)

            let hasEnded = DispatchSemaphore(value: 0)
            let swapping = Thread {
                while !Thread.current.isCancelled { renamex_np(own.path, link.path, UInt32(RENAME_SWAP)) }
                hasEnded.signal()
            }
            swapping.start()
            // The folder cannot be removed while names in it still change.
            defer {
                swapping.cancel()
                hasEnded.wait()
            }

            var drawn = 0
            for _ in 0..<3_000 {
                guard let source = PictureDecoder.source(url: own),
                      let picture = PictureDecoder.decode(source, maximumPixelSize: 52)
                else { continue }
                drawn += 1
                try #require(picture.width == 20 && picture.height == 20)
            }
            #expect(drawn > 0)
        }
    }

    /// The limits were checked on what the file held when it was opened.
    @Test func decodesWhatWasCheckedWhenTheFileChangesAfterwards() throws {
        try withTemporaryDirectory { directory in
            let url = directory.appendingPathComponent("picture.tiff")
            let contents = try Self.picture(.tiff, 1_000, 800)
            try contents.write(to: url)
            let source = try #require(PictureDecoder.source(url: url))
            #expect(!url.isOpenInThisProcess)

            let handle = try FileHandle(forWritingTo: url)
            try handle.write(contentsOf: Data(count: contents.count))
            try handle.close()

            #expect(PictureDecoder.decode(source, maximumPixelSize: 50)?.height == 40)
        }
    }

    // MARK: - Helpers

    private func size(of data: Data) throws -> PictureDecoder.FrameSize {
        let source = try #require(PictureDecoder.source(data: data))
        return try #require(PictureDecoder.frameSize(of: source))
    }

    private func accepts(_ data: Data) throws -> Bool {
        let source = try #require(PictureDecoder.source(data: data))
        let size = try #require(PictureDecoder.frameSize(of: source))
        return PictureDecoder.accepts(size, of: source)
    }

    // MARK: - Samples

    private enum PNGColor: UInt8 {
        case gray = 0, rgb = 2

        var channels: Int { self == .gray ? 1 : 3 }
    }

    /// The header of a PNG, and no picture.
    private static func png(_ width: Int, _ height: Int, depth: UInt8, colorType: PNGColor) -> Data {
        func integer(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
        func chunk(_ type: String, _ contents: Data) -> Data {
            let body = Data(type.utf8) + contents
            let sum = body.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt(body.count)) }
            return integer(UInt32(contents.count)) + body + integer(UInt32(sum))
        }
        let size = integer(UInt32(width)) + integer(UInt32(height))
        let header = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
            + chunk("IHDR", size + Data([depth, colorType.rawValue, 0, 0, 0]))
            + chunk("IDAT", Data([0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]))
            + chunk("IEND", Data())
        return header + padding(width * height * Int(depth) * colorType.channels / 8)
    }

    /// ImageIO disbelieves a file that would compress its picture better than
    /// about a thousand to one.
    private static func padding(_ frameBytes: Int) -> Data { Data(count: frameBytes / 1_000) }

    /// A small JPEG whose frame header claims another size.
    private static func jpeg(claiming width: Int, _ height: Int) throws -> Data {
        var data = try picture(.jpeg, 64, 64)
        let header = try #require(data.range(of: Data([0xFF, 0xC0, 0x00, 0x11, 0x08])))
        data.replaceSubrange(header.upperBound..<(header.upperBound + 4), with: [
            UInt8(height >> 8), UInt8(height & 0xFF), UInt8(width >> 8), UInt8(width & 0xFF)
        ])
        return data + padding(width * height * 3)
    }

    /// A small HEIC, too small for tiles, that claims another size.
    private static func heic(claiming width: Int, _ height: Int) throws -> Data {
        var data = try picture(.heic, 64, 64)
        let box = try #require(data.range(of: Data("ispe".utf8) + Data(count: 4)))
        let size = [width, height].flatMap { withUnsafeBytes(of: UInt32($0).bigEndian, Array.init) }
        data.replaceSubrange(box.upperBound..<(box.upperBound + size.count), with: size)
        return data
    }

    private static func picture(
        _ type: UTType,
        _ width: Int,
        _ height: Int,
        bits: Int = 8,
        count: Int = 1
    ) throws -> Data {
        let order: CGBitmapInfo = bits == 16 ? .byteOrder16Little : []
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: bits, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | order.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        let image = try #require(context.makeImage())
        return try encode(image, as: type, count: count)
    }

    /// All white, in colour, and made from one bit a pixel.
    private static func blankPicture(_ type: UTType, _ width: Int, _ height: Int) throws -> Data {
        let bytesPerRow = (width + 7) / 8
        let bits = Data(count: bytesPerRow * height)
        let provider = try #require(CGDataProvider(data: bits as CFData))
        let palette = try #require(CGColorSpace(
            indexedBaseSpace: CGColorSpaceCreateDeviceRGB(), last: 1, colorTable: [255, 255, 255, 0, 0, 0]
        ))
        let image = try #require(CGImage(
            width: width, height: height, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: bytesPerRow,
            space: palette, bitmapInfo: [], provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        return try encode(image, as: type)
    }

    private static func encode(_ image: CGImage, as type: UTType, count: Int = 1) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(data, type.identifier as CFString, count, nil)
        )
        for _ in 0..<count { CGImageDestinationAddImage(destination, image, nil) }
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }
}

extension URL {
    /// Whether this process holds a descriptor on the file.
    var isOpenInThisProcess: Bool {
        guard let path = realpath(path, nil) else { return false }
        defer { free(path) }
        var name = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        return (0..<getdtablesize()).contains { descriptor in
            fcntl(descriptor, F_GETPATH, &name) == 0 && strcmp(name, path) == 0
        }
    }
}

/// The directory of a compressed TIFF, and no picture.
enum TIFFHeader {
    enum Layout: CaseIterable {
        case littleEndian, bigEndian, bigTIFF
    }

    static func data(
        _ width: Int,
        _ height: Int,
        samples: Int,
        bits: Int,
        isFloat: Bool = false,
        rowsPerStrip: Int? = nil,
        layout: Layout = .littleEndian,
        countsSamplesInLongs: Bool = false
    ) -> Data {
        let isBig = layout == .bigTIFF
        let offsetWidth = isBig ? 8 : 4
        func integer(_ value: Int, _ byteCount: Int) -> Data {
            let digits = withUnsafeBytes(of: value.littleEndian, Array.init).prefix(byteCount)
            return Data(layout == .bigEndian ? digits.reversed() : Array(digits))
        }

        let rows = rowsPerStrip ?? height
        let strips = (height + rows - 1) / rows
        let short = 3, long = 4
        let fields: [(tag: Int, type: Int, values: [Int])] = [
            (256, long, [width]),
            (257, long, [height]),
            (258, short, Array(repeating: bits, count: samples)),
            (259, short, [8]), // Deflate
            (262, short, [2]), // RGB
            (273, long, Array(repeating: 8, count: strips)), // Where each strip is
            (277, countsSamplesInLongs ? long : short, [samples]),
            (278, long, [rows]),
            (279, long, Array(repeating: 8, count: strips)), // How long it is
            (338, short, Array(repeating: 0, count: samples - 3)),
            (339, short, Array(repeating: isFloat ? 3 : 1, count: samples))
        ]

        var directory = integer(fields.count, isBig ? 8 : 2)
        // Values too long for their field follow the directory.
        var overflow = Data()
        let start = isBig ? 16 : 8
        let end = start + directory.count + fields.count * (isBig ? 20 : 12) + offsetWidth
        for (tag, type, values) in fields {
            directory += integer(tag, 2) + integer(type, 2) + integer(values.count, offsetWidth)
            let contents = values.reduce(into: Data()) { $0 += integer($1, type == short ? 2 : 4) }
            if contents.count <= offsetWidth {
                directory += contents + Data(count: offsetWidth - contents.count)
            } else {
                directory += integer(end + overflow.count, offsetWidth)
                overflow += contents
            }
        }

        let version = isBig ? integer(43, 2) + integer(8, 4) : integer(42, 2)
        return Data((layout == .bigEndian ? "MM" : "II").utf8) + version + integer(start, offsetWidth)
            + directory + Data(count: offsetWidth) + overflow
    }
}
