import Foundation
import Testing

/// A test that waits for something that never happens ends with its time.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct IndexModelTests {
    private let disk = FakeDisk()
    private let preferences = Preferences(defaults: MemoryDefaults())

    // MARK: - Order

    @Test func startsFromThePreferencesAndStoresChanges() async {
        preferences.order = IndexOrder(key: .size, ascending: false, foldersFirst: false)
        preferences.showsHiddenFiles = true
        disk.add("small", size: 1)
        disk.add("large", size: 9)
        disk.add("folder/")
        disk.add(".hidden", size: 5)
        let (model, _) = await openedModel()

        #expect(model.order == IndexOrder(key: .size, ascending: false, foldersFirst: false))
        #expect(model.showsHiddenFiles)
        #expect(model.names == ["folder", "large", ".hidden", "small"])

        model.order.key = .name
        model.showsHiddenFiles = false
        #expect(preferences.order == IndexOrder(key: .name, ascending: false, foldersFirst: false))
        #expect(!preferences.showsHiddenFiles)
    }

    @Test func rearrangesWhatIsLoadedWithoutReadingAgain() async throws {
        disk.add("a.txt", size: 3)
        disk.add("b.txt", size: 1)
        disk.add("dir/x.txt", size: 1)
        disk.add("dir/y.txt", size: 2)
        disk.add("dir/inner/")
        let (model, log) = await openedModel()
        let folder = try #require(model.node("dir"))
        await model.load(folder, log)
        let nodes = Set(model.nodes + (folder.children ?? []))
        log.clear()

        model.order = IndexOrder(key: .size, ascending: false, foldersFirst: true)
        #expect(log.events == ["rows"])
        #expect(model.names == ["dir", "a.txt", "b.txt"])
        #expect(folder.visibleChildren.map(\.item.name) == ["inner", "y.txt", "x.txt"])

        model.order.foldersFirst = false
        #expect(folder.visibleChildren.map(\.item.name) == ["y.txt", "x.txt", "inner"])
        #expect(Set(model.nodes + (folder.children ?? [])) == nodes)

        log.clear()
        let order = model.order
        model.order = order
        #expect(log.events.isEmpty)
        #expect(disk.scans == ["/disk", "/disk/dir"])
    }

    @Test func rearrangesUnderAFilter() async {
        disk.add("a1", size: 1)
        disk.add("a2", size: 2)
        disk.add("b", size: 3)
        let (model, _) = await openedModel()

        model.setFilter("a")
        model.order = IndexOrder(key: .size, ascending: false, foldersFirst: true)

        #expect(model.names == ["a2", "a1"])
        #expect(model.statistics.entries.files == 2)
    }

    /// Entries 1 to 2,003 grow in size, so another order lists others.
    @Test func readsCappedListingsAgainInTheNewOrder() async throws {
        let cap = DirectoryScanner.maximumItemCount
        for index in 1...(cap + 3) {
            disk.add("f\(index)", size: Int64(index))
            disk.add("dir/g\(index)", size: Int64(index))
        }
        let (model, log) = await openedModel()
        let folder = try #require(model.node("dir"))
        await model.load(folder, log)
        let kept = try #require(model.node("f1999"))
        let groups = model.visibleGroups
        #expect(model.node("f2003") == nil)
        #expect(model.statistics.shortfall == .capped(at: cap))
        log.clear()

        model.order = IndexOrder(key: .size, ascending: false, foldersFirst: true)
        #expect(log.events == ["rows"])
        await log.wait(for: 2)

        #expect(log.events == ["rows", "rows"])
        #expect(Array(model.names.prefix(3)) == ["dir", "f2003", "f2002"])
        #expect(model.node("f1999") === kept)
        #expect(model.node("dir") === folder)
        #expect(model.visibleGroups == groups)
        #expect(folder.children?.first?.item.name == "g2003")
        #expect(folder.children?.count == cap)
        #expect(model.statistics.deepestLevel == 1)
        #expect(disk.mostReadsAtOnceOfOneFolder == 1)
    }

    @Test func readsACappedListingOneAtATimeHoweverOftenTheOrderChanges() async {
        for index in 1...(DirectoryScanner.maximumItemCount + 3) {
            disk.add("f\(index)", size: Int64(index), date: -Double(index))
        }
        let (model, log) = await openedModel()
        log.clear()

        disk.hold("/disk")
        model.order = IndexOrder(key: .size, ascending: false, foldersFirst: true)
        await disk.wait { disk.scans.count == 2 }
        model.order = IndexOrder(key: .dateModified, ascending: false, foldersFirst: true)
        await disk.settle()
        #expect(disk.scans.count == 2)
        disk.release("/disk")
        await log.wait(for: 3)

        #expect(log.events == ["rows", "rows", "rows"])
        #expect(model.names.first == "f1")
        #expect(model.names.last == "f2000")
        #expect(disk.scans.count == 3)
        #expect(disk.mostReadsAtOnceOfOneFolder == 1)
    }

    @Test func forgetsWhatWasReadInAFolderThatDroppedOut() async throws {
        for index in 1...DirectoryScanner.maximumItemCount { disk.add("f\(index)", date: 10) }
        disk.add("dir/inside", date: 1)
        let (model, log) = await openedModel()
        let folder = try #require(model.node("dir"))
        await model.load(folder, log)
        log.clear()

        model.order = IndexOrder(key: .dateModified, ascending: false, foldersFirst: false)
        await log.wait(for: 2)

        #expect(model.node("dir") == nil)
        #expect(model.statistics.deepestLevel == 0)
    }

    @Test func listsInTheOrderSetWhileTheFolderWasBeingRead() async {
        disk.add("a", size: 1)
        disk.add("b", size: 2)
        let model = IndexModel(preferences: preferences, scan: disk.scan)
        disk.hold("/disk")

        async let opened: Void = model.open(FakeDisk.root)
        await disk.wait { disk.scans.count == 1 }
        model.order = IndexOrder(key: .size, ascending: false, foldersFirst: true)
        disk.release("/disk")
        await opened

        #expect(model.names == ["b", "a"])
    }

    // MARK: - Hidden files

    @Test func readsTheFolderAgainForHiddenFilesAndKeepsTheFilter() async {
        disk.add("notes.txt")
        disk.add("other.txt")
        disk.add(".notes")
        let (model, log) = await openedModel()
        model.setFilter("notes")
        log.clear()

        model.showsHiddenFiles = true
        await log.wait(for: 1)

        #expect(log.events == ["folder /disk"])
        #expect(model.filterText == "notes")
        #expect(Set(model.names) == [".notes", "notes.txt"])

        model.showsHiddenFiles = false
        await log.wait(for: 2)
        #expect(model.names == ["notes.txt"])
        #expect(!model.canGoBack)
    }

    // MARK: - Moving about

    @Test func keepsAHistoryInsideThePreviewedFolder() async throws {
        disk.add("a/b/c/deep.txt")
        disk.add("side/")
        let (model, log) = await openedModel()
        #expect(model.trail.map(\.path) == ["/disk"])
        #expect(!model.canGoBack && !model.canGoForward && !model.canGoUp)

        // A folder further down can be entered from where it is listed.
        let outer = try #require(model.node("a"))
        await model.load(outer, log)
        log.clear()
        model.enter(try #require(outer.children?.first))
        await log.wait(for: 1)
        #expect(log.events == ["folder /disk/a/b"])
        #expect(model.rootURL?.path == "/disk/a/b")
        #expect(model.baseURL == FakeDisk.root)
        #expect(model.trail.map(\.path) == ["/disk", "/disk/a", "/disk/a/b"])
        #expect(model.names == ["c"])
        #expect(model.statistics.deepestLevel == 0)

        model.goUp()
        await log.wait(for: 2)
        #expect(model.rootURL?.path == "/disk/a")

        model.goBack()
        await log.wait(for: 3)
        #expect(model.rootURL?.path == "/disk/a/b")
        #expect(model.canGoBack && model.canGoForward)

        model.goForward()
        await log.wait(for: 4)
        #expect(model.rootURL?.path == "/disk/a")
        #expect(!model.canGoForward)

        // Going somewhere new forgets what had been gone back from.
        model.goBack()
        await log.wait(for: 5)
        model.show(try #require(model.trail.first))
        await log.wait(for: 6)
        #expect(model.rootURL?.path == "/disk")
        #expect(!model.canGoForward && !model.canGoUp && model.canGoBack)
    }

    @Test func neverLeavesThePreviewedFolder() async throws {
        disk.add("dir/file.txt")
        disk.add("file.txt")
        disk.add("link", isSymbolicLink: true)
        let (model, log) = await openedModel()
        let elsewhere = FolderNode(item: FakeDisk.entry("/other/dir", isDirectory: true), depth: 0)
        log.clear()

        model.goUp()
        model.goBack()
        model.goForward()
        model.show(URL(fileURLWithPath: "/", isDirectory: true))
        model.show(URL(fileURLWithPath: "/other", isDirectory: true))
        model.show(FakeDisk.root)
        model.enter(elsewhere)
        model.enter(try #require(model.node("link")))
        model.enter(try #require(model.node("file.txt")))
        await disk.settle()

        #expect(log.events.isEmpty)
        #expect(disk.scans == ["/disk"])

        // Nor from a row of a folder that is no longer on show.
        let folder = try #require(model.node("dir"))
        model.enter(folder)
        await log.wait(for: 1)
        model.enter(folder)
        model.requestChildren(of: folder)
        await disk.settle()
        #expect(model.rootURL?.path == "/disk/dir")
        #expect(disk.scans == ["/disk", "/disk/dir"])
    }

    @Test func startsEveryFolderAfresh() async throws {
        disk.add("dir/one.txt")
        let (model, log) = await openedModel()
        let folder = try #require(model.node("dir"))
        await model.load(folder, log)
        model.setFilter("dir")
        log.clear()

        model.enter(folder)
        await log.wait(for: 1)
        #expect(model.filterText.isEmpty)
        #expect(model.names == ["one.txt"])
        #expect(model.statistics.deepestLevel == 0)
    }

    @Test func goesBackTwoFoldersWhileTheFirstIsStillBeingRead() async throws {
        disk.add("a/b/file.txt")
        let (model, log) = await openedModel()
        model.enter(try #require(model.node("a")))
        await log.wait(for: 1)
        model.enter(try #require(model.node("b")))
        await log.wait(for: 2)
        log.clear()

        disk.hold("/disk/a")
        model.goBack()
        #expect(model.canGoBack)
        model.goBack()
        #expect(!model.canGoBack)
        await log.wait(for: 1)
        disk.release("/disk/a")
        await disk.settle()

        #expect(log.events == ["folder /disk"])
        #expect(model.rootURL?.path == "/disk")
        #expect(model.canGoForward)
    }

    @Test func dropsAFolderThatIsOvertakenByAnother() async {
        disk.add("a.txt")
        disk.add("/other/b.txt")
        let model = IndexModel(preferences: preferences, scan: disk.scan)
        let log = EventLog(model)
        disk.hold("/disk")

        async let slow: Void = model.open(FakeDisk.root)
        await disk.wait { disk.scans == ["/disk"] }
        await model.open(URL(fileURLWithPath: "/other", isDirectory: true))
        disk.release("/disk")
        await slow

        #expect(log.events == ["folder /other"])
        #expect(model.baseURL?.path == "/other")
        #expect(model.names == ["b.txt"])
    }

    // MARK: - Folders in the list

    @Test func readsAFolderOnceAndAwayFromTheMainThread() async throws {
        disk.add("dir/one.txt")
        disk.add("dir/two.txt")
        let (model, log) = await openedModel()
        let folder = try #require(model.node("dir"))
        disk.hold("/disk/dir")
        log.clear()

        #expect(!model.isLoadingChildren(of: folder))
        model.requestChildren(of: folder)
        model.requestChildren(of: folder)
        #expect(model.isLoadingChildren(of: folder))
        #expect(!folder.isLoaded)
        #expect(log.events.isEmpty)

        disk.release("/disk/dir")
        await log.wait(for: 1)
        #expect(!model.isLoadingChildren(of: folder))
        #expect(folder.visibleChildren.map(\.item.name) == ["one.txt", "two.txt"])
        #expect(model.statistics.deepestLevel == 1)

        model.requestChildren(of: folder)
        #expect(!model.isLoadingChildren(of: folder))
        #expect(log.events == ["node dir"])
        #expect(disk.scans == ["/disk", "/disk/dir"])
        #expect(!disk.wasReadOnTheMainThread)
    }

    @Test func dropsChildrenOfAFolderThatIsNoLongerOnShow() async throws {
        disk.add("dir/one.txt")
        disk.add("side/two.txt")
        let (model, log) = await openedModel()
        let folder = try #require(model.node("dir"))
        disk.hold("/disk/dir")
        log.clear()

        model.requestChildren(of: folder)
        model.enter(try #require(model.node("side")))
        await log.wait(for: 1)
        disk.release("/disk/dir")
        await disk.settle()

        #expect(!model.isLoadingChildren(of: folder))
        #expect(log.events == ["folder /disk/side"])
        #expect(!folder.isLoaded)
    }

    @Test func leavesAFolderUnreadOnceTheBudgetIsSpent() async throws {
        let cap = DirectoryScanner.maximumItemCount
        for folder in 0..<11 {
            for index in 0..<cap { disk.add("dir\(folder)/f\(index)") }
        }
        let (model, log) = await openedModel()
        let folders = model.nodes
        // The last two arrive together, and there is room for one of them.
        for folder in folders.prefix(9) { await model.load(folder, log) }
        log.clear()
        model.requestChildren(of: folders[9])
        model.requestChildren(of: folders[10])
        await log.wait(for: 2)

        let late = folders.suffix(2)
        #expect(Set(log.events) == ["node dir9", "node dir10"])
        #expect(late.filter(\.isLoaded).count == 1)
        #expect(folders.reduce(0) { $0 + ($1.children?.count ?? 0) } + 11 == FolderTreeBudget.maximumTotalItems)
        #expect(model.statistics.shortfall == .outOfBudget(limit: FolderTreeBudget.maximumTotalItems))
        let read = try #require(late.first { $0.isLoaded })
        guard case .listed(cap - 11, true) = model.listing(of: read) else { Issue.record("not cut short"); return }
        let unread = try #require(late.first { !$0.isLoaded })
        guard case .beyondBudget = model.listing(of: unread) else { Issue.record("not refused"); return }
        #expect(!model.mayExpand(unread))
        model.requestChildren(of: unread)
        #expect(!model.isLoadingChildren(of: unread))
    }

    @Test func reportsAFolderThatCannotBeRead() async throws {
        disk.add("locked/")
        disk.fail("/disk/locked", reason: "no access")
        let (model, log) = await openedModel()
        let folder = try #require(model.node("locked"))
        log.clear()

        await model.load(folder, log)

        #expect(log.events == ["node locked"])
        #expect(!model.isExpandable(folder))
        guard case .unreadable("no access") = model.listing(of: folder) else { Issue.record("no reason"); return }
    }

    // MARK: - Every folder at once

    @Test func readsEveryFolderDownToTheDepthCap() async throws {
        let levels = (1...(FolderNode.maximumDepth + 2)).map { "l\($0)" }
        disk.add(levels.joined(separator: "/") + "/bottom.txt")
        disk.add("cloud/", isCloudPlaceholder: true)
        disk.add("link", isSymbolicLink: true)
        let (model, log) = await openedModel()
        log.clear()

        await model.loadAllChildren()

        #expect(log.events == ["rows"])
        #expect(model.statistics.deepestLevel == FolderNode.maximumDepth)
        #expect(disk.scans.count == 1 + FolderNode.maximumDepth)
        #expect(!disk.scans.contains("/disk/cloud"))
        #expect(!disk.scans.contains("/disk/link"))
        #expect(!disk.wasReadOnTheMainThread)
    }

    @Test func stopsReadingEveryFolderAtTheBudget() async {
        for folder in 0..<30 {
            for index in 0..<1_000 { disk.add("dir\(folder)/f\(index)") }
        }
        let (model, _) = await openedModel()

        await model.loadAllChildren()

        #expect(model.statistics.shortfall == .outOfBudget(limit: FolderTreeBudget.maximumTotalItems))
        #expect(model.nodes.filter(\.isLoaded).count == 20)
        #expect(disk.scans.count < 30)
    }

    @Test func stopsReadingEveryFolderWhenAnotherIsPutOnShow() async throws {
        for folder in 0..<9 { disk.add("dir\(folder)/file.txt") }
        let (model, log) = await openedModel()
        log.clear()
        disk.hold("/disk/dir1")

        async let all: Void = model.loadAllChildren()
        await disk.wait { disk.scans.contains("/disk/dir1") }
        model.enter(try #require(model.node("dir8")))
        await log.wait(for: 1)
        disk.release("/disk/dir1")
        await all

        #expect(log.events == ["folder /disk/dir8"])
        #expect(!disk.scans.contains("/disk/dir7"))
    }

    @Test func stopsReadingEveryFolderWhenItsTaskIsCancelled() async {
        for folder in 0..<9 { disk.add("dir\(folder)/file.txt") }
        let (model, log) = await openedModel()
        log.clear()
        disk.hold("/disk/dir1")

        let all = Task { await model.loadAllChildren() }
        await disk.wait { disk.scans.contains("/disk/dir1") }
        all.cancel()
        disk.release("/disk/dir1")
        await all.value

        #expect(log.events.isEmpty)
        #expect(!disk.scans.contains("/disk/dir7"))
    }

    @Test func readsEveryFolderOfTheOneThatIsStillArriving() async throws {
        disk.add("dir/inner/file.txt")
        let (model, log) = await openedModel()
        log.clear()
        disk.hold("/disk/dir")

        model.enter(try #require(model.node("dir")))
        async let all: Void = model.loadAllChildren()
        await disk.settle()
        disk.release("/disk/dir")
        await all

        #expect(log.events == ["folder /disk/dir", "rows"])
        #expect(disk.scans == ["/disk", "/disk/dir", "/disk/dir/inner"])
    }

    /// A folder the reader opens is not read a second time, and still opens.
    @Test func answersTheReaderWhileEveryFolderIsRead() async throws {
        disk.add("dir/file.txt")
        let (model, log) = await openedModel()
        let folder = try #require(model.node("dir"))
        log.clear()
        disk.hold("/disk/dir")

        async let all: Void = model.loadAllChildren()
        await disk.wait { disk.scans.contains("/disk/dir") }
        #expect(model.isLoadingChildren(of: folder))
        model.requestChildren(of: folder)
        disk.release("/disk/dir")
        await all

        #expect(log.events == ["node dir", "rows"])
        #expect(disk.scans == ["/disk", "/disk/dir"])
    }

    // MARK: - Filter

    @Test func filtersWhatIsLoadedAtEveryDepth() async throws {
        disk.add("report/2025/a.txt", size: 5)
        disk.add("data/report.csv", size: 7)
        disk.add("data/other.csv")
        disk.add("notes.txt")
        disk.add("empty/")
        let (model, log) = await openedModel()
        await model.loadAllChildren()

        // A matching folder keeps everything beneath it.
        model.setFilter("REPORT")
        let report = try #require(model.node("report"))
        #expect(model.names == ["data", "report"])
        #expect(report.visibleChildren.map(\.item.name) == ["2025"])
        #expect(report.visibleChildren.first?.visibleChildren.map(\.item.name) == ["a.txt"])
        #expect(model.node("data")?.visibleChildren.map(\.item.name) == ["report.csv"])
        #expect(model.statistics.entries.folders == 1)
        #expect(model.statistics.entries.files == 1)
        #expect(model.statistics.entries.byteCount == 7)
        #expect(model.statistics.groups == 1)

        model.setFilter("a.txt")
        #expect(model.names == ["report"])
        #expect(model.statistics.entries.files == 1)

        let scans = disk.scans
        model.setFilter("")
        #expect(model.names == ["data", "empty", "report", "notes.txt"])
        #expect(disk.scans == scans)
        #expect(log.events.last == "rows")
    }

    @Test func appliesTheFilterOfNowToChildrenThatArrive() async throws {
        disk.add("alpha/target.txt")
        disk.add("beta/target.txt")
        disk.add("beta/other.txt")
        let (model, log) = await openedModel()
        let alpha = try #require(model.node("alpha"))
        let beta = try #require(model.node("beta"))

        model.setFilter("beta")
        await model.load(beta, log)
        #expect(beta.visibleChildren.count == 2)

        model.setFilter("")
        disk.hold("/disk/alpha")
        model.requestChildren(of: alpha)
        model.setFilter("target")
        #expect(model.names == ["beta"])
        log.clear()
        disk.release("/disk/alpha")
        await log.wait(for: 2)

        #expect(log.events == ["rows", "node alpha"])
        #expect(model.names == ["alpha", "beta"])
        #expect(model.statistics.entries.files == 2)
    }

    // MARK: - Nothing to list, and figures

    @Test func saysWhyThereAreNoRows() async {
        disk.add("/empty/.hidden")
        disk.add("/locked/")
        disk.fail("/locked", reason: "no access")
        disk.add("/full/a.txt")
        let model = IndexModel(preferences: preferences, scan: disk.scan)
        #expect(model.vacancy == nil)
        #expect(model.rootURL == nil && model.trail.isEmpty)

        await model.open(URL(fileURLWithPath: "/empty", isDirectory: true))
        #expect(model.vacancy == .emptyFolder)
        model.setFilter("x")
        #expect(model.vacancy == .emptyFolder)

        let log = EventLog(model)
        model.showsHiddenFiles = true
        await log.wait(for: 1)
        #expect(model.vacancy == nil)

        await model.open(URL(fileURLWithPath: "/locked", isDirectory: true))
        #expect(model.vacancy == .unreadable(reason: "no access"))

        await model.open(URL(fileURLWithPath: "/full", isDirectory: true))
        #expect(model.vacancy == nil)
        model.setFilter("zzz")
        #expect(model.vacancy == .noMatches)
    }

    @Test func addsUpTheListedFiles() async throws {
        disk.add("a", size: 100)
        disk.add("b", size: 23)
        disk.add("dir/inside", size: 5_000)
        let (model, log) = await openedModel()
        await model.load(try #require(model.node("dir")), log)
        #expect(model.statistics.entries.byteCount == 123)

        disk.add("huge1", size: .max)
        disk.add("huge2", size: .max)
        await model.open(FakeDisk.root)
        #expect(model.statistics.entries.byteCount == .max)
    }

    // MARK: - First selection

    @Test(arguments: [
        (["b.txt", "README.zh-TW.md", "README.md", "a.pdf"], "README.md"),
        (["readme", "a.txt"], "readme"),
        (["README.png", "a.swift"], "README.png"),
        (["movie.mp4", "archive.zip", "z.swift", "book.epub"], "z.swift"),
        (["scan.pdf", "a.txt"], "scan.pdf"),
        (["folder/", "movie.mp4"], nil),
        ([], nil)
    ] as [([String], String?)])
    func picksWhatToShowFirst(names: [String], expected: String?) async {
        disk.add("")
        for name in names { disk.add(name) }
        let (model, _) = await openedModel()

        #expect(model.preferredInitialNode?.item.name == expected)
    }

    @Test func doesNotPickAFileThatIsEmptyOrInTheCloud() async {
        disk.add("README.md", isCloudPlaceholder: true)
        disk.add("a.txt", size: 0)
        disk.add("b.txt")
        let (model, _) = await openedModel()

        #expect(model.preferredInitialNode?.item.name == "b.txt")
    }

    // MARK: - On a real disk

    @Test func goesInAndOutOfRealFolders() async throws {
        let folder = try TemporaryDirectory()
        let base = folder.url
        let inner = base.appendingPathComponent("图表 #1/inner", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data("text".utf8).write(to: inner.appendingPathComponent("file.txt"))
        let model = IndexModel(preferences: preferences)
        let log = EventLog(model)

        await model.open(base)
        await model.loadAllChildren()
        let node = try #require(model.nodes.first?.children?.first)
        model.enter(node)
        await log.wait(for: 3)
        #expect(model.rootURL?.path == inner.path)
        #expect(model.names == ["file.txt"])

        // The folder on show is swapped for a link before it is read again.
        model.goUp()
        await log.wait(for: 4)
        try FileManager.default.removeItem(at: inner)
        try FileManager.default.createSymbolicLink(at: inner, withDestinationURL: URL(fileURLWithPath: "/usr"))
        model.goBack()
        await log.wait(for: 5)
        #expect(model.names.isEmpty)
        guard case .unreadable = model.vacancy else { Issue.record("a link was followed"); return }
    }

    // MARK: - Samples

    /// A model showing `/disk`, and a log of what it announces from then on.
    private func openedModel() async -> (IndexModel, EventLog) {
        let model = IndexModel(preferences: preferences, scan: disk.scan)
        await model.open(FakeDisk.root)
        return (model, EventLog(model))
    }
}

/// Lets tests wait until something has happened, without looking again and
/// again whether it has.
private final class Announcer: @unchecked Sendable {
    private let lock = NSLock()
    private var listeners: [UUID: AsyncStream<Void>.Continuation] = [:]

    /// Has everyone who waits look again.
    func announce() {
        for listener in lock.withLock({ Array(listeners.values) }) { listener.yield() }
    }

    /// Returns once `condition` holds, or fails when the test's time is up. It
    /// is looked at now and after every announcement.
    @MainActor func wait(until condition: () -> Bool, sourceLocation: SourceLocation) async {
        let id = UUID()
        let (announcements, listener) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        // Listening starts before the first look, so nothing falls in between.
        lock.withLock { listeners[id] = listener }
        defer { lock.withLock { listeners[id] = nil } }

        guard !condition() else { return }
        for await _ in announcements where condition() { return }
        #expect(condition(), sourceLocation: sourceLocation)
    }
}

@MainActor
private extension IndexModel {
    var nodes: [FolderNode] { visibleGroups.flatMap(\.visibleNodes) }
    var names: [String] { nodes.map(\.item.name) }

    func node(_ name: String) -> FolderNode? {
        nodes.first { $0.item.name == name }
    }

    /// Opens a folder the way the reader does and waits for its children.
    func load(_ node: FolderNode, _ log: EventLog) async {
        let count = log.events.count
        requestChildren(of: node)
        await log.wait(for: count + 1)
    }
}

/// What a model announces, in words.
@MainActor
private final class EventLog {
    private(set) var events: [String] = []
    private let announcer = Announcer()

    init(_ model: IndexModel) {
        model.onChange = { [weak self, unowned model] change in
            switch change {
            case .folder: self?.events.append("folder \(model.rootURL?.path ?? "")")
            case .rows: self?.events.append("rows")
            case let .node(node): self?.events.append("node \(node.item.name)")
            }
            self?.announcer.announce()
        }
    }

    func clear() { events = [] }

    func wait(for count: Int, sourceLocation: SourceLocation = #_sourceLocation) async {
        await announcer.wait(until: { events.count >= count }, sourceLocation: sourceLocation)
    }
}

/// Folders that exist in memory only, so that a test can hold back a read.
private final class FakeDisk: @unchecked Sendable {
    nonisolated static let root = URL(fileURLWithPath: "/disk", isDirectory: true)

    private let lock = NSLock()
    private var folders: [String: [String: IndexedEntry]] = [:]
    private var failures: [String: String] = [:]
    private var gates: [String: DispatchGroup] = [:]
    private var readsUnderWay: [String: Int] = [:]
    private var scanLog: [String] = []
    private var mostReadsAtOnce = 0
    private var hasReadOnTheMainThread = false
    /// Tells of every read that begins or ends.
    private let announcer = Announcer()

    /// The folders read, in the order the reads began.
    var scans: [String] { lock.withLock { scanLog } }
    var mostReadsAtOnceOfOneFolder: Int { lock.withLock { mostReadsAtOnce } }
    var wasReadOnTheMainThread: Bool { lock.withLock { hasReadOnTheMainThread } }

    static func entry(
        _ path: String,
        size: Int64 = 1,
        date: Double = 0,
        isDirectory: Bool = false,
        isSymbolicLink: Bool = false,
        isCloudPlaceholder: Bool = false
    ) -> IndexedEntry {
        let url = URL(fileURLWithPath: path, isDirectory: isDirectory)
        return IndexedEntry(
            url: url,
            name: url.lastPathComponent,
            isDirectory: isDirectory,
            isSymbolicLink: isSymbolicLink,
            isPackage: false,
            size: isDirectory ? nil : size,
            modificationDate: Date(timeIntervalSince1970: date),
            kind: isDirectory ? "Folder" : url.pathExtension,
            isCloudPlaceholder: isCloudPlaceholder
        )
    }

    /// Adds an entry and the folders around it. A path that does not start
    /// with a slash lies in `/disk`; one that ends with a slash is a folder.
    func add(
        _ path: String,
        size: Int64 = 1,
        date: Double = 0,
        isSymbolicLink: Bool = false,
        isCloudPlaceholder: Bool = false
    ) {
        let isDirectory = path.hasSuffix("/") || path.isEmpty
        let names = (path.hasPrefix("/") ? path : "/disk/" + path).split(separator: "/").map(String.init)
        var folder = ""
        for (index, name) in names.enumerated() {
            let isLast = index == names.count - 1
            let entry = Self.entry(
                folder + "/" + name,
                size: size,
                date: date,
                isDirectory: isDirectory || !isLast,
                isSymbolicLink: isLast && isSymbolicLink,
                isCloudPlaceholder: isLast && isCloudPlaceholder
            )
            if isLast || folders[folder]?[name] == nil { folders[folder, default: [:]][name] = entry }
            folder += "/" + name
            if entry.isDirectory, folders[folder] == nil { folders[folder] = [:] }
        }
    }

    /// Waits until every read that was not held back is over and the model has
    /// had its turn since, so that a test can tell that nothing more happened.
    @MainActor func settle() async {
        for _ in 0..<5 {
            await Task.yield()
            // Reads queued before this one have begun by the time it runs.
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async { continuation.resume() }
            }
            await wait { lock.withLock { readsUnderWay.allSatisfy { $0.value == 0 || gates[$0.key] != nil } } }
        }
    }

    /// Waits until `condition`, which is about the reads, holds.
    @MainActor func wait(
        until condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await announcer.wait(until: condition, sourceLocation: sourceLocation)
    }

    func fail(_ path: String, reason: String) {
        failures[path] = reason
    }

    /// Reads of the folder that begin from now on wait for `release`.
    func hold(_ path: String) {
        let gate = DispatchGroup()
        gate.enter()
        lock.withLock { gates[path] = gate }
    }

    func release(_ path: String) {
        lock.withLock { gates.removeValue(forKey: path) }?.leave()
    }

    @Sendable func scan(_ url: URL, options: DirectoryScanner.Options) -> DirectorySnapshot {
        let path = url.path
        let gate = lock.withLock { () -> DispatchGroup? in
            scanLog.append(path)
            readsUnderWay[path, default: 0] += 1
            mostReadsAtOnce = max(mostReadsAtOnce, readsUnderWay[path] ?? 0)
            hasReadOnTheMainThread = hasReadOnTheMainThread || Thread.isMainThread
            return gates[path]
        }
        announcer.announce()
        gate?.wait()
        defer {
            lock.withLock { readsUnderWay[path, default: 0] -= 1 }
            announcer.announce()
        }

        let (contents, failure) = lock.withLock { (folders[path], failures[path]) }
        guard failure == nil, let contents else {
            return DirectorySnapshot(items: [], wasTruncated: false, errorMessage: failure ?? "missing")
        }
        let listed = contents.values
            .filter { options.includesHiddenFiles || !$0.name.hasPrefix(".") }
            .sorted(by: options.order.places)
        return DirectorySnapshot(
            items: Array(listed.prefix(DirectoryScanner.maximumItemCount)),
            wasTruncated: listed.count > DirectoryScanner.maximumItemCount,
            errorMessage: nil
        )
    }
}
