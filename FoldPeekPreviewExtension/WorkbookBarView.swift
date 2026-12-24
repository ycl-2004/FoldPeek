import AppKit

/// The control strip above a table: which way to look at the file, and which
/// sheet to look at.
///
/// Each group appears only when it offers a choice: the modes for a file that
/// can be seen in more than one way, and the sheet tabs for a workbook of more
/// than one sheet. With neither, there is no strip. The tabs stay on one
/// row that scrolls sideways, so a workbook of sixty sheets leaves the card as
/// much room as a workbook of two.
final class WorkbookBarView: NSView {
    /// A way of looking at the file, in the order the buttons stand.
    enum Mode: CaseIterable {
        /// The picture of its first page.
        case page
        case table
        /// The characters a table was read from.
        case source

        fileprivate var title: String {
            switch self {
            case .page: return "页面"
            case .table: return "表格"
            case .source: return "源码"
            }
        }
    }

    struct Tab: Equatable {
        let title: String
        /// The author hid this sheet, so the tab says so.
        let isHiddenInFile: Bool
    }

    var onSelectMode: ((Mode) -> Void)?
    var onSelectSheet: ((Int) -> Void)?

    private let modeButtons = Mode.allCases.map { (mode: $0, button: ModeButton(title: $0.title)) }
    private let tabStrip = PaperStripView(spacing: chipSpacing, backdrop: PaperTheme.paper)
    private var tabs: [SheetTabView] = []
    /// The tab to bring into view once the strip has its final width.
    private var tabToReveal: Int?

    private static let chipSpacing: CGFloat = 5
    private static let bottomMargin: CGFloat = 12

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        assemble()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        assemble()
    }

    private func assemble() {
        for (mode, button) in modeButtons {
            button.onSelect = { [weak self] in self?.onSelectMode?(mode) }
            addSubview(button)
        }

        addSubview(tabStrip)
        clear()
    }

    /// Leaves nothing to choose, which also hides the bar.
    func clear() {
        update(tabs: [], selectedTab: 0, modes: [], mode: .table)
    }

    /// - Parameter modes: the ways this file can be seen. A single one leaves
    ///   nothing to switch between, and gets no button.
    func update(tabs newTabs: [Tab], selectedTab: Int, modes: [Mode], mode: Mode) {
        let hasModes = modes.count > 1
        for (offered, button) in modeButtons {
            button.isHidden = !hasModes || !modes.contains(offered)
            button.isChosen = offered == mode
        }

        // One sheet needs no chooser.
        let shown = newTabs.count > 1 ? newTabs : []
        if tabs.map(\.tab) != shown { rebuild(shown) }
        for (index, tab) in tabs.enumerated() {
            tab.isChosen = index == selectedTab && mode == .table
        }
        tabStrip.isHidden = shown.isEmpty
        tabToReveal = shown.isEmpty ? nil : selectedTab
        isHidden = !hasModes && shown.isEmpty

        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    private func rebuild(_ newTabs: [Tab]) {
        tabs = newTabs.enumerated().map { index, tab in
            let view = SheetTabView(tab: tab)
            view.onSelect = { [weak self] in self?.onSelectSheet?(index) }
            return view
        }
        tabStrip.show(tabs)
    }

    /// The bar carries its own bottom margin, so with nothing to choose it
    /// takes no height at all. A hidden view would otherwise keep its place.
    override var intrinsicContentSize: NSSize {
        NSSize(
            width: NSView.noIntrinsicMetric,
            height: isHidden ? 0 : PaperChip.height + Self.bottomMargin
        )
    }

    override func layout() {
        super.layout()
        var x: CGFloat = 0
        for (_, button) in modeButtons where !button.isHidden {
            button.frame = NSRect(origin: NSPoint(x: x, y: 0), size: button.intrinsicContentSize)
            x = button.frame.maxX + Self.chipSpacing
        }
        // The toggle and the tabs are separate groups, so the gap after the
        // toggle is wider than the gap between two tabs.
        if x > 0 { x += Self.chipSpacing * 2 }
        tabStrip.frame = NSRect(x: x, y: 0, width: max(0, bounds.width - x), height: PaperChip.height)

        if let index = tabToReveal, tabs.indices.contains(index) {
            // Far enough in to clear the strip's fade, and to leave a little of
            // the next tab in sight.
            tabs[index].scrollToVisible(tabs[index].bounds.insetBy(dx: -Self.chipSpacing * 5, dy: 0))
        }
        tabToReveal = nil
    }
}

// MARK: - Controls

/// A chooser in the paper idiom: wine when chosen, hairline when not.
private class PaperChip: NSView {
    static let height: CGFloat = 20

    var isChosen = false {
        didSet { needsDisplay = true }
    }
    var onSelect: (() -> Void)?

    private let title: String

    var accent: NSColor { PaperTheme.wine }
    var idleTextColor: NSColor { PaperTheme.inkSoft }
    var font: NSFont { PaperTheme.mono(9, weight: .medium) }
    var horizontalPadding: CGFloat { 10 }

    override var isFlipped: Bool { true }

    init(title: String) {
        self.title = title
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }

    private var attributed: NSAttributedString {
        NSAttributedString(
            string: title,
            attributes: [
                .font: font,
                .foregroundColor: isChosen ? NSColor.white : idleTextColor
            ]
        )
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: (attributed.size().width + horizontalPadding * 2).rounded(), height: Self.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let body = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: body, xRadius: 4, yRadius: 4)
        if isChosen {
            accent.setFill()
            path.fill()
        } else {
            PaperTheme.hairline.setStroke()
            path.lineWidth = 0.75
            path.stroke()
        }
        let text = attributed
        text.draw(at: NSPoint(
            x: (bounds.width - text.size().width) / 2,
            y: (bounds.height - text.size().height) / 2
        ))
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onSelect?()
    }
}

private final class ModeButton: PaperChip {}

private final class SheetTabView: PaperChip {
    let tab: WorkbookBarView.Tab

    /// Sheet tabs take the denim of structure rather than the wine of identity,
    /// so the mode toggle stays the louder of the two groups.
    override var accent: NSColor { PaperTheme.denim }
    override var font: NSFont { PaperTheme.serif(10.5) }
    override var horizontalPadding: CGFloat { 9 }

    init(tab: WorkbookBarView.Tab) {
        self.tab = tab
        super.init(title: tab.isHiddenInFile ? tab.title + "（隐藏）" : tab.title)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }
}
