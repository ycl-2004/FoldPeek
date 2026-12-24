import AppKit
import Testing

/// Where two things the reader does with the index meet: folders and the
/// filter, one folder and the next, a slow disk and an impatient reader, a full
/// column and what has to fit in it.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
final class IndexPaneDefectTests {
    private let root: URL
    private let preferences = Preferences(defaults: MemoryDefaults())

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FoldPeekTests-\(UUID().uuidString)", isDirectory: true)
        for path in ["README.md", "alpha/one.txt", "alpha/inner/deep.txt", "beta/gamma/two.txt", "other.txt"] {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data("text".utf8).write(to: file)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    // MARK: - Folders and the filter

    @Test func closingEveryFolderKeepsASelectionThatIsStillListed() async {
        let stage = await openedStage()
        stage.choose("折叠全部文件夹")

        #expect(stage.pane.selectedNode?.item.name == "README.md")
        #expect(stage.selections == ["README.md"])
    }

    @Test func foldersTheReaderOpenedAreOpenAgainAfterFiltering() async {
        let stage = await openedStage()
        stage.click("alpha")
        await waitUntil { stage.row("one.txt") != nil }

        stage.type("other")
        stage.type("")
        #expect(stage.row("one.txt") != nil)
    }

    @Test func foldersTheFilterOpenedAreShutAgainAfterIt() async {
        let stage = await stageWithEveryFolderRead()
        stage.type("two")
        #expect(stage.row("two.txt") != nil)

        stage.type("")
        #expect(stage.rows == ["# 文件夹", "alpha", "beta", "# 文本", "other.txt", "README.md"])
    }

    @Test func aMatchTheReaderPickedIsStillThereAfterTheFilter() async {
        let stage = await stageWithEveryFolderRead()
        stage.type("deep")
        stage.click("deep.txt")

        stage.type("")
        #expect(stage.pane.selectedNode?.item.name == "deep.txt")
        #expect(stage.selections.last == "deep.txt")
        #expect(stage.row("two.txt") == nil)
    }

    @Test func aFolderShutUnderTheFilterStaysShut() async {
        let stage = await openedStage()
        stage.click("alpha")
        await waitUntil { stage.row("one.txt") != nil }

        stage.type("one")
        stage.click("alpha")
        stage.type("")
        #expect(stage.row("one.txt") == nil)
    }

    @Test func aFolderReopenedUnderTheFilterDoesNotKeepTheOnesTheFilterOpenedInIt() async {
        let stage = await stageWithEveryFolderRead()
        stage.type("deep")
        stage.click("alpha")
        stage.click("alpha")
        #expect(stage.row("deep.txt") != nil)

        stage.type("")
        #expect(stage.row("one.txt") != nil)
        #expect(stage.row("deep.txt") == nil)
    }

    @Test func aFolderShutBeforeTheFilterKeepsWhatWasOpenInIt() async {
        let stage = await openedStage()
        stage.click("alpha")
        await waitUntil { stage.row("inner") != nil }
        stage.click("inner")
        await waitUntil { stage.row("deep.txt") != nil }
        stage.click("alpha")

        stage.type("other")
        stage.type("")
        #expect(stage.row("inner") == nil)
        stage.click("alpha")
        #expect(stage.row("deep.txt") != nil)
    }

    @Test func aGroupShutBeforeTheFilterKeepsItsFoldersOpen() async {
        let stage = await openedStage()
        stage.click("alpha")
        await waitUntil { stage.row("one.txt") != nil }
        stage.click("# 文件夹")
        #expect(stage.row("alpha") == nil)

        stage.type("other")
        stage.type("")
        #expect(stage.row("one.txt") != nil)
    }

    @Test func aFolderShutWithAllInsideItOpensWithNothingOpenInIt() async {
        let stage = await openedStage()
        stage.choose("展开全部文件夹")
        await waitUntil { stage.row("deep.txt") != nil }
        stage.click("alpha")
        stage.click("alpha")
        #expect(stage.row("deep.txt") != nil)

        stage.outline.keyDown(with: stage.key("\u{F702}", [.option, .function, .numericPad]))
        #expect(stage.row("inner") == nil)
        stage.click("alpha")
        #expect(stage.row("inner") != nil)
        #expect(stage.row("deep.txt") == nil)
    }

    @Test func closesEveryFolderUnderTheFilterToo() async {
        let stage = await stageWithEveryFolderRead()
        stage.type("deep")
        stage.choose("折叠全部文件夹")
        #expect(stage.rows == ["# 文件夹", "alpha"])

        stage.type("")
        #expect(stage.row("inner") == nil)
    }

    // MARK: - Every folder at once

    /// Listing 20,000 rows holds the main thread, so it is not done twice.
    @Test func opensEveryFolderInOneGo() async {
        let stage = await openedStage()
        let source = CountingSource(standingInFor: stage.outline)
        stage.choose("降序")
        let once = source.listings
        #expect(once > 0)

        stage.choose("展开全部文件夹")
        await waitUntil { stage.row("two.txt") != nil }
        #expect(source.listings == 2 * once)
    }

    @Test func openingEveryFolderLeavesTheListWhereItIs() async throws {
        try addFiles(40, to: "")
        let stage = await openedStage(size: NSSize(width: 320, height: 420))
        #expect(!stage.isInSight("README.md"))

        stage.choose("展开全部文件夹")
        await waitUntil { stage.row("two.txt") != nil }
        #expect(stage.outline.visibleRect.minY == 0)
    }

    @Test func openingEveryFolderFollowsASelectionInSight() async throws {
        try addFiles(40, to: "alpha")
        let stage = await openedStage(size: NSSize(width: 320, height: 420))
        stage.click("other.txt")

        stage.choose("展开全部文件夹")
        await waitUntil { stage.row("two.txt") != nil }
        #expect(stage.outline.visibleRect.minY > 0)
        #expect(stage.isInSight("other.txt"))
    }

    @Test func aFolderShutWhileTheOthersAreReadStaysShut() async throws {
        let disk = SlowDisk()
        defer { disk.releaseAll() }
        let stage = await openedStage(scan: disk.scan)
        disk.hold("beta")
        stage.choose("展开全部文件夹")
        let alpha = try #require(stage.node("alpha"))
        await waitUntil { alpha.isLoaded }
        stage.click("alpha")
        #expect(stage.row("one.txt") != nil)
        stage.click("alpha")

        disk.releaseAll()
        await waitUntil { stage.row("two.txt") != nil }
        #expect(stage.row("one.txt") == nil)
    }

    @Test func closingEveryFolderCallsOffOpeningThem() async throws {
        let disk = SlowDisk()
        defer { disk.releaseAll() }
        let stage = await openedStage(scan: disk.scan)
        disk.hold("beta")
        let beta = try #require(stage.node("beta"))
        stage.choose("展开全部文件夹")
        await waitUntil { stage.footerText == "正在读取全部文件夹…" }

        stage.choose("折叠全部文件夹")
        #expect(stage.footerText.hasPrefix("2 个文件夹 · 2 个文件"))
        disk.releaseAll()
        await waitUntil { beta.isLoaded }
        for _ in 0..<20 { await Task.yield() }
        #expect(stage.rows.count == 6)
    }

    @Test func everyFolderStaysOpenWhenTheHiddenFilesAreListedAsWell() async throws {
        try Data("text".utf8).write(to: root.appendingPathComponent("alpha/.hidden.txt"))
        let stage = await openedStage()
        stage.choose("展开全部文件夹")
        await waitUntil { stage.row("two.txt") != nil }

        stage.choose("显示隐藏文件")
        await waitUntil { stage.row(".hidden.txt") != nil }
        #expect(stage.row("deep.txt") != nil)
        #expect(stage.pane.selectedNode?.item.name == "README.md")
    }

    @Test func expandsEveryFolderOfASecondFolderWhileTheFirstIsStillBeingRead() async {
        let disk = SlowDisk()
        defer { disk.releaseAll() }
        let stage = await openedStage(scan: disk.scan)
        disk.hold("alpha")
        stage.choose("展开全部文件夹")
        stage.doubleClick("beta")
        await waitUntil { stage.crumbs.count == 2 }

        stage.choose("展开全部文件夹")
        disk.releaseAll()
        await waitUntil { stage.row("two.txt") != nil }
    }

    @Test func expandsEveryFolderAlsoWhenHiddenFilesAreAskedForMeanwhile() async throws {
        let disk = SlowDisk()
        defer { disk.releaseAll() }
        let stage = await openedStage(scan: disk.scan)
        disk.hold("alpha")
        let alpha = try #require(stage.node("alpha"))
        stage.choose("展开全部文件夹")
        await waitUntil { stage.model.isLoadingChildren(of: alpha) }
        stage.choose("显示隐藏文件")
        await waitUntil { stage.selections.count == 2 }

        disk.releaseAll()
        await waitUntil { stage.row("one.txt") != nil }
    }

    // MARK: - From folder to folder

    @Test func aFolderPreviewedAfterOneInsideItOpensAtItsReadMe() async {
        let stage = await openedStage(at: root.appendingPathComponent("alpha"))
        await stage.model.open(root)

        #expect(stage.pane.selectedNode?.item.name == "README.md")
    }

    @Test func doesNotSayThatHiddenFilesAreLeftOutWhileTheyAreListed() async throws {
        let empty = root.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        preferences.showsHiddenFiles = true
        let stage = await openedStage(at: empty)

        #expect(!stage.texts(in: stage.pane).contains { $0.contains("隐藏文件未列出") })
    }

    @Test func offersTheWayBackWhileAFolderIsStillBeingRead() async {
        let disk = SlowDisk()
        defer { disk.releaseAll() }
        let stage = await openedStage(scan: disk.scan)
        disk.hold("alpha")
        stage.doubleClick("alpha")

        #expect(stage.model.canGoBack)
        #expect(stage.button("后退").isEnabled)
    }

    @Test func goingBackCallsOffAFolderThatIsStillBeingRead() async {
        let disk = SlowDisk()
        defer { disk.releaseAll() }
        let stage = await openedStage(scan: disk.scan)
        disk.hold("alpha")
        stage.doubleClick("alpha")
        await waitUntil { stage.footerText == "正在读取文件夹…" }

        stage.button("后退").performClick(nil)
        await waitUntil { stage.footerText.hasPrefix("2 个文件夹 · 2 个文件") }
        #expect(stage.crumbs == [root.lastPathComponent])
        #expect(stage.pane.selectedNode?.item.name == "alpha")
        #expect(stage.enabledButtons == ["前进"])
    }

    /// A name that breaks at a hyphen leaves the rest of its place empty.
    @Test func aLongFolderNameIsShortenedInItsMiddle() async throws {
        let name = "first-" + String(repeating: "x", count: 80)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(name), withIntermediateDirectories: true
        )
        let stage = await openedStage(at: root.appendingPathComponent(name), size: NSSize(width: 320, height: 420))

        let inked = try inkedColumns(of: stage.trail) { $0.brightnessComponent < 0.5 }
        #expect(try #require(inked.last) > stage.trail.bounds.width * 0.9)
    }

    // MARK: - What fits

    @Test func tellsTheWholeFiguresWhereTheyAreCut() async throws {
        let stage = await openedStage(size: NSSize(width: 240, height: 420))
        let label = try #require(descendants(of: stage.footer, as: NSTextField.self).first)
        try #require(label.attributedStringValue.size().width > label.bounds.width)

        #expect(label.toolTip == label.stringValue || label.allowsExpansionToolTips)
        // What AppKit shows then: nothing where nothing is cut.
        #expect(label.expansionFrame(withFrame: label.bounds).width > label.bounds.width)
        stage.resize(to: NSSize(width: 519, height: 420))
        #expect(label.expansionFrame(withFrame: label.bounds).isEmpty)
    }

    /// The figures end where the line under the filter does, in a list that
    /// scrolls and in a short one, and wherever the scroll bar lies.
    @Test(arguments: [NSScroller.Style.legacy, .overlay], [false, true])
    func figuresEndOnTheMargin(beside style: NSScroller.Style, whenScrolling scrolls: Bool) async throws {
        try addFiles(60, to: "alpha")
        let stage = await openedStage(size: NSSize(width: 320, height: 420), scrollers: style)
        // The scroll bar comes while the rows are on show.
        if scrolls {
            stage.click("alpha")
            await waitUntil { stage.row("one.txt") != nil }
            stage.pane.layoutSubtreeIfNeeded()
        }

        let scrollView = try #require(stage.outline.enclosingScrollView)
        let barTakesRoom = scrollView.contentView.frame.maxX < scrollView.bounds.maxX
        #expect(barTakesRoom == (scrolls && style == .legacy))
        let margin = stage.header.frame.maxX
        for row in (0..<stage.outline.numberOfRows).filter(stage.isInSight) {
            let figure = try #require(stage.labels(ofRow: row).last)
            guard figure.alignment == .right else { continue }
            let edge = figure.alignmentRect(forFrame: figure.frame).maxX
            #expect(stage.pane.convert(NSPoint(x: edge, y: 0), from: figure.superview).x == margin, "\(row)")
        }
        #expect(stage.texts(ofRow: scrolls ? "file 0.txt" : "other.txt").count == 3)
    }

    /// Between the last figure and the scroll bar there is just room for the
    /// marker of the selected row.
    @Test(arguments: [NSScroller.Style.legacy, .overlay])
    func theMarkerOfTheSelectedRowKeepsClearOfTheFigures(beside style: NSScroller.Style) async throws {
        try addFiles(60, to: "")
        let stage = await openedStage(size: NSSize(width: 320, height: 420), scrollers: style)
        stage.click("file 0.txt")

        let row = try #require(stage.row("file 0.txt"))
        let rowView = try #require(stage.outline.rowView(atRow: row, makeIfNecessary: true))
        let figure = try #require(stage.labels(ofRow: row).last)
        let marker = try inkedColumns(of: rowView) { $0.redComponent > $0.blueComponent + 0.25 }
        #expect(marker.count == 3)
        #expect(try #require(marker.first) >= rowView.convert(figure.bounds, from: figure).maxX)
    }

    @Test func aReasonOfTwoLinesLeavesItsRowInSight() async throws {
        try addFiles(40, to: "")
        let stage = await openedStage(size: NSSize(width: 320, height: 420))
        stage.opener.refusal = "The application does not have permission to open this file, and the reason is long."
        let lowest = try #require(stage.row("file 20.txt"))
        // Its lower edge lies on the list's.
        stage.outline.scroll(NSPoint(x: 0, y: stage.outline.rect(ofRow: lowest).maxY - stage.outline.visibleRect.height))
        #expect(stage.isInSight(lowest) && !stage.isInSight(lowest + 1))
        let height = stage.footer.frame.height

        stage.doubleClick(stage.rows[lowest])
        await waitUntil { stage.footerText.hasPrefix("系统未能打开此条目") }
        #expect(stage.footer.frame.height > height)
        #expect(stage.isInSight(lowest))
    }

    @Test func aReasonDoesNotMoveTheListToARowOutOfSight() async throws {
        try addFiles(40, to: "")
        let stage = await openedStage(size: NSSize(width: 320, height: 420))
        stage.opener.refusal = "No."
        #expect(!stage.isInSight("README.md"))

        stage.outline.keyDown(with: stage.key("\r"))
        await waitUntil { stage.footerText.hasPrefix("系统未能打开此条目") }
        #expect(stage.outline.visibleRect.minY == 0)
    }

    // MARK: - The filter's own menu

    /// For a phone number AppKit's menu asks the reader's contacts, offers to
    /// call, and searches the web.
    @Test func theFilterOffersEditingCommandsAndNoWayOut() async throws {
        let stage = await openedStage()
        let field = stage.header.searchField
        stage.window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        func menu() throws -> NSMenu { try #require(editor.menu(for: stage.rightClick(on: editor))) }

        #expect(try !menu().allowsContextMenuPlugIns)
        #expect(try menu().items.filter { $0.title != "粘贴" }.map(\.isEnabled) == [false, false, true])

        editor.insertText("+86 138 0013 8000", replacementRange: NSRange(location: NSNotFound, length: 0))
        let all = try #require(try menu().items.firstIndex { $0.title == "全选" })
        try menu().performActionForItem(at: all)
        #expect(editor.selectedRange().length == 17)
        #expect(try menu().items.map(\.title) == ["剪切", "拷贝", "粘贴", "全选"])
        #expect(try menu().items.filter { $0.title != "粘贴" }.allSatisfy(\.isEnabled))
    }

    // MARK: - Closing

    @Test func isFreedWhileTheSystemIsStillOpeningAFile() async {
        let opener = PatientOpener()
        weak var pane: IndexPaneView?
        do {
            let model = IndexModel(preferences: preferences)
            let opened = IndexPaneView(model: model, preferences: preferences, actions: EntryActions(opener: opener))
            await model.open(root)
            descendants(of: opened, as: IndexOutlineView.self).first?.onOpen?()
            await waitUntil { opener.waiting != nil }
            pane = opened
        }
        await waitUntil { pane == nil }
        opener.waiting?.resume()
    }

    private func openedStage(
        at folder: URL? = nil,
        size: NSSize = NSSize(width: 519, height: 700),
        scrollers: NSScroller.Style? = nil,
        scan: @escaping IndexModel.Scan = DirectoryScanner.scan
    ) async -> IndexStage {
        let stage = IndexStage(size: size, preferences: preferences, scan: scan)
        if let scrollers { stage.outline.enclosingScrollView?.scrollerStyle = scrollers }
        await stage.model.open(folder ?? root)
        stage.pane.layoutSubtreeIfNeeded()
        return stage
    }

    /// Every folder has been read and is shut.
    private func stageWithEveryFolderRead() async -> IndexStage {
        let stage = await openedStage()
        stage.choose("展开全部文件夹")
        await waitUntil { stage.row("two.txt") != nil }
        stage.choose("折叠全部文件夹")
        return stage
    }

    private func addFiles(_ count: Int, to folder: String) throws {
        for index in 0..<count {
            try Data("text".utf8).write(to: root.appendingPathComponent(folder).appendingPathComponent("file \(index).txt"))
        }
    }

    /// Where, from left to right, a view has a pixel of the wanted colour, in
    /// whole points.
    private func inkedColumns(of view: NSView, where isWanted: (NSColor) -> Bool) throws -> [CGFloat] {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let columns = (0..<bitmap.pixelsWide).filter { x in
            (0..<bitmap.pixelsHigh).contains { y in
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                return color.alphaComponent > 0.5 && isWanted(color)
            }
        }
        return Set(columns.map { (CGFloat($0) / scale).rounded(.down) }).sorted()
    }
}

/// Hands the list what the index holds, and counts how often the list starts
/// over from the top.
@MainActor
private final class CountingSource: NSObject, NSOutlineViewDataSource {
    private let source: NSOutlineViewDataSource
    private(set) var listings = 0

    init(standingInFor outline: NSOutlineView) {
        source = outline.dataSource!
        super.init()
        outline.dataSource = self
        listings = 0
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil { listings += 1 }
        return source.outlineView!(outlineView, numberOfChildrenOfItem: item)
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        source.outlineView!(outlineView, child: index, ofItem: item)
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        source.outlineView!(outlineView, isItemExpandable: item)
    }
}

/// Stands for a system that takes its time to open a file.
@MainActor
private final class PatientOpener: EntryOpener {
    private(set) var waiting: CheckedContinuation<Void, Never>?

    func applications(toOpen url: URL) -> [URL] { [URL(fileURLWithPath: "/Nowhere/Editor.app")] }
    func defaultApplication(toOpen url: URL) -> URL? { applications(toOpen: url).first }
    func open(_ url: URL, with application: URL?) async throws {
        await withCheckedContinuation { waiting = $0 }
    }
    func reveal(_ url: URL) -> Bool { true }
}
