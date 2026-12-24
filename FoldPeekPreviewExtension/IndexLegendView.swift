import AppKit

/// One row under the filter: every group present in this folder, in order, as a
/// jump target.
///
/// It earns its space twice — it is the key that explains what the colours in
/// the list mean, and it is how you reach the eleventh group without dragging
/// a scroller past the first ten.
final class IndexLegendView: NSView {
    var onSelect: ((FileCategory) -> Void)?

    private let strip = PaperStripView(spacing: 5, backdrop: PaperTheme.cream)
    private var shown: [(category: FileCategory, count: Int)] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        strip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(strip)
        NSLayoutConstraint.activate([
            strip.topAnchor.constraint(equalTo: topAnchor),
            strip.leadingAnchor.constraint(equalTo: leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: trailingAnchor),
            strip.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel("分组")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }

    /// One group needs no key and no jump, so the row then takes no height. A
    /// filter that leaves one group keeps the row, or the list would move up
    /// and down while the reader types.
    func update(_ groups: [(category: FileCategory, count: Int)], isFiltered: Bool) {
        let isWorthShowing = groups.count > 1 || isFiltered && !isEmpty
        let groups = isWorthShowing ? groups : []
        // Rebuilding would lose the reader's place in the row.
        guard !groups.elementsEqual(shown, by: ==) else { return }
        shown = groups
        strip.show(groups.map { group in
            let pill = CategoryPill(category: group.category, count: group.count)
            pill.onPress = { [weak self] in self?.onSelect?(group.category) }
            return pill
        })
    }

    var isEmpty: Bool { shown.isEmpty }
}

/// One pill in the legend: a dot in the category's hue, its name, and how many
/// rows carry it.
private final class CategoryPill: NSButton {
    var onPress: (() -> Void)?

    private let category: FileCategory
    private let label: NSAttributedString

    init(category: FileCategory, count: Int) {
        self.category = category
        let label = NSMutableAttributedString(
            string: category.title,
            attributes: [.font: PaperTheme.serif(10.5), .foregroundColor: PaperTheme.ink]
        )
        label.append(NSAttributedString(
            string: "  \(count)",
            attributes: [.font: PaperTheme.mono(10), .foregroundColor: PaperTheme.inkSoft]
        ))
        self.label = label
        super.init(frame: .zero)
        isBordered = false
        // Drawn by `draw`; this is what VoiceOver reads.
        title = "\(category.title)，\(count) 项"
        target = self
        action = #selector(press)
        toolTip = "跳到“\(category.title)”"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }

    @objc private func press() { onPress?() }

    /// Reached with the Tab key, a pill may still be scrolled out of sight.
    override func becomeFirstResponder() -> Bool {
        scrollToVisible(bounds)
        return super.becomeFirstResponder()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: (label.size().width + 25).rounded(), height: 19)
    }

    private var outline: NSBezierPath {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = outline
        category.color.withAlphaComponent(isHighlighted ? 0.22 : 0.10).setFill()
        path.fill()
        category.color.withAlphaComponent(0.25).setStroke()
        path.lineWidth = 0.75
        path.stroke()

        category.color.setFill()
        NSBezierPath(ovalIn: NSRect(x: 7, y: bounds.midY - 2.5, width: 5, height: 5)).fill()

        label.draw(at: NSPoint(x: 16, y: (bounds.height - label.size().height) / 2))
    }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { outline.fill() }
}
