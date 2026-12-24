import AppKit

/// The content pane: one item, printed on paper.
final class PreviewPaneView: NSView {
    /// What to say of a folder with nothing to list.
    ///
    /// - Parameter listsHiddenFiles: whether hidden files would have been
    ///   listed too, in which case the folder really is empty.
    static func emptyFolderMessage(listsHiddenFiles: Bool) -> String {
        listsHiddenFiles ? "此文件夹为空。" : "没有可见项目（隐藏文件未列出）。"
    }

    static func unreadableFolderMessage(_ reason: String) -> String {
        "无法读取此文件夹。\n\(reason)"
    }

    private let titleLabel = NSTextField(labelWithString: "")
    private let badge = TypeBadgeView()
    private let metaLabel = NSTextField(labelWithString: "")
    private let card = PaperCardView()
    private let metadata = MetadataGridView()
    private let workbookBar = WorkbookBarView()

    private let placeholder = PlaceholderSurface()
    private let textSurface: TextSurface
    private let imageSurface = ImageSurface()
    private let pdfSurface = PaperPDFView()
    private let pageSurface = RenderedPageView()
    private let mediaSurface = MediaPaneView()
    /// Everything that can fill the card, one at a time.
    private lazy var surfaces: [PreviewSurface] = [
        placeholder, textSurface, imageSurface, pdfSurface, pageSurface, mediaSurface
    ]

    /// The tables of one file, what else the file can be seen as, and how it is
    /// being looked at.
    private struct TableState {
        let sheets: [Workbook.Sheet]
        /// The picture of a workbook's first page.
        var page: NSImage?
        /// The text the table was read from.
        var source: String?
        var sheet: Int
        var mode: WorkbookBarView.Mode

        var modes: [WorkbookBarView.Mode] {
            WorkbookBarView.Mode.allCases.filter {
                switch $0 {
                case .page: return page != nil
                case .table: return true
                case .source: return source != nil
                }
            }
        }
    }

    private let preferences: Preferences
    private var tables: TableState?
    /// Fetches the system's picture of a recording the player gave up on.
    private var mediaFallback: Task<Void, Never>?

    override var isFlipped: Bool { true }

    convenience init() {
        self.init(preferences: .standard)
    }

    init(preferences: Preferences) {
        self.preferences = preferences
        textSurface = TextSurface(preferences: preferences)
        super.init(frame: .zero)
        assemblePane()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - States

    func showEmptySelection() {
        clearItem()
        titleLabel.stringValue = "未选择条目"
        badge.text = ""
        metaLabel.stringValue = "—"
        metadata.clear()
        presentPlaceholder(symbol: "sidebar.left", message: "在左侧索引中选择一个条目。")
    }

    func showFolder(_ item: IndexedEntry, listing: FolderNode.Listing, isExpanded: Bool) {
        clearItem()
        showHeading(for: item, badge: "文件夹")

        let count: String?
        switch listing {
        case let .listed(listed, isPartial):
            count = isPartial ? "已列出 \(listed) 项" : "\(listed) 项"
        case .unreadable:
            count = "无法读取"
        case .unread, .beyondDepthCap, .beyondBudget:
            count = nil
        }
        metaLabel.stringValue = ["文件夹", count, item.formattedModificationDate]
            .compactMap { $0 }
            .joined(separator: Self.metadataSeparator)
        metadata.update(location: Self.displayPath(for: item))

        let placeholder = folderPlaceholder(for: listing, isExpanded: isExpanded)
        presentPlaceholder(symbol: placeholder.symbol, message: placeholder.message)
    }

    func showFile(_ item: IndexedEntry, result: FilePreviewResult) {
        clearItem()
        showHeading(for: item, badge: Self.badgeText(for: item))
        metadata.update(location: Self.displayPath(for: item))

        // A truncation notice is inserted ahead of everything, so the end of a
        // narrow line is never where it gets cut off.
        var parts: [String] = [result.typeDescription]
        if let encoding = result.textEncodingName {
            parts.append(encoding)
        }
        if let byteSize = result.byteSize {
            parts.append(ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file))
        }
        parts.append(item.formattedModificationDate)

        let format = FileFormat.of(fileName: item.url.lastPathComponent)
        let textLimit = FilePreviewLoader.formattedTextLimit

        switch result.content {
        case let .text(text, isTruncated):
            // Markdown is laid out as prose; everything else is shown as source.
            if format?.isMarkdown == true, let rendered = MarkdownRenderer.render(text) {
                present(textSurface) { textSurface.show(rendered, as: .prose) }
            } else {
                showSource(text, language: format?.language)
            }
            if isTruncated { parts.insert("仅显示前 \(textLimit)", at: 0) }

        case let .textEnd(text):
            showSource(text, language: format?.language, as: .sourceEnd)
            parts.insert("仅显示末尾 \(textLimit)", at: 0)

        case let .propertyList(xml, isPartial):
            showSource(xml, language: .xml)
            if isPartial { parts.insert("仅显示部分内容", at: 0) }
            parts.append("二进制，已转换为 XML")

        case let .table(sheet, source, isTruncated):
            tables = TableState(sheets: [sheet], source: source, sheet: 0, mode: .table)
            showTables()
            if isTruncated { parts.insert("仅显示前 \(textLimit)", at: 0) }

        case let .richText(document, isTruncated):
            // Word, RTF, and OpenDocument arrive typeset and read as prose, the
            // way Markdown does.
            present(textSurface) { textSurface.show(document, as: .prose) }
            if isTruncated {
                parts.insert("仅显示前 \(RichDocumentReader.maximumCharacters) 字", at: 0)
            }

        case let .image(image, pixelWidth, pixelHeight):
            present(imageSurface) { imageSurface.show(image) }
            if pixelWidth > 0, pixelHeight > 0 {
                parts.append("\(pixelWidth) × \(pixelHeight)")
            }
            if result.frameCount > 1 {
                parts.append("\(result.frameCount) 帧，仅显示首帧")
            }

        case let .pdf(document, pageCount):
            present(pdfSurface) { pdfSurface.showDocument(document) }
            parts.append("\(pageCount) 页")

        case let .media(info):
            present(mediaSurface) {
                mediaSurface.onFailure = { [weak self] error in self?.replacePlayer(of: item, after: error) }
                mediaSurface.load(url: item.url)
            }
            parts.append(contentsOf: info.details)

        case let .rendered(image, note):
            present(pageSurface) { pageSurface.image = image }
            parts.append(note)

        case let .workbook(book, page, note):
            // The page image is the truer picture, so it leads when there is
            // one; a workbook without it opens straight into the sheets.
            tables = TableState(
                sheets: book.sheets,
                page: page,
                sheet: book.firstVisibleSheet,
                mode: page == nil ? .table : .page
            )
            showTables()
            if book.omittedSheetCount > 0 {
                parts.insert("\(book.omittedSheetCount) 个工作表未读取", at: 0)
            }
            parts.append("\(book.sheets.count + book.omittedSheetCount) 个工作表")
            if let note { parts.append(note) }

        case let .unavailable(reason):
            presentPlaceholder(symbol: "eye.slash", message: reason, tint: FileCategory.of(item).color)
        }

        metaLabel.stringValue = parts.joined(separator: Self.metadataSeparator)
    }

    /// Names the new file at once and clears everything that described the
    /// previous one, which would otherwise stay up while this one is read.
    func showLoading(_ item: IndexedEntry) {
        clearItem()
        showHeading(for: item, badge: Self.badgeText(for: item))
        metaLabel.stringValue = "—"
        metadata.clear()
        presentPlaceholder(symbol: "hourglass", message: "读取中…")
    }

    /// Lets go of what belongs to one item. The surfaces unload when the next
    /// one takes the card.
    private func clearItem() {
        mediaFallback?.cancel()
        mediaFallback = nil
        tables = nil
        workbookBar.clear()
    }

    /// The loader takes a recording that macOS says it can play; the player has
    /// the last word, and the system's picture stands in when it refuses.
    private func replacePlayer(of item: IndexedEntry, after error: Error) {
        PreviewLog.failure("media", error)
        showLoading(item)
        mediaFallback = Task { [weak self] in
            let result = await FilePreviewLoader.loadUnplayable(url: item.url)
            guard !Task.isCancelled else { return }
            self?.showFile(item, result: result)
        }
    }

    private func showHeading(for item: IndexedEntry, badge text: String) {
        titleLabel.stringValue = item.name
        badge.accent = FileCategory.of(item).color
        badge.text = text
    }

    /// What is known of the folder's contents, and the ways to see them. Going
    /// into a folder starts afresh, so it also works where expanding does not.
    private func folderPlaceholder(
        for listing: FolderNode.Listing,
        isExpanded: Bool
    ) -> (symbol: String, message: String) {
        let expanding = "点击此行可展开，查看其中的内容。"
        let entering = "双击可进入此文件夹。"

        switch listing {
        case .unread:
            return ("folder", "\(expanding)\n\(entering)")
        case .beyondDepthCap:
            return ("eye.slash", "已到最大展开深度（\(FolderNode.maximumDepth) 层），不再展开。\n\(entering)")
        case .beyondBudget:
            return ("eye.slash", "已读取 \(FolderTreeBudget.maximumTotalItems) 项，到达上限，不再展开。\n\(entering)")
        case let .unreadable(reason):
            return ("eye.slash", Self.unreadableFolderMessage(reason))
        case .listed(0, false):
            return ("folder", Self.emptyFolderMessage(listsHiddenFiles: preferences.showsHiddenFiles))
        case let .listed(count, isPartial):
            let total = isPartial ? "仅列出 \(count) 项，还有项目未列出。" : "共 \(count) 项。"
            if isExpanded {
                return ("folder", "已展开。\(total)\n再次点击此行可折叠。\n\(entering)")
            }
            return ("folder", (isPartial ? "\(total)\n" : "") + "\(expanding)\n\(entering)")
        }
    }

    // MARK: - Content switching

    /// Gives the card to one surface and unloads the others. The surface is
    /// revealed before `fill` runs, because `PaperPDFView` is only safe to give
    /// a document once it is in use.
    private func present(_ surface: PreviewSurface, fill: () -> Void) {
        for other in surfaces where other !== surface {
            other.view.isHidden = true
            other.unload()
        }
        surface.view.isHidden = false
        fill()
        card.drawsGrain = surface.showsGrain
    }

    private func presentPlaceholder(
        symbol: String,
        message: String,
        tint: NSColor = PaperTheme.denim
    ) {
        present(placeholder) { placeholder.show(symbol: symbol, message: message, tint: tint) }
    }

    private func showSource(
        _ text: String,
        language: CodeLanguage?,
        as mode: TextSurface.Mode = .source
    ) {
        let font = PaperTheme.mono(11)
        let source = CodeHighlighter.highlight(text: text, language: language, font: font)
            ?? NSAttributedString(
                string: text,
                attributes: [.font: font, .foregroundColor: PaperTheme.Syntax.plain]
            )
        present(textSurface) { textSurface.show(source, as: mode) }
    }

    // MARK: - Tables

    /// Draws the file the way the bar says, and keeps the bar in step with it.
    private func showTables() {
        guard let tables else { return }

        workbookBar.update(
            tabs: tables.sheets.map {
                WorkbookBarView.Tab(title: $0.name, isHiddenInFile: $0.visibility != .visible)
            },
            selectedTab: tables.sheet,
            modes: tables.modes,
            mode: tables.mode
        )

        switch tables.mode {
        case .page:
            present(pageSurface) { pageSurface.image = tables.page }
        case .table:
            let sheet = WorkbookRenderer.render(tables.sheets[tables.sheet])
            present(textSurface) { textSurface.show(sheet, as: .table) }
        case .source:
            showSource(tables.source ?? "", language: nil)
        }
    }

    private static let metadataSeparator = "  ·  "

    private static func badgeText(for item: IndexedEntry) -> String {
        if item.isSymbolicLink { return "符号链接" }
        let ext = item.url.pathExtension.uppercased()
        guard !ext.isEmpty, ext.count <= 5 else { return "文件" }
        return ext
    }

    private static func displayPath(for item: IndexedEntry) -> String {
        (item.url.path as NSString).abbreviatingWithTildeInPath
    }

    // MARK: - Layout

    private func assemblePane() {
        wantsLayer = true
        layer?.backgroundColor = PaperTheme.paper.cgColor

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = PaperTheme.serif(21, weight: .medium)
        titleLabel.textColor = PaperTheme.ink
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.yieldToSplitDivider()

        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = PaperTheme.mono(10)
        metaLabel.textColor = PaperTheme.inkSoft
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.yieldToSplitDivider()

        for label in [titleLabel, metaLabel] {
            // Resting the pointer on a line that is cut shows all of it.
            label.allowsExpansionToolTips = true
        }

        card.translatesAutoresizingMaskIntoConstraints = false
        metadata.translatesAutoresizingMaskIntoConstraints = false

        configureWorkbookBar()

        addSubview(titleLabel)
        addSubview(badge)
        addSubview(metaLabel)
        addSubview(workbookBar)
        addSubview(card)
        addSubview(metadata)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 22),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),

            badge.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            badge.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12),
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 7),
            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),

            workbookBar.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 18),
            workbookBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            workbookBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),

            card.topAnchor.constraint(equalTo: workbookBar.bottomAnchor, constant: 0),
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),

            metadata.topAnchor.constraint(equalTo: card.bottomAnchor, constant: 20),
            metadata.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            metadata.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            metadata.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20)
        ])

        for content in surfaces.map(\.view) {
            content.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(content)
            NSLayoutConstraint.activate([
                content.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
                content.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
                content.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
                content.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10)
            ])
        }

        showEmptySelection()
    }

    private func configureWorkbookBar() {
        workbookBar.translatesAutoresizingMaskIntoConstraints = false
        workbookBar.onSelectMode = { [weak self] mode in
            self?.tables?.mode = mode
            self?.showTables()
        }
        workbookBar.onSelectSheet = { [weak self] index in
            guard let self, let tables = self.tables, tables.sheets.indices.contains(index) else { return }
            self.tables?.sheet = index
            // Choosing a sheet is a request to see that sheet, so it also
            // switches away from the page image.
            self.tables?.mode = .table
            self.showTables()
        }
    }
}
