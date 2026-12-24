import AppKit

// MARK: - Sizes

/// Every size in the list that follows the reader's text size and row density.
struct IndexRowMetrics: Equatable {
    let scale: CGFloat
    let density: RowDensity
    /// Wide enough for any date and any file size at this text size, so the
    /// figures line up as columns however deep a row is indented.
    let dateWidth: CGFloat
    let sizeWidth: CGFloat

    static let columnGap: CGFloat = 12
    /// What a name keeps, at normal text size, before a figure may appear.
    private static let minimumNameWidth: CGFloat = 120

    init(scale: CGFloat, density: RowDensity) {
        self.scale = scale
        self.density = density
        let font = PaperTheme.mono(10 * scale)
        dateWidth = Self.width(of: IndexDateText.widestSamples, in: font)
        sizeWidth = Self.width(of: Self.sizeSamples, in: font)
    }

    static func == (left: Self, right: Self) -> Bool {
        left.scale == right.scale && left.density == right.density
    }

    var rowHeight: CGFloat {
        switch density {
        case .compact: return scaled(22)
        case .regular: return scaled(26)
        case .relaxed: return scaled(34)
        }
    }

    var headingHeight: CGFloat {
        switch density {
        case .compact: return scaled(22)
        case .regular: return scaled(24)
        case .relaxed: return scaled(30)
        }
    }

    var markWidth: CGFloat { scaled(28) }
    /// The largest square a thumbnail may fill without touching its neighbours.
    var thumbnailSide: CGFloat { min(markWidth, rowHeight - 4) }

    var nameFont: NSFont { PaperTheme.serif(13 * scale) }
    var figureFont: NSFont { PaperTheme.mono(10 * scale) }
    var noteFont: NSFont { PaperTheme.serif(10 * scale) }
    var markFont: NSFont { PaperTheme.mono(9 * scale, weight: .medium) }
    var headingFont: NSFont { PaperTheme.serif(11.5 * scale, weight: .medium) }

    func scaled(_ length: CGFloat) -> CGFloat {
        (length * scale).rounded()
    }

    /// Which figures a list of this width has room for. The date goes first,
    /// then the size. Decided for the whole list, not row by row, so a column
    /// never has holes where the indentation is deep.
    func columns(inListOfWidth width: CGFloat, trailingMargin: CGFloat) -> IndexRowColumns {
        let name = markWidth + Self.minimumNameWidth * scale + trailingMargin
        let withSize = name + sizeWidth + Self.columnGap
        return IndexRowColumns(
            showsDate: width >= withSize + dateWidth + Self.columnGap,
            showsSize: width >= withSize,
            trailingMargin: trailingMargin
        )
    }

    private static let sizeSamples: [String] = [999, 999_900, 999_900_000].map {
        ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
    }

    private static func width(of samples: [String], in font: NSFont) -> CGFloat {
        let widths = samples.map { ($0 as NSString).size(withAttributes: [.font: font]).width }
        // A label sets its text in from both edges.
        return (widths.max() ?? 0).rounded(.up) + 4
    }
}

struct IndexRowColumns: Equatable {
    let showsDate: Bool
    let showsSize: Bool
    /// The space between a row's end and its last figure.
    let trailingMargin: CGFloat
}

/// The date as a row prints it: day and month, and the year when it is not the
/// current one.
enum IndexDateText {
    static func string(for date: Date?) -> String {
        guard let date else { return "" }
        let isThisYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        return (isThisYear ? dayFormatter : yearFormatter).string(from: date)
    }

    /// One date with a year for every month, since names of months differ in
    /// length.
    static let widestSamples: [String] = (1...12).compactMap { month in
        Calendar.current.date(from: DateComponents(year: 2000, month: month, day: 28))
            .map(yearFormatter.string)
    }

    private static let dayFormatter = formatter(template: "MMMd")
    private static let yearFormatter = formatter(template: "yMMMd")

    private static func formatter(template: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }
}

extension FileCategory {
    /// The category's hue, taken towards ink until small type in it keeps a
    /// contrast of 4.5:1 everywhere it is printed: on cream, on its own wash,
    /// and on that wash in a selected row.
    var textColor: NSColor {
        color.blended(withFraction: 0.45, of: PaperTheme.ink) ?? PaperTheme.ink
    }
}

// MARK: - The list

/// An outline view with no disclosure triangles.
///
/// A click anywhere on a folder row already opens it, so the triangle was a
/// second, smaller target for the same action — indentation and the folder
/// glyph carry the hierarchy instead.
///
/// It turns the keys and clicks that AppKit offers to a list into calls on its
/// owner. Space is left alone: it closes Quick Look.
final class IndexOutlineView: NSOutlineView {
    /// The menu for the row under a secondary click; nil for none.
    var menuForRow: ((Int) -> NSMenu?)?
    /// Return or Enter.
    var onOpen: (() -> Void)?
    /// Command-C, or Copy from a menu bar.
    var onCopy: (() -> Void)?
    /// Escape. False when there was nothing to give up, and the key then goes
    /// on to whoever closes the panel.
    var onEscape: (() -> Bool)?
    /// Set while a folder shuts together with everything in it, which is what
    /// Option and the left arrow ask for.
    private(set) var isCollapsingChildren = false

    override func collapseItem(_ item: Any?, collapseChildren: Bool) {
        isCollapsingChildren = collapseChildren
        super.collapseItem(item, collapseChildren: collapseChildren)
        isCollapsingChildren = false
    }

    override func frameOfOutlineCell(atRow row: Int) -> NSRect { .zero }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        return row >= 0 ? menuForRow?(row) : nil
    }

    @objc func copy(_ sender: Any?) {
        onCopy?()
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.charactersIgnoringModifiers {
        case "\r", "\u{3}":
            guard modifiers.isEmpty else { break }
            onOpen?()
            return
        case "\u{1B}":
            if onEscape?() == true { return }
        default:
            break
        }
        super.keyDown(with: event)
    }
}

// MARK: - Rows

/// Selection is a soft denim block with a wine marker on the trailing edge.
final class IndexRowView: NSTableRowView {
    private static let markerWidth: CGFloat = 3

    /// Headings are not selectable and take no selection block.
    var isHeading = false {
        didSet { needsDisplay = true }
    }

    /// The space between the row's end and its last figure.
    var trailingMargin: CGFloat = 0 {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    /// The block ends short of the column's edge, but a scroll bar that takes
    /// room pushes the row's end close to the figures, and the marker must not
    /// touch those.
    private var selectionBlock: NSRect {
        let leading: CGFloat = 4
        let trailing = max(0, min(6, trailingMargin - Self.markerWidth - 3))
        return NSRect(x: leading, y: 1, width: bounds.width - leading - trailing, height: bounds.height - 2)
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard !isHeading else { return }
        guard selectionHighlightStyle != .none else { return }

        let block = selectionBlock
        let path = NSBezierPath(
            roundedRect: block,
            xRadius: PaperTheme.rowCornerRadius,
            yRadius: PaperTheme.rowCornerRadius
        )
        PaperTheme.denimSoft.setFill()
        path.fill()

        let marker = NSRect(
            x: block.maxX - Self.markerWidth,
            y: block.minY,
            width: Self.markerWidth,
            height: block.height
        )
        PaperTheme.wine.setFill()
        NSBezierPath(roundedRect: marker, xRadius: 1.5, yRadius: 1.5).fill()
    }
}

/// What one row says.
struct IndexRowContent {
    enum Mark {
        case glyph(String)
        /// A file extension, short enough for the chip.
        case type(String)
    }

    let name: String
    let category: FileCategory
    let mark: Mark
    /// A word on the entry's state, such as "未列全"; empty for most rows.
    let note: String
    let date: String
    let size: String
}

/// One index row: a glyph, a type mark or a picture; a serif name; and two
/// right-aligned monospaced figures.
final class IndexCellView: NSTableCellView {
    /// Letting go of a request cancels it, so the cell keeps the one it waits for.
    var thumbnailRequest: ThumbnailProvider.Request?

    private let glyphView = NSImageView()
    private let typeLabel = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(labelWithString: "")
    private let noteLabel = NSTextField(labelWithString: "")
    private let dateLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private var chipColor: NSColor?

    private var metrics: IndexRowMetrics?
    private var columns: IndexRowColumns?
    private lazy var markWidth = glyphView.widthAnchor.constraint(equalToConstant: 0)
    private lazy var dateWidth = dateLabel.widthAnchor.constraint(equalToConstant: 0)
    private lazy var sizeWidth = sizeLabel.widthAnchor.constraint(equalToConstant: 0)
    private lazy var trailingMargin = trailingAnchor.constraint(equalTo: sizeLabel.trailingAnchor)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        assembleRow()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnailRequest = nil
    }

    func apply(_ metrics: IndexRowMetrics, columns: IndexRowColumns) {
        guard metrics != self.metrics || columns != self.columns else { return }
        self.metrics = metrics
        self.columns = columns

        nameLabel.font = metrics.nameFont
        noteLabel.font = metrics.noteFont
        dateLabel.font = metrics.figureFont
        sizeLabel.font = metrics.figureFont
        typeLabel.font = metrics.markFont

        markWidth.constant = metrics.markWidth
        // A column that drops out gives up its gap as well, so the name reaches
        // all the way to whatever is left.
        dateWidth.constant = columns.showsDate ? metrics.dateWidth + IndexRowMetrics.columnGap : 0
        sizeWidth.constant = columns.showsSize ? metrics.sizeWidth + IndexRowMetrics.columnGap : 0
        trailingMargin.constant = columns.trailingMargin
        hideIdleLabels()
        needsDisplay = true
    }

    func show(_ content: IndexRowContent) {
        nameLabel.stringValue = content.name
        noteLabel.stringValue = content.note
        dateLabel.stringValue = content.date
        sizeLabel.stringValue = content.size
        hideIdleLabels()

        switch content.mark {
        case let .glyph(symbol):
            glyphView.image = NSImage(
                systemSymbolName: symbol,
                accessibilityDescription: content.category.title
            )?.withSymbolConfiguration(.init(pointSize: 12 * (metrics?.scale ?? 1), weight: .regular))
            glyphView.contentTintColor = content.category.color
            chipColor = nil
        case let .type(type):
            typeLabel.stringValue = type
            typeLabel.textColor = content.category.textColor
            chipColor = content.category.color
        }
        showMark(isGlyph: chipColor == nil)
    }

    /// Hidden ones are passed over by VoiceOver, which would otherwise stop at
    /// every empty label. They keep their place in the layout.
    private func hideIdleLabels() {
        noteLabel.isHidden = noteLabel.stringValue.isEmpty
        dateLabel.isHidden = dateLabel.stringValue.isEmpty || columns?.showsDate == false
        sizeLabel.isHidden = sizeLabel.stringValue.isEmpty || columns?.showsSize == false
    }

    /// Puts the file's own picture where its mark was.
    func showThumbnail(_ image: NSImage) {
        image.accessibilityDescription = FileCategory.image.title
        glyphView.image = image
        chipColor = nil
        showMark(isGlyph: true)
    }

    private func showMark(isGlyph: Bool) {
        glyphView.isHidden = !isGlyph
        typeLabel.isHidden = isGlyph
        needsDisplay = true
    }

    /// The chip behind the extension tag, a wash of the category's hue. It is
    /// what turns a column of filenames into something you can scan by kind
    /// without reading a single word.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let chipColor else { return }

        let chip = typeLabel.frame.insetBy(dx: 0.5, dy: -2.5)
        let path = NSBezierPath(roundedRect: chip, xRadius: 3, yRadius: 3)
        chipColor.withAlphaComponent(PaperTheme.Category.chipFill).setFill()
        path.fill()
        chipColor.withAlphaComponent(PaperTheme.Category.chipStroke).setStroke()
        path.lineWidth = 0.75
        path.stroke()
    }

    private func assembleRow() {
        glyphView.imageScaling = .scaleProportionallyDown
        typeLabel.alignment = .center
        typeLabel.lineBreakMode = .byClipping
        // The name already ends in the extension the chip repeats.
        typeLabel.cell?.setAccessibilityElement(false)

        nameLabel.textColor = PaperTheme.ink
        nameLabel.lineBreakMode = .byTruncatingMiddle
        // Resting the pointer on a shortened name shows all of it.
        nameLabel.allowsExpansionToolTips = true
        nameLabel.yieldToSplitDivider()

        for label in [noteLabel, dateLabel, sizeLabel] {
            label.textColor = PaperTheme.inkSoft
        }
        // A note follows its name closely, and the name gives way to it.
        noteLabel.setContentHuggingPriority(.required, for: .horizontal)
        for figure in [dateLabel, sizeLabel] {
            figure.alignment = .right
            figure.lineBreakMode = .byClipping
            figure.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        }

        for subview in [glyphView, typeLabel, nameLabel, noteLabel, dateLabel, sizeLabel] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
        }
        textField = nameLabel

        NSLayoutConstraint.activate([
            markWidth, dateWidth, sizeWidth, trailingMargin,

            glyphView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glyphView.centerYAnchor.constraint(equalTo: centerYAnchor),
            glyphView.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor),

            typeLabel.leadingAnchor.constraint(equalTo: glyphView.leadingAnchor),
            typeLabel.widthAnchor.constraint(equalTo: glyphView.widthAnchor),
            typeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            nameLabel.leadingAnchor.constraint(equalTo: glyphView.trailingAnchor, constant: 7),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            noteLabel.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: 4),
            noteLabel.trailingAnchor.constraint(lessThanOrEqualTo: dateLabel.leadingAnchor),
            noteLabel.firstBaselineAnchor.constraint(equalTo: nameLabel.firstBaselineAnchor),

            dateLabel.trailingAnchor.constraint(equalTo: sizeLabel.leadingAnchor),
            dateLabel.firstBaselineAnchor.constraint(equalTo: nameLabel.firstBaselineAnchor),

            sizeLabel.firstBaselineAnchor.constraint(equalTo: nameLabel.firstBaselineAnchor)
        ])
    }
}

// MARK: - Group headings

/// The heading above one file group: a coloured rule, the category's name, its
/// Latin tag, a leader rule, and the count.
///
/// The vertical rule repeats the wine bar beside the FoldPeek wordmark, one
/// level down and in the group's own hue — the same device saying the same
/// thing about a smaller piece of the page.
final class IndexGroupHeaderView: NSTableCellView {
    private let rule = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let tagLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private lazy var trailingMargin = trailingAnchor.constraint(equalTo: countLabel.trailingAnchor)
    private var accent: NSColor = PaperTheme.inkSoft

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        assembleHeader()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }

    func apply(_ metrics: IndexRowMetrics, columns: IndexRowColumns) {
        titleLabel.font = metrics.headingFont
        tagLabel.font = metrics.markFont
        countLabel.font = metrics.figureFont
        trailingMargin.constant = columns.trailingMargin
        needsDisplay = true
    }

    func update(category: FileCategory, count: Int) {
        accent = category.color
        rule.layer?.backgroundColor = accent.cgColor
        titleLabel.stringValue = category.title
        titleLabel.textColor = category.textColor
        tagLabel.stringValue = category.tag
        countLabel.stringValue = "\(count)"
        needsDisplay = true
    }

    /// The leader between the tag and the count, drawn rather than laid out so
    /// it always fills exactly the gap that is left.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let start = tagLabel.frame.maxX + 8
        let end = countLabel.frame.minX - 8
        guard end > start else { return }
        accent.withAlphaComponent(0.18).setFill()
        NSRect(x: start, y: bounds.midY - 0.5, width: end - start, height: 1).fill()
    }

    private func assembleHeader() {
        rule.wantsLayer = true
        rule.layer?.cornerRadius = 1.5

        tagLabel.textColor = PaperTheme.inkSoft
        // It says the title again, in Latin.
        tagLabel.cell?.setAccessibilityElement(false)
        countLabel.textColor = PaperTheme.inkSoft
        countLabel.alignment = .right
        countLabel.setContentHuggingPriority(.required, for: .horizontal)

        for subview in [rule, titleLabel, tagLabel, countLabel] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
        }

        NSLayoutConstraint.activate([
            rule.leadingAnchor.constraint(equalTo: leadingAnchor),
            rule.centerYAnchor.constraint(equalTo: centerYAnchor),
            rule.widthAnchor.constraint(equalToConstant: 3),
            rule.heightAnchor.constraint(equalToConstant: 12),

            titleLabel.leadingAnchor.constraint(equalTo: rule.trailingAnchor, constant: 7),
            titleLabel.firstBaselineAnchor.constraint(equalTo: tagLabel.firstBaselineAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 0.5),

            tagLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 7),

            trailingMargin,
            countLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            countLabel.leadingAnchor.constraint(greaterThanOrEqualTo: tagLabel.trailingAnchor, constant: 10)
        ])
    }
}
