import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The one way a picture is opened and decoded: from a regular file, through
/// ImageIO, drawn small, and only when its header promises to fit in memory.
///
/// ImageIO still reads the source at full size to draw it small, so the size of
/// the result alone bounds nothing. How much that takes depends on the format,
/// measured here on macOS 27 for a result 2,048 pixels wide:
///
/// - Most formats hold the whole frame, and some hold it twice over: 9 bytes a
///   pixel for GIF and lossless WebP, 36 for a TIFF in 32-bit floating point.
/// - JPEG is decoded a strip at a time and HEIC a row of tiles at a time, which
///   takes 150 MB at 255 megapixels. A HEIC can also be one single tile.
/// - Camera RAW is developed, which takes 800 MB at 12 or 24 megapixels.
///
/// macOS allows a preview extension about 1.3 GB, and the file on show is
/// decoded at the same time as the rows of the index. A limit on each frame is
/// therefore not enough: the large ones also take turns.
enum PictureDecoder {
    /// The largest frame decoded, counted once at the depth and the channels its
    /// header states: 67 megapixels in colour at 8 bits a channel, half that at
    /// 16 bits, a quarter in floating point.
    static let maximumFrameBytes = 256 * 1024 * 1024
    /// Frames up to this size are decoded beside others.
    static let maximumSharedFrameBytes = 64 * 1024 * 1024
    /// Bounds the time a picture takes where its memory does not grow with it.
    /// Above the 200-megapixel cameras of phones.
    static let maximumPixelCount = 256_000_000

    /// Where frames that leave no memory for others are decoded one by one.
    static let largeFrames = DispatchQueue(label: "com.yichenlin.foldpeek.large-frames")

    struct FrameSize: Equatable {
        /// As the picture is shown, after the turn its orientation asks for.
        let width: Int
        let height: Int
    }

    // MARK: - Opening

    private static let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary

    /// The picture in a file. Nil for anything but a regular file of an accepted
    /// size whose contents are on this disk.
    ///
    /// The file is read once and whole, so the limits are checked on the very
    /// bytes that are decoded, whatever happens to the file in the meantime.
    static func source(url: URL) -> CGImageSource? {
        guard let file = LocalFile(url: url), accepts(byteSize: file.byteSize) else { return nil }
        return file.contents(upTo: FilePreviewLoader.maximumImageFileBytes).flatMap(source(data:))
    }

    static func source(data: Data) -> CGImageSource? {
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        // ImageIO leaves the extra channels of a TIFF out of the picture and out
        // of its properties, but not out of memory. The bytes are at hand only
        // here, so such a frame has to be small enough to need no turn later.
        if contentType(of: source) == .tiff, var frame = Frame(of: source) {
            guard let sampleCount = sampleCount(inTIFF: data) else { return nil }
            if sampleCount > frame.channels {
                frame.channels = sampleCount
                guard frame.fits(in: maximumSharedFrameBytes) else { return nil }
            }
        }
        return source
    }

    static func accepts(byteSize: Int64) -> Bool {
        (1...FilePreviewLoader.maximumImageFileBytes).contains(byteSize)
    }

    // MARK: - Limits

    /// The size of the first frame, from the header alone. Nil when the header
    /// gives none, and then the picture is not decoded either.
    static func frameSize(of source: CGImageSource) -> FrameSize? {
        Frame(of: source)?.size
    }

    /// Whether a frame of this size may be decoded.
    static func accepts(_ size: FrameSize, of source: CGImageSource) -> Bool {
        // Divided rather than multiplied, here and in `Frame.fits`: a header can
        // claim a frame whose size overflows.
        guard size.width <= maximumPixelCount / size.height else { return false }
        return Frame(of: source)?.fits(in: maximumFrameBytes) == true
    }

    /// The first frame as its header describes it, and the part of it that
    /// ImageIO holds at a time.
    private struct Frame {
        let size: FrameSize
        let isRAW: Bool
        var channels: Int
        private let bytesPerSample: Int
        private let heldWidth: Int
        private let heldHeight: Int

        init?(of source: CGImageSource) {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0
            else { return nil }

            // EXIF orientations 5 to 8 turn the picture a quarter turn.
            let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
            size = (5...8).contains(orientation)
                ? FrameSize(width: height, height: width)
                : FrameSize(width: width, height: height)

            let hasAlpha = properties[kCGImagePropertyHasAlpha] as? Bool == true
            switch properties[kCGImagePropertyColorModel] as? String {
            case String(kCGImagePropertyColorModelGray): channels = hasAlpha ? 2 : 1
            case String(kCGImagePropertyColorModelCMYK): channels = hasAlpha ? 5 : 4
            // Three colours are padded to four channels when there is no alpha.
            default: channels = 4
            }

            let isFloat = properties[kCGImagePropertyIsFloat] as? Bool == true
            switch properties[kCGImagePropertyDepth] as? Int {
            case let depth? where depth > 32: bytesPerSample = 8
            case let depth? where depth <= 8 && !isFloat: bytesPerSample = 1
            case let depth? where depth <= 16 && !isFloat: bytesPerSample = 2
            // Half floats are widened, and an unknown depth is taken for a wide one.
            default: bytesPerSample = 4
            }

            let type = contentType(of: source)
            isRAW = type?.conforms(to: .rawImage) == true
            let tile = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
            switch type {
            case UTType.jpeg:
                // The tallest row of blocks a JPEG is coded in.
                (heldWidth, heldHeight) = (width, 32)
            case UTType.heic, UTType.heif:
                // The tile can be larger than the picture, which is cut out of it.
                let tileHeight = tile?[kCGImagePropertyTIFFTileLength] as? Int ?? 0
                heldWidth = max(width, tile?[kCGImagePropertyTIFFTileWidth] as? Int ?? 0)
                heldHeight = tileHeight > 0 ? tileHeight : height
            default:
                (heldWidth, heldHeight) = (width, height)
            }
        }

        func fits(in byteCount: Int) -> Bool {
            heldWidth <= byteCount / (channels * bytesPerSample) / heldHeight
        }

        /// Developing even a small RAW takes more than its frame says.
        var leavesRoomForOthers: Bool { !isRAW && fits(in: maximumSharedFrameBytes) }
    }

    /// How many samples a TIFF stores for each pixel of its first picture, which
    /// is the one decoded. Nil when its directory does not say so properly.
    private static func sampleCount(inTIFF data: Data) -> Int? {
        let isBigEndian = data.starts(with: Data("MM".utf8))
        func integer(at offset: Int, byteCount: Int) -> Int? {
            guard offset >= 0, offset <= data.count - byteCount else { return nil }
            let field = data.dropFirst(offset).prefix(byteCount)
            let digits = isBigEndian ? Array(field) : field.reversed()
            return Int(exactly: digits.reduce(UInt64(0)) { $0 << 8 | UInt64($1) })
        }

        // Version 43 is BigTIFF: the same layout with wider counts and offsets.
        let isBigTIFF = integer(at: 2, byteCount: 2) == 43
        let countWidth = isBigTIFF ? 8 : 2
        let entryWidth = isBigTIFF ? 20 : 12
        guard let directory = isBigTIFF ? integer(at: 8, byteCount: 8) : integer(at: 4, byteCount: 4),
              let entryCount = integer(at: directory, byteCount: countWidth)
        else { return nil }

        for index in 0..<entryCount {
            let entry = directory + countWidth + index * entryWidth
            guard let tag = integer(at: entry, byteCount: 2) else { return nil }
            // SamplesPerPixel, which is one 16-bit integer (type 3).
            guard tag == 277 else { continue }
            guard integer(at: entry + 2, byteCount: 2) == 3 else { return nil }
            return integer(at: entry + (isBigTIFF ? 12 : 8), byteCount: 2)
        }
        return 1
    }

    // MARK: - Decoding

    /// The first frame, upright, with its longer side at no more than the given
    /// number of pixels. A smaller picture is not enlarged.
    ///
    /// A large frame waits for the one before it, so this is not for the main
    /// thread. When its turn comes in a task cancelled by then, there is no
    /// picture, and the next one in line does not wait for it.
    static func decode(_ source: CGImageSource, maximumPixelSize: Int) -> CGImage? {
        guard let frame = Frame(of: source), accepts(frame.size, of: source) else { return nil }
        // Always from the picture itself: the thumbnail a camera embeds can be
        // letterboxed, or older than the last edit.
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceShouldCache: false
        ] as CFDictionary
        func draw() -> CGImage? { CGImageSourceCreateThumbnailAtIndex(source, 0, options) }
        if frame.leavesRoomForOthers { return draw() }
        return largeFrames.sync { Task.isCancelled ? nil : draw() }
    }

    /// How many frames an animation has, and 1 for a still picture. Several
    /// images in one file are frames only in the formats that play them: in a
    /// TIFF they are pages, and in an icon the same drawing at other sizes.
    static func frameCount(of source: CGImageSource) -> Int {
        guard [.gif, .png, .webP].contains(contentType(of: source)) else { return 1 }
        return max(CGImageSourceGetCount(source), 1)
    }

    /// What the bytes are, whatever the file is called.
    static func contentType(of source: CGImageSource) -> UTType? {
        CGImageSourceGetType(source).flatMap { UTType($0 as String) }
    }
}
