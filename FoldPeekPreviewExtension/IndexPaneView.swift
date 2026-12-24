import AppKit

/// What the index reports to whoever shows a preview beside it.
@MainActor
protocol IndexPaneViewDelegate: AnyObject {
    /// The selection moved to `node`, or away from everything.
    func indexPane(_ indexPane: IndexPaneView, didSelect node: FolderNode?)
    /// `node` opened or closed, or more is known about its contents.
    func indexPane(_ indexPane: IndexPaneView, didChangeExpansionOf node: FolderNode)
}

/// The left column: heading, filter, legend, the list itself, and its figures.
///
/// It draws an `IndexModel` and turns what the reader does into calls on it.
/// Whatever is done with an entry outside the panel goes through `EntryActions`.
/// What a selection means for the rest of the panel is the delegate's business.
final class IndexPaneView: NSView {
    private static let entryCell = NSUserInterfaceItemIdentifier("entry")
    private static let headingCell = NSUserInterfaceItemIdentifier("heading")
    /// The space between the column's edges and its text.
    private static let margin: CGFloat = 20

    weak var delegate: IndexPaneViewDelegate?

    private let model: IndexModel
    private let preferences: Preferences
    private let actions: EntryActions
    private let pasteboard: NSPasteboard
    private let options: IndexOptionsMenu
    private let thumbnails = ThumbnailProvider()

    private let header = IndexHeaderView()
    private let legend = IndexLegendView()
    private let outlineView = IndexOutlineView()
    private let outlineScrollView = NSScrollView()
    private let footerRule = NSView()
    private let footer = IndexFooterView()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")
    /// Without a legend there is no row to leave room for.
    private lazy var legendGap = legend.topAnchor.constraint(equalTo: header.bottomAnchor)

    private var metrics: IndexRowMetrics
    private lazy var columns = columnsInList

    /// Set while the list is being rebuilt. Selection and folders are put back
    /// piece by piece, and only the outcome is worth a report.
    private var isRebuilding = false
    private var openFolders = OpenFolders.none
    /// Reads the whole tree for "expand all"; nil when nothing is being read.
    private var treeReading: Task<Void, Never>?
    /// Where the reader is, kept because a new listing replaces the root and
    /// the selection, and another previewed folder all three.
    private var place: (base: URL?, root: URL, selection: URL?)?

    /// - Parameter pasteboard: Where copying writes.
    init(model: IndexModel, preferences: Preferences, actions: EntryActions, pasteboard: NSPasteboard = .general) {
        self.model = model
        self.preferences = preferences
        self.actions = actions
        self.pasteboard = pasteboard
        options = IndexOptionsMenu(model: model, preferences: preferences)
        metrics = Self.metrics(from: preferences)
        super.init(frame: .zero)
        configureHeader()
        configureList()
        assembleColumn()
        legend.onSelect = { [weak self] in self?.jump(to: $0) }
        model.onChange = { [weak self] in self?.show($0) }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(preferencesDidChange),
            name: Preferences.didChangeNotification,
            object: preferences
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unused") }

    deinit { treeReading?.cancel() }

    // MARK: - State

    var selectedNode: FolderNode? {
        node(atRow: outlineView.selectedRow)
    }

    func isExpanded(_ node: FolderNode) -> Bool {
        outlineView.isItemExpanded(node)
    }

    private func node(atRow row: Int) -> FolderNode? {
        outlineView.item(atRow: row) as? FolderNode
    }

    // MARK: - Showing the model

    private func show(_ change: IndexModel.Change) {
        switch change {
        case .folder: showFolder()
        case .rows: showRows()
        case let .node(node): showChildren(of: node)
        }
    }

    private func showFolder() {
        endExpandingAll()
        footer.endActivity()
        header.show(trail: model.trail)
        updateWays()
        header.searchField.stringValue = model.filterText

        let returning = nodeHoldingPlace()
        // Every row is new, and so every folder shut. A reader who asked for
        // all of them to be open still gets that when the same folder has been
        // read again, with its hidden files for one.
        let isSameFolder = place.map { $0.base == model.baseURL && $0.root == model.rootURL } ?? false
        let expandsAll = isSameFolder && openFolders.isEveryFolder
        openFolders = .none

        isRebuilding = true
        rebuildList(opening: openFolders)
        outlineView.deselectAll(nil)
        outlineView.scroll(.zero)
        if let returning {
            select(returning)
            outlineView.scrollRowToVisible(outlineView.selectedRow)
        } else if let first = model.preferredInitialNode {
            // Not scrolled to: a folder opens at its top, and the preview names
            // the file it shows.
            select(first)
        }
        isRebuilding = false
        reportSelection()
        if expandsAll { expandAll() }
    }

    /// The row that is, or contains, whatever the reader last had in view. This
    /// brings them back to the folder they come up from, and to the same entry
    /// when the same folder is read again. Going down there is no such row, and
    /// in another previewed folder the reader has not been anywhere yet.
    private func nodeHoldingPlace() -> FolderNode? {
        guard let place, place.base == model.baseURL else { return nil }
        let target = (place.selection ?? place.root).pathComponents
        return model.visibleGroups.lazy.flatMap(\.visibleNodes).first {
            target.starts(with: $0.item.url.pathComponents)
        }
    }

    private func showRows() {
        // The filter opened folders for its matches. When it is given up, the
        // ones around the selected match stay open, or that would go with them.
        if model.filterText.isEmpty, let selectedNode {
            for folder in folders(around: selectedNode) { openFolders.set(folder, isOpen: true) }
        }
        rearrange(opening: foldersToShowOpen)
    }

    /// Lists everything afresh with these folders open, keeps the selection
    /// where it is still listed, and reports what became of it.
    private func rearrange(opening open: OpenFolders) {
        let selected = selectedNode
        var isStillListed = true
        keepingSelectionInSight {
            isRebuilding = true
            rebuildList(opening: open)
            isStillListed = selected.map(select) ?? true
            isRebuilding = false
        }
        // Matches read from the first one down.
        if !model.filterText.isEmpty { outlineView.scroll(.zero) }

        guard let selected else { return }
        if !isStillListed {
            reportSelection()
        } else if selected.item.isDirectory {
            delegate?.indexPane(self, didChangeExpansionOf: selected)
        }
    }

    /// Opens the folder whose children have just arrived. With none to show,
    /// its row and its description say why.
    private func showChildren(of node: FolderNode) {
        guard outlineView.row(forItem: node) >= 0 else { return }
        outlineView.reloadItem(node, reloadChildren: true)
        if model.isExpandable(node) {
            outlineView.expandItem(node)
        } else {
            expansionDidChange(of: node)
        }
    }

    /// Selects by node, because reloading keeps the selection by row number,
    /// which in another set of rows is some other entry. A node that is gone
    /// leaves nothing selected.
    @discardableResult
    private func select(_ node: FolderNode) -> Bool {
        let row = outlineView.row(forItem: node)
        guard row >= 0 else {
            outlineView.deselectAll(nil)
            return false
        }
        outlineView.selectRowIndexes([row], byExtendingSelection: false)
        return true
    }

    private func reportSelection() {
        let node = selectedNode
        place = model.rootURL.map { (model.baseURL, $0, node?.item.url) }
        delegate?.indexPane(self, didSelect: node)
    }

    /// Follows the selected row when `change` moves it out of the reader's
    /// sight. One that was not in sight is no reason to move the list.
    private func keepingSelectionInSight(_ change: () -> Void) {
        let row = outlineView.selectedRow
        let wasInSight = row >= 0 && outlineView.visibleRect.intersects(outlineView.rect(ofRow: row))
        change()
        if wasInSight { outlineView.scrollRowToVisible(outlineView.selectedRow) }
    }

    private func rebuildList(opening open: OpenFolders) {
        outlineView.reloadData()
        // All or none in one call: one by one, thousands of folders would take
        // several times as long. What is left for `arrange` is little, because
        // the list keeps folders as they are when it is only reordered.
        if open.isEveryFolder {
            outlineView.expandItem(nil, expandChildren: true)
        } else if open.isNone {
            outlineView.collapseItem(nil, collapseChildren: true)
        }
        for group in model.visibleGroups {
            // Headings always start open. A collapsed group is a group you
            // forget you have, and the point of the grouping is to show
            // everything at once.
            outlineView.expandItem(group)
            arrange(group.visibleNodes, opening: open)
        }

        let vacancy = model.vacancy
        emptyLabel.stringValue = vacancy.map(message) ?? ""
        emptyLabel.isHidden = vacancy == nil
        outlineView.isHidden = vacancy != nil

        legend.update(
            model.visibleGroups.map { ($0.category, $0.visibleNodes.count) },
            isFiltered: !model.filterText.isEmpty
        )
        legendGap.constant = legend.isEmpty ? 0 : 7
        updateFooter()
    }

    /// Draws every row again where it is, for a change in how rows look.
    private func redrawRows() {
        let selected = selectedNode
        isRebuilding = true
        outlineView.reloadData()
        if let selected { select(selected) }
        isRebuilding = false
    }

    /// Opens these folders and shuts the others. Only the ones that have rows to
    /// show are touched, so this cannot pull in new directories.
    private func arrange(_ nodes: [FolderNode], opening open: OpenFolders) {
        for node in nodes where !node.visibleChildren.isEmpty {
            if open.contains(node) {
                outlineView.expandItem(node)
                arrange(node.visibleChildren, opening: open)
            } else if outlineView.isItemExpanded(node) {
                outlineView.collapseItem(node, collapseChildren: true)
            }
        }
    }

    /// The filter opens every folder that holds a match. Without one it is up
    /// to the reader.
    private var foldersToShowOpen: OpenFolders {
        model.filterText.isEmpty ? openFolders : .all
    }

    /// The folders a row lies in, from the innermost out.
    private func folders(around node: FolderNode) -> some Sequence<FolderNode> {
        sequence(first: node) { [outlineView] in outlineView.parent(forItem: $0) as? FolderNode }.dropFirst()
    }

    private func message(for vacancy: IndexModel.Vacancy) -> String {
        switch vacancy {
        case .emptyFolder:
            return PreviewPaneView.emptyFolderMessage(listsHiddenFiles: model.showsHiddenFiles)
        case let .unreadable(reason): return PreviewPaneView.unreadableFolderMessage(reason)
        case .noMatches: return "没有匹配的条目。\n只搜索已读取的内容，\n未展开的文件夹未搜索。"
        }
    }

    private func updateFooter() {
        footer.update(model.statistics, isFiltered: !model.filterText.isEmpty)
    }

    // MARK: - Moving between folders

    private func navigate(to destination: IndexHeaderView.Destination) {
        leave {
            switch destination {
            case .back: model.goBack()
            case .forward: model.goForward()
            case .up: model.goUp()
            case let .folder(url): model.show(url)
            }
        }
    }

    private func enter(_ node: FolderNode) {
        leave { model.enter(node) }
    }

    /// Runs `move`, which asks the model for another folder. The way back is
    /// open from then on, not only once the folder has arrived, so that a slow
    /// one can be called off.
    private func leave(_ move: () -> Void) {
        endExpandingAll()
        footer.showActivity("正在读取文件夹…")
        move()
        updateWays()
    }

    private func updateWays() {
        header.update(canGoBack: model.canGoBack, canGoForward: model.canGoForward, canGoUp: model.canGoUp)
    }

    // MARK: - Opening folders in place

    private func toggle(_ item: Any) {
        if outlineView.isItemExpanded(item) {
            outlineView.collapseItem(item)
        } else {
            outlineView.expandItem(item)
        }
    }

    /// The folders open together, when the model has read them all and
    /// announces the rows.
    private func expandAll() {
        guard model.rootURL != nil else { return }
        endExpandingAll()
        openFolders = .all
        footer.showActivity("正在读取全部文件夹…")
        treeReading = Task { [weak self, model] in
            await model.loadAllChildren()
            guard !Task.isCancelled else { return }
            self?.endExpandingAll()
        }
    }

    /// Stops reading the tree, if that is under way, and no longer says so.
    private func endExpandingAll() {
        guard let treeReading else { return }
        treeReading.cancel()
        self.treeReading = nil
        footer.endActivity()
    }

    private func collapseAll() {
        endExpandingAll()
        openFolders = .none
        // Shuts the folders that the filter opened as well.
        rearrange(opening: openFolders)
    }

    // MARK: - Clicks, keys, and jumps

    /// A click anywhere on a folder row opens or closes it: there is no
    /// disclosure triangle to aim for. A heading folds its own group.
    @objc private func handleClick() {
        guard let item = outlineView.item(atRow: outlineView.clickedRow) else { return }
        if item is IndexGroup || (item as? FolderNode)?.item.isDirectory == true {
            toggle(item)
        }
    }

    @objc private func handleDoubleClick() {
        guard let item = outlineView.item(atRow: outlineView.clickedRow) else { return }
        if let node = item as? FolderNode {
            open(node)
        } else {
            // Two quick clicks on a heading are two clicks.
            toggle(item)
        }
    }

    /// Goes into a folder, and hands a document to its application.
    private func open(_ node: FolderNode) {
        if node.item.isDirectory {
            enter(node)
        } else {
            // The system may take its time, and a closed panel does not wait.
            Task { [weak self, actions] in
                let outcome = await actions.activate(node.item)
                self?.report(outcome)
            }
        }
    }

    /// An action that is refused says so; one that worked speaks for itself.
    private func report(_ outcome: EntryActionOutcome) {
        guard case let .refused(reason) = outcome else { return }
        // A reason of two lines takes height from the list, and the row it is
        // about may be the last one in sight.
        keepingSelectionInSight {
            footer.showNotice(reason)
            layoutSubtreeIfNeeded()
        }
    }

    private func menu(forRow row: Int) -> NSMenu? {
        guard let node = node(atRow: row) else { return nil }
        // The menu acts on what the preview shows.
        outlineView.selectRowIndexes([row], byExtendingSelection: false)
        return actions.menu(
            for: node.item,
            pasteboard: pasteboard,
            enterFolder: { [weak self] _ in
                // The list may have moved on while the menu was open.
                guard let self, self.outlineView.row(forItem: node) >= 0 else { return }
                self.enter(node)
            },
            report: { [weak self] in self?.report($0) }
        )
    }

    /// Command keys reach every view in the window, wherever the focus is.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command else { return false }

        switch event.charactersIgnoringModifiers {
        case "f":
            window?.makeFirstResponder(header.searchField)
            return true
        case "c" where window?.firstResponder === outlineView:
            // The panel may have no menu bar of its own to offer Copy.
            outlineView.copy(nil)
            return true
        default:
            return false
        }
    }

    /// Scrolls a group's heading to the top of the list rather than merely into
    /// view — landing on the heading is what makes the jump legible.
    private func jump(to category: FileCategory) {
        guard let group = model.visibleGroups.first(where: { $0.category == category }) else { return }
        outlineView.expandItem(group)

        let row = outlineView.row(forItem: group)
        guard row >= 0 else { return }

        let clipView = outlineScrollView.contentView
        let maximumY = max(0, outlineView.bounds.height - clipView.bounds.height)
        let target = min(max(0, outlineView.rect(ofRow: row).minY - 4), maximumY)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.allowsImplicitAnimation = true
            clipView.animator().setBoundsOrigin(NSPoint(x: 0, y: target))
        } completionHandler: { [weak self] in
            guard let self else { return }
            self.outlineScrollView.reflectScrolledClipView(clipView)
        }
    }

    // MARK: - Text size, row height, and columns

    private static func metrics(from preferences: Preferences) -> IndexRowMetrics {
        IndexRowMetrics(scale: preferences.textScale, density: preferences.rowDensity)
    }

    @objc private func preferencesDidChange() {
        let current = Self.metrics(from: preferences)
        guard current != metrics else { return }
        metrics = current
        columns = columnsInList
        outlineView.rowHeight = metrics.rowHeight
        redrawRows()
        outlineView.scrollRowToVisible(outlineView.selectedRow)
    }

    /// A scroll bar that is always shown takes its width from the rows, and
    /// only in a list long enough to scroll. The figures end on the column's
    /// text margin either way.
    private var columnsInList: IndexRowColumns {
        let list = outlineScrollView.contentView.frame
        return metrics.columns(
            inListOfWidth: list.width,
            trailingMargin: Self.margin - (outlineScrollView.bounds.width - list.maxX)
        )
    }

    @objc private func listDidResize() {
        let current = columnsInList
        guard current != columns else { return }
        columns = current
        outlineView.enumerateAvailableRowViews { rowView, _ in
            (rowView as? IndexRowView)?.trailingMargin = current.trailingMargin
            switch rowView.view(atColumn: 0) {
            case let cell as IndexCellView: cell.apply(self.metrics, columns: current)
            case let heading as IndexGroupHeaderView: heading.apply(self.metrics, columns: current)
            default: break
            }
        }
    }

    // MARK: - Layout

    private func configureHeader() {
        header.onNavigate = { [weak self] in self?.navigate(to: $0) }
        header.makeOptionsMenu = { [options] in options.makeMenu() }
        header.searchField.delegate = self
        // The clear button changes the text without any typing.
        header.searchField.target = self
        header.searchField.action = #selector(applyFilter)
        options.onExpandAll = { [weak self] in self?.expandAll() }
        options.onCollapseAll = { [weak self] in self?.collapseAll() }
    }

    private func configureList() {
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.action = #selector(handleClick)
        outlineView.doubleAction = #selector(handleDoubleClick)
        outlineView.menuForRow = { [weak self] in self?.menu(forRow: $0) }
        outlineView.onOpen = { [weak self] in
            guard let self, let node = self.selectedNode else { return }
            self.open(node)
        }
        outlineView.onCopy = { [weak self] in
            guard let self else { return }
            let entries = self.selectedNode.map { [$0.item] } ?? []
            self.report(self.actions.copyFiles(entries, to: self.pasteboard))
        }
        outlineView.onEscape = { [weak self] in self?.clearFilter() ?? false }
        outlineView.setDraggingSourceOperationMask(EntryActions.dragOperationMask, forLocal: false)
        outlineView.setDraggingSourceOperationMask([], forLocal: true)
        outlineView.setAccessibilityLabel("文件索引")

        outlineView.headerView = nil
        outlineView.style = .plain
        outlineView.backgroundColor = PaperTheme.cream
        outlineView.usesAlternatingRowBackgroundColors = false
        outlineView.gridStyleMask = []
        outlineView.allowsMultipleSelection = false
        outlineView.rowHeight = metrics.rowHeight
        outlineView.intercellSpacing = NSSize(width: 0, height: 0)
        outlineView.indentationPerLevel = 13
        outlineView.autoresizesOutlineColumn = false
        outlineView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle

        let column = NSTableColumn(identifier: Self.entryCell)
        column.resizingMask = .autoresizingMask
        column.minWidth = 200
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column

        outlineScrollView.documentView = outlineView
        outlineScrollView.hasVerticalScroller = true
        outlineScrollView.autohidesScrollers = true
        // The narrow kind fits beside the figures, inside the column's margin.
        outlineScrollView.verticalScroller?.controlSize = .small
        outlineScrollView.borderType = .noBorder
        outlineScrollView.drawsBackground = false
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(listDidResize),
            name: NSView.frameDidChangeNotification,
            object: outlineScrollView.contentView
        )

        emptyLabel.alignment = .center
        emptyLabel.font = PaperTheme.serif(12)
        emptyLabel.textColor = PaperTheme.inkSoft
        emptyLabel.isHidden = true
        emptyLabel.yieldToSplitDivider()
    }

    private func assembleColumn() {
        wantsLayer = true
        layer?.backgroundColor = PaperTheme.cream.cgColor
        footerRule.wantsLayer = true
        footerRule.layer?.backgroundColor = PaperTheme.hairline.cgColor

        for subview in [header, legend, outlineScrollView, footerRule, footer, emptyLabel] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
        }

        // Everything but the list and its message runs from margin to margin.
        for subview in [header, legend, footerRule, footer] {
            subview.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.margin).isActive = true
            subview.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.margin).isActive = true
        }

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            legendGap,

            outlineScrollView.topAnchor.constraint(equalTo: legend.bottomAnchor, constant: 4),
            outlineScrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            outlineScrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            outlineScrollView.bottomAnchor.constraint(equalTo: footerRule.topAnchor),

            footerRule.heightAnchor.constraint(equalToConstant: 1),
            footerRule.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -7),

            footer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),

            emptyLabel.centerXAnchor.constraint(equalTo: outlineScrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: outlineScrollView.centerYAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 260)
        ])
    }
}

// MARK: - Filter

extension IndexPaneView: NSSearchFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        applyFilter()
    }

    /// Escape gives up the filter, then the field. Return and the down arrow
    /// move on to what was found.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.cancelOperation):
            if !clearFilter() { window?.makeFirstResponder(outlineView) }
        case #selector(NSResponder.insertNewline), #selector(NSResponder.moveDown):
            window?.makeFirstResponder(outlineView)
            if selectedNode == nil, let first = model.preferredInitialNode {
                select(first)
                outlineView.scrollRowToVisible(outlineView.selectedRow)
            }
        default:
            return false
        }
        return true
    }

    @objc private func applyFilter() {
        let field = header.searchField
        // Half-composed input, pinyin for one, is not the query yet.
        let editor = field.currentEditor() as? NSTextView
        guard editor?.hasMarkedText() != true else { return }

        let query = field.stringValue.trimmingCharacters(in: .whitespaces)
        // Typing and the field's own action both arrive here.
        guard query != model.filterText else { return }
        model.setFilter(query)
    }

    /// False when there is no filter to clear.
    private func clearFilter() -> Bool {
        guard !header.searchField.stringValue.isEmpty else { return false }
        header.searchField.stringValue = ""
        applyFilter()
        return true
    }
}

// MARK: - List

extension IndexPaneView: NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if let group = item as? IndexGroup { return group.visibleNodes.count }
        guard let node = item as? FolderNode else { return model.visibleGroups.count }
        return node.visibleChildren.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let group = item as? IndexGroup { return group.visibleNodes[index] }
        guard let node = item as? FolderNode else { return model.visibleGroups[index] }
        return node.visibleChildren[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        if item is IndexGroup { return true }
        guard let node = item as? FolderNode else { return false }
        return model.isExpandable(node)
    }

    /// Dragging a row out hands over the entry as a file. Headings stay put.
    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        (item as? FolderNode).map { EntryActions.pasteboardWriter(for: $0.item) }
    }

    /// A heading is a label, not a destination — selecting it would put the
    /// inspector in a state that describes nothing.
    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        !(item is IndexGroup)
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        item is IndexGroup ? metrics.headingHeight : metrics.rowHeight
    }

    /// A folder that has not been read stays shut for now: this asks for its
    /// children, and `showChildren(of:)` opens it when they arrive. A rebuild
    /// opens what is there and asks for nothing.
    func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool {
        guard let node = item as? FolderNode, !node.isLoaded else { return true }
        guard !isRebuilding, model.mayExpand(node) else { return false }
        model.requestChildren(of: node)
        redrawRow(of: node)
        return false
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard let node = folderMovedByReader(notification) else { return }
        openFolders.set(node, isOpen: true)
        // The ones inside are as they were when this one was shut, which the
        // list no longer knows if the filter took it out in the meantime.
        isRebuilding = true
        arrange(node.visibleChildren, opening: foldersToShowOpen)
        isRebuilding = false
        expansionDidChange(of: node)
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        guard let node = folderMovedByReader(notification) else { return }
        // Shutting a folder or a group is reported for every open folder inside
        // it as well. Those are open again when it is.
        let parent = outlineView.parent(forItem: node)
        guard outlineView.isItemExpanded(parent) || outlineView.isCollapsingChildren else { return }
        openFolders.set(node, isOpen: false)
        expansionDidChange(of: node)
    }

    /// The folder that opened or closed, unless a rebuild did that.
    private func folderMovedByReader(_ notification: Notification) -> FolderNode? {
        isRebuilding ? nil : notification.userInfo?["NSObject"] as? FolderNode
    }

    /// The folder glyph is the open/closed cue and the note reports what
    /// loading found, so the row is redrawn whenever either may differ.
    private func expansionDidChange(of node: FolderNode) {
        redrawRow(of: node)
        updateFooter()
        delegate?.indexPane(self, didChangeExpansionOf: node)
    }

    private func redrawRow(of node: FolderNode) {
        let row = outlineView.row(forItem: node)
        guard row >= 0 else { return }
        outlineView.reloadData(forRowIndexes: [row], columnIndexes: [0])
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isRebuilding else { return }
        reportSelection()
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let rowView = IndexRowView()
        rowView.isHeading = item is IndexGroup
        rowView.trailingMargin = columns.trailingMargin
        return rowView
    }

    func outlineView(
        _ outlineView: NSOutlineView,
        viewFor tableColumn: NSTableColumn?,
        item: Any
    ) -> NSView? {
        if let group = item as? IndexGroup {
            let heading = reusableView(Self.headingCell) { IndexGroupHeaderView() }
            heading.apply(metrics, columns: columns)
            heading.update(category: group.category, count: group.visibleNodes.count)
            return heading
        }

        guard let node = item as? FolderNode else { return nil }
        let cell = reusableView(Self.entryCell) { IndexCellView() }
        fill(cell, for: node)
        return cell
    }

    private func reusableView<View: NSView>(
        _ identifier: NSUserInterfaceItemIdentifier,
        create: () -> View
    ) -> View {
        if let reused = outlineView.makeView(withIdentifier: identifier, owner: self) as? View {
            return reused
        }
        let created = create()
        created.identifier = identifier
        return created
    }

    private func fill(_ cell: IndexCellView, for node: FolderNode) {
        let entry = node.item
        let category = FileCategory.of(entry)
        cell.apply(metrics, columns: columns)
        cell.show(IndexRowContent(
            name: entry.name,
            category: category,
            mark: mark(for: node, in: category),
            note: note(for: node),
            date: IndexDateText.string(for: entry.modificationDate),
            size: entry.isDirectory || entry.isSymbolicLink ? "" : entry.formattedSize
        ))
        // Last, because a picture that is already cached arrives within the call.
        cell.thumbnailRequest = thumbnails.requestThumbnail(
            for: entry,
            pointSize: metrics.thumbnailSide,
            scale: window?.backingScaleFactor ?? 2
        ) { [weak cell] image in
            if let image { cell?.showThumbnail(image) }
        }
    }

    private func mark(for node: FolderNode, in category: FileCategory) -> IndexRowContent.Mark {
        let entry = node.item
        if entry.isDirectory { return .glyph(isExpanded(node) ? "folder.fill" : "folder") }

        // Without an extension short enough for the chip, the category's glyph
        // carries the colour instead.
        let type = entry.url.pathExtension.uppercased()
        guard !entry.isSymbolicLink, 1...4 ~= type.count else { return .glyph(category.symbol) }
        return .type(type)
    }

    /// The one thing about an entry that its name and figures do not say. What
    /// became of reading a folder outranks what kind of folder it is.
    private func note(for node: FolderNode) -> String {
        if model.isLoadingChildren(of: node) { return "读取中…" }
        switch model.listing(of: node) {
        case .unreadable: return "无法读取"
        case .listed(_, isPartial: true): return "未列全"
        default: break
        }
        if node.item.isPackage { return "程序包" }
        return node.item.isCloudPlaceholder ? "未下载" : ""
    }
}

/// Which folders the reader has open.
///
/// The list itself cannot say: it forgets a folder that the filter takes out,
/// and has others open for the matches in them.
private struct OpenFolders {
    static let none = OpenFolders(isEveryFolder: false)
    static let all = OpenFolders(isEveryFolder: true)

    /// Whether "expand all" was the last word on every folder but `exceptions`.
    /// It counts for folders that have yet to be read as well.
    let isEveryFolder: Bool
    /// The folders opened or shut one by one, against what goes for the rest.
    private var exceptions: Set<FolderNode> = []

    private init(isEveryFolder: Bool) {
        self.isEveryFolder = isEveryFolder
    }

    var isNone: Bool { !isEveryFolder && exceptions.isEmpty }

    func contains(_ folder: FolderNode) -> Bool {
        exceptions.contains(folder) != isEveryFolder
    }

    mutating func set(_ folder: FolderNode, isOpen: Bool) {
        if isOpen == isEveryFolder {
            exceptions.remove(folder)
        } else {
            exceptions.insert(folder)
        }
    }
}
