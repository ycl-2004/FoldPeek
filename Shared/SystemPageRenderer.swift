import Foundation
import QuickLookThumbnailing

/// Asks macOS to draw the first page of a file FoldPeek has no reader for.
///
/// This is the fallback behind Keynote, Numbers, Pages, PowerPoint, Excel,
/// EPUB, SVG, images ImageIO will not take, and everything else in that shape.
/// FoldPeek hands over a URL and receives a bitmap: the decoding happens inside
/// Apple's own thumbnail service, out of process, and this extension never
/// reads those bytes itself.
///
/// Only `.thumbnail` is requested. The icon representations are deliberately
/// excluded — a generic document icon is not a preview, and showing one would
/// claim content that was never read.
enum SystemPageRenderer {
    static let maximumFileBytes: Int64 = 512 * 1024 * 1024
    /// A stuck thumbnail service must not leave the pane reading "loading".
    static let timeoutSeconds: UInt64 = 8
    /// The page is rendered once at this size and then scaled to fit the card.
    private static let pageSize = CGSize(width: 1_000, height: 1_400)

    /// What came of asking for a page.
    enum Outcome {
        case page(CGImage)
        /// There is no regular file on this disk at the path any more, so
        /// nothing was asked. The service opens the path itself, and would
        /// follow a link or download a file kept in the cloud.
        case noFile
        /// Above `maximumFileBytes`, so nothing was asked.
        case tooLarge
        case timedOut
        /// The service answered and has no page: there is no renderer for the
        /// type, or the renderer failed. Its errors do not tell the two apart.
        case noPage
        /// The request never reached a service that could look at the file.
        case serviceUnreachable
        case cancelled
    }

    static func render(url: URL, byteSize: Int64?) async -> Outcome {
        if let byteSize, byteSize > maximumFileBytes { return .tooLarge }
        guard LocalFile.isPresent(at: url) else { return .noFile }

        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: pageSize,
            scale: 2,
            representationTypes: .thumbnail
        )
        request.iconMode = false

        return await firstAnswer(
            timeoutNanoseconds: timeoutSeconds * 1_000_000_000,
            timedOut: .timedOut,
            cancelled: .cancelled,
            // The service is asked to stop rather than merely being abandoned,
            // so a slow render does not keep burning CPU after the pane gave up.
            stop: { QLThumbnailGenerator.shared.cancel(request) },
            submit: { answer in
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, error in
                    if let error {
                        PreviewLog.failure("systemRender", error)
                    }
                    if let page = representation?.cgImage {
                        answer(.page(page))
                    } else if let error, isConnectionFailure(error) {
                        answer(.serviceUnreachable)
                    } else {
                        answer(.noPage)
                    }
                }
            }
        )
    }

    /// Waits for a callback-style request without trusting it to call back.
    ///
    /// The result is whichever comes first of the answer, the timeout, and the
    /// cancellation of the calling task; the later ones are ignored. `stop` is
    /// called when the request is given up on.
    static func firstAnswer<Value: Sendable>(
        timeoutNanoseconds: UInt64,
        timedOut: Value,
        cancelled: Value,
        stop: @escaping @Sendable () -> Void,
        submit: (@escaping @Sendable (Value) -> Void) -> Void
    ) async -> Value {
        let slot = SingleAnswer<Value>()
        let watchdog = Task {
            try? await Task.sleep(nanoseconds: timeoutNanoseconds)
            guard !Task.isCancelled else { return }
            if slot.settle(timedOut) { stop() }
        }
        defer { watchdog.cancel() }

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                slot.deliver(to: continuation)
                // The handler below can run before this point, when there is
                // no request to stop yet, so none is started.
                guard !Task.isCancelled else {
                    slot.settle(cancelled)
                    return
                }
                submit { slot.settle($0) }
                // And it can run while the request is being submitted.
                if Task.isCancelled { stop() }
            }
        } onCancel: {
            if slot.settle(cancelled) { stop() }
        }
    }

    private static func isConnectionFailure(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain,
           (NSXPCConnectionErrorMinimum...NSXPCConnectionErrorMaximum).contains(error.code) {
            return true
        }
        guard let cause = error.userInfo[NSUnderlyingErrorKey] as? Error else { return false }
        return isConnectionFailure(cause)
    }
}

/// Resumes one continuation exactly once, with the first value offered. The
/// value may arrive before the continuation does.
private final class SingleAnswer<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value?
    private var continuation: CheckedContinuation<Value, Never>?

    func deliver(to continuation: CheckedContinuation<Value, Never>) {
        let settled: Value? = lock.withLock {
            if value == nil { self.continuation = continuation }
            return value
        }
        if let settled { continuation.resume(returning: settled) }
    }

    /// False when another value got there first.
    @discardableResult
    func settle(_ offered: Value) -> Bool {
        let (isFirst, waiting): (Bool, CheckedContinuation<Value, Never>?) = lock.withLock {
            guard value == nil else { return (false, nil) }
            value = offered
            defer { continuation = nil }
            return (true, continuation)
        }
        waiting?.resume(returning: offered)
        return isFirst
    }
}
