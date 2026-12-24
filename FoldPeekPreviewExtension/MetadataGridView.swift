import AppKit

/// The inspector's footing: where the selected item is.
///
/// Its other facts stand in the line under its name.
///
/// Laid out by hand: which labels there is room for depends on the length of
/// the path, and a long one has no way to widen the pane.
final class MetadataGridView: NSView {
    private let keyLabel = NSTextField(labelWithString: "位置")
    private let locationLabel = NSTextField(labelWithString: "")
    private let assuranceLabel = NSTextField(labelWithString: "只读 · 沙盒运行")

    private static let gap: CGFloat = 14

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        assembleRow()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        assembleRow()
    }

    func update(location: String) {
        locationLabel.stringValue = location
        needsLayout = true
    }

    func clear() {
        update(location: "—")
    }

    private func assembleRow() {
        keyLabel.font = PaperTheme.serif(11)
        keyLabel.textColor = PaperTheme.inkSoft

        locationLabel.font = PaperTheme.mono(10)
        locationLabel.textColor = PaperTheme.denim
        locationLabel.lineBreakMode = .byTruncatingMiddle
        // Resting the pointer on a shortened path shows all of it.
        locationLabel.allowsExpansionToolTips = true

        assuranceLabel.font = PaperTheme.mono(9)
        assuranceLabel.textColor = PaperTheme.inkSoft

        for label in [keyLabel, locationLabel, assuranceLabel] { addSubview(label) }
        heightAnchor.constraint(equalToConstant: 30).isActive = true
        clear()
    }

    override func layout() {
        super.layout()
        let key = keyLabel.intrinsicContentSize.width
        let location = locationLabel.intrinsicContentSize.width
        let assurance = assuranceLabel.intrinsicContentSize.width
        let start = key + Self.gap

        place(keyLabel, at: 0, width: key)
        // The assurance is the same for every item and the path is not, so it
        // stands only where the path is whole beside it.
        assuranceLabel.isHidden = start + location + Self.gap + assurance > bounds.width
        place(assuranceLabel, at: bounds.width - assurance, width: assurance)
        place(locationLabel, at: start, width: min(location, bounds.width - start))
    }

    /// Centres a label between top and bottom. Its intrinsic size leaves out
    /// the margin it draws into.
    private func place(_ label: NSTextField, at x: CGFloat, width: CGFloat) {
        let height = label.intrinsicContentSize.height
        label.frame = label.frame(forAlignmentRect: backingAlignedRect(
            NSRect(x: x, y: (bounds.height - height) / 2, width: max(0, width), height: height),
            options: .alignAllEdgesOutward
        ))
    }
}
