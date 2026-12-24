import AppKit

/// The last lines of the index: its figures, or for a while something the
/// reader has to know instead.
final class IndexFooterView: NSView {
    /// How long a notice stays: enough to read two lines.
    private static let noticeDuration: Duration = .seconds(6)
    /// Work done sooner than this is not worth mentioning.
    private static let activityDelay: Duration = .milliseconds(300)

    private enum Message {
        case notice
        case activity
    }

    private let label = NSTextField(wrappingLabelWithString: "")
    private var figures = ""
    /// What has taken the place of the figures, or is about to.
    private var message: Message?
    /// Waits to show an activity, or to take a notice down.
    private var pending: Task<Void, Never>?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        label.isSelectable = false
        label.cell?.truncatesLastVisibleLine = true
        // In the narrowest column an ordinary folder's figures are a few points
        // too wide. Resting the pointer on ones that are cut shows all of them.
        label.allowsDefaultTighteningForTruncation = true
        label.allowsExpansionToolTips = true
        label.yieldToSplitDivider()
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        printFigures()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }

    deinit { pending?.cancel() }

    // MARK: - What it says

    /// Replaces the figures. A message on show stays until its time is up.
    func update(_ statistics: IndexStatistics, isFiltered: Bool) {
        figures = Self.text(for: statistics, isFiltered: isFiltered)
        if message == nil { printFigures() }
    }

    /// Says why something did not happen, for a few seconds. VoiceOver reads it
    /// out, since the footer is nowhere near what was pressed.
    func showNotice(_ text: String) {
        printMessage(text)
        NSAccessibility.post(
            element: window ?? self,
            notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
        schedule(.notice, after: Self.noticeDuration) { $0.clearMessage() }
    }

    /// Says what is being waited for, once the wait is long enough to notice.
    /// It stays until `endActivity`.
    func showActivity(_ text: String) {
        schedule(.activity, after: Self.activityDelay) { $0.printMessage(text) }
    }

    /// Leaves a notice alone: the reader may still be reading it.
    func endActivity() {
        if message == .activity { clearMessage() }
    }

    private func clearMessage() {
        pending?.cancel()
        message = nil
        printFigures()
    }

    private func schedule(
        _ message: Message,
        after delay: Duration,
        _ step: @escaping (IndexFooterView) -> Void
    ) {
        self.message = message
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            step(self)
        }
    }

    // MARK: - Setting the type

    private func printFigures() {
        label.font = PaperTheme.mono(10)
        label.textColor = PaperTheme.inkSoft
        // The counts lead and the warnings trail, so a narrow index gives up
        // the middle.
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines = 1
        label.stringValue = figures
        label.toolTip = nil
    }

    private func printMessage(_ text: String) {
        label.font = PaperTheme.serif(11.5)
        label.textColor = PaperTheme.ink
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 2
        label.stringValue = text
        label.toolTip = text
    }

    override func layout() {
        // Two lines have a height only once their width is known.
        label.preferredMaxLayoutWidth = bounds.width
        super.layout()
    }

    // MARK: - Wording

    private static func text(for statistics: IndexStatistics, isFiltered: Bool) -> String {
        let entries = statistics.entries
        var parts = [
            (isFiltered ? "匹配 " : "") + "\(entries.folders) 个文件夹",
            "\(entries.files) 个文件"
        ]
        if entries.byteCount > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: entries.byteCount, countStyle: .file))
        }
        parts += [
            "\(statistics.groups) 组",
            "深度 \(statistics.deepestLevel)/\(FolderNode.maximumDepth)"
        ]
        switch statistics.shortfall {
        case let .capped(limit): parts.append("仅列出前 \(limit) 项")
        case .partlyUnreadable: parts.append("部分条目无法读取")
        case let .outOfBudget(limit): parts.append("已读满 \(limit) 项")
        case nil: break
        }
        return parts.joined(separator: " · ")
    }
}
