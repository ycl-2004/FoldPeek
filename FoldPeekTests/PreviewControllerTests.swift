import AVFoundation
import AVKit
import Testing

/// Opens folders the way Quick Look does. Nothing here opens or reveals a file:
/// the controller hands those to the system.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
final class PreviewControllerTests {
    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FoldPeekTests-\(UUID().uuidString)", isDirectory: true)
        try add("README.md", "# Read me first")
        try add("a.txt", "Text of a\n" + String(repeating: "and a lot more of it\n", count: 8_000))
        try add("b.txt", "Text of b")
        try add("c.txt", "Text of c")
        try add("folder/inside.txt", "Text inside")
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    @Test func showsTheReadMeOfTheFolderItOpens() async throws {
        let panel = Panel()
        try await panel.controller.preparePreviewOfFile(at: root)

        await waitUntil { panel.shows("Read me first") }
        #expect(panel.labels.contains("README.md"))
    }

    @Test func refusesWhatIsNotAFolder() async throws {
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("folder"))
        let panel = Panel()

        for url in [root.appendingPathComponent("a.txt"), link, root.appendingPathComponent("missing")] {
            await #expect(throws: (any Error).self, "\(url.lastPathComponent)") {
                try await panel.controller.preparePreviewOfFile(at: url)
            }
        }
        #expect(panel.outline.numberOfRows == 0)
    }

    @Test func showsTheFileSelectedLastHoweverFastTheSelectionMoves() async throws {
        let panel = Panel()
        try await panel.controller.preparePreviewOfFile(at: root)

        for name in ["b.txt", "a.txt", "c.txt"] { panel.select(name) }
        await waitUntil { panel.shows("Text of c") }
        await readToTheEnd("a.txt")
        #expect(panel.shows("Text of c"))

        panel.select("a.txt")
        panel.select("folder")
        #expect(panel.labels.contains("folder"))
        await readToTheEnd("a.txt")
        #expect(!panel.shows("Text of a"))
        #expect(panel.labels.contains("folder"))
    }

    @Test func showsTheFolderAskedForLast() async throws {
        let panel = Panel()
        let (first, second) = (root, root.appendingPathComponent("folder"))
        // The first is still reading when the main thread turns to the second.
        let opening = Task { try await panel.controller.preparePreviewOfFile(at: first) }
        let replacing = Task { try await panel.controller.preparePreviewOfFile(at: second) }
        try await opening.value
        try await replacing.value

        await waitUntil { panel.shows("Text inside") }
        #expect(panel.names == ["inside.txt"])
    }

    @Test func saysThatASelectedFileIsGone() async throws {
        let panel = Panel()
        try await panel.controller.preparePreviewOfFile(at: root)
        try FileManager.default.removeItem(at: root.appendingPathComponent("b.txt"))

        panel.select("b.txt")

        await waitUntil { panel.labels.contains("此条目无法读取。") }
    }

    @Test func givesBothColumnsTheirLeastWidthInASmallPanel() async throws {
        for width in [700, 1_180, 1_900] as [CGFloat] {
            let panel = Panel(size: NSSize(width: width, height: 420))
            try await panel.controller.preparePreviewOfFile(at: root)
            panel.window.contentView?.layoutSubtreeIfNeeded()

            let columns = [panel.index.frame, panel.preview.frame]
            #expect(columns[0].width >= 320, "\(width)")
            #expect(columns[1].width >= 360, "\(width)")
            #expect(columns[1].maxX == width, "\(width)")
        }
    }

    // MARK: - Closing

    /// Nothing is played here: the sound is loaded, silent, and stands still.
    @Test func letsGoOfARecordingWhenThePanelCloses() async throws {
        try addSilence("sound.wav")
        let panel = Panel()
        try await panel.controller.preparePreviewOfFile(at: root)
        panel.select("sound.wav")
        await waitUntil { panel.players.first?.currentItem != nil }
        let player = try #require(panel.players.first)

        panel.controller.viewDidDisappear()

        #expect(player.currentItem == nil)
        #expect(panel.players.isEmpty)
    }

    @Test func letsGoOfTheTextOnShowWhenThePanelClosesAndReadsItAgainWhenItReturns() async throws {
        let panel = Panel()
        try await panel.controller.preparePreviewOfFile(at: root)
        await waitUntil { panel.shows("Read me first") }

        panel.controller.viewDidDisappear()
        #expect(descendants(of: panel.preview, as: NSTextView.self).allSatisfy { $0.string.isEmpty })

        panel.controller.viewWillAppear()
        #expect(panel.labels.contains("README.md"))
        await waitUntil { panel.shows("Read me first") }
    }

    @Test func readsNoFileForAPanelThatIsClosed() async throws {
        let panel = Panel()
        panel.controller.viewDidDisappear()

        // The folder may arrive, and the selection move, after the panel went.
        try await panel.controller.preparePreviewOfFile(at: root)
        panel.select("b.txt")
        await readToTheEnd("b.txt")
        #expect(!panel.shows("Text of b"))
        #expect(!panel.labels.contains("b.txt"))

        panel.controller.viewWillAppear()
        await waitUntil { panel.shows("Text of b") }
    }

    @Test func isFreedWhenThePanelClosesWhileAFileIsRead() async throws {
        weak var controller: FoldPeekPreviewController?
        weak var index: IndexPaneView?
        do {
            let panel = Panel()
            try await panel.controller.preparePreviewOfFile(at: root)
            panel.select("a.txt")
            panel.select("b.txt")
            controller = panel.controller
            index = panel.index
        }
        await waitUntil { controller == nil && index == nil }
    }

    /// Takes as long as reading the file for the panel, so a reading begun
    /// before this one is over as well.
    private func readToTheEnd(_ name: String) async {
        for _ in 0..<2 { _ = await FilePreviewLoader.load(url: root.appendingPathComponent(name)) }
    }

    /// One second of it.
    private func addSilence(_ path: String) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let silence = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_000))
        silence.frameLength = silence.frameCapacity
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate]
        let file = try AVAudioFile(forWriting: root.appendingPathComponent(path), settings: settings)
        try file.write(from: silence)
    }

    private func add(_ path: String, _ text: String) throws {
        let file = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
}

/// The whole preview in a window that is never on screen.
@MainActor
private final class Panel {
    let controller = FoldPeekPreviewController()
    let window: UnseenWindow

    init(size: NSSize = NSSize(width: 1_180, height: 700)) {
        let host = NSView()
        window = UnseenWindow(showing: host, size: size)
        // Quick Look gives the view the size of its panel and lets it have no
        // other.
        let view = controller.view
        host.addSubview(view)
        for subview in [host, view] { subview.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            host.widthAnchor.constraint(equalToConstant: size.width),
            host.heightAnchor.constraint(equalToConstant: size.height),
            view.topAnchor.constraint(equalTo: host.topAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        host.layoutSubtreeIfNeeded()
    }

    var index: IndexPaneView { descendants(of: controller.view, as: IndexPaneView.self)[0] }
    var preview: PreviewPaneView { descendants(of: controller.view, as: PreviewPaneView.self)[0] }
    var outline: IndexOutlineView { descendants(of: controller.view, as: IndexOutlineView.self)[0] }

    private var nodes: [(row: Int, node: FolderNode)] {
        (0..<outline.numberOfRows).compactMap { row in
            (outline.item(atRow: row) as? FolderNode).map { (row, $0) }
        }
    }

    var names: [String] { nodes.map(\.node.item.name) }

    func select(_ name: String) {
        guard let row = nodes.first(where: { $0.node.item.name == name })?.row else { return }
        outline.selectRowIndexes([row], byExtendingSelection: false)
    }

    var players: [AVPlayer] { descendants(of: preview, as: AVPlayerView.self).compactMap(\.player) }

    /// What the preview says about the file: its name, its figures, a message.
    var labels: [String] {
        descendants(of: preview, as: NSTextField.self).filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.stringValue)
    }

    /// Whether the text of a file is on show.
    func shows(_ text: String) -> Bool {
        descendants(of: preview, as: NSTextView.self).contains {
            !$0.isHiddenOrHasHiddenAncestor && $0.string.contains(text)
        }
    }
}
