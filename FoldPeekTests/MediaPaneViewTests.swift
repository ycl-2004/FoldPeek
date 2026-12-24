import AVFoundation
import AVKit
import Testing

/// Nothing here starts playback, and the generated sound is silence.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
final class MediaPaneViewTests {
    private let folder: TemporaryDirectory
    private var root: URL { folder.url }

    init() throws { folder = try TemporaryDirectory() }

    // MARK: - Probe

    @Test func readsAVideoAsItIsShown() async throws {
        let info = try #require(await MediaInfo.probe(url: try await movie()))

        // Stored 64 × 48 and turned upright.
        #expect(info == MediaInfo(duration: 1, pixelSize: CGSize(width: 48, height: 64), hasAudio: false))
        #expect(info.details == ["0:01", "48 × 64", "无声音"])
    }

    @Test func readsASound() async throws {
        let info = try #require(await MediaInfo.probe(url: try sound()))

        #expect(info == MediaInfo(duration: 1, pixelSize: nil, hasAudio: true))
        #expect(info.details == ["0:01"])
    }

    @Test func printsTimesLikeAClock() {
        func clock(_ duration: TimeInterval?) -> [String] {
            MediaInfo(duration: duration, pixelSize: nil, hasAudio: true).details
        }

        #expect(clock(83.4) == ["1:23"])
        #expect(clock(3_599.7) == ["1:00:00"])
        #expect(clock(3_723) == ["1:02:03"])
        // Too short to round to a second, unknown, and beyond any integer.
        #expect(clock(0.2) == ["0:01"])
        #expect(clock(nil) == [])
        #expect(clock(9.3e18) == [])
    }

    @Test func opensOnlyRegularLocalFiles() async throws {
        let target = try sound()
        let link = root.appendingPathComponent("link.wav")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        #expect(MediaInfo.localAsset(at: target)?.referenceRestrictions == .forbidAll)
        #expect(MediaInfo.localAsset(at: link) == nil)
        #expect(MediaInfo.localAsset(at: root) == nil)
        #expect(MediaInfo.localAsset(at: root.appendingPathComponent("missing.wav")) == nil)
        #expect(MediaInfo.localAsset(at: try #require(URL(string: "https://example.invalid/a.mp4"))) == nil)
    }

    @Test func findsNothingInFilesThatCannotBePlayed() async throws {
        #expect(await MediaInfo.probe(url: try text()) == nil)
        #expect(await MediaInfo.probe(url: try await movieInAnUnknownCodec()) == nil)
    }

    @Test func givesUpOnAnAssetThatNeverAnswers() async throws {
        let loader = SilentLoader()
        let asset = try loader.asset()

        #expect(await MediaInfo.read(asset, timeoutSeconds: 0.2) == nil)
    }

    @Test func stopsWaitingWhenTheCallerIsCancelled() async throws {
        let loader = SilentLoader()
        let asset = try loader.asset()

        let start = ContinuousClock.now
        let reading = Task { await MediaInfo.read(asset, timeoutSeconds: 60) }
        try await Task.sleep(for: .milliseconds(100))
        reading.cancel()
        #expect(await reading.value == nil)
        #expect(ContinuousClock.now - start < .seconds(30))
    }

    // MARK: - Player

    @Test func preparesAVideoWithoutPlayingItAndLetsGoOfIt() async throws {
        let pane = MediaPaneView(readinessTimeoutSeconds: 15)
        pane.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        pane.load(url: try await movie())
        try await expectAPausedPlayer(in: pane)

        // Portrait: as tall as the pane, and exactly as wide as the picture.
        pane.layoutSubtreeIfNeeded()
        #expect(pane.playerView?.frame == NSRect(x: 140, y: 0, width: 360, height: 480))
        #expect(pane.visibleText == [])

        try await expectReleaseOnUnload(of: pane)
    }

    @Test func showsASoundByNameWithoutPlayingItAndLetsGoOfIt() async throws {
        let pane = MediaPaneView(readinessTimeoutSeconds: 15)
        pane.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        pane.load(url: try sound())
        try await expectAPausedPlayer(in: pane)

        pane.layoutSubtreeIfNeeded()
        #expect(try #require(pane.playerView).frame.height < 60)
        #expect(pane.visibleText == ["sound.wav"])

        try await expectReleaseOnUnload(of: pane)
    }

    /// The constraints of its controls clash in a player of no size, and the
    /// pane is laid out only after the player is in it.
    @Test func givesThePlayerRoomBeforeThePaneIsLaidOut() async throws {
        let pane = MediaPaneView(readinessTimeoutSeconds: 15)
        pane.load(url: try sound())
        try await expectAPausedPlayer(in: pane)

        #expect(pane.frame.isEmpty)
        #expect(pane.playerView?.frame.isEmpty == false)
        pane.unload()
    }

    /// Closing the panel releases the pane without a word.
    @Test(arguments: [true, false])
    func stopsAndLetsGoOfTheFileWhenItIsDropped(isReady: Bool) async throws {
        let url = try sound()
        var player: RecordingPlayer?
        weak var item: AVPlayerItem?
        weak var dropped: MediaPaneView?
        do {
            let pane = MediaPaneView(readinessTimeoutSeconds: 15) { item in
                let made = RecordingPlayer(playerItem: item)
                player = made
                return made
            }
            pane.load(url: url)
            if isReady { try await expectAPausedPlayer(in: pane) }
            item = player?.currentItem
            #expect(item != nil)
            dropped = pane
        }

        #expect(try await eventually { dropped == nil })
        // AVKit can still hold the player, so what counts is what is in it.
        let held = try #require(player)
        #expect(held.pauseCount > 0)
        #expect(held.currentItem == nil)
        #expect(try await eventually { item == nil })
        #expect(try await eventually { !url.isOpenInThisProcess })
    }

    @Test func reportsAFileItCannotPlayOnce() async throws {
        let link = root.appendingPathComponent("link.wav")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: try sound())
        let remote = try #require(URL(string: "https://example.invalid/a.mp4"))

        for url in [try text(), try await movieInAnUnknownCodec(), link, remote] {
            let pane = MediaPaneView()
            var failures = 0
            pane.onFailure = { _ in failures += 1 }

            pane.load(url: url)
            #expect(failures == 0, "\(url.lastPathComponent) reports before load returns")
            #expect(try await eventually { failures > 0 }, "\(url.lastPathComponent) never fails")
            #expect(pane.playerView == nil)

            try await Task.sleep(for: .milliseconds(100))
            #expect(failures == 1)
        }
    }

    @Test func forgetsAFileThatWasReplaced() async throws {
        let pane = MediaPaneView(readinessTimeoutSeconds: 15)
        var failures = 0
        pane.onFailure = { _ in failures += 1 }

        pane.load(url: try text())
        pane.load(url: root)
        pane.load(url: try sound())
        try await expectAPausedPlayer(in: pane)
        #expect(failures == 0)
        pane.unload()
    }

    private func expectAPausedPlayer(in pane: MediaPaneView) async throws {
        #expect(try await eventually { pane.playerView?.isHidden == false })

        let playerView = try #require(pane.playerView)
        #expect(playerView.controlsStyle == .inline)
        #expect(!playerView.showsSharingServiceButton)
        #expect(!playerView.allowsPictureInPicturePlayback)
        #expect(!playerView.updatesNowPlayingInfoCenter)

        let player = try #require(playerView.player)
        #expect(player.timeControlStatus == .paused)
        #expect(!player.allowsExternalPlayback)
        #expect(player.currentItem?.status == .readyToPlay)
        #expect(player.currentItem?.duration.seconds == 1)
    }

    private func expectReleaseOnUnload(of pane: MediaPaneView) async throws {
        weak let item = pane.playerView?.player?.currentItem
        #expect(item != nil)

        pane.unload()
        #expect(pane.playerView == nil)
        #expect(pane.subviews.allSatisfy { $0.isHidden })
        #expect(try await eventually { item == nil })
    }

    private func eventually(_ isTrue: () -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(15)
        while ContinuousClock.now < deadline {
            if isTrue() { return true }
            try await Task.sleep(for: .milliseconds(10))
        }
        return isTrue()
    }

    // MARK: - Samples

    private func text() throws -> URL {
        let url = root.appendingPathComponent("text.mp4")
        try Data("only words\n".utf8).write(to: url)
        return url
    }

    /// One second of silence.
    private func sound() throws -> URL {
        let url = root.appendingPathComponent("sound.wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let silence = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_000))
        silence.frameLength = silence.frameCapacity
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16
        ])
        try file.write(from: silence)
        return url
    }

    /// One second of a blank picture, stored on its side as a phone does.
    private func movie() async throws -> URL {
        let url = root.appendingPathComponent("movie.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.jpeg,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 48
        ])
        input.transform = CGAffineTransform(rotationAngle: .pi / 2)
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        var frame: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_32BGRA, nil, &frame)
        let picture = try #require(frame)
        for index in 0..<10 {
            #expect(try await eventually { input.isReadyForMoreMediaData })
            try #require(frames.append(picture, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: 10)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 1))
        await writer.finishWriting()
        try #require(writer.status == .completed)
        return url
    }

    /// The same movie, claiming a codec that does not exist.
    private func movieInAnUnknownCodec() async throws -> URL {
        var bytes = try Data(contentsOf: try await movie())
        while let codec = bytes.range(of: Data("jpeg".utf8)) {
            bytes.replaceSubrange(codec, with: Data("zzzz".utf8))
        }
        let url = root.appendingPathComponent("unknown codec.mov")
        try bytes.write(to: url)
        return url
    }
}

private final class RecordingPlayer: AVPlayer {
    private(set) var pauseCount = 0

    override func pause() {
        pauseCount += 1
        super.pause()
    }
}

private extension MediaPaneView {
    var playerView: AVPlayerView? {
        subviews.lazy.compactMap { $0 as? AVPlayerView }.first
    }

    var visibleText: [String] {
        subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }.map(\.stringValue)
    }
}

/// Takes every request an asset makes and never answers one.
private final class SilentLoader: NSObject, AVAssetResourceLoaderDelegate {
    func asset() throws -> AVURLAsset {
        let asset = AVURLAsset(url: try #require(URL(string: "foldpeek-test://silent/a.mp4")))
        asset.resourceLoader.setDelegate(self, queue: .global())
        return asset
    }

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        true
    }
}
