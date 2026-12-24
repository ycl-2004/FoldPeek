import AppKit
import Testing

/// Every test gets its own folder and its own named pasteboard, and a stand-in
/// for the system, so nothing is launched and the reader's clipboard is left alone.
@MainActor
@Suite(.timeLimit(.minutes(1)))
final class EntryActionsTests {
    private let root: URL
    private let pasteboard = NSPasteboard(name: .init("FoldPeekTests-\(UUID().uuidString)"))
    private let opener = RecordingOpener()
    private let actions: EntryActions

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FoldPeekTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        actions = EntryActions(opener: opener)
    }

    deinit {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Copy and drag

    @Test func copiesFilesAsFileURLs() throws {
        let entries = [try file("a 1.txt"), try file("样本 é #?%.md"), try folder("Folder")]

        #expect(actions.copyFiles(entries, to: pasteboard) == .done)

        let urls = try #require(pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])
        #expect(urls.map(\.isFileURL) == [true, true, true])
        #expect(urls.map(\.path) == entries.map(\.url.path))
        #expect(pasteboard.pasteboardItems?.count == entries.count)
    }

    @Test func copiesNamesAndPathsAsLines() throws {
        let entries = [try file("a 1.txt"), try file("样本 é #?%.md")]

        #expect(actions.copyNames(entries, to: pasteboard) == .done)
        #expect(pasteboard.string(forType: .string) == "a 1.txt\n样本 é #?%.md")
        #expect(pasteboard.string(forType: .fileURL) == nil)

        #expect(actions.copyPaths(entries, to: pasteboard) == .done)
        #expect(pasteboard.string(forType: .string) == "\(root.path)/a 1.txt\n\(root.path)/样本 é #?%.md")
    }

    @Test func copyingNothingKeepsThePasteboard() throws {
        #expect(actions.copyNames([try file("kept.txt")], to: pasteboard) == .done)

        for outcome in [
            actions.copyFiles([], to: pasteboard),
            actions.copyNames([], to: pasteboard),
            actions.copyPaths([], to: pasteboard)
        ] {
            #expect(reason(outcome) != nil)
        }
        #expect(pasteboard.string(forType: .string) == "kept.txt")
    }

    @Test func copiesALinkAsTheLink() throws {
        let link = try link("link", to: try file("target.txt").url)

        #expect(actions.copyFiles([link], to: pasteboard) == .done)

        let url = try #require((pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first)
        #expect(url.path == "\(root.path)/link")
    }

    @Test func copiesAnAliasAsTheAlias() throws {
        let alias = try alias("Report.pdf", to: try file("target.txt").url)

        #expect(actions.copyFiles([alias], to: pasteboard) == .done)

        let url = try #require((pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first)
        #expect(url.path == "\(root.path)/Report.pdf")
    }

    @Test func copyingAFileThatIsGoneKeepsThePasteboard() throws {
        let kept = try file("kept.txt")
        let gone = try file("gone.txt")
        try FileManager.default.removeItem(at: gone.url)
        #expect(actions.copyNames([kept], to: pasteboard) == .done)

        #expect(reason(actions.copyFiles([gone], to: pasteboard))?.contains("不存在") == true)
        #expect(reason(actions.copyFiles([kept, gone], to: pasteboard))?.contains("不存在") == true)
        #expect(pasteboard.string(forType: .string) == "kept.txt")

        // Its name and its path are text, and as good as before.
        #expect(actions.copyPaths([gone], to: pasteboard) == .done)
        #expect(pasteboard.string(forType: .string) == "\(root.path)/gone.txt")
    }

    @Test func dragsOutACopyOfTheFile() throws {
        let entry = try file("dragged.txt")

        pasteboard.clearContents()
        #expect(pasteboard.writeObjects([EntryActions.pasteboardWriter(for: entry)]))
        let url = try #require((pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first)
        #expect(url.path == entry.url.path)

        #expect(EntryActions.dragOperationMask.contains(.copy))
        #expect(EntryActions.dragOperationMask.isDisjoint(with: [.move, .delete, .link, .generic]))
    }

    // MARK: - Opening

    @Test func opensInTheDefaultOrTheChosenApplication() async throws {
        let entry = try file("notes.md")
        let editor = opener.offer("Editor.app", isDefault: true)
        let other = opener.offer("Other.app")

        #expect(await actions.open(entry) == .done)
        #expect(await actions.open(entry, with: other) == .done)
        #expect(await actions.open(try folder("Folder"), with: editor) == .done)

        #expect(opener.opened.map(\.url.lastPathComponent) == ["notes.md", "notes.md", "Folder"])
        #expect(opener.opened.map(\.application) == [nil, other, editor])
    }

    /// The reader asked for just that, as in Finder.
    @Test func opensAProgramWhenAskedTo() async throws {
        opener.offer("Terminal.app", isDefault: true)
        let script = try file("x.command")

        #expect(await actions.open(script) == .done)
        #expect(opener.opened.map(\.url) == [script.url])
    }

    @Test func refusesToOpenALink() async throws {
        opener.offer("Editor.app", isDefault: true)
        let target = try file("target.txt")
        let link = try link("link", to: target.url)
        let broken = try self.link("broken", to: root.appendingPathComponent("nowhere"))
        // Listed as a file and a folder, and links by the time they are opened.
        let replaced = [try file("replaced.txt"), try folder("replaced")]
        for entry in replaced {
            try FileManager.default.removeItem(at: entry.url)
            try FileManager.default.createSymbolicLink(
                atPath: entry.url.path,
                withDestinationPath: entry.isDirectory ? "/usr" : target.url.path
            )
        }

        for entry in [link, broken] + replaced {
            for outcome in [await actions.open(entry), await actions.activate(entry)] {
                #expect(reason(outcome)?.contains("符号链接") == true, "\(entry.name)")
            }
        }
        #expect(opener.opened.isEmpty)
    }

    /// An alias passes for a regular file, and the system would open its target.
    @Test func treatsAnAliasAsALink() async throws {
        let editor = opener.offer("Editor.app", isDefault: true)
        // Not an application: an alias to one enters it in the Launch Services
        // database on every run.
        let alias = try alias("Report.pdf", to: try folder("Tool.rtfd").url)
        #expect(!alias.isSymbolicLink)

        for outcome in [
            await actions.open(alias),
            await actions.open(alias, with: editor),
            await actions.activate(alias)
        ] {
            #expect(reason(outcome)?.contains("替身") == true)
        }
        #expect(opener.opened.isEmpty)
        #expect(actions.applications(for: alias).isEmpty)
        #expect(titles(menu(for: alias)) == ["在访达中显示", "-", "拷贝", "拷贝名称", "拷贝路径"])
        #expect(opener.lookups == 0)

        #expect(actions.reveal(alias) == .done)
        #expect(opener.revealed.map(\.path) == ["\(root.path)/Report.pdf"])
    }

    @Test func refusesWhatCannotBeOpened() async throws {
        let entry = try file("unknown.zzz")
        #expect(reason(await actions.open(entry))?.contains("应用程序") == true)

        opener.offer("Editor.app", isDefault: true)
        try FileManager.default.removeItem(at: entry.url)
        #expect(reason(await actions.open(entry))?.contains("不存在") == true)

        let pipe = root.appendingPathComponent("pipe")
        #expect(mkfifo(pipe.path, 0o600) == 0)
        #expect(reason(await actions.open(try listed(pipe))) != nil)

        #expect(opener.opened.isEmpty)
    }

    // MARK: - Activating

    @Test(arguments: [
        "a.txt", "a.md", "a.swift", "a.c", "a.csv", "a.tsv", "a.log", "a.json", "a.html",
        "a.png", "a.jpg", "a.heic", "a.gif", "a.svg", "a.mp3", "a.wav", "a.mp4", "a.mov",
        "a.pdf", "a.rtf", "a.doc", "a.docx", "a.odt", "a.xls", "a.xlsx", "a.ppt", "a.pptx",
        "a.pages", "a.numbers", "a.key", "a.epub", "Folder/", "a.rtfd/",
        // Data and markup, whether or not the system has a type for them.
        "a.yaml", "a.yml", "a.toml", "a.xml", "a.plist", "a.ini", "a.cfg", "a.conf",
        "a.css", "a.scss", "a.less", "a.vue", "a.jsonc", "a.ipynb", "a.properties", "a.lock",
        "a.rst", "a.org", "README", "LICENSE", "CHANGELOG", ".gitignore", ".env"
    ])
    func activatesDocuments(name: String) async throws {
        opener.offer("Editor.app", isDefault: true)
        let entry = try item(name)

        #expect(await actions.activate(entry) == .done)
        #expect(opener.opened.map(\.url) == [entry.url])
        #expect(opener.opened.map(\.application) == [nil])
    }

    @Test(arguments: [
        "a.sh", "a.zsh", "a.command", "a.tool", "a.py", "a.rb", "a.pl", "a.js",
        "a.scpt", "a.applescript", "a.action", "a.workflow", "a.workflow/", "a.terminal",
        "a.app/", "a.jar", "a.jnlp", "a.ipa", "a.exe", "a.dylib",
        "a.pkg", "a.mpkg", "a.dmg", "a.iso", "a.xip", "a.zip",
        "a.webloc", "a.inetloc", "a.fileloc", "a.url",
        "a.mobileconfig", "a.provisionprofile", "a.wflow", "a.shortcut",
        "a.prefPane", "a.prefPane/", "a.saver", "a.saver/", "a.xlsm",
        "a.zzz", "unknown", ".zshrc"
    ])
    func leavesEverythingElseToTheMenu(name: String) async throws {
        opener.offer("Terminal.app", isDefault: true)
        let entry = try item(name)

        let reason = try #require(reason(await actions.activate(entry)))

        #expect(reason.contains("右键菜单中的“打开”"))
        #expect(opener.opened.isEmpty)
        #expect(menu(for: entry).item(withTitle: "打开") != nil)
    }

    /// Without an extension the executable bit makes a file a program. With
    /// one the system goes by that, and Terminal never sees the file.
    @Test func goesByTheExecutableBitAsTheSystemDoes() async throws {
        opener.offer("Terminal.app", isDefault: true)
        let entries = [try file("runme"), try file(".env"), try file("notes.txt")]
        for entry in entries { #expect(chmod(entry.url.path, 0o755) == 0) }

        #expect(reason(await actions.activate(entries[0])) != nil)
        #expect(reason(await actions.activate(entries[1])) != nil)
        #expect(await actions.activate(entries[2]) == .done)
        #expect(opener.opened.map(\.url.lastPathComponent) == ["notes.txt"])
    }

    /// The mark Finder leaves when one file is to open in another application.
    /// The system goes by it, whoever wrote it.
    @Test func doesNotActivateAFileThatNamesItsApplication() async throws {
        opener.offer("Terminal.app", isDefault: true)
        let entry = try file("notes.txt")
        #expect(await actions.activate(entry) == .done)

        let terminal = ["version": 0, "bundleidentifier": "com.apple.Terminal"] as [String: Any]
        let mark = [UInt8](try PropertyListSerialization.data(fromPropertyList: terminal, format: .binary, options: 0))
        #expect(setxattr(entry.url.path, "com.apple.LaunchServices.OpenWith", mark, mark.count, 0, 0) == 0)

        #expect(reason(await actions.activate(entry))?.contains("右键菜单") == true)
        #expect(await actions.open(entry) == .done)
        #expect(opener.opened.count == 2)
    }

    /// A type code is another mark that an archive brings along. With one the
    /// system takes a file called README for an alias or an internet location,
    /// and opens what that points at.
    @Test(arguments: ["alis", "ilfi", "ilge"])
    func doesNotGoByTheNameOfAFileWithATypeCode(code: String) async throws {
        opener.offer("Terminal.app", isDefault: true)
        let names = ["README", ".env", "a.jsonc"]
        for name in names {
            let entry = try file(name)
            #expect(await actions.activate(entry) == .done, "\(name)")

            let finderInfo = [UInt8](code.utf8) + [UInt8](repeating: 0, count: 28)
            #expect(setxattr(entry.url.path, "com.apple.FinderInfo", finderInfo, finderInfo.count, 0, 0) == 0)

            #expect(reason(await actions.activate(entry))?.contains("右键菜单") == true, "\(name)")
        }
        #expect(opener.opened.count == names.count)
    }

    @Test func goesByWhatTheEntryIsWhenItIsActivated() async throws {
        opener.offer("Terminal.app", isDefault: true)
        let entry = try file("tool")
        // The listing, or a preview, has asked for the type before.
        _ = try entry.url.resourceValues(forKeys: [.contentTypeKey, .fileResourceTypeKey, .isAliasFileKey])
        #expect(chmod(entry.url.path, 0o755) == 0)
        #expect(reason(await actions.activate(entry))?.contains("右键菜单") == true)

        try FileManager.default.removeItem(at: entry.url)
        #expect(reason(await actions.activate(entry))?.contains("不存在") == true)
        #expect(opener.opened.isEmpty)
    }

    /// Return and a double-click take the same way out of the list.
    @Test func theListActivatesWhatIsSelected() async throws {
        opener.offer("Terminal.app", isDefault: true)
        let document = try file("notes.md")
        let program = try file("x.command")
        let preferences = Preferences(defaults: MemoryDefaults())
        let model = IndexModel(preferences: preferences)
        let pane = IndexPaneView(model: model, preferences: preferences, actions: actions, pasteboard: pasteboard)
        let list = try #require(descendants(of: pane).lazy.compactMap { $0 as? IndexOutlineView }.first)
        await model.open(root)
        func pressReturn(on entry: IndexedEntry) throws {
            let row = try #require((0..<list.numberOfRows).first {
                (list.item(atRow: $0) as? FolderNode)?.item.name == entry.name
            })
            list.selectRowIndexes([row], byExtendingSelection: false)
            list.onOpen?()
        }
        func saysWhy() -> Bool {
            descendants(of: pane).contains { ($0 as? NSTextField)?.stringValue.contains("右键菜单") == true }
        }

        try pressReturn(on: document)
        while opener.opened.isEmpty { await Task.yield() }
        #expect(!saysWhy())

        try pressReturn(on: program)
        while !saysWhy(), opener.opened.count == 1 { await Task.yield() }
        #expect(opener.opened.map(\.url.lastPathComponent) == ["notes.md"])
    }

    // MARK: - Where nothing can be opened

    @Test func explainsThatThePanelCannotOpenFiles() async throws {
        opener.offer("Editor.app", isDefault: true)
        let confined = EntryActions(opener: opener, isOpeningAvailable: false)

        for name in ["notes.md", "x.command"] {
            let reason = try #require(reason(await confined.activate(try file(name))))
            #expect(reason.contains("拖出") && reason.contains("拷贝"))
            #expect(!reason.contains("右键菜单"))
        }
        #expect(opener.opened.isEmpty)
    }

    @Test func offersOnlyWhatThePanelCanDo() throws {
        opener.offer("Editor.app", isDefault: true)
        let confined = EntryActions(opener: opener, isOpeningAvailable: false)
        func offered(for entry: IndexedEntry) -> [String] {
            titles(confined.menu(for: entry, pasteboard: pasteboard, enterFolder: { _ in }, report: { _ in }))
        }

        let file = try file("notes.md")
        let copies = ["拷贝", "拷贝名称", "拷贝路径"]
        #expect(offered(for: file) == copies)
        #expect(offered(for: try link("link", to: file.url)) == copies)
        #expect(offered(for: try folder("Folder")) == ["进入此文件夹", "-"] + copies)
        #expect(opener.lookups == 0)
    }

    // MARK: - What the system answers

    @Test func passesOnWhyTheSystemDidNotOpen() async throws {
        opener.offer("Editor.app", isDefault: true)
        opener.failure = CocoaError(.fileReadNoPermission)

        let reason = try #require(reason(await actions.open(try file("notes.md"))))

        #expect(reason.contains(CocoaError(.fileReadNoPermission).localizedDescription))
    }

    @Test func revealsTheEntryItself() throws {
        let entry = try file("notes.md")
        let link = try link("link", to: entry.url)

        #expect(actions.reveal(entry) == .done)
        #expect(actions.reveal(link) == .done)
        #expect(opener.revealed.map(\.lastPathComponent) == ["notes.md", "link"])

        opener.canReveal = false
        #expect(reason(actions.reveal(entry)) != nil)

        opener.canReveal = true
        try FileManager.default.removeItem(at: entry.url)
        #expect(reason(actions.reveal(entry))?.contains("不存在") == true)
        #expect(opener.revealed.count == 3)
    }

    // MARK: - Applications

    @Test func listsTheDefaultApplicationFirstThenByName() throws {
        let entry = try file("notes.md")
        opener.offer("Editor 10.app")
        opener.offer("Editor 2.app")
        opener.offer("Zed.app", isDefault: true)

        let applications = actions.applications(for: entry)

        #expect(applications.map(\.name) == ["Zed", "Editor 2", "Editor 10"])
        #expect(applications.map(\.isDefault) == [true, false, false])
    }

    @Test func tellsApplicationsOfTheSameNameApart() throws {
        opener.offer("Editor.app", in: "/Nowhere/One")
        opener.offer("Editor.app", in: "/Nowhere/Two")
        opener.offer("Other.app")

        let names = actions.applications(for: try file("notes.md")).map(\.name)

        #expect(names == ["Editor（/Nowhere/One）", "Editor（/Nowhere/Two）", "Other"])
    }

    @Test func neverLooksUpApplicationsForALink() throws {
        opener.offer("Editor.app", isDefault: true)
        let link = try link("link", to: try file("target.txt").url)

        #expect(actions.applications(for: link).isEmpty)
        #expect(opener.lookups == 0)
    }

    // MARK: - Menu

    @Test func offersWhatAppliesToEachKind() throws {
        opener.offer("Editor.app", isDefault: true)
        opener.offer("Other.app")
        let file = try file("notes.md")

        let copies = ["-", "拷贝", "拷贝名称", "拷贝路径"]
        #expect(titles(menu(for: file)) == ["打开", "打开方式", "在访达中显示"] + copies)
        #expect(titles(menu(for: try folder("Folder"))) == ["进入此文件夹", "打开", "打开方式", "在访达中显示"] + copies)
        #expect(titles(menu(for: try link("link", to: file.url))) == ["在访达中显示"] + copies)

        let choices = try #require(menu(for: file).item(withTitle: "打开方式")?.submenu)
        #expect(titles(choices) == ["Editor（默认）", "-", "Other"])
    }

    @Test func offersNoChoiceWithoutApplications() throws {
        #expect(menu(for: try file("unknown.zzz")).item(withTitle: "打开方式") == nil)
    }

    @Test func runsTheChosenItem() async throws {
        opener.offer("Editor.app", isDefault: true)
        let other = opener.offer("Other.app")
        let entry = try folder("Folder")

        #expect(try await choose("打开", for: entry) == .done)
        #expect(try await choose("Other", in: "打开方式", for: entry) == .done)
        #expect(opener.opened.map(\.application) == [nil, other])

        #expect(try await choose("在访达中显示", for: entry) == .done)
        #expect(opener.revealed.map(\.path) == [entry.url.path])

        #expect(try await choose("拷贝", for: entry) == .done)
        #expect((pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.map(\.path) == [entry.url.path])
        #expect(try await choose("拷贝名称", for: entry) == .done)
        #expect(pasteboard.string(forType: .string) == "Folder")
        #expect(try await choose("拷贝路径", for: entry) == .done)
        #expect(pasteboard.string(forType: .string) == entry.url.path)

        opener.failure = CocoaError(.fileReadNoPermission)
        #expect(reason(try await choose("打开", for: entry)) != nil)
    }

    @Test func entersTheFolderThroughTheCallback() throws {
        let entry = try folder("Folder")
        var entered: [URL] = []
        let menu = actions.menu(
            for: entry,
            pasteboard: pasteboard,
            enterFolder: { entered.append($0.url) },
            report: { _ in Issue.record("Entering a folder has no outcome to report") }
        )

        try perform("进入此文件夹", in: menu)

        #expect(entered == [entry.url])
    }

    // MARK: - Helpers

    /// A folder if the name ends with a slash, and a file otherwise.
    private func item(_ name: String) throws -> IndexedEntry {
        name.hasSuffix("/") ? try folder(String(name.dropLast())) : try file(name)
    }

    private func file(_ name: String) throws -> IndexedEntry {
        let url = root.appendingPathComponent(name)
        try Data(name.utf8).write(to: url)
        return try listed(url)
    }

    private func folder(_ name: String) throws -> IndexedEntry {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return try listed(url)
    }

    private func link(_ name: String, to target: URL) throws -> IndexedEntry {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        return try listed(url)
    }

    private func alias(_ name: String, to target: URL) throws -> IndexedEntry {
        let url = root.appendingPathComponent(name)
        let bookmark = try target.bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(bookmark, to: url)
        return try listed(url)
    }

    private func listed(_ url: URL) throws -> IndexedEntry {
        IndexedEntry(url: url, values: try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]))
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func reason(_ outcome: EntryActionOutcome) -> String? {
        guard case .refused(let reason) = outcome else { return nil }
        return reason
    }

    private func menu(for entry: IndexedEntry) -> NSMenu {
        actions.menu(for: entry, pasteboard: pasteboard, enterFolder: { _ in }, report: { _ in })
    }

    private func titles(_ menu: NSMenu) -> [String] {
        menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
    }

    /// Runs one item of a fresh menu and waits for the outcome it reports.
    private func choose(
        _ title: String,
        in submenu: String? = nil,
        for entry: IndexedEntry
    ) async throws -> EntryActionOutcome {
        try await withCheckedThrowingContinuation { continuation in
            let menu = actions.menu(
                for: entry,
                pasteboard: pasteboard,
                enterFolder: { _ in },
                report: { continuation.resume(returning: $0) }
            )
            do {
                try perform(title, in: submenu.map { try #require(menu.item(withTitle: $0)?.submenu) } ?? menu)
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    /// Sends the item's action to its target, as a click on it does.
    private func perform(_ title: String, in menu: NSMenu) throws {
        let item = try #require(menu.item(withTitle: title))
        let target = try #require(item.target as? NSObject)
        let action: Selector = try #require(item.action)
        target.perform(action)
    }
}

/// Answers like the system and records what it was asked to do.
@MainActor
private final class RecordingOpener: EntryOpener {
    private(set) var opened: [(url: URL, application: URL?)] = []
    private(set) var revealed: [URL] = []
    private(set) var lookups = 0
    var failure: Error?
    var canReveal = true

    private var installed: [URL] = []
    private var preferred: URL?

    @discardableResult
    func offer(_ name: String, in folder: String = "/Nowhere", isDefault: Bool = false) -> URL {
        let url = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(name)
        installed.append(url)
        if isDefault { preferred = url }
        return url
    }

    func applications(toOpen url: URL) -> [URL] {
        lookups += 1
        return installed
    }

    func defaultApplication(toOpen url: URL) -> URL? {
        lookups += 1
        return preferred
    }

    func open(_ url: URL, with application: URL?) async throws {
        if let failure { throw failure }
        opened.append((url, application))
    }

    func reveal(_ url: URL) -> Bool {
        revealed.append(url)
        return canReveal
    }
}
