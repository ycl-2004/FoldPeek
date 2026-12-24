import AppKit
import QuickLookUI

/// The Quick Look entry point. It holds access to the previewed folder, lays the
/// index beside the preview, and reads whichever file the index selects.
final class FoldPeekPreviewController: NSViewController, QLPreviewingController {
    /// Selections closer together than this come from a held arrow key, not
    /// from choosing a file.
    private static let quickSuccession: Duration = .milliseconds(200)
    /// How long a file passed over that way stays selected before it is read.
    /// The next one usually arrives sooner, and it is never opened.
    private static let settlingDelay: Duration = .milliseconds(120)

    private let preferences = Preferences.standard
    private let model = IndexModel()
    private lazy var indexPane = IndexPaneView(
        model: model,
        preferences: preferences,
        actions: EntryActions(opener: WorkspaceEntryOpener())
    )
    private let splitView = DiamondSplitView()
    private let previewPane = PreviewPaneView()

    private var previewTask: Task<Void, Never>?
    private var lastSelection: ContinuousClock.Instant?
    /// True from when the panel goes away until it comes back.
    private var isDismissed = false

    /// Held for the lifetime of the panel: children and file contents are read
    /// lazily, long after the initial load, so access cannot be released early.
    private var scopedURL: URL?
    private var didStartScope = false

    override var preferredContentSize: NSSize {
        get { NSSize(width: 1_180, height: 700) }
        set { super.preferredContentSize = newValue }
    }

    deinit {
        previewTask?.cancel()
        if didStartScope {
            scopedURL?.stopAccessingSecurityScopedResource()
        }
    }

    // MARK: - Quick Look

    func preparePreviewOfFile(at url: URL) async throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw PreviewError.notDirectory
        }

        releaseScopedAccess()
        let folderURL = url.standardizedFileURL
        didStartScope = folderURL.startAccessingSecurityScopedResource()
        scopedURL = folderURL

        await model.open(folderURL)
    }

    private func releaseScopedAccess() {
        if didStartScope {
            scopedURL?.stopAccessingSecurityScopedResource()
        }
        didStartScope = false
        scopedURL = nil
    }

    // MARK: - Preview

    /// Describes a folder at once, and reads a file.
    ///
    /// - Parameter delay: How long to wait before reading. Whatever is selected
    ///   in the meantime takes this file's place.
    private func showPreview(of node: FolderNode?, after delay: Duration = .zero) {
        previewTask?.cancel()

        // Nobody is there to see a file, or to stop one that plays.
        guard !isDismissed, let node else {
            previewPane.showEmptySelection()
            return
        }

        let item = node.item
        if item.isDirectory {
            previewPane.showFolder(
                item,
                listing: model.listing(of: node),
                isExpanded: indexPane.isExpanded(node)
            )
            return
        }

        previewPane.showLoading(item)
        previewTask = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }

            let result = await FilePreviewLoader.load(url: item.url)
            // Rows move while a file is read, so the node, not its row number,
            // says whether this result is still wanted.
            guard !Task.isCancelled, let self, self.indexPane.selectedNode === node else { return }
            self.previewPane.showFile(item, result: result)
        }
    }

    // MARK: - Coming and going

    /// Quick Look decides how long a closed panel stays in memory, and sound
    /// would go on playing in it for as long.
    override func viewDidDisappear() {
        super.viewDidDisappear()
        isDismissed = true
        showPreview(of: nil)
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        guard isDismissed else { return }
        isDismissed = false
        showPreview(of: indexPane.selectedNode)
    }

    // MARK: - Layout

    override func loadView() {
        view = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))
        view.wantsLayer = true
        view.layer?.backgroundColor = PaperTheme.cream.cgColor
        // The paper is fixed, so placeholders, selections, and scrollers must
        // not follow Dark Mode onto it.
        view.appearance = NSAppearance(named: .aqua)

        indexPane.delegate = self

        // An Auto Layout split view positions its arranged subviews with
        // constraints; leaving the autoresizing mask on would pin each one to
        // its current frame and snap the divider back on every drag.
        for subview in [splitView, indexPane, previewPane] {
            subview.translatesAutoresizingMaskIntoConstraints = false
        }
        splitView.isVertical = true
        splitView.addArrangedSubview(indexPane)
        splitView.addArrangedSubview(previewPane)
        // Once the reader has placed the divider, a wider panel gives its extra
        // room to the content pane.
        splitView.setHoldingPriority(NSLayoutConstraint.Priority(251), forSubviewAt: 0)
        splitView.setHoldingPriority(NSLayoutConstraint.Priority(250), forSubviewAt: 1)
        splitView.holdDivider(atShare: preferences.splitFraction)
        splitView.onReaderMove = { [preferences] in preferences.splitFraction = $0 }
        view.addSubview(splitView)

        NSLayoutConstraint.activate([
            splitView.topAnchor.constraint(equalTo: view.topAnchor),
            splitView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            indexPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 320),
            previewPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 360)
        ])
    }
}

// MARK: - Index

extension FoldPeekPreviewController: IndexPaneViewDelegate {
    /// A selection made on its own is read at once. Only the ones that follow
    /// each other quickly wait, so a held key does not open every file it passes.
    func indexPane(_ indexPane: IndexPaneView, didSelect node: FolderNode?) {
        let now = ContinuousClock.now
        let isPassingBy = lastSelection.map { now - $0 < Self.quickSuccession } ?? false
        lastSelection = now
        showPreview(of: node, after: isPassingBy ? Self.settlingDelay : .zero)
    }

    /// The description of a folder says whether it is open and what was found
    /// inside, so it goes stale when either changes.
    func indexPane(_ indexPane: IndexPaneView, didChangeExpansionOf node: FolderNode) {
        if node === indexPane.selectedNode {
            showPreview(of: node)
        }
    }
}

private enum PreviewError: LocalizedError {
    case notDirectory

    var errorDescription: String? {
        "FoldPeek 只预览文件夹本身，不跟随符号链接。"
    }
}
