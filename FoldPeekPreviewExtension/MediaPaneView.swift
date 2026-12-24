import AppKit
import AVFoundation
import AVKit

// MARK: - Facts

/// What the metadata line says about a recording, taken from its headers.
struct MediaInfo: Sendable, Equatable {
    /// How long a file may take to prove it can be played, both here and in
    /// `MediaPaneView`. A damaged one can keep AVFoundation waiting for good.
    static let timeoutSeconds: TimeInterval = 5

    /// In seconds; nil when the file does not say.
    let duration: TimeInterval?
    /// The size the picture is shown at, after the rotation a phone stores
    /// beside it. Nil for sound alone.
    let pixelSize: CGSize?
    let hasAudio: Bool

    /// Nil when macOS cannot play the file, or cannot tell within the timeout.
    static func probe(url: URL) async -> MediaInfo? {
        guard let asset = localAsset(at: url) else { return nil }
        return await read(asset)
    }

    /// The one way a recording is opened. Anything but a regular local file is
    /// refused, one that would have to be downloaded included. So is a movie
    /// that keeps its media in other files or on a server: playing it would mean
    /// following a path the file chose.
    static func localAsset(at url: URL) -> AVURLAsset? {
        guard LocalFile.isPresent(at: url) else { return nil }
        return AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
    }

    /// Takes whichever comes first of the answer, the timeout, and the
    /// cancellation of the calling task. The asset is never waited for beyond
    /// that, so one that stops responding holds nothing up.
    static func read(
        _ asset: AVURLAsset,
        timeoutSeconds: TimeInterval = MediaInfo.timeoutSeconds
    ) async -> MediaInfo? {
        let (answers, inbox) = AsyncStream.makeStream(of: MediaInfo?.self)
        let reading = Task {
            inbox.yield(try? await describe(asset))
        }
        let watchdog = Task {
            try await Task.sleep(for: .seconds(timeoutSeconds))
            inbox.finish()
        }
        defer {
            reading.cancel()
            watchdog.cancel()
            asset.cancelLoading()
        }

        for await answer in answers { return answer }
        return nil
    }

    private static func describe(_ asset: AVURLAsset) async throws -> MediaInfo? {
        let (isPlayable, duration, tracks) = try await asset.load(.isPlayable, .duration, .tracks)
        guard isPlayable else { return nil }

        var pixelSize: CGSize?
        if let picture = tracks.first(where: { $0.mediaType == .video }) {
            let (size, transform) = try await picture.load(.naturalSize, .preferredTransform)
            pixelSize = CGRect(origin: .zero, size: size).applying(transform).size
        }
        return MediaInfo(
            duration: duration.isNumeric && duration > .zero ? duration.seconds : nil,
            pixelSize: pixelSize,
            hasAudio: tracks.contains { $0.mediaType == .audio }
        )
    }

    /// The parts this file adds to the metadata line, in printing order:
    /// "1:23", "1920 × 1080".
    var details: [String] {
        var parts: [String] = []
        if let clock { parts.append(clock) }
        if let pixelSize,
           let width = Int(exactly: pixelSize.width.rounded()),
           let height = Int(exactly: pixelSize.height.rounded()) {
            parts.append("\(width) × \(height)")
            if !hasAudio { parts.append("无声音") }
        }
        return parts
    }

    /// The conversion is exact because a forged header can claim a length no
    /// integer holds.
    private var clock: String? {
        guard let duration, let rounded = Int(exactly: duration.rounded()) else { return nil }
        // A sound effect under half a second reads 0:01, not 0:00.
        let seconds = max(rounded, 1)
        return Duration.seconds(seconds).formatted(
            .time(pattern: seconds < 3_600 ? .minuteSecond : .hourMinuteSecond)
        )
    }
}

// MARK: - Player

/// The audio and video surface: AVKit's inline player, holding one local file.
///
/// Nothing plays until the reader presses play, and nothing in it leads out of
/// the panel: there is no sharing, no picture in picture, no AirPlay, and no
/// entry in Now Playing that would take the media keys from another app.
///
/// It draws no background of its own. A picture gets exactly its own shape, so
/// no black bars print on the paper; sound gets a glyph, its name, and a strip
/// of controls.
final class MediaPaneView: NSView, PreviewSurface {
    let showsGrain = false

    enum Failure: Error {
        /// Not a regular local file.
        case refused
        case timedOut
        /// The file opens, but nothing in it can be decoded.
        case unplayable
    }

    /// Called when the loaded file turns out not to be playable, with one of
    /// `Failure` or AVFoundation's own error. It arrives after `load` returns,
    /// the view is already empty by then, and a file that has been unloaded or
    /// replaced never reports.
    var onFailure: ((Error) -> Void)?

    private let readinessTimeoutSeconds: TimeInterval
    private let makePlayer: (AVPlayerItem) -> AVPlayer
    private var player: AVPlayer?
    private var playerView: AVPlayerView?
    private var statusObservation: NSKeyValueObservation?
    /// Runs out unless the item becomes ready first.
    private var pendingFailure: Task<Void, Never>?
    /// The shape of the picture; nil until the item is ready, and for sound.
    private var pictureSize: CGSize?

    private let audioGlyph = NSImageView()
    private let audioName = NSTextField(labelWithString: "")

    /// Below this width the times and buttons of AVKit's inline bar collide.
    private static let minimumControlsWidth: CGFloat = 300
    /// AVKit's bar is 36 points high and sits 6 points inside its view.
    private static let audioStripSize = NSSize(width: 420, height: 48)

    override var isFlipped: Bool { true }

    /// - Parameter makePlayer: stands in for AVFoundation's own player where
    ///   the calls it receives have to be seen.
    init(
        readinessTimeoutSeconds: TimeInterval = MediaInfo.timeoutSeconds,
        makePlayer: @escaping (AVPlayerItem) -> AVPlayer = AVPlayer.init(playerItem:)
    ) {
        self.readinessTimeoutSeconds = readinessTimeoutSeconds
        self.makePlayer = makePlayer
        super.init(frame: .zero)

        audioGlyph.image = NSImage(systemSymbolName: FileCategory.audio.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 40, weight: .light))
        audioGlyph.imageScaling = .scaleNone
        audioGlyph.contentTintColor = FileCategory.audio.color
        audioName.font = PaperTheme.serif(12)
        audioName.textColor = PaperTheme.inkSoft
        audioName.alignment = .center
        audioName.lineBreakMode = .byTruncatingMiddle
        for placeholder in [audioGlyph, audioName] {
            placeholder.isHidden = true
            addSubview(placeholder)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }

    /// Closing the panel releases the surface without unloading it.
    deinit {
        pendingFailure?.cancel()
        Self.empty(player)
    }

    // MARK: - Loading

    /// Prepares a file without starting it. The surface stays blank until the
    /// item is ready, which for a local file is a fraction of a second.
    func load(url: URL) {
        unload()
        guard let asset = MediaInfo.localAsset(at: url) else {
            fail(with: .refused, after: 0)
            return
        }

        audioName.stringValue = url.lastPathComponent
        let item = AVPlayerItem(asset: asset, automaticallyLoadedAssetKeys: [.duration, .isPlayable])
        let player = makePlayer(item)
        player.allowsExternalPlayback = false
        self.player = player
        attachPlayerView(to: player)

        statusObservation = item.observe(\.status) { [weak self] item, _ in
            Task { @MainActor in self?.statusChanged(of: item) }
        }
        fail(with: .timedOut, after: readinessTimeoutSeconds)
    }

    /// Stops playback and lets go of the file.
    func unload() {
        pendingFailure?.cancel()
        pendingFailure = nil
        statusObservation = nil

        Self.empty(player)
        player = nil
        playerView?.player = nil
        playerView?.removeFromSuperview()
        playerView = nil

        pictureSize = nil
        audioGlyph.isHidden = true
        audioName.isHidden = true
    }

    /// The item is taken out by hand: AVKit holds on to the first player it draws
    /// sound controls for, and with it whatever is still inside.
    private nonisolated static func empty(_ player: AVPlayer?) {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
    }

    /// Without a window there is no pause button either.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { player?.pause() }
    }

    private func statusChanged(of item: AVPlayerItem) {
        guard item === player?.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            // An item whose codec macOS lacks still becomes ready, with
            // nothing in it to play.
            guard case .loaded(true) = item.asset.status(of: .isPlayable) else {
                report(Failure.unplayable)
                return
            }
            pendingFailure?.cancel()
            reveal(item)
        case .failed:
            report(item.error ?? Failure.unplayable)
        default:
            break
        }
    }

    private func fail(with failure: Failure, after seconds: TimeInterval) {
        pendingFailure = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.report(failure)
        }
    }

    private func report(_ error: Error) {
        unload()
        onFailure?(error)
    }

    // MARK: - Surface

    /// A player view per file, made only once a recording is selected: the
    /// first one loads AVKit, which a folder of documents has no use for.
    private func attachPlayerView(to player: AVPlayer) {
        // Its controls have margins of their own and are laid out before the pane
        // has placed them. In a view of no size those constraints would clash.
        let playerView = AVPlayerView(frame: NSRect(origin: .zero, size: Self.audioStripSize))
        playerView.controlsStyle = .inline
        playerView.showsSharingServiceButton = false
        playerView.showsFullScreenToggleButton = false
        playerView.allowsPictureInPicturePlayback = false
        playerView.updatesNowPlayingInfoCenter = false
        // Reads text and faces out of a paused frame.
        playerView.allowsVideoFrameAnalysis = false
        playerView.isHidden = true
        playerView.player = player
        addSubview(playerView)
        self.playerView = playerView
    }

    private func reveal(_ item: AVPlayerItem) {
        guard let playerView else { return }
        let size = item.presentationSize
        if size.width > 0, size.height > 0 {
            pictureSize = size
        } else {
            dressAsStrip(playerView)
            audioGlyph.isHidden = false
            audioName.isHidden = false
        }
        playerView.isHidden = false
        needsLayout = true
    }

    /// Behind the controls of a file without a picture AVKit draws a grey
    /// QuickTime emblem. The overlay sits between the two and covers it; it is
    /// ink because the controls are white whatever lies under them.
    private func dressAsStrip(_ playerView: AVPlayerView) {
        playerView.wantsLayer = true
        playerView.layer?.cornerRadius = Self.audioStripSize.height / 2
        playerView.layer?.masksToBounds = true
        playerView.contentOverlayView?.wantsLayer = true
        playerView.contentOverlayView?.layer?.backgroundColor = PaperTheme.ink.cgColor
    }

    // MARK: - Layout

    /// By hand rather than by constraints: a long file name has no way to widen
    /// the pane, and the player takes the exact shape of the picture.
    override func layout() {
        super.layout()
        guard let playerView, !playerView.isHidden else { return }
        if let pictureSize {
            playerView.frame = frame(forPicture: pictureSize)
        } else {
            layOutSound(above: playerView)
        }
    }

    /// A narrow picture keeps enough width for its controls.
    private func frame(forPicture size: CGSize) -> NSRect {
        let fitted = AVMakeRect(aspectRatio: size, insideRect: bounds)
        let width = max(fitted.width, min(Self.minimumControlsWidth, bounds.width))
        return backingAlignedRect(
            fitted.insetBy(dx: (fitted.width - width) / 2, dy: 0),
            options: .alignAllEdgesNearest
        )
    }

    /// The glyph, the name, and the controls, centred as one column.
    private func layOutSound(above strip: NSView) {
        let column: [(view: NSView, size: NSSize, gapBelow: CGFloat)] = [
            (audioGlyph, audioGlyph.intrinsicContentSize, 16),
            (audioName, audioName.intrinsicContentSize, 24),
            (strip, Self.audioStripSize, 0)
        ]
        var y = (bounds.height - column.reduce(0) { $0 + $1.size.height + $1.gapBelow }) / 2
        for (view, size, gapBelow) in column {
            let width = min(size.width, bounds.width)
            // An intrinsic size leaves out the margin a label or a symbol draws into.
            view.frame = view.frame(forAlignmentRect: backingAlignedRect(
                NSRect(x: (bounds.width - width) / 2, y: y, width: width, height: size.height),
                options: .alignAllEdgesOutward
            ))
            y += size.height + gapBelow
        }
    }
}
