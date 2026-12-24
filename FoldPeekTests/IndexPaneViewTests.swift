import AppKit
import Testing

/// Uses the index as the reader does, in a window that is never on screen.
/// Clicks are handed to the list itself, files only ever go to a stand-in for
/// the system, and copying writes to a pasteboard of its own.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(2)))
final class IndexPaneViewTests {
    private static let texts = ["big.txt", "mid.txt", "README.md", "README.zh-TW.md", "zeta.txt"]

    private let root: URL
    private let preferences = Preferences(defaults: MemoryDefaults())

    /// alpha/{inner/deep.txt, one.txt, two.txt}, Beta.app, link.txt, photo.png,
    /// a hidden file, and five texts of different sizes and dates.
    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FoldPeekTests-\(UUID().uuidString)", isDirectory: true)
        try add("alpha/inner/deep.txt", size: 4)
        try add("alpha/one.txt", size: 20, daysAgo: 1)
        try add("alpha/two.txt", size: 10, daysAgo: 2)
        try add("Beta.app/Contents/Info.plist", size: 5)
        try add("README.md", size: 300, daysAgo: 3)
        try add("README.zh-TW.md", size: 200, daysAgo: 1)
        try add("big.txt", size: 5_000, daysAgo: 2)
        try add("mid.txt", size: 3_000)
        try add("zeta.txt", size: 10, daysAgo: 3_000)
        try add("photo.png", contents: try Self.picture())
        try add(".hidden.txt", size: 7)
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("link.txt"),
            withDestinationURL: root.appendingPathComponent("mid.txt")
        )
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    // MARK: - Opening

    @Test func opensOnTheMainReadMeAndSaysSoOnce() async throws {
        let stage = await openedStage()

        #expect(stage.pane.selectedNode?.item.name == "README.md")
        #expect(stage.selections == ["README.md"])
        #expect(stage.crumbs == [root.lastPathComponent])
        #expect(stage.header.searchField.stringValue.isEmpty)
        for label in ["后退", "前进", "上一级文件夹"] {
            #expect(!stage.button(label).isEnabled, "\(label)")
        }
    }

    @Test func listsEntriesUnderTheHeadingOfTheirKind() async {
        let stage = await openedStage()

        #expect(stage.rows == [
            "# 文件夹", "alpha", "Beta.app", "# 符号链接", "link.txt", "# 图像", "photo.png", "# 文本"
        ] + Self.texts)
        #expect(stage.texts(in: stage.view(at: 0)) == ["文件夹", "FOLDERS", "2"])
    }

    /// The list gets all the height that the heading, the legend and the
    /// figures leave, and it starts at the same height in every panel.
    @Test(arguments: [(320.0, 420.0, 11), (519.0, 700.0, 22), (836.0, 1_000.0, 34)])
    func givesTheRestOfItsHeightToTheRows(width: Double, height: Double, rows: Int) async throws {
        for index in 0..<40 { try add("item \(index).txt", size: 1) }
        let stage = await openedStage(size: NSSize(width: width, height: height))

        #expect(stage.top(ofRow: 0) == 93)
        #expect(stage.wholeRowsInSight == rows)
        // The first file is further down, and the folder still opens at its top.
        #expect(stage.pane.selectedNode != nil)
        #expect(stage.outline.visibleRect.minY == 0)
    }

    @Test func saysWhyThereIsNothingToList() async throws {
        try FileManager.default.createDirectory(at: url("empty"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: url("locked"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url("locked").path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url("locked").path) }

        for (name, message) in [
            ("empty", PreviewPaneView.emptyFolderMessage(listsHiddenFiles: false)), ("locked", "无法读取此文件夹。"), ("missing", "无法读取此文件夹。")
        ] {
            let stage = await openedStage(at: url(name))
            #expect(stage.outline.isHidden, "\(name)")
            #expect(stage.texts(in: stage.pane).contains { $0.hasPrefix(message) }, "\(name)")
            #expect(stage.selections == [nil], "\(name)")
            #expect(stage.footerText == "0 个文件夹 · 0 个文件 · 0 组 · 深度 0/8", "\(name)")
        }
    }

    @Test func anotherFolderStartsWithoutTheFilterAndTheWayBackOfTheLast() async throws {
        let stage = await openedStage()
        stage.doubleClick("alpha")
        await waitUntil { stage.crumbs.count == 2 }
        stage.type("one")

        await stage.model.open(url("Beta.app"))

        #expect(stage.crumbs == ["Beta.app"])
        #expect(stage.header.searchField.stringValue.isEmpty)
        #expect(stage.rows == ["# 文件夹", "Contents"])
        #expect(!stage.button("后退").isEnabled)
        #expect(!stage.button("上一级文件夹").isEnabled)
    }

    // MARK: - Rows

    @Test(arguments: [(200.0, false, false), (320.0, false, true), (440.0, true, true), (519.0, true, true)])
    func dropsTheDateAndThenTheSizeWhenNarrow(width: Double, showsDate: Bool, showsSize: Bool) async throws {
        let stage = await openedStage(size: NSSize(width: width, height: 420))
        let texts = stage.texts(ofRow: "zeta.txt")

        #expect(texts.contains(ByteCountFormatter.string(fromByteCount: 10, countStyle: .file)) == showsSize)
        #expect(texts.count == 2 + (showsDate ? 1 : 0) + (showsSize ? 1 : 0), "\(texts)")
    }

    @Test func bringsTheFiguresBackWhenTheColumnIsWidened() async throws {
        let stage = await openedStage(size: NSSize(width: 320, height: 420))
        #expect(stage.texts(ofRow: "zeta.txt").count == 3)

        stage.resize(to: NSSize(width: 519, height: 420))
        #expect(stage.texts(ofRow: "zeta.txt").count == 4)

        stage.resize(to: NSSize(width: 320, height: 420))
        #expect(stage.texts(ofRow: "zeta.txt").count == 3)
    }

    @Test func printsTheYearOfADateOnlyWhenItIsAnother() async throws {
        let stage = await openedStage()
        let year = String(Calendar.current.component(.year, from: Date()))
        let date = try #require(modificationDate("zeta.txt"))

        #expect(!stage.texts(ofRow: "mid.txt").contains { $0.contains(year) })
        #expect(stage.texts(ofRow: "zeta.txt").contains {
            $0.contains(String(Calendar.current.component(.year, from: date)))
        })
    }

    @Test func linesTheFiguresUpHoweverDeepTheRow() async throws {
        let stage = await openedStage()
        stage.click("alpha")
        await waitUntil { stage.row("two.txt") != nil }

        let edges = ["two.txt", "mid.txt", "zeta.txt"].map { name in
            stage.labels(ofRow: name).suffix(2).map { stage.pane.convert($0.bounds, from: $0).maxX }
        }
        #expect(Set(edges).count == 1, "\(edges)")
    }

    @Test func marksWhatIsUnusualAboutAnEntry() async throws {
        let stage = await openedStage()

        #expect(stage.texts(ofRow: "Beta.app").contains("程序包"))
        #expect(!stage.texts(ofRow: "alpha").contains("程序包"))
        #expect(stage.texts(ofRow: "mid.txt").contains("TXT"))
        #expect(!stage.texts(ofRow: "link.txt").contains("TXT"))
    }

    @Test func putsThePictureOfAnImageInItsRow() async throws {
        let stage = await openedStage()
        func mark(_ name: String) -> NSImageView? {
            stage.cell(name).flatMap { descendants(of: $0, as: NSImageView.self).first }
        }

        await waitUntil { mark("photo.png")?.image?.isTemplate == false }
        #expect(mark("photo.png")?.isHidden == false)
        #expect(!stage.texts(ofRow: "photo.png").contains("PNG"))
        #expect(mark("mid.txt")?.isHidden == true)
    }

    // MARK: - View options

    @Test func ticksTheOptionsInUse() async {
        let stage = await openedStage()
        #expect(stage.tickedOptions == ["按名称", "升序", "文件夹排在前面", "100%（标准）", "标准"])

        stage.choose("按大小")
        stage.choose("降序")
        stage.choose("文件夹排在前面")
        stage.choose("文字大小", "150%")
        stage.choose("行高", "紧凑")
        #expect(stage.tickedOptions == ["按大小", "降序", "150%", "紧凑"])
    }

    @Test func ordersTheRowsAsChosenAndKeepsTheSelection() async {
        let stage = await openedStage()
        let bySize = ["zeta.txt", "README.zh-TW.md", "README.md", "mid.txt", "big.txt"]
        let byDate = ["zeta.txt", "README.md", "big.txt", "README.zh-TW.md", "mid.txt"]

        for (key, order) in [("按名称", Self.texts), ("按大小", bySize), ("按修改日期", byDate)] {
            stage.choose(key)
            stage.choose("升序")
            #expect(stage.rows.suffix(5) == order[...], "\(key)")
            stage.choose("降序")
            #expect(stage.rows.suffix(5) == order.reversed()[...], "\(key)")
        }

        stage.choose("按种类")
        stage.choose("升序")
        let kinds = Array(stage.rows.suffix(5))
        #expect(Set(kinds.prefix(2)) == ["README.md", "README.zh-TW.md"] || Set(kinds.suffix(2)) == ["README.md", "README.zh-TW.md"])

        #expect(stage.pane.selectedNode?.item.name == "README.md")
        #expect(stage.selections == ["README.md"])
    }

    @Test func mixesFoldersAndFilesInsideAFolderWhenAsked() async {
        let stage = await openedStage()
        stage.click("alpha")
        await waitUntil { stage.row("inner") != nil }
        func children() -> [String] { stage.rows.filter { ["inner", "one.txt", "two.txt"].contains($0) } }

        stage.choose("降序")
        #expect(children() == ["inner", "two.txt", "one.txt"])
        stage.choose("文件夹排在前面")
        #expect(children() == ["two.txt", "one.txt", "inner"])
    }

    @Test func listsHiddenFilesOnRequestAndKeepsTheSelection() async {
        let stage = await openedStage()
        stage.click("mid.txt")

        stage.choose("显示隐藏文件")
        await waitUntil { stage.row(".hidden.txt") != nil }
        #expect(stage.tickedOptions.contains("显示隐藏文件"))
        #expect(stage.pane.selectedNode?.item.name == "mid.txt")

        stage.choose("显示隐藏文件")
        await waitUntil { stage.row(".hidden.txt") == nil }
        #expect(stage.pane.selectedNode?.item.name == "mid.txt")
    }

    @Test func aNewPanelOpensTheWayTheLastWasLeft() async {
        let first = await openedStage()
        first.choose("按修改日期")
        first.choose("显示隐藏文件")
        first.choose("文字大小", "130%")
        first.choose("行高", "紧凑")

        let second = await openedStage()
        #expect(second.tickedOptions == ["按修改日期", "升序", "文件夹排在前面", "显示隐藏文件", "130%", "紧凑"])
        #expect(second.row(".hidden.txt") != nil)
        #expect(second.height(ofRow: "mid.txt") == (22 * 1.3).rounded())
    }

    @Test(arguments: [("紧凑", 22), ("标准", 26), ("宽松", 34)] as [(String, CGFloat)])
    func setsRowHeightsAndTextFromTheOptions(density: String, height: CGFloat) async throws {
        let stage = await openedStage()
        stage.choose("行高", density)
        #expect(stage.height(ofRow: "mid.txt") == height)

        for (title, scale) in [("75%", 0.75), ("150%", 1.5), ("200%", 2)] as [(String, CGFloat)] {
            stage.choose("文字大小", title)
            #expect(stage.height(ofRow: "mid.txt") == (height * scale).rounded(), "\(title)")
            #expect(stage.cell("mid.txt")?.textField?.font?.pointSize == 13 * scale, "\(title)")
        }
        #expect(stage.pane.selectedNode?.item.name == "README.md")
        #expect(stage.selections == ["README.md"])
    }

    // MARK: - Folders in place

    @Test func aClickOpensAFolderAndAnotherClosesIt() async throws {
        let stage = await openedStage()

        stage.click("alpha")
        await waitUntil { stage.row("one.txt") != nil }
        let alpha = try #require(stage.node("alpha"))
        #expect(stage.pane.isExpanded(alpha))
        #expect(stage.selections.last == "alpha")
        #expect(stage.expansions.contains("alpha"))
        #expect(stage.footerText.hasSuffix("深度 1/8"))

        stage.click("alpha")
        #expect(!stage.pane.isExpanded(alpha))
        #expect(stage.row("one.txt") == nil)
        #expect(stage.crumbs.count == 1)
    }

    @Test func aFolderThatCannotBeReadStaysShutAndSaysSo() async throws {
        let stage = await openedStage()
        try FileManager.default.removeItem(at: url("alpha"))

        stage.click("alpha")
        await waitUntil { stage.texts(ofRow: "alpha").contains("无法读取") }

        let alpha = try #require(stage.node("alpha"))
        #expect(!stage.pane.isExpanded(alpha))
        #expect(stage.expansions.last == "alpha")
    }

    @Test func aSlowFolderSaysThatItIsBeingRead() async throws {
        let disk = SlowDisk()
        let stage = await openedStage(scan: disk.scan)
        disk.hold("alpha")
        defer { disk.releaseAll() }

        stage.click("alpha")
        #expect(stage.texts(ofRow: "alpha").contains("读取中…"))
        #expect(stage.row("one.txt") == nil)

        disk.releaseAll()
        await waitUntil { stage.row("one.txt") != nil }
        #expect(!stage.texts(ofRow: "alpha").contains("读取中…"))
    }

    @Test func opensAndClosesEveryFolderAtOnce() async {
        let stage = await openedStage()

        stage.choose("展开全部文件夹")
        await waitUntil { stage.row("deep.txt") != nil }
        for name in ["one.txt", "Contents", "Info.plist"] { #expect(stage.row(name) != nil, "\(name)") }
        #expect(stage.pane.selectedNode?.item.name == "README.md")
        #expect(stage.footerText.hasSuffix("深度 2/8"))

        stage.choose("折叠全部文件夹")
        #expect(stage.row("one.txt") == nil)
        #expect(stage.row("mid.txt") != nil)

        // Folders inside a closed one are closed as well.
        stage.click("alpha")
        #expect(stage.row("inner") != nil)
        #expect(stage.row("deep.txt") == nil)
    }

    @Test func closingEveryFolderReportsASelectionThatWentWithThem() async {
        let stage = await openedStage()
        stage.click("alpha")
        await waitUntil { stage.row("one.txt") != nil }
        stage.click("one.txt")

        stage.choose("折叠全部文件夹")

        #expect(stage.pane.selectedNode == nil)
        #expect(stage.selections.last == .some(nil))
    }

    @Test func aClickOnAHeadingFoldsItsGroupOnly() async {
        let stage = await openedStage()

        stage.click(row: 0)
        #expect(stage.row("alpha") == nil)
        #expect(stage.row("mid.txt") != nil)
        #expect(stage.pane.selectedNode?.item.name == "README.md")

        stage.click(row: 0)
        #expect(stage.row("alpha") != nil)
        #expect(stage.selections == ["README.md"])
    }

    @Test func keepsFoldersOpenWhenTheRowsAreArrangedOrDrawnAnew() async {
        let stage = await openedStage()
        stage.click("alpha")
        await waitUntil { stage.row("inner") != nil }
        stage.click("inner")
        await waitUntil { stage.row("deep.txt") != nil }
        stage.click("deep.txt")

        for option in [["降序"], ["按大小"], ["文字大小", "150%"], ["行高", "宽松"]] {
            stage.choose(option)
            #expect(stage.row("deep.txt") != nil, "\(option)")
            #expect(stage.pane.selectedNode?.item.name == "deep.txt", "\(option)")
        }
        #expect(stage.selections.last == "deep.txt")
    }

    // MARK: - Moving

    @Test func goesIntoAFolderAndBack() async throws {
        let stage = await openedStage()

        stage.doubleClick("alpha")
        await waitUntil { stage.crumbs.count == 2 }
        #expect(stage.crumbs == [root.lastPathComponent, "alpha"])
        #expect(stage.rows == ["# 文件夹", "inner", "# 文本", "one.txt", "two.txt"])
        #expect(stage.pane.selectedNode?.item.name == "one.txt")
        #expect(stage.enabledButtons == ["后退", "上一级文件夹"])

        stage.doubleClick("inner")
        await waitUntil { stage.crumbs.count == 3 }
        stage.button("后退").performClick(nil)
        await waitUntil { stage.crumbs.count == 2 }
        #expect(stage.pane.selectedNode?.item.name == "inner")
        #expect(stage.enabledButtons == ["后退", "前进", "上一级文件夹"])

        stage.button("前进").performClick(nil)
        await waitUntil { stage.crumbs.count == 3 }
        #expect(stage.crumbs.last == "inner")
        #expect(stage.enabledButtons == ["后退", "上一级文件夹"])

        stage.trail.onChoose?(root)
        await waitUntil { stage.crumbs.count == 1 }
        #expect(stage.pane.selectedNode?.item.name == "alpha")
        #expect(stage.enabledButtons == ["后退"])
        #expect(stage.opener.opened.isEmpty)
    }

    @Test func movesWithCommandAndTheArrowOrBracketKeys() async throws {
        let stage = await openedStage()
        stage.doubleClick("alpha")
        await waitUntil { stage.crumbs.count == 2 }

        #expect(stage.pressCommand(String(UnicodeScalar(NSUpArrowFunctionKey)!), adding: [.function, .numericPad]))
        await waitUntil { stage.crumbs.count == 1 }
        #expect(stage.pressCommand("["))
        await waitUntil { stage.crumbs.count == 2 }
        #expect(stage.pressCommand("["))
        await waitUntil { stage.crumbs.count == 1 }
        #expect(stage.pressCommand("]"))
        await waitUntil { stage.crumbs.count == 2 }
    }

    @Test func foldsTheMiddleOfALongPathAndKeepsItsEnds() async throws {
        let names = ["first folder", "second folder", "third folder", "fourth folder"]
        try add((names + ["last.txt"]).joined(separator: "/"), size: 1)
        let stage = await openedStage(at: url("first folder"), size: NSSize(width: 360, height: 420))
        for (level, name) in names.enumerated().dropFirst() {
            stage.doubleClick(name)
            await waitUntil { stage.model.trail.count == level + 1 }
        }

        #expect(stage.crumbs.first == "first folder")
        #expect(stage.crumbs.last == "fourth folder")
        #expect(stage.crumbs.contains("…"))
        #expect(stage.trail.toolTip?.hasSuffix(names.joined(separator: "/")) == true)

        stage.resize(to: NSSize(width: 900, height: 420))
        #expect(stage.crumbs == names)
    }

    @Test func saysThatASlowFolderIsBeingReadWhenItIsEntered() async throws {
        let disk = SlowDisk()
        let stage = await openedStage(scan: disk.scan)
        disk.hold("alpha")
        defer { disk.releaseAll() }

        stage.doubleClick("alpha")
        await waitUntil { stage.footerText == "正在读取文件夹…" }
        #expect(stage.crumbs.count == 1)

        disk.releaseAll()
        await waitUntil { stage.crumbs.count == 2 }
        #expect(stage.footerText.hasPrefix("1 个文件夹 · 2 个文件"))
    }

    // MARK: - Actions

    @Test func opensAFileWithADoubleClickOrReturn() async throws {
        let stage = await openedStage()

        stage.doubleClick("mid.txt")
        await waitUntil { stage.opener.opened == ["mid.txt"] }

        stage.click("zeta.txt")
        stage.outline.keyDown(with: stage.key("\r"))
        await waitUntil { stage.opener.opened == ["mid.txt", "zeta.txt"] }
        #expect(stage.crumbs.count == 1)
    }

    @Test func saysInTheFooterWhyAnActionWasRefused() async throws {
        let stage = await openedStage()
        let height = stage.footer.frame.height

        stage.doubleClick("link.txt")
        await waitUntil { stage.footerText.contains("符号链接") }
        #expect(stage.opener.opened.isEmpty)

        stage.opener.refusal = "The application does not have permission to open this file, and the reason is long."
        stage.doubleClick("mid.txt")
        await waitUntil { stage.footerText.hasPrefix("系统未能打开此条目") }
        stage.pane.layoutSubtreeIfNeeded()
        let label = try #require(descendants(of: stage.footer, as: NSTextField.self).first)
        #expect(label.toolTip == stage.footerText)
        #expect(stage.footer.frame.height > height * 1.5)
        #expect(stage.pane.bounds.contains(stage.pane.convert(label.bounds, from: label)))

        // New figures wait until the reason has been read.
        stage.type("zeta")
        #expect(stage.footerText.hasPrefix("系统未能打开此条目"))
    }

    @Test func copiesTheSelectedFileOnlyWhileTheListHasTheKeys() async throws {
        let stage = await openedStage()
        stage.click("zeta.txt")

        stage.window.makeFirstResponder(stage.header.searchField)
        #expect(!stage.pressCommand("c"))
        #expect(stage.copiedFiles.isEmpty)

        stage.window.makeFirstResponder(stage.outline)
        #expect(stage.pressCommand("c"))
        #expect(stage.copiedFiles == ["zeta.txt"])
    }

    @Test func offersAMenuForAnEntryAndNoneForAHeading() async throws {
        let stage = await openedStage()

        let row = try #require(stage.row("alpha"))
        let menu = try #require(stage.menu(ofRow: row))
        #expect(menu.items.first?.title == "进入此文件夹")
        #expect(stage.pane.selectedNode?.item.name == "alpha")
        let copyPath = try #require(menu.items.firstIndex { $0.title == "拷贝路径" })
        menu.performActionForItem(at: copyPath)
        #expect(stage.pasteboard.string(forType: .string)?.hasSuffix("/alpha") == true)
        menu.performActionForItem(at: 0)
        await waitUntil { stage.crumbs.count == 2 }

        #expect(stage.menu(ofRow: 0) == nil)
        let file = try #require(stage.row("one.txt"))
        #expect(stage.menu(ofRow: file)?.items.first?.title == "打开")
    }

    @Test func dragsEntriesOutAsCopiesOfTheirFiles() async throws {
        let stage = await openedStage()
        let source = try #require(stage.outline.dataSource)
        let node = try #require(stage.node("mid.txt"))
        let heading = try #require(stage.outline.item(atRow: 0))

        #expect((source.outlineView?(stage.outline, pasteboardWriterForItem: node) as? NSURL)?.lastPathComponent == "mid.txt")
        #expect(source.outlineView?(stage.outline, pasteboardWriterForItem: heading) == nil)
        let session = NSDraggingSession()
        #expect(stage.outline.draggingSession(session, sourceOperationMaskFor: .outsideApplication) == .copy)
        #expect(stage.outline.draggingSession(session, sourceOperationMaskFor: .withinApplication) == [])
    }

    // MARK: - Filter

    @Test func filtersWhileTypingAndClearsWithEscape() async throws {
        let stage = await openedStage()
        #expect(stage.pressCommand("f"))
        let editor = try #require(stage.header.searchField.currentEditor() as? NSTextView)

        editor.insertText("readme", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(stage.rows == ["# 文本", "README.md", "README.zh-TW.md"])
        #expect(stage.footerText.hasPrefix("匹配 0 个文件夹 · 2 个文件"))
        #expect(stage.selections == ["README.md"])

        // Pinyin on its way to being a word is not a query.
        editor.setMarkedText(
            "bao",
            selectedRange: NSRange(location: 3, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        #expect(stage.header.searchField.stringValue != "readme")
        stage.reportTyping()
        #expect(stage.model.filterText == "readme")
        editor.unmarkText()

        #expect(stage.command(#selector(NSResponder.cancelOperation), from: editor))
        #expect(stage.model.filterText.isEmpty)
        #expect(stage.header.searchField.stringValue.isEmpty)
        #expect(stage.header.searchField.currentEditor() != nil)
        #expect(stage.rows.count == 13)

        #expect(stage.command(#selector(NSResponder.cancelOperation), from: editor))
        #expect(stage.window.firstResponder === stage.outline)
    }

    @Test func returnAndTheDownArrowMoveFromTheFilterToWhatItFound() async throws {
        for command in [#selector(NSResponder.insertNewline), #selector(NSResponder.moveDown)] {
            let stage = await openedStage()
            stage.window.makeFirstResponder(stage.header.searchField)
            stage.type("zeta")
            #expect(stage.pane.selectedNode == nil)

            let editor = try #require(stage.header.searchField.currentEditor() as? NSTextView)
            #expect(stage.command(command, from: editor))
            #expect(stage.window.firstResponder === stage.outline)
            #expect(stage.selections == ["README.md", nil, "zeta.txt"])
        }
    }

    @Test func saysThatNothingMatchesAndThatUnreadFoldersWereNotSearched() async {
        let stage = await openedStage()

        stage.type("deep")
        #expect(stage.outline.isHidden)
        #expect(stage.texts(in: stage.pane).contains { $0.hasPrefix("没有匹配的条目。") && $0.contains("未展开的文件夹未搜索") })

        stage.type("")
        #expect(!stage.outline.isHidden)
        #expect(!stage.texts(in: stage.pane).contains { $0.hasPrefix("没有匹配的条目。") })
    }

    @Test func opensTheFoldersThatHoldAMatch() async {
        let stage = await openedStage()
        stage.choose("展开全部文件夹")
        await waitUntil { stage.row("deep.txt") != nil }
        stage.choose("折叠全部文件夹")

        stage.type("deep")

        #expect(stage.rows == ["# 文件夹", "alpha", "inner", "deep.txt"])
    }

    /// Escape gives up the filter first. After that it closes the panel, as
    /// Space always does, so both have to reach whoever hosts the index.
    @Test func leavesTheKeysThatCloseThePanelToItsHost() async {
        let stage = await openedStage()
        stage.type("zeta")

        stage.outline.keyDown(with: stage.key("\u{1B}"))
        #expect(stage.model.filterText.isEmpty)
        #expect(stage.host.keys.isEmpty)

        stage.outline.keyDown(with: stage.key("\u{1B}"))
        stage.outline.keyDown(with: stage.key(" "))
        #expect(stage.host.keys == ["\u{1B}", " "])
    }

    // MARK: - Legend

    @Test func namesEveryGroupInTheLegend() async {
        let stage = await openedStage()
        #expect(stage.pills.map(\.title) == ["文件夹，2 项", "符号链接，1 项", "图像，1 项", "文本，5 项"])

        stage.type("readme")
        #expect(stage.pills.map(\.title) == ["文本，2 项"])
    }

    @Test func theListStaysWhereItIsWhenTheFilterLeavesOneGroup() async {
        let stage = await openedStage()
        let top = stage.top(ofRow: 0)

        stage.type("readme")
        #expect(stage.top(ofRow: 0) == top)
    }

    @Test func aFolderWithOneGroupNeedsNoLegend() async {
        let several = await openedStage()
        let one = await openedStage(at: url("Beta.app"))

        #expect(one.pills.isEmpty)
        #expect(one.top(ofRow: 0) < several.top(ofRow: 0))
    }

    @Test func aPillBringsItsHeadingToTheTopAndOpensTheGroup() async throws {
        for index in 0..<60 { try add("item \(index).txt", size: 1) }
        let stage = await openedStage(size: NSSize(width: 320, height: 420))
        let heading = try #require(stage.rows.firstIndex(of: "# 文本"))
        stage.click(row: heading)
        #expect(stage.row("mid.txt") == nil)

        try #require(stage.pills.first { $0.title.hasPrefix("文本") }).performClick(nil)

        #expect(stage.row("mid.txt") != nil)
        let clip = try #require(stage.outline.enclosingScrollView?.contentView)
        await waitUntil { clip.bounds.minY == stage.outline.rect(ofRow: heading).minY - 4 }
    }

    // MARK: - Footer

    @Test func countsWhatTheFolderHolds() async {
        let stage = await openedStage()

        #expect(stage.footerText.hasPrefix("2 个文件夹 · 7 个文件 · "))
        #expect(stage.footerText.hasSuffix(" · 4 组 · 深度 0/8"))
    }

    @Test func saysThatAListingWasCutShort() async {
        let stage = await openedStage(scan: { folder, options in
            DirectorySnapshot(
                items: DirectoryScanner.scan(folder, options: options).items,
                wasTruncated: true,
                errorMessage: nil
            )
        })
        #expect(stage.footerText.hasSuffix(" · 仅列出前 2000 项"))

        stage.click("alpha")
        await waitUntil { stage.row("one.txt") != nil }
        #expect(stage.texts(ofRow: "alpha").contains("未列全"))
    }

    // MARK: - VoiceOver and contrast

    @Test func namesEveryControl() async throws {
        let stage = await openedStage()
        stage.doubleClick("alpha")
        await waitUntil { stage.crumbs.count == 2 }

        let buttons = descendants(of: stage.pane, as: NSButton.self)
        #expect(buttons.count == 4 + stage.pills.count)
        for button in buttons {
            let cell = try #require(button.cell)
            #expect(cell.accessibilityRole() == .button)
            #expect([cell.accessibilityLabel(), cell.accessibilityTitle()].contains { $0?.isEmpty == false })
        }
        #expect(stage.outline.accessibilityLabel() == "文件索引")
        #expect(stage.header.searchField.cell?.accessibilityLabel() == "筛选名称")
        #expect(stage.trail.cell?.accessibilityLabel() == "路径")
        let ways = stage.trail.cell?.accessibilityCustomActions() ?? []
        #expect(ways.map(\.name) == ["前往“\(root.lastPathComponent)”"])

        #expect(ways.first?.handler?() == true)
        await waitUntil { stage.crumbs.count == 1 }
    }

    @Test func passesOverLabelsThatSayNothing() async throws {
        let stage = await openedStage()

        #expect(stage.texts(ofRow: "alpha").count == 2)
        let chip = try #require(stage.labels(ofRow: "mid.txt").first { $0.stringValue == "TXT" })
        #expect(chip.cell?.isAccessibilityElement() == false)
    }

    /// 4.5:1 is what WCAG asks of small text.
    @Test func smallTextKeepsItsContrastOnEveryGround() {
        for category in FileCategory.allCases {
            // A chip lies on the paper or on the selected row, a pill on paper.
            let wash = blend(category.color, into: PaperTheme.cream, by: PaperTheme.Category.chipFill)
            let selectedWash = blend(category.color, into: PaperTheme.denimSoft, by: PaperTheme.Category.chipFill)
            for ground in [PaperTheme.cream, wash, selectedWash] {
                #expect(contrast(category.textColor, ground) >= 4.5, "\(category.title)")
            }
            #expect(contrast(PaperTheme.inkSoft, wash) >= 4.5, "\(category.title)")
        }
        #expect(contrast(PaperTheme.inkSoft, PaperTheme.cream) >= 4.5)
        #expect(contrast(PaperTheme.inkSoft, PaperTheme.denimSoft) >= 4.5)
        #expect(contrast(PaperTheme.denimDeep, PaperTheme.denimSoft) >= 4.5)
    }

    // MARK: - Closing

    @Test func isFreedInTheMiddleOfReadingEverything() async {
        let disk = SlowDisk()
        defer { disk.releaseAll() }
        weak var pane: IndexPaneView?
        weak var model: IndexModel?
        do {
            let stage = await openedStage(scan: disk.scan)
            disk.hold("alpha")
            stage.choose("展开全部文件夹")
            stage.click("alpha")
            pane = stage.pane
            model = stage.model
        }
        // The folder is still being read, and the panel does not wait for it.
        await waitUntil { pane == nil }

        disk.releaseAll()
        await waitUntil { model == nil }
    }

    @Test func isFreedWithAMessageInItsFooter() async {
        weak var pane: IndexPaneView?
        do {
            let stage = await openedStage()
            stage.doubleClick("link.txt")
            await waitUntil { stage.footerText.contains("符号链接") }
            pane = stage.pane
        }
        await waitUntil { pane == nil }
    }

    // MARK: - Fixtures

    private func openedStage(
        at folder: URL? = nil,
        size: NSSize = NSSize(width: 519, height: 700),
        scan: @escaping IndexModel.Scan = DirectoryScanner.scan
    ) async -> IndexStage {
        let stage = IndexStage(size: size, preferences: preferences, scan: scan)
        await stage.model.open(folder ?? root)
        stage.pane.layoutSubtreeIfNeeded()
        return stage
    }

    private func url(_ path: String) -> URL { root.appendingPathComponent(path) }

    private func add(_ path: String, size: Int, daysAgo: Int = 0) throws {
        try add(path, contents: Data(repeating: UInt8(ascii: "x"), count: size), daysAgo: daysAgo)
    }

    private func add(_ path: String, contents: Data, daysAgo: Int = 0) throws {
        let file = url(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: file)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -86_400 * Double(daysAgo))],
            ofItemAtPath: file.path
        )
    }

    private func modificationDate(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url(path).path))?[.modificationDate] as? Date
    }

    private static func picture() throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 3,
            hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    private func blend(_ color: NSColor, into ground: NSColor, by fraction: CGFloat) -> NSColor {
        ground.usingColorSpace(.sRGB)!.blended(withFraction: fraction, of: color.usingColorSpace(.sRGB)!)!
    }

    private func contrast(_ first: NSColor, _ second: NSColor) -> Double {
        func luminance(_ color: NSColor) -> Double {
            let color = color.usingColorSpace(.sRGB)!
            let parts = [color.redComponent, color.greenComponent, color.blueComponent].map(Double.init).map {
                $0 <= 0.03928 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        let (low, high) = (min(luminance(first), luminance(second)), max(luminance(first), luminance(second)))
        return (high + 0.05) / (low + 0.05)
    }
}

// MARK: - Stage

/// An index in a window of its own, with the means to use it and read it.
@MainActor
final class IndexStage: IndexPaneViewDelegate {
    let model: IndexModel
    let pane: IndexPaneView
    let window: UnseenWindow
    let host = KeyRecordingView()
    let opener = StubOpener()
    let pasteboard = NSPasteboard(name: .init("FoldPeekTests-\(UUID().uuidString)"))

    private(set) var selections: [String?] = []
    private(set) var expansions: [String] = []

    init(size: NSSize, preferences: Preferences, scan: @escaping IndexModel.Scan) {
        model = IndexModel(preferences: preferences, scan: scan)
        pane = IndexPaneView(
            model: model,
            preferences: preferences,
            actions: EntryActions(opener: opener),
            pasteboard: pasteboard
        )
        window = UnseenWindow(showing: host, size: size)
        host.appearance = NSAppearance(named: .aqua)
        host.addSubview(pane)
        pane.delegate = self
        resize(to: size)
    }

    deinit { pasteboard.releaseGlobally() }

    func indexPane(_ indexPane: IndexPaneView, didSelect node: FolderNode?) {
        selections.append(node?.item.name)
    }

    func indexPane(_ indexPane: IndexPaneView, didChangeExpansionOf node: FolderNode) {
        expansions.append(node.item.name)
    }

    func resize(to size: NSSize) {
        pane.setFrameSize(size)
        pane.layoutSubtreeIfNeeded()
    }

    // MARK: Parts

    var outline: IndexOutlineView { descendants(of: pane, as: IndexOutlineView.self)[0] }
    var header: IndexHeaderView { descendants(of: pane, as: IndexHeaderView.self)[0] }
    var trail: IndexTrailView { descendants(of: pane, as: IndexTrailView.self)[0] }
    var footer: IndexFooterView { descendants(of: pane, as: IndexFooterView.self)[0] }
    var footerText: String { descendants(of: footer, as: NSTextField.self)[0].stringValue }
    var crumbs: [String] { trail.pathItems.map(\.attributedTitle.string) }
    var pills: [NSButton] {
        descendants(of: pane, as: IndexLegendView.self).flatMap { descendants(of: $0, as: NSButton.self) }
    }

    func button(_ label: String) -> NSButton {
        descendants(of: header, as: PaperIconButton.self).first { $0.toolTip == label }!
    }

    var enabledButtons: [String] {
        ["后退", "前进", "上一级文件夹"].filter { button($0).isEnabled }
    }

    var copiedFiles: [String] {
        (pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []).map(\.lastPathComponent)
    }

    // MARK: Rows

    /// Every row from the top: names, and headings behind a "#".
    var rows: [String] {
        (0..<outline.numberOfRows).map { row in
            switch outline.item(atRow: row) {
            case let group as IndexGroup: return "# " + group.category.title
            case let node as FolderNode: return node.item.name
            default: return "?"
            }
        }
    }

    func row(_ name: String) -> Int? { rows.firstIndex(of: name) }

    func node(_ name: String) -> FolderNode? {
        row(name).flatMap { outline.item(atRow: $0) as? FolderNode }
    }

    func view(at row: Int) -> NSView {
        outline.view(atColumn: 0, row: row, makeIfNecessary: true)!
    }

    func cell(_ name: String) -> IndexCellView? {
        row(name).flatMap { view(at: $0) as? IndexCellView }
    }

    func labels(ofRow name: String) -> [NSTextField] {
        cell(name).map(visibleLabels) ?? []
    }

    func labels(ofRow row: Int) -> [NSTextField] { visibleLabels(in: view(at: row)) }

    func texts(ofRow name: String) -> [String] { labels(ofRow: name).map(\.stringValue) }

    func texts(in view: NSView) -> [String] { visibleLabels(in: view).map(\.stringValue) }

    private func visibleLabels(in view: NSView) -> [NSTextField] {
        view.layoutSubtreeIfNeeded()
        return descendants(of: view, as: NSTextField.self).filter {
            !$0.isHiddenOrHasHiddenAncestor && !$0.stringValue.isEmpty
        }
    }

    func height(ofRow name: String) -> CGFloat? {
        row(name).map { outline.rect(ofRow: $0).height }
    }

    /// The distance from the top of the index to the top of a row.
    func top(ofRow row: Int) -> CGFloat {
        pane.bounds.height - outline.convert(outline.rect(ofRow: row), to: pane).maxY
    }

    var wholeRowsInSight: Int { (0..<outline.numberOfRows).filter(isInSight).count }

    func isInSight(_ row: Int) -> Bool { outline.visibleRect.contains(outline.rect(ofRow: row)) }

    func isInSight(_ name: String) -> Bool { row(name).map(isInSight) ?? false }

    // MARK: What the reader does

    func click(_ name: String) { row(name).map { click(row: $0) } }

    func click(row: Int) {
        press(row, clickCount: 1)
    }

    func doubleClick(_ name: String) {
        for count in 1...2 { row(name).map { press($0, clickCount: count) } }
    }

    /// AppKit follows the button from inside `mouseDown` until it comes up, so
    /// that event has to be waiting already.
    private func press(_ row: Int, clickCount: Int) {
        outline.scrollRowToVisible(row)
        NSApplication.shared.postEvent(mouse(.leftMouseUp, over: row, clickCount), atStart: true)
        outline.mouseDown(with: mouse(.leftMouseDown, over: row, clickCount))
        pane.layoutSubtreeIfNeeded()
    }

    func menu(ofRow row: Int) -> NSMenu? { outline.menu(for: mouse(.rightMouseDown, over: row, 1)) }

    func rightClick(on view: NSView) -> NSEvent {
        mouse(.rightMouseDown, at: view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil), 1)
    }

    private func mouse(_ type: NSEvent.EventType, over row: Int, _ clickCount: Int) -> NSEvent {
        let rect = outline.rect(ofRow: row)
        return mouse(type, at: outline.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil), clickCount)
    }

    private func mouse(_ type: NSEvent.EventType, at location: NSPoint, _ clickCount: Int) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: location, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: clickCount, pressure: 1
        )!
    }

    func key(_ characters: String, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0
        )!
    }

    /// Whether the index took the key.
    func pressCommand(_ characters: String, adding modifiers: NSEvent.ModifierFlags = []) -> Bool {
        pane.performKeyEquivalent(with: key(characters, modifiers.union(.command)))
    }

    func type(_ query: String) {
        header.searchField.stringValue = query
        reportTyping()
    }

    /// What AppKit tells the index after every keystroke in the filter.
    func reportTyping() {
        pane.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: header.searchField))
        pane.layoutSubtreeIfNeeded()
    }

    /// Whether the filter took the command a key stands for.
    func command(_ selector: Selector, from editor: NSTextView) -> Bool {
        pane.control(header.searchField, textView: editor, doCommandBy: selector)
    }

    /// Picks an item of the view options, or of one of its submenus.
    func choose(_ titles: String...) { choose(titles) }

    func choose(_ titles: [String]) {
        var menu = header.makeOptionsMenu!()
        for title in titles.dropLast() { menu = menu.items.first { $0.title == title }!.submenu! }
        menu.performActionForItem(at: menu.items.firstIndex { $0.title == titles.last! }!)
        pane.layoutSubtreeIfNeeded()
    }

    var tickedOptions: [String] {
        header.makeOptionsMenu!().items.flatMap { $0.submenu?.items ?? [$0] }.filter { $0.state == .on }.map(\.title)
    }
}

/// Is never ordered onto the screen, and stays silent where a real window
/// would beep at a key nobody takes.
final class UnseenWindow: NSWindow {
    init(showing content: NSView, size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true
        )
        isReleasedWhenClosed = false
        contentView = content
    }

    override func noResponder(for eventSelector: Selector) {}
}

/// Stands for Quick Look around the index: keys the index leaves alone end here.
final class KeyRecordingView: NSView {
    private(set) var keys: [String] = []

    override func keyDown(with event: NSEvent) {
        keys.append(event.charactersIgnoringModifiers ?? "")
    }
}

/// Stands for the system: it notes what it is asked to open, or refuses.
@MainActor
final class StubOpener: EntryOpener {
    private(set) var opened: [String] = []
    var refusal: String?

    func applications(toOpen url: URL) -> [URL] { [URL(fileURLWithPath: "/Nowhere/Editor.app")] }
    func defaultApplication(toOpen url: URL) -> URL? { applications(toOpen: url).first }

    func open(_ url: URL, with application: URL?) async throws {
        if let refusal {
            throw NSError(domain: "FoldPeekTests", code: 1, userInfo: [NSLocalizedDescriptionKey: refusal])
        }
        opened.append(url.lastPathComponent)
    }

    func reveal(_ url: URL) -> Bool { true }
}

/// The real disk, except that reading a folder of a given name takes until it
/// is let go.
final class SlowDisk: @unchecked Sendable {
    private let condition = NSCondition()
    private var held: Set<String> = []

    func hold(_ name: String) {
        condition.withLock { _ = held.insert(name) }
    }

    func releaseAll() {
        condition.withLock {
            held = []
            condition.broadcast()
        }
    }

    @Sendable func scan(_ folder: URL, options: DirectoryScanner.Options) -> DirectorySnapshot {
        condition.withLock {
            while held.contains(folder.lastPathComponent) { condition.wait() }
        }
        return DirectoryScanner.scan(folder, options: options)
    }
}

// MARK: - Helpers

@MainActor
func descendants<View: NSView>(of view: NSView, as type: View.Type) -> [View] {
    ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap { descendants(of: $0, as: type) }
}

/// Lets the main thread go on until `condition` holds, and fails the test when
/// it never does.
@MainActor
func waitUntil(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async {
    let deadline = ContinuousClock.now + .seconds(20)
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("The condition was not met in time.", sourceLocation: sourceLocation)
            return
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
}
