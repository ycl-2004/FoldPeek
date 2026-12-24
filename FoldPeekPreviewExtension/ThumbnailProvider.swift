import AppKit
import Foundation
import UniformTypeIdentifiers

/// Small pictures for the image rows of the index list.
///
/// A cell asks when it is configured, keeps the request it gets back, and
/// cancels it in `prepareForReuse`. Decoding happens in this process, off the
/// main thread, a few files at a time, and the results are held in memory only.
///
/// There is one kind of failure: no picture. A row then keeps the coloured mark
/// it already shows, so nothing here explains why a file was passed over.
@MainActor
final class ThumbnailProvider {
    /// Draws one file at no more than the given number of pixels on its longer
    /// side. Called off the main thread.
    typealias Decoder = @Sendable (_ url: URL, _ maximumPixelSize: Int) -> CGImage?

    /// A running decode cannot be interrupted, so this is also how many slow
    /// files it takes to hold up the rows behind them.
    nonisolated static let maximumConcurrentDecodes = 2
    /// Many screens of rows. At the index's size, about 11 KB each, this limit
    /// is met before the next one.
    private static let maximumCachedThumbnails = 1_000
    /// Bounds the cache when larger thumbnails are asked for.
    private static let maximumCachedBytes = 16 * 1024 * 1024

    private let decode: Decoder
    /// The system may empty it when memory runs short. A row then waits for a
    /// decode again, and nothing else changes.
    private let cache = NSCache<NSString, CachedThumbnail>()
    private let queue = OperationQueue()

    init(decode: @escaping Decoder = ThumbnailDecoder.decode) {
        self.decode = decode
        cache.countLimit = Self.maximumCachedThumbnails
        cache.totalCostLimit = Self.maximumCachedBytes
        queue.maxConcurrentOperationCount = Self.maximumConcurrentDecodes
        // The file being previewed is what the reader waits for; thumbnails
        // give way to it.
        queue.qualityOfService = .utility
    }

    /// Asks for a picture that fits a square of `pointSize` points on a display
    /// of the given scale. One smaller than that is not enlarged.
    ///
    /// `completion` runs on the main thread, once, unless the request is
    /// cancelled first. When the answer is already known — the file is not a
    /// picture, or it is cached — it runs before this method returns, so a
    /// reused row never flashes its mark, and there is no request to keep.
    ///
    /// The request lives only as long as it is referenced: letting go of it
    /// cancels it. `completion` should hold its cell weakly.
    func requestThumbnail(
        for entry: IndexedEntry,
        pointSize: CGFloat,
        scale: CGFloat,
        completion: @escaping @MainActor (NSImage?) -> Void
    ) -> Request? {
        guard Self.isCandidate(entry) else {
            completion(nil)
            return nil
        }

        let pixelSize = Int((pointSize * scale).rounded(.up))
        let key = Self.cacheKey(for: entry, pixelSize: pixelSize)
        if let known = cache.object(forKey: key) {
            completion(known.image(fitting: pointSize))
            return nil
        }

        let request = Request { completion($0.image(fitting: pointSize)) }
        let operation = DecodeOperation(
            key: key,
            cache: cache,
            decode: { [decode, url = entry.url] in decode(url, pixelSize) },
            deliver: { [weak request] in request?.answer(with: $0) }
        )
        request.operation = operation
        queue.addOperation(operation)
        return request
    }

    /// What the directory scan already says about a file, checked without
    /// touching the disk. `PictureDecoder` checks the file itself.
    ///
    /// One that is still in the cloud is not asked for: its failure would be
    /// remembered, and downloading a file changes neither its date nor its size.
    private static func isCandidate(_ entry: IndexedEntry) -> Bool {
        guard !entry.isSymbolicLink, !entry.isDirectory, !entry.isCloudPlaceholder,
              let size = entry.size, PictureDecoder.accepts(byteSize: size)
        else { return false }
        return ThumbnailDecoder.accepts(UTType(filenameExtension: entry.url.pathExtension))
    }

    /// The date and the size retire a thumbnail when its file changes. The path
    /// comes last, because it is the only part that can contain the separator.
    private static func cacheKey(for entry: IndexedEntry, pixelSize: Int) -> NSString {
        let modified = entry.modificationDate?.timeIntervalSinceReferenceDate ?? 0
        return "\(pixelSize)|\(entry.size ?? 0)|\(modified)|\(entry.url.path)" as NSString
    }

    /// A thumbnail that has been asked for and not delivered yet.
    ///
    /// It holds the only way to answer. The decode reaches it weakly and on the
    /// main thread, so a request that is gone or cancelled there hears nothing,
    /// even when its decode has already finished: an operation that is over can
    /// no longer be cancelled.
    @MainActor
    final class Request {
        private var completion: ((CachedThumbnail) -> Void)?
        fileprivate weak var operation: Operation?

        fileprivate init(completion: @escaping (CachedThumbnail) -> Void) {
            self.completion = completion
        }

        deinit { operation?.cancel() }

        /// The completion does not run afterwards. A decode that has not started
        /// never does; one that has runs to its end and is cached for the next
        /// row that asks.
        func cancel() {
            completion = nil
            operation?.cancel()
        }

        fileprivate func answer(with thumbnail: CachedThumbnail) {
            let completion = completion
            self.completion = nil
            completion?(thumbnail)
        }
    }
}

/// A finished decode. Files without a picture are remembered too, so scrolling
/// past a damaged one does not read it again.
private final class CachedThumbnail: Sendable {
    let picture: CGImage?

    init(picture: CGImage?) {
        self.picture = picture
    }

    var byteCount: Int {
        picture.map { $0.bytesPerRow * $0.height } ?? 0
    }

    /// Sized in points to fit the square. A picture with fewer pixels than the
    /// square has points is shown at one pixel to the point.
    func image(fitting pointSize: CGFloat) -> NSImage? {
        guard let picture else { return nil }
        let width = CGFloat(picture.width)
        let height = CGFloat(picture.height)
        let ratio = min(1, pointSize / max(width, height))
        return NSImage(cgImage: picture, size: NSSize(width: width * ratio, height: height * ratio))
    }
}

/// One decode. The queue skips it when it is cancelled before its turn.
private final class DecodeOperation: Operation, @unchecked Sendable {
    private let key: NSString
    private let cache: NSCache<NSString, CachedThumbnail>
    private let decode: @Sendable () -> CGImage?
    private let deliver: @MainActor (CachedThumbnail) -> Void

    init(
        key: NSString,
        cache: NSCache<NSString, CachedThumbnail>,
        decode: @escaping @Sendable () -> CGImage?,
        deliver: @escaping @MainActor (CachedThumbnail) -> Void
    ) {
        self.key = key
        self.cache = cache
        self.decode = decode
        self.deliver = deliver
    }

    override func main() {
        let thumbnail = cachedOrDecoded()
        DispatchQueue.main.async { [deliver] in deliver(thumbnail) }
    }

    /// The cache is asked again because the same file may have been decoded for
    /// another request while this one waited, as when the list reloads.
    private func cachedOrDecoded() -> CachedThumbnail {
        if let known = cache.object(forKey: key) { return known }
        let thumbnail = CachedThumbnail(picture: decode())
        cache.setObject(thumbnail, forKey: key, cost: thumbnail.byteCount)
        return thumbnail
    }
}

/// Draws one picture file small, for a row of the index.
///
/// Rows are drawn without anyone having asked for them, so this passes over
/// files that `PictureDecoder` would still open.
enum ThumbnailDecoder {
    /// Nil when the file is not a picture this draws, or cannot be decoded.
    @Sendable static func decode(url: URL, maximumPixelSize: Int) -> CGImage? {
        // An extension is only a claim. ImageIO goes by the bytes, and would
        // develop camera RAW named ".tif" or open a PDF named ".png".
        guard let source = PictureDecoder.source(url: url),
              accepts(PictureDecoder.contentType(of: source))
        else { return nil }
        return PictureDecoder.decode(source, maximumPixelSize: maximumPixelSize)
    }

    /// Pictures, less the kinds that are not drawn here. ImageIO has no reader
    /// for SVG. Camera RAW has to be developed: a 24-megapixel frame takes about
    /// a second and 800 MB, too much for a row.
    static func accepts(_ type: UTType?) -> Bool {
        guard let type, type.conforms(to: .image) else { return false }
        return !type.conforms(to: .svg) && !type.conforms(to: .rawImage)
    }
}
