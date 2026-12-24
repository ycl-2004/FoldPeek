import AppKit
import AVKit
import PDFKit
import Testing

/// The pane as the panel fills it, in a window that never comes on screen.
/// Nothing here plays a recording or asks the system thumbnail service for a
/// picture.
@MainActor
final class PreviewPaneViewTests {
    private let folder: TemporaryDirectory
    private var directory: URL { folder.url }
    private let preferences = Preferences(defaults: MemoryDefaults())
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1_100, height: 620), styleMask: .borderless, backing: .buffered, defer: true
    )
    private lazy var pane = makePane()

    init() throws { folder = try TemporaryDirectory() }

    // MARK: - What takes the card

    @Test func givesEachKindOfContentItsOwnSurface() throws {
        let picture = NSImage(size: NSSize(width: 4, height: 4))
        let document = try #require(PDFDocument(data: Self.pdf()))
        let contents: [(FilePreviewContent, NSView.Type)] = [
            (.text("plain", isTruncated: false), CodeTextView.self),
            (.pdf(document, pageCount: 1), PaperPDFView.self),
            (.textEnd("last"), CodeTextView.self),
            (.image(picture, pixelWidth: 4, pixelHeight: 4), NSImageView.self),
            (.propertyList(xml: "<plist/>", isPartial: false), CodeTextView.self),
            (.rendered(picture, note: "首页"), RenderedPageView.self),
            (.richText(NSAttributedString(string: "typed"), isTruncated: false), CodeTextView.self),
            (.unavailable("不可用"), PlaceholderSurface.self),
            (.table(Self.sheet(), source: "a,b", isTruncated: false), CodeTextView.self),
            (.media(MediaInfo(duration: 1, pixelSize: nil, hasAudio: true)), MediaPaneView.self)
        ]

        for (content, surface) in contents {
            show(content, named: "file.bin")
            #expect(pane.visibleSurfaces.map { ObjectIdentifier($0) } == [ObjectIdentifier(surface)], "\(content)")
        }
    }

    /// What leaves the card lets go of its file, picture, or player.
    @Test func emptiesTheSurfaceThatLeavesTheCard() throws {
        show(.text("secret", isTruncated: false))
        show(.pdf(try #require(PDFDocument(data: Self.pdf())), pageCount: 1), named: "a.pdf")
        #expect(pane.text.string.isEmpty)

        pane.showEmptySelection()
        #expect(pane.descendants(PDFView.self).allSatisfy { $0.document == nil })
        #expect(pane.message == "在左侧索引中选择一个条目。")
        #expect(pane.title == "未选择条目")
    }

    @Test func clearsTheLastFileWhileTheNextOneIsRead() throws {
        show(.table(Self.sheet(), source: "a,b", isTruncated: false), named: "old.csv")
        pane.showLoading(entry("next.txt"))

        #expect(pane.title == "next.txt")
        #expect(pane.metadata == "—")
        #expect(pane.message == "读取中…")
        #expect(pane.bar.isHidden)
        #expect(pane.text.string.isEmpty)
    }

    // MARK: - The line under the name

    @Test func tellsWhatIsKnownOfTheFile() {
        let lines: [(FilePreviewContent, String)] = [
            (.text("a", isTruncated: false), "Kind  ·  1 KB  ·  DATE"),
            (.text("a", isTruncated: true), "仅显示前 256 KB  ·  Kind  ·  1 KB  ·  DATE"),
            (.textEnd("a"), "仅显示末尾 256 KB  ·  Kind  ·  1 KB  ·  DATE"),
            (.table(Self.sheet(), source: "a,b", isTruncated: true), "仅显示前 256 KB  ·  Kind  ·  1 KB  ·  DATE"),
            (.propertyList(xml: "<plist/>", isPartial: false), "Kind  ·  1 KB  ·  DATE  ·  二进制，已转换为 XML"),
            (.propertyList(xml: "<plist/>", isPartial: true),
             "仅显示部分内容  ·  Kind  ·  1 KB  ·  DATE  ·  二进制，已转换为 XML"),
            (.image(NSImage(), pixelWidth: 240, pixelHeight: 160), "Kind  ·  1 KB  ·  DATE  ·  240 × 160"),
            (.media(MediaInfo(duration: 83, pixelSize: CGSize(width: 320, height: 240), hasAudio: false)),
             "Kind  ·  1 KB  ·  DATE  ·  1:23  ·  320 × 240  ·  无声音"),
            (.rendered(NSImage(), note: "系统渲染 · 首页"), "Kind  ·  1 KB  ·  DATE  ·  系统渲染 · 首页"),
            (.unavailable("此文件为空。"), "Kind  ·  1 KB  ·  DATE")
        ]
        let item = entry("file.bin")

        for (content, line) in lines {
            pane.showFile(item, result: FilePreviewResult(content: content, byteSize: 1_000, typeDescription: "Kind"))
            #expect(pane.metadata == line.replacingOccurrences(of: "DATE", with: item.formattedModificationDate))
        }
    }

    @Test func addsTheEncodingAndTheFrames() {
        let item = entry("file.bin")
        pane.showFile(item, result: FilePreviewResult(
            content: .text("a", isTruncated: false), byteSize: nil, typeDescription: "Kind", textEncodingName: "BIG5"
        ))
        #expect(pane.metadata == "Kind  ·  BIG5  ·  \(item.formattedModificationDate)")

        pane.showFile(item, result: FilePreviewResult(
            content: .image(NSImage(), pixelWidth: 2, pixelHeight: 1), byteSize: nil, typeDescription: "Kind",
            frameCount: 12
        ))
        #expect(pane.metadata.hasSuffix("  ·  2 × 1  ·  12 帧，仅显示首帧"))
    }

    /// What does not fit is told where the pointer rests, and always aloud.
    @Test func tellsAllOfALineThatIsCut() throws {
        let long = String(repeating: "很长的名字", count: 12) + ".txt"
        pane.frame.size.width = 360
        for (name, kind, isCut) in [("a.txt", "Kind", false), (long, String(repeating: "Kind ", count: 20), true)] {
            pane.showFile(entry(name), result: FilePreviewResult(
                content: .text("a", isTruncated: false), byteSize: 1, typeDescription: kind
            ))
            pane.layoutSubtreeIfNeeded()

            #expect(pane.title == name)
            for label in pane.labels.prefix(2) {
                #expect(label.isShownWholeOnHover == isCut, "\(label.stringValue)")
                #expect(label.accessibilityValue() == label.stringValue)
            }
        }
    }

    /// The path differs from file to file, and the assurance never does.
    @Test func givesTheRoomBelowToThePath() throws {
        let location = MetadataGridView(frame: NSRect(x: 0, y: 0, width: 320, height: 30))
        func labels(for path: String) throws -> (key: NSTextField, path: NSTextField, assurance: NSTextField) {
            location.update(location: path)
            location.layoutSubtreeIfNeeded()
            let labels = location.descendants(NSTextField.self)
            try #require(labels.count == 3)
            return (labels[0], labels[1], labels[2])
        }

        let short = try labels(for: "/Users/a/b.txt")
        #expect(!short.assurance.isHidden)
        #expect(short.assurance.stringValue == "只读 · 沙盒运行")
        #expect(short.path.frame.maxX <= short.assurance.frame.minX)
        #expect(!short.path.isShownWholeOnHover)

        // Whole without the assurance, though not beside it.
        let middling = try labels(for: "/Users/somebody/Documents/Notes/a.txt")
        #expect(middling.assurance.isHidden)
        #expect(!middling.path.isShownWholeOnHover)

        let path = "/Users/somebody/" + String(repeating: "Documents/", count: 12) + "a.txt"
        let long = try labels(for: path)
        #expect(long.assurance.isHidden)
        #expect(long.path.isShownWholeOnHover)
        #expect(long.path.stringValue == path && long.path.accessibilityValue() == path)
        #expect(long.path.frame.minX < long.key.frame.maxX + 20)
        #expect(long.path.frame.maxX > 318 && long.path.frame.maxX < 324)
    }

    /// Apart from names, paths, and what the system calls a type.
    @Test func speaksOneLanguage() throws {
        let name = "名称", path = directory.appendingPathComponent(name).path
        func link() throws -> IndexedEntry {
            let url = directory.appendingPathComponent("链接")
            try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: "/")
            return IndexedEntry(url: url, values: try url.resourceValues(forKeys: [.isSymbolicLinkKey]))
        }
        let unavailable = FilePreviewResult(content: .unavailable("不可用"), byteSize: nil, typeDescription: "类型")
        let states: [(String, () throws -> Void)] = [
            ("nothing", { self.pane.showEmptySelection() }),
            ("loading", { self.pane.showLoading(self.entry(name)) }),
            ("folder", { self.pane.showFolder(self.entry(name), listing: .unread, isExpanded: false) }),
            ("file", { self.pane.showFile(self.entry(name), result: unavailable) }),
            ("link", { self.pane.showFile(try link(), result: unavailable) })
        ]

        for (state, show) in states {
            try show()
            pane.layoutSubtreeIfNeeded()
            let texts = pane.descendants(NSTextField.self).map(\.stringValue)
                .filter { !$0.hasPrefix(directory.path) && $0 != path }
            #expect(texts.count > 3)
            for text in texts {
                #expect(!text.contains { $0.isASCII && $0.isLetter }, "\(state): \(text)")
            }
        }
    }

    // MARK: - Folders

    @Test func saysHowToSeeInsideAFolder() throws {
        let folder = directory.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let item = entry("folder")
        func message(_ listing: FolderNode.Listing, isExpanded: Bool = false) -> String? {
            pane.showFolder(item, listing: listing, isExpanded: isExpanded)
            return pane.message
        }

        let entering = "双击可进入此文件夹。"
        #expect(message(.unread) == "点击此行可展开，查看其中的内容。\n\(entering)")
        #expect(message(.listed(count: 3, isPartial: false), isExpanded: true)
            == "已展开。共 3 项。\n再次点击此行可折叠。\n\(entering)")
        // Going in starts afresh, so it works where expanding has ended.
        for listing in [FolderNode.Listing.beyondDepthCap, .beyondBudget, .listed(count: 9, isPartial: true)] {
            #expect(message(listing)?.hasSuffix("\n\(entering)") == true, "\(listing)")
        }
        #expect(message(.unreadable(reason: "没有权限。")) == "无法读取此文件夹。\n没有权限。")
    }

    @Test func mentionsHiddenFilesOnlyWhileTheyAreLeftOut() {
        let item = entry("folder")
        pane.showFolder(item, listing: .listed(count: 0, isPartial: false), isExpanded: false)
        #expect(pane.message == "没有可见项目（隐藏文件未列出）。")
        #expect(pane.message == PreviewPaneView.emptyFolderMessage(listsHiddenFiles: false))

        preferences.showsHiddenFiles = true
        pane.showFolder(item, listing: .listed(count: 0, isPartial: false), isExpanded: false)
        #expect(pane.message == "此文件夹为空。")
        #expect(pane.message == PreviewPaneView.emptyFolderMessage(listsHiddenFiles: true))
    }

    // MARK: - Tables

    @Test func switchesBetweenATableAndItsSource() {
        show(.table(Self.sheet(), source: "id,name\n1,x\n", isTruncated: false), named: "a.csv")
        #expect(!pane.bar.isHidden)
        #expect(pane.bar.offered == 2)
        #expect(pane.text.string.contains("\t"))

        pane.bar.onSelectMode?(.source)
        #expect(pane.text.string == "id,name\n1,x\n")
        #expect(pane.gutter?.superview != nil)

        pane.bar.onSelectMode?(.table)
        #expect(pane.text.string.contains("\t"))
        #expect(pane.gutter?.superview == nil)
    }

    @Test func opensAWorkbookOnItsPageAndSwitchesToItsSheets() {
        var sheets = ["First", "Second", "Third"].map { Self.sheet(name: $0, cell: "in \($0)") }
        sheets[0].omittedSheetCount = 2
        let book = Workbook(sheets: sheets)
        show(.workbook(book, page: NSImage(size: NSSize(width: 4, height: 4)), note: "首页"), named: "a.xlsx")

        #expect(pane.visibleSurfaces.first == RenderedPageView.self)
        // The page, the table, and the row of sheets.
        #expect(pane.bar.offered == 3)
        #expect(pane.metadata.hasPrefix("2 个工作表未读取  ·  "))
        #expect(pane.metadata.hasSuffix("  ·  5 个工作表  ·  首页"))

        pane.bar.onSelectSheet?(1)
        #expect(pane.visibleSurfaces.first == CodeTextView.self)
        #expect(pane.text.string.contains("in Second"))
        // A sheet that does not exist changes nothing.
        pane.bar.onSelectSheet?(7)
        #expect(pane.text.string.contains("in Second"))

        pane.bar.onSelectMode?(.page)
        #expect(pane.visibleSurfaces.first == RenderedPageView.self)
        pane.bar.onSelectMode?(.table)
        #expect(pane.text.string.contains("in Second"))
    }

    @Test func offersNoChoiceWhereThereIsNone() {
        show(.workbook(Workbook(sheets: [Self.sheet()]), page: nil, note: nil), named: "a.xlsx")
        #expect(pane.bar.isHidden)
        #expect(pane.bar.frame.height == 0)

        show(.text("a", isTruncated: false))
        #expect(pane.bar.isHidden)
    }

    @Test func bringsTheChosenSheetIntoView() throws {
        let sheets = (0..<40).map { Self.sheet(name: "Sheet number \($0)") }
        show(.workbook(Workbook(sheets: sheets), page: nil, note: nil), named: "a.xlsx")

        for index in [30, 39, 0, 12] {
            pane.bar.onSelectSheet?(index)
            pane.layoutSubtreeIfNeeded()
            let strip = try #require(pane.bar.descendants(NSScrollView.self).first)
            let row = try #require(strip.documentView)
            let tab = row.subviews.sorted { $0.frame.minX < $1.frame.minX }[index]
            #expect(strip.documentVisibleRect.contains(tab.convert(tab.bounds, to: row)), "sheet \(index)")
        }
    }

    // MARK: - Text

    @Test func numbersSourceButNotTheEndOfOne() {
        show(.text("a\nb\n", isTruncated: false))
        #expect(pane.gutter?.superview != nil)

        show(.textEnd("y\nz\n"), named: "a.log")
        #expect(pane.gutter?.superview == nil)
    }

    @Test func opensTheEndOfALogAtItsLastLine() throws {
        show(.textEnd((1...500).map { "line \($0)\n" }.joined()), named: "a.log")

        #expect(pane.text.visibleRect.maxY >= pane.text.bounds.maxY - 1)
        #expect(pane.text.visibleRect.minY > 0)
    }

    /// Whatever the file before it was scrolled to, and although bars that take
    /// up room come in only once there is text to scroll, and move it.
    @Test(arguments: [NSScroller.Style.legacy, .overlay])
    func opensEveryFileAtItsTop(style: NSScroller.Style) throws {
        pane.frame.size.width = 1_100
        pane.scrollView?.scrollerStyle = style
        let long = String(repeating: "word ", count: 5_000)

        for name in ["a.txt", "b.md", "c.md", "d.txt", "e.txt"] {
            show(.text("# Title\n\n" + long, isTruncated: false), named: name)
            try draw()
            #expect(pane.text.visibleRect.minY == 0, "\(name)")
            pane.text.scroll(toCharacter: 20_000)
            #expect(pane.text.visibleRect.minY > 0, "\(name)")
        }
    }

    /// The clip view reaches under the gutter, so its own width is too much.
    @Test(arguments: [NSScroller.Style.legacy, .overlay], [5, 60, 5_000])
    func setsSourceToTheWidthBesideTheGutter(style: NSScroller.Style, lines: Int) throws {
        let scrollView = try #require(pane.scrollView)
        scrollView.scrollerStyle = style
        show(.text(String(repeating: "a word\n", count: lines), isTruncated: false))

        let clip = scrollView.contentView
        #expect(clip.contentInsets.left > 0)
        #expect(pane.text.frame.width == clip.frame.width - clip.contentInsets.left)
    }

    /// With text on the page, each change of its width lays all of it out again.
    @Test func settlesTheWidthOfThePageBeforeTheTextArrives() throws {
        pane.scrollView?.scrollerStyle = .overlay
        show(.text("# Title\n\nprose", isTruncated: false), named: "a.md")
        let counter = GeometryCounter()
        pane.text.layoutManager?.delegate = counter

        show(.text(String(repeating: "a word\n", count: 5_000), isTruncated: false))
        #expect(counter.changesUnderText == 0)
        show(.text("# Title\n\n" + String(repeating: "word ", count: 5_000), isTruncated: false), named: "a.md")
        #expect(counter.changesUnderText == 0)
    }

    /// The default style has twelve stops, and a tab past the last one breaks
    /// the line.
    @Test func keepsALineOfManyTabsOnOneLine() throws {
        pane.frame.size.width = 1_400
        show(.text("start" + String(repeating: "\t", count: 30) + "end\n", isTruncated: false))

        let start = try pane.text.position(of: "start")
        let end = try pane.text.position(of: "end")
        #expect(start.y == end.y)
        #expect(end.x > start.x + 700)
    }

    /// Each stop lies a whole number of columns in, so tabs and spaces agree.
    @Test func setsATabAsWideAsFourColumns() throws {
        show(.text("\ta\n    b\n\t\tc\n        d\n", isTruncated: false))

        #expect(try abs(pane.text.position(of: "a").x - pane.text.position(of: "b").x) < 0.01)
        #expect(try abs(pane.text.position(of: "c").x - pane.text.position(of: "d").x) < 0.01)
    }

    @Test func readsNothingIntoTheText() {
        let text = pane.text
        #expect(text.enabledTextCheckingTypes == 0)
        #expect(!text.isContinuousSpellCheckingEnabled)
        #expect(!text.isGrammarCheckingEnabled)
        #expect(!text.isAutomaticLinkDetectionEnabled)
        #expect(!text.isAutomaticDataDetectionEnabled)
        #expect(!text.isEditable)
        #expect(!text.isRichText)
    }

    /// PDFKit's menu opens links and searches the web.
    @Test func offersOnlyCopyingAndZoomingOverAPDF() throws {
        show(.pdf(try #require(PDFDocument(data: Self.pdf())), pageCount: 1), named: "a.pdf")
        let view = try #require(pane.descendants(PDFView.self).first)
        // Handed to the one method, and to nothing else.
        let click = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))

        #expect(view.menu(for: click)?.items.map(\.title) == ["拷贝", "放大", "缩小", "适合窗口大小"])
    }

    // MARK: - Text scale

    @Test func scalesSourceWithItsTabsAndGutter() throws {
        let source = "\ta\n" + String(repeating: "x\n", count: 200)
        show(.text(source, isTruncated: false), named: "a.swift")
        let before = try measure("a")
        let gutter = try #require(pane.gutter).ruleThickness

        preferences.textScale = 1.5
        let after = try measure("a")
        #expect(after.size == before.size * 1.5)
        #expect(abs(after.x - before.x * 1.5) < 0.5)
        #expect(try #require(pane.gutter).ruleThickness > gutter)
    }

    @Test func scalesATableWithItsColumns() throws {
        show(.table(Self.sheet(cell: "a long cell"), source: "", isTruncated: false), named: "a.csv")
        let before = try measure("right")

        preferences.textScale = 1.5
        let after = try measure("right")
        #expect(after.size == before.size * 1.5)
        #expect(abs(after.x - before.x * 1.5) < 0.5)
    }

    @Test func scalesProseWithinItsReadingWidth() throws {
        pane.frame.size.width = 1_300
        show(.text("words " + String(repeating: "word ", count: 500), isTruncated: false), named: "a.md")
        func column() throws -> ClosedRange<CGFloat> {
            let container = try #require(pane.text.textContainer)
            let used = try #require(pane.text.layoutManager).usedRect(for: container)
            let left = pane.text.textContainerOrigin.x
            return left...left + used.width
        }
        let before = try measure("words"), width = try column()

        preferences.textScale = 1.5
        #expect(try measure("words").size == before.size * 1.5)
        #expect(try column().lowerBound == width.lowerBound)
        for column in [width, try column()] {
            #expect(column.upperBound - column.lowerBound <= PaperTheme.readingWidth)
            #expect(column.upperBound - column.lowerBound > PaperTheme.readingWidth * 0.9)
        }
    }

    @Test func opensTheNextFileAtTheScaleInUse() throws {
        preferences.textScale = 2
        show(.text("a", isTruncated: false))

        #expect(try measure("a").size == PaperTheme.mono(11).pointSize * 2)
    }

    @Test(arguments: [NSScroller.Style.legacy, .overlay], [30, 700, 1_900])
    func keepsTheReadersPlaceWhenTheScaleChanges(style: NSScroller.Style, line: Int) throws {
        pane.scrollView?.scrollerStyle = style
        // Lines of many lengths, so any change of width wraps some of them anew
        // and moves everything below.
        let lines = (1...2_000).map { "line \($0). " + String(repeating: "word ", count: $0 % 40) + "\n" }
        show(.text(lines.joined(), isTruncated: false))
        let place = (pane.text.string as NSString).range(of: "line \(line).").location
        pane.text.scroll(toCharacter: place)
        #expect(pane.text.firstVisibleCharacter == place)

        for scale in [1.6, 2, 0.8, 1] {
            preferences.textScale = scale
            try draw()
            #expect(pane.text.firstVisibleCharacter == place, "at \(scale)")
        }
    }

    // MARK: - Recordings

    /// The player has the last word on a file macOS says it can play.
    @Test(.timeLimit(.minutes(1)))
    func showsWhyARecordingDoesNotPlay() async throws {
        let url = directory.appendingPathComponent("broken.mp4")
        try Data((0..<4_096).map { UInt8(truncatingIfNeeded: $0 &* 7) }).write(to: url)
        // Larger than the loader offers the thumbnail service, with a hole in it.
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(SystemPageRenderer.maximumFileBytes) + 1)
        try handle.close()

        show(.media(MediaInfo(duration: 1, pixelSize: nil, hasAudio: true)), named: "broken.mp4")
        #expect(try await eventually { self.pane.message?.hasPrefix("macOS 无法播放此文件。") == true })
        #expect(pane.title == "broken.mp4")
        #expect(pane.descendants(AVPlayerView.self).isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func letsGoOfThePlayerWithTheFile() async throws {
        let url = try SampleRecording.sound(in: directory)
        show(.media(MediaInfo(duration: 1, pixelSize: nil, hasAudio: true)), named: url.lastPathComponent)
        #expect(try await eventually { self.pane.descendants(AVPlayerView.self).first?.player != nil })
        #expect(pane.descendants(AVPlayerView.self).first?.player?.rate == 0)

        show(.text("next", isTruncated: false))
        #expect(pane.descendants(AVPlayerView.self).isEmpty)
    }

    // MARK: - Legibility

    /// 4.5 to 1 is what WCAG asks of small text.
    @Test func printsEveryLabelDarkEnoughToRead() throws {
        pane.showFolder(entry("folder"), listing: .unread, isExpanded: false)
        let labels = pane.descendants(NSTextField.self).filter { !$0.stringValue.isEmpty }
        #expect(labels.count >= 5)

        for label in labels {
            let color = try #require(label.textColor)
            for ground in [PaperTheme.paper, PaperTheme.cream] {
                #expect(try contrast(color, ground) >= 4.5, "\(label.stringValue)")
            }
        }
    }

    private func contrast(_ ink: NSColor, _ ground: NSColor) throws -> CGFloat {
        func luminance(_ color: NSColor) throws -> CGFloat {
            let color = try #require(color.usingColorSpace(.sRGB))
            #expect(color.alphaComponent == 1)
            let parts = [color.redComponent, color.greenComponent, color.blueComponent].map {
                $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
        }
        let levels = [try luminance(ink), try luminance(ground)].sorted()
        return (levels[1] + 0.05) / (levels[0] + 0.05)
    }

    // MARK: - Helpers

    private func makePane() -> PreviewPaneView {
        let pane = PreviewPaneView(preferences: preferences)
        pane.frame = NSRect(x: 0, y: 0, width: 640, height: 600)
        window.contentView?.addSubview(pane)
        pane.layoutSubtreeIfNeeded()
        return pane
    }

    /// Goes through what a window does to put the pane on screen.
    private func draw() throws {
        let picture = try #require(pane.bitmapImageRepForCachingDisplay(in: pane.bounds))
        pane.cacheDisplay(in: pane.bounds, to: picture)
    }

    private func show(_ content: FilePreviewContent, named name: String = "a.txt") {
        pane.showFile(entry(name), result: FilePreviewResult(content: content, byteSize: 1, typeDescription: "Kind"))
        pane.layoutSubtreeIfNeeded()
    }

    /// An entry of the test's directory. The file need not exist.
    private func entry(_ name: String) -> IndexedEntry {
        IndexedEntry(url: directory.appendingPathComponent(name), values: URLResourceValues())
    }

    private func measure(_ part: String) throws -> (size: CGFloat, x: CGFloat) {
        let range = (pane.text.string as NSString).range(of: part)
        let font = try #require(pane.text.textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)
        // Measured from the edge of the type: the container's padding stays.
        let padding = try #require(pane.text.textContainer).lineFragmentPadding
        return (font.pointSize, try pane.text.position(of: part).x - padding)
    }

    private func eventually(_ isTrue: () -> Bool) async throws -> Bool {
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            if isTrue() { return true }
            try await Task.sleep(for: .milliseconds(10))
        }
        return isTrue()
    }

    nonisolated private static func sheet(name: String = "", cell: String = "left") -> Workbook.Sheet {
        Workbook.Sheet(name: name, rows: [["id", "name"], [cell, "right"]], rowNumbers: [1, 2])
    }

    private static func pdf() throws -> Data {
        let data = NSMutableData()
        var page = CGRect(x: 0, y: 0, width: 200, height: 100)
        let consumer = try #require(CGDataConsumer(data: data))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &page, nil))
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}

/// Counts how often the page changes while there is text on it.
private final class GeometryCounter: NSObject, NSLayoutManagerDelegate {
    private(set) var changesUnderText = 0

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        didChangeGeometryFrom oldSize: NSSize
    ) {
        if layoutManager.textStorage?.length ?? 0 > 0 { changesUnderText += 1 }
    }
}

@MainActor
private extension NSView {
    /// Every view of a type below this one, whether it shows or not.
    func descendants<View: NSView>(_ type: View.Type) -> [View] {
        subviews.flatMap { view in ((view as? View).map { [$0] } ?? []) + view.descendants(type) }
    }
}

@MainActor
private extension PreviewPaneView {
    /// The labels straight on the pane: the name, then the line under it.
    var labels: [NSTextField] { subviews.compactMap { $0 as? NSTextField } }
    var title: String { labels[0].stringValue }
    var metadata: String { labels[1].stringValue }

    var bar: WorkbookBarView { descendants(WorkbookBarView.self)[0] }
    var text: CodeTextView { descendants(CodeTextView.self)[0] }
    var scrollView: NSScrollView? { text.enclosingScrollView }
    var gutter: NSRulerView? { scrollView?.verticalRulerView }

    /// The kinds of view that fill the card. Only one should.
    var visibleSurfaces: [NSView.Type] {
        let kinds: [NSView.Type] = [
            CodeTextView.self, PaperPDFView.self, RenderedPageView.self, PlaceholderSurface.self, MediaPaneView.self
        ]
        let card = descendants(PaperCardView.self)[0]
        return card.subviews.filter { !$0.isHidden }.map { surface in
            let content = (surface as? NSScrollView)?.documentView ?? surface
            return kinds.first { content.isKind(of: $0) } ?? (content is NSImageView ? NSImageView.self : NSView.self)
        }
    }

    /// The sentence on the card, where there is one.
    var message: String? {
        let placeholder = descendants(PlaceholderSurface.self)[0]
        return placeholder.isHidden ? nil : placeholder.descendants(NSTextField.self)[0].stringValue
    }
}

@MainActor
private extension WorkbookBarView {
    /// How many controls are up: a button for each way to look, and the row of
    /// sheets.
    var offered: Int { subviews.filter { !$0.isHidden }.count }
}

@MainActor
private extension NSTextField {
    /// Whether resting the pointer on the label shows its text at full length,
    /// which AppKit does for one that is cut.
    var isShownWholeOnHover: Bool {
        guard allowsExpansionToolTips, let cell else { return false }
        return !cell.expansionFrame(withFrame: bounds, in: self).isEmpty
    }
}

@MainActor
private extension NSTextView {
    /// Where a part of the text starts, in its container.
    func position(of part: String) throws -> NSPoint {
        let range = (string as NSString).range(of: part)
        try #require(range.location != NSNotFound)
        let manager = try #require(layoutManager)
        let glyph = manager.glyphIndexForCharacter(at: range.location)
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return NSPoint(x: line.minX + manager.location(forGlyphAt: glyph).x, y: line.minY)
    }
}
