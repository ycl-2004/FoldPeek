import AppKit

// MARK: - Paper card

/// The content pane's preview surface: a rounded sheet with a faint 22 pt
/// grain and a hairline edge. Content views are added as ordinary subviews.
final class PaperCardView: NSView {
    /// Prose turns the grain off — ruled paper competes with running text and
    /// makes long documents harder to read.
    var drawsGrain = true {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let bounds = self.bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: bounds, xRadius: PaperTheme.cardCornerRadius, yRadius: PaperTheme.cardCornerRadius)

        PaperTheme.paper.setFill()
        path.fill()

        if drawsGrain {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            drawGrain(in: bounds)
            NSGraphicsContext.restoreGraphicsState()
        }

        PaperTheme.hairline.setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    private func drawGrain(in rect: NSRect) {
        let spacing = PaperTheme.paperGrainSpacing
        let grid = NSBezierPath()
        grid.lineWidth = 1

        var x = rect.minX + spacing
        while x < rect.maxX {
            grid.move(to: NSPoint(x: x.rounded() + 0.5, y: rect.minY))
            grid.line(to: NSPoint(x: x.rounded() + 0.5, y: rect.maxY))
            x += spacing
        }

        var y = rect.minY + spacing
        while y < rect.maxY {
            grid.move(to: NSPoint(x: rect.minX, y: y.rounded() + 0.5))
            grid.line(to: NSPoint(x: rect.maxX, y: y.rounded() + 0.5))
            y += spacing
        }

        PaperTheme.hairlineFaint.setStroke()
        grid.stroke()
    }
}

// MARK: - Diamond

extension NSBezierPath {
    /// The mark that ends the divider and follows the wordmark.
    convenience init(diamondAt center: NSPoint, radius: CGFloat) {
        self.init()
        move(to: NSPoint(x: center.x, y: center.y - radius))
        line(to: NSPoint(x: center.x + radius, y: center.y))
        line(to: NSPoint(x: center.x, y: center.y + radius))
        line(to: NSPoint(x: center.x - radius, y: center.y))
        close()
    }
}

// MARK: - Split view

extension NSTextField {
    /// For labels that print a file's own text: a long name or path truncates
    /// instead of widening its column. Both priorities sit below the split
    /// view's holding priorities (250 and 251), so neither can move the divider.
    func yieldToSplitDivider() {
        let priority = NSLayoutConstraint.Priority(200)
        setContentCompressionResistancePriority(priority, for: .horizontal)
        setContentHuggingPriority(priority, for: .horizontal)
    }
}

/// A split view whose divider is a hairline pinned between two wine diamonds.
///
/// The thickness is larger than the drawn line on purpose: it is the drag
/// target, and a one-point divider is close to impossible to grab.
///
/// The first pane keeps a fixed share of the width until the reader moves the
/// divider; from then on the holding priorities alone decide.
final class DiamondSplitView: NSSplitView {
    private let diamondRadius: CGFloat = 4.5
    private let diamondInset: CGFloat = 6

    /// Called when the reader has let go of the divider, with the first pane's
    /// new share of the width.
    var onReaderMove: ((CGFloat) -> Void)?

    /// Holds the first pane at its share; inactive once the reader takes over.
    private var proportion: NSLayoutConstraint?
    /// The width the panes were last laid out in, and where that put the divider.
    private var settledWidth: CGFloat = 0
    private var settledPosition: CGFloat = 0

    override var dividerThickness: CGFloat { 11 }
    override var dividerColor: NSColor { .clear }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        observeDivider()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        observeDivider()
    }

    /// Gives the first pane `share` of the width, at every width, until the
    /// reader next moves the divider.
    ///
    /// A constraint rather than `setPosition`, which simulates a drag and so
    /// depends on how the views around the panel are laid out. Its priority is
    /// just under a real drag's, which therefore always wins.
    func holdDivider(atShare share: CGFloat) {
        proportion?.isActive = false
        let constraint = arrangedSubviews[0].widthAnchor.constraint(equalTo: widthAnchor, multiplier: share)
        constraint.priority = NSLayoutConstraint.Priority(
            NSLayoutConstraint.Priority.dragThatCannotResizeWindow.rawValue - 1
        )
        constraint.isActive = true
        proportion = constraint
        // Where this puts the divider is no move of the reader's, so the next
        // layout takes its position as settled.
        settledWidth = 0
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard bounds.width != settledWidth, let first = arrangedSubviews.first else { return }
        settledWidth = bounds.width
        settledPosition = first.frame.width
    }

    /// Observed rather than taken from the delegate: implementing the delegate's
    /// sizing methods would switch the split view away from Auto Layout.
    private func observeDivider() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(panesDidResize),
            name: NSSplitView.didResizeSubviewsNotification,
            object: self
        )
    }

    /// At an unchanged width only the reader moves the divider: file text yields
    /// to the constraints here, and the minimum widths bite only on a resize.
    @objc private func panesDidResize() {
        guard bounds.width == settledWidth,
              let first = arrangedSubviews.first,
              abs(first.frame.width - settledPosition) > 1
        else { return }

        settledPosition = first.frame.width
        proportion?.isActive = false

        // A delayed perform waits for the run loop's default mode, which does
        // not run while the divider is being dragged, so a drag reports once.
        let report = #selector(reportReaderMove)
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: report, object: nil)
        perform(report, with: nil, afterDelay: 0)
    }

    @objc private func reportReaderMove() {
        guard bounds.width > 0, let first = arrangedSubviews.first else { return }
        onReaderMove?(first.frame.width / bounds.width)
    }

    override func drawDivider(in rect: NSRect) {
        PaperTheme.hairline.setFill()
        let line = NSRect(x: rect.midX - 0.5, y: rect.minY, width: 1, height: rect.height)
        line.fill()

        PaperTheme.wine.setFill()
        for y in [rect.minY + diamondInset, rect.maxY - diamondInset] {
            NSBezierPath(diamondAt: NSPoint(x: rect.midX, y: y), radius: diamondRadius).fill()
        }
    }
}

// MARK: - Sideways strip

/// One row of controls that scrolls sideways when it is wider than its place.
/// The row fades out at an edge that has more behind it.
final class PaperStripView: NSScrollView {
    private let spacing: CGFloat
    private let row = FlippedView()
    private let leadingFade: EdgeFadeView
    private let trailingFade: EdgeFadeView
    private static let fadeWidth: CGFloat = 22

    /// - Parameter backdrop: The surface behind the row, which it fades into.
    init(spacing: CGFloat, backdrop: NSColor) {
        self.spacing = spacing
        leadingFade = EdgeFadeView(color: backdrop, isLeading: true)
        trailingFade = EdgeFadeView(color: backdrop, isLeading: false)
        super.init(frame: .zero)
        drawsBackground = false
        borderType = .noBorder
        hasHorizontalScroller = false
        hasVerticalScroller = false
        verticalScrollElasticity = .none
        documentView = row
        addSubview(leadingFade)
        addSubview(trailingFade)

        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(updateFades),
            name: NSView.boundsDidChangeNotification,
            object: contentView
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }

    /// Lays the controls out from the left, each at its own size, and starts
    /// over at the first one.
    func show(_ controls: [NSView]) {
        row.subviews.forEach { $0.removeFromSuperview() }
        var x: CGFloat = 0
        var height: CGFloat = 0
        for control in controls {
            let size = control.intrinsicContentSize
            control.frame = NSRect(origin: NSPoint(x: x, y: 0), size: size)
            row.addSubview(control)
            x += size.width + spacing
            height = max(height, size.height)
        }
        row.setFrameSize(NSSize(width: max(0, x - spacing), height: height))
        contentView.scroll(to: .zero)
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: row.frame.height)
    }

    override func layout() {
        super.layout()
        leadingFade.frame = NSRect(x: 0, y: 0, width: Self.fadeWidth, height: bounds.height)
        trailingFade.frame = leadingFade.frame.offsetBy(dx: bounds.width - Self.fadeWidth, dy: 0)
        updateFades()
    }

    @objc private func updateFades() {
        let visible = contentView.bounds
        leadingFade.isHidden = visible.minX < 1
        trailingFade.isHidden = visible.maxX > row.frame.width - 1
    }

    /// Scrolls sideways for a plain mouse wheel too, which only ever reports
    /// vertical movement.
    override func scrollWheel(with event: NSEvent) {
        guard abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) else {
            super.scrollWheel(with: event)
            return
        }
        // Without precise deltas the wheel reports lines rather than points.
        let pointsPerLine: CGFloat = 16
        let step = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : pointsPerLine)
        var target = contentView.bounds
        target.origin.x -= step
        contentView.scroll(to: contentView.constrainBoundsRect(target).origin)
        reflectScrolledClipView(contentView)
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Opaque at the edge of a strip, clear towards its middle. Clicks pass through.
private final class EdgeFadeView: NSView {
    private let color: NSColor
    private let isLeading: Bool

    init(color: NSColor, isLeading: Bool) {
        self.color = color
        self.isLeading = isLeading
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        NSGradient(starting: color, ending: color.withAlphaComponent(0))?
            .draw(in: bounds, angle: isLeading ? 0 : 180)
    }
}

// MARK: - Type badge

/// The wine outlined pill in the inspector header.
final class TypeBadgeView: NSView {
    private let label = NSTextField(labelWithString: "")

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        assembleBadge()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        assembleBadge()
    }

    var text: String = "" {
        didSet {
            label.stringValue = text
            isHidden = text.isEmpty
            needsDisplay = true
        }
    }

    /// Carries the selected item's category hue, so the inspector header and
    /// the index row agree about what kind of thing is on screen.
    var accent: NSColor = PaperTheme.wine {
        didSet {
            label.textColor = accent
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !text.isEmpty else { return }
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        accent.withAlphaComponent(0.10).setFill()
        path.fill()
        accent.withAlphaComponent(0.45).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    private func assembleBadge() {
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = PaperTheme.mono(9, weight: .medium)
        label.textColor = PaperTheme.wine
        label.alignment = .center
        addSubview(label)

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 20)
        ])
    }
}
