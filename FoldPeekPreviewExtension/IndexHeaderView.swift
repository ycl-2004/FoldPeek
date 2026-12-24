import AppKit

/// The top of the index in two lines: the wordmark and the way to the folder on
/// show, then the controls for moving, filtering, and arranging.
///
/// Its edges are the column's text margins, and its bottom is the line under
/// the filter.
final class IndexHeaderView: NSView {
    /// Where the reader asks to go.
    enum Destination {
        case back
        case forward
        case up
        case folder(URL)
    }

    var onNavigate: ((Destination) -> Void)?
    /// Asked each time the view options open, so the checkmarks are current.
    var makeOptionsMenu: (() -> NSMenu)?

    let searchField = PaperSearchField()

    private let identityRule = NSView()
    private let identityLabel = NSTextField(labelWithString: "FoldPeek")
    private let diamond = DiamondMarkView()
    private let trailView = IndexTrailView()
    private let backButton = PaperIconButton(symbol: "chevron.left", label: "后退", key: "[")
    private let forwardButton = PaperIconButton(symbol: "chevron.right", label: "前进", key: "]")
    private let upButton = PaperIconButton(
        symbol: "arrow.up",
        label: "上一级文件夹",
        key: String(UnicodeScalar(NSUpArrowFunctionKey)!)
    )
    private let optionsButton = PaperIconButton(symbol: "slider.horizontal.3", label: "显示选项")
    private let searchRule = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backButton.onPress = { [weak self] in self?.onNavigate?(.back) }
        forwardButton.onPress = { [weak self] in self?.onNavigate?(.forward) }
        upButton.onPress = { [weak self] in self?.onNavigate?(.up) }
        trailView.onChoose = { [weak self] in self?.onNavigate?(.folder($0)) }
        optionsButton.onPress = { [weak self] in self?.openOptions() }
        searchField.onFocusChange = { [weak self] in self?.markSearch(isFocused: $0) }
        assembleHeader()
        markSearch(isFocused: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }

    /// - Parameter trail: The previewed folder first, the one on show last.
    func show(trail: [URL]) {
        trailView.update(trail)
    }

    func update(canGoBack: Bool, canGoForward: Bool, canGoUp: Bool) {
        backButton.isEnabled = canGoBack
        forwardButton.isEnabled = canGoForward
        upButton.isEnabled = canGoUp
    }

    private func openOptions() {
        guard let menu = makeOptionsMenu?() else { return }
        let below = NSPoint(x: 0, y: optionsButton.isFlipped ? optionsButton.bounds.maxY + 4 : -4)
        menu.popUp(positioning: nil, at: below, in: optionsButton)
    }

    /// The field has no frame of its own, so the line under it says that typing
    /// goes there.
    private func markSearch(isFocused: Bool) {
        searchRule.layer?.backgroundColor = (isFocused ? PaperTheme.denim : PaperTheme.hairline).cgColor
    }

    private func assembleHeader() {
        identityRule.wantsLayer = true
        identityRule.layer?.backgroundColor = PaperTheme.wine.cgColor
        searchRule.wantsLayer = true

        identityLabel.font = PaperTheme.serif(16)
        identityLabel.textColor = PaperTheme.ink

        for subview in [
            identityRule, identityLabel, diamond, trailView,
            backButton, forwardButton, upButton, searchField, optionsButton, searchRule
        ] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
        }

        NSLayoutConstraint.activate([
            identityLabel.topAnchor.constraint(equalTo: topAnchor),
            identityLabel.leadingAnchor.constraint(equalTo: identityRule.trailingAnchor, constant: 8),

            identityRule.leadingAnchor.constraint(equalTo: leadingAnchor),
            identityRule.widthAnchor.constraint(equalToConstant: 3),
            identityRule.heightAnchor.constraint(equalToConstant: 15),
            identityRule.centerYAnchor.constraint(equalTo: identityLabel.centerYAnchor),

            diamond.leadingAnchor.constraint(equalTo: identityLabel.trailingAnchor, constant: 9),
            diamond.centerYAnchor.constraint(equalTo: identityLabel.centerYAnchor, constant: 1),

            trailView.leadingAnchor.constraint(equalTo: diamond.trailingAnchor, constant: 7),
            trailView.trailingAnchor.constraint(equalTo: trailingAnchor),
            trailView.centerYAnchor.constraint(equalTo: identityLabel.centerYAnchor, constant: 1),

            backButton.topAnchor.constraint(equalTo: identityLabel.bottomAnchor, constant: 6),
            backButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -5),
            forwardButton.leadingAnchor.constraint(equalTo: backButton.trailingAnchor),
            upButton.leadingAnchor.constraint(equalTo: forwardButton.trailingAnchor),

            searchField.leadingAnchor.constraint(equalTo: upButton.trailingAnchor, constant: 8),
            searchField.trailingAnchor.constraint(equalTo: optionsButton.leadingAnchor, constant: -8),
            searchField.centerYAnchor.constraint(equalTo: backButton.centerYAnchor),

            optionsButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 4),

            searchRule.topAnchor.constraint(equalTo: backButton.bottomAnchor, constant: 3),
            searchRule.leadingAnchor.constraint(equalTo: leadingAnchor),
            searchRule.trailingAnchor.constraint(equalTo: trailingAnchor),
            searchRule.heightAnchor.constraint(equalToConstant: 1),
            searchRule.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        for button in [forwardButton, upButton, optionsButton] {
            button.centerYAnchor.constraint(equalTo: backButton.centerYAnchor).isActive = true
        }
    }
}

// MARK: - Path bar

/// The folders between the previewed one and the one on show. Every folder
/// above the last can be clicked to go back to it.
///
/// When they do not all fit, the ones in the middle fold into one "…", which
/// goes to the last folder it stands for. The two ends always show: where the
/// preview began, and where the reader is. Away from the start, the path lies
/// on a denim plate, so that being inside a folder is seen without reading.
final class IndexTrailView: NSPathControl {
    var onChoose: ((URL) -> Void)?

    private var trail: [URL] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        pathStyle = .standard
        isEditable = false
        backgroundColor = .clear
        focusRingType = .none
        target = self
        action = #selector(choose)
        setContentCompressionResistancePriority(.init(1), for: .horizontal)
        setContentHuggingPriority(.init(1), for: .horizontal)
        cell?.setAccessibilityLabel("路径")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }

    func update(_ trail: [URL]) {
        self.trail = trail
        toolTip = trail.last.map { ($0.path as NSString).abbreviatingWithTildeInPath }
        // VoiceOver reads the crumbs but has no way to click one.
        cell?.setAccessibilityCustomActions(trail.dropLast().map { folder in
            NSAccessibilityCustomAction(name: "前往“\(folder.lastPathComponent)”") { [weak self] in
                self?.onChoose?(folder)
                return self != nil
            }
        })
        fitCrumbs()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let isNewWidth = newSize.width != frame.width
        super.setFrameSize(newSize)
        if isNewWidth { fitCrumbs() }
    }

    private func fitCrumbs() {
        var folded = 0
        repeat {
            pathItems = crumbs(folding: folded)
            folded += 1
        } while intrinsicContentSize.width > bounds.width && folded <= trail.count - 2
    }

    /// - Parameter folded: How many folders after the first one fold away.
    private func crumbs(folding folded: Int) -> [NSPathControlItem] {
        trail.enumerated().compactMap { index, folder in
            let isCurrent = index == trail.count - 1
            guard isCurrent || index == 0 || index >= folded else { return nil }
            let isFold = folded > 0 && index == folded && !isCurrent
            return Crumb(
                folder: folder,
                title: isFold ? "…" : folder.lastPathComponent,
                isCurrent: isCurrent
            )
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if trail.count > 1 {
            var plate = bounds.insetBy(dx: 0, dy: 1)
            plate.size.width = min(intrinsicContentSize.width, plate.width)
            PaperTheme.denimSoft.setFill()
            NSBezierPath(roundedRect: plate, xRadius: 5, yRadius: 5).fill()
        }
        super.draw(dirtyRect)
    }

    @objc private func choose() {
        guard let folder = (clickedPathItem as? Crumb)?.folder, folder != trail.last else { return }
        onChoose?(folder)
    }

    private final class Crumb: NSPathControlItem {
        let folder: URL

        init(folder: URL, title: String, isCurrent: Bool) {
            self.folder = folder
            super.init()
            // Without this a long name breaks at a space or a hyphen, and what
            // comes after is gone without a sign.
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingMiddle
            attributedTitle = NSAttributedString(string: title, attributes: [
                .font: PaperTheme.serif(12.5, weight: isCurrent ? .medium : .regular),
                .foregroundColor: isCurrent ? PaperTheme.ink : PaperTheme.denimDeep,
                .paragraphStyle: style
            ])
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }
    }
}

// MARK: - Controls

/// A search field without its frame, so it reads as a line to write on.
final class PaperSearchField: NSSearchField {
    var onFocusChange: ((Bool) -> Void)?

    override class var cellClass: AnyClass? {
        get { UnframedSearchFieldCell.self }
        set { super.cellClass = newValue }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        focusRingType = .none
        font = PaperTheme.serif(12.5)
        textColor = PaperTheme.ink
        placeholderAttributedString = NSAttributedString(string: "筛选名称", attributes: [
            .font: PaperTheme.serif(12.5),
            .foregroundColor: PaperTheme.inkSoft
        ])
        let cell = cell as? NSSearchFieldCell
        cell?.setAccessibilityLabel("筛选名称")
        for (button, symbol) in [
            (cell?.searchButtonCell, "magnifyingglass"), (cell?.cancelButtonCell, "xmark.circle.fill")
        ] {
            button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: button?.accessibilityLabel())?
                .withSymbolConfiguration(.init(hierarchicalColor: PaperTheme.inkSoft))
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }

    override func becomeFirstResponder() -> Bool {
        let isFocused = super.becomeFirstResponder()
        if isFocused { onFocusChange?(true) }
        return isFocused
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onFocusChange?(false)
    }
}

/// Leaves the frame out of the drawing only. Told to have none, a search field
/// lays its text over its magnifier while the text is being edited.
private final class UnframedSearchFieldCell: NSSearchFieldCell {
    private lazy var editor: FilterEditor = {
        let editor = FilterEditor()
        editor.isFieldEditor = true
        return editor
    }()

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        drawInterior(withFrame: cellFrame, in: controlView)
    }

    override func fieldEditor(for controlView: NSView) -> NSTextView? { editor }
}

/// Edits the filter in place of the window's shared editor.
///
/// It exists for its menu. AppKit builds its own through the system's data
/// detectors: over a phone number it asks the reader's contacts and offers to
/// call, and over any text it offers a web search.
private final class FilterEditor: NSTextView {
    override func menu(for event: NSEvent) -> NSMenu? {
        let commands = [
            ("剪切", #selector(cut(_:))), ("拷贝", #selector(copy(_:))),
            ("粘贴", #selector(paste(_:))), ("全选", #selector(selectAll(_:)))
        ]
        return .commands(commands.map { title, action in
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            return (title, action, validateUserInterfaceItem(item))
        }, target: self)
    }

    /// A force click would look the text up through the same detectors.
    override func quickLook(with event: NSEvent) {}
}

/// A bare symbol to press. It keeps AppKit's own focus ring, disabled state,
/// and accessibility.
final class PaperIconButton: NSButton {
    var onPress: (() -> Void)?

    /// - Parameters:
    ///   - label: Names the button, in its tooltip and through its image for
    ///     VoiceOver.
    ///   - key: Presses it together with Command.
    init(symbol: String, label: String, key: String = "") {
        super.init(frame: .zero)
        isBordered = false
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        contentTintColor = PaperTheme.inkSoft
        toolTip = label
        keyEquivalent = key
        keyEquivalentModifierMask = key.isEmpty ? [] : .command
        target = self
        action = #selector(press)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }

    /// Larger than the symbol, which would be a small thing to aim at.
    override var intrinsicContentSize: NSSize { NSSize(width: 24, height: 22) }

    @objc private func press() { onPress?() }
}

/// The wine diamond between the wordmark and the path.
private final class DiamondMarkView: NSView {
    private static let radius: CGFloat = 3

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.radius * 2, height: Self.radius * 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        PaperTheme.wine.setFill()
        NSBezierPath(diamondAt: NSPoint(x: bounds.midX, y: bounds.midY), radius: Self.radius).fill()
    }
}
