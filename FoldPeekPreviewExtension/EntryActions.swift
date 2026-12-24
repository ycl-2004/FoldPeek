import AppKit
import UniformTypeIdentifiers

/// What came of an action on an entry.
enum EntryActionOutcome: Equatable, Sendable {
    case done
    /// Nothing happened. `reason` is written for the reader and meant to be shown.
    case refused(reason: String)
}

/// An application that can open an entry.
struct EntryApplication: Equatable, Sendable {
    let url: URL
    /// Told apart by folder when two candidates share a name.
    let name: String
    let isDefault: Bool
}

/// The one place an entry leaves the panel for another application.
///
/// Launching is a system service that Quick Look's sandbox may withhold, so it
/// sits behind a protocol: the rules in `EntryActions` stay the same whichever
/// way the request travels, and tests never launch anything.
@MainActor
protocol EntryOpener {
    /// Every application that can open the item, in the system's order.
    func applications(toOpen url: URL) -> [URL]
    func defaultApplication(toOpen url: URL) -> URL?
    /// Uses the default application when none is given. Throws when the
    /// system does not carry the request out.
    func open(_ url: URL, with application: URL?) async throws
    /// Selects the item itself in Finder, and reports whether that happened.
    func reveal(_ url: URL) -> Bool
}

/// Hands entries over through the system's workspace services.
struct WorkspaceEntryOpener: EntryOpener {
    func applications(toOpen url: URL) -> [URL] {
        NSWorkspace.shared.urlsForApplications(toOpen: url)
    }

    func defaultApplication(toOpen url: URL) -> URL? {
        NSWorkspace.shared.urlForApplication(toOpen: url)
    }

    func open(_ url: URL, with application: URL?) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        // The panel states the reason itself. A system alert would say it a
        // second time and hold the result back until it is dismissed.
        configuration.promptsUserIfNeeded = false
        if let application {
            _ = try await NSWorkspace.shared.open(
                [url],
                withApplicationAt: application,
                configuration: configuration
            )
        } else {
            _ = try await NSWorkspace.shared.open(url, configuration: configuration)
        }
    }

    func reveal(_ url: URL) -> Bool {
        // Unlike `activateFileViewerSelecting`, this one says whether it worked.
        NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: "")
    }
}

/// Everything a reader can do with an entry of the index: copy it, drag it
/// out, open it elsewhere, or show it in Finder.
///
/// Nothing here changes the entry on disk, and a symbolic link or an alias is
/// only ever handled as itself, never as what it points at.
@MainActor
struct EntryActions {
    /// Dropping an entry somewhere copies it. Offering a move would let a drag
    /// out of a preview take the file away from its folder.
    static let dragOperationMask: NSDragOperation = .copy

    private static let missingReason = "此条目已不存在，或无法访问。"

    private let opener: EntryOpener
    /// Whether the panel can hand entries to other applications at all. That is
    /// up to Quick Look's sandbox. Where it does not let them out, the menu
    /// leaves out what could only fail, and activation says so.
    private let isOpeningAvailable: Bool

    init(opener: EntryOpener, isOpeningAvailable: Bool = true) {
        self.opener = opener
        self.isOpeningAvailable = isOpeningAvailable
    }

    // MARK: - What an entry is now

    /// What stands at an entry's place at the moment of an action. The listing
    /// is a snapshot: since then a file may have gone, or been replaced by a
    /// link.
    private enum CurrentItem {
        /// A symbolic link or a Finder alias. The system resolves both, and
        /// what they point at may lie anywhere.
        case link
        /// A file or a folder, with its type if the system has one for it.
        case openable(UTType?)
        /// A pipe, a socket, or a device.
        case special

        var isLink: Bool {
            if case .link = self { return true }
            return false
        }

        /// Nil when nothing is there, or it cannot be reached.
        init?(of entry: IndexedEntry) {
            var url = entry.url
            url.removeAllCachedResourceValues()
            let keys: Set<URLResourceKey> = [.fileResourceTypeKey, .isAliasFileKey, .contentTypeKey]
            guard let values = try? url.resourceValues(forKeys: keys), let kind = values.fileResourceType else {
                return nil
            }
            // The system answers yes for a symbolic link as well.
            if values.isAliasFile == true {
                self = .link
            } else if kind == .regular || kind == .directory {
                self = .openable(values.contentType)
            } else {
                self = .special
            }
        }
    }

    // MARK: - Copy and drag

    /// The entry as a file, for a drag or a pasteboard. Finder copies whatever
    /// this names; for a link that is the link, not its target.
    static func pasteboardWriter(for entry: IndexedEntry) -> NSPasteboardWriting {
        entry.url as NSURL
    }

    /// Puts the files themselves on the pasteboard, so pasting in Finder copies
    /// them. All of them have to be there still: a name that leads nowhere is
    /// not worth what the reader copied before.
    func copyFiles(_ entries: [IndexedEntry], to pasteboard: NSPasteboard = .general) -> EntryActionOutcome {
        guard entries.allSatisfy({ CurrentItem(of: $0) != nil }) else {
            return .refused(reason: Self.missingReason)
        }
        return write(entries.map(Self.pasteboardWriter), to: pasteboard)
    }

    /// Copies the file names as text, one per line.
    func copyNames(_ entries: [IndexedEntry], to pasteboard: NSPasteboard = .general) -> EntryActionOutcome {
        write(lines: entries.map(\.name), to: pasteboard)
    }

    /// Copies the POSIX paths as text, one per line.
    func copyPaths(_ entries: [IndexedEntry], to pasteboard: NSPasteboard = .general) -> EntryActionOutcome {
        write(lines: entries.map(\.url.path), to: pasteboard)
    }

    private func write(lines: [String], to pasteboard: NSPasteboard) -> EntryActionOutcome {
        write(lines.isEmpty ? [] : [lines.joined(separator: "\n") as NSString], to: pasteboard)
    }

    private func write(_ objects: [NSPasteboardWriting], to pasteboard: NSPasteboard) -> EntryActionOutcome {
        // Copying nothing must not cost the reader what they copied before.
        guard !objects.isEmpty else { return .refused(reason: "没有可拷贝的条目。") }
        pasteboard.clearContents()
        return pasteboard.writeObjects(objects) ? .done : .refused(reason: "无法写入剪贴板。")
    }

    // MARK: - Other applications

    /// The applications offered for an entry: the default one first, the rest
    /// by name. A link gets none, because the lookup would resolve its target.
    func applications(for entry: IndexedEntry) -> [EntryApplication] {
        guard case .openable? = CurrentItem(of: entry) else { return [] }

        let preferred = opener.defaultApplication(toOpen: entry.url)
        let candidates = opener.applications(toOpen: entry.url).map { url in
            (url: url, name: Self.displayName(ofApplication: url))
        }
        let sharing = Dictionary(grouping: candidates, by: \.name).mapValues(\.count)

        return candidates.map { url, name in
            let folder = url.deletingLastPathComponent().path
            return EntryApplication(
                url: url,
                name: sharing[name, default: 0] > 1 ? "\(name)（\(folder)）" : name,
                isDefault: url == preferred
            )
        }.sorted { left, right in
            if left.isDefault != right.isDefault { return left.isDefault }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }

    /// Opens an entry in the given application, or in its default one. This is
    /// for a reader who has asked for just that, so like Finder it opens
    /// whatever it is given, programs included.
    func open(_ entry: IndexedEntry, with application: URL? = nil) async -> EntryActionOutcome {
        switch CurrentItem(of: entry) {
        case .openable?:
            break
        case .link?:
            return .refused(reason: "不跟随符号链接和替身，因此不会打开它。")
        case .special?:
            return .refused(reason: "只有文件和文件夹可以打开。")
        case nil:
            return .refused(reason: Self.missingReason)
        }

        if application == nil, opener.defaultApplication(toOpen: entry.url) == nil {
            return .refused(reason: "没有可以打开此条目的应用程序。")
        }

        do {
            try await opener.open(entry.url, with: application)
            return .done
        } catch {
            PreviewLog.failure("open", error)
            return .refused(reason: "系统未能打开此条目，可以改为拷贝或拖出。\n\(error.localizedDescription)")
        }
    }

    /// Opens an entry that was double-clicked or had Return pressed on it, if
    /// it is a document.
    func activate(_ entry: IndexedEntry) async -> EntryActionOutcome {
        guard isOpeningAvailable else {
            return .refused(reason: "预览面板无法打开文件，可以把它拖出，或拷贝它的路径。")
        }
        if case let .openable(type)? = CurrentItem(of: entry), !Self.isDocument(entry, of: type) {
            return .refused(reason: "双击和回车只打开文档，而此条目可能会运行程序。\n仍要打开，请用右键菜单中的“打开”。")
        }
        return await open(entry)
    }

    /// Whether activating an entry may open it.
    ///
    /// Looking through a folder promises to be safe, and a double-click is an
    /// easy slip, so activation must not start anything. A list of what might
    /// would never be complete: scripts, installers, disk images, profiles, and
    /// links to servers have no type in common. So this names what is known to
    /// be a document and leaves the rest, the unknown included, to the menu.
    ///
    /// The executable bit is not asked about. The system already takes a file
    /// for a program by that bit if it has no extension to go by, and ignores
    /// the bit if it has.
    private static func isDocument(_ entry: IndexedEntry, of type: UTType?) -> Bool {
        guard let type, !namesItsApplication(entry) else { return false }
        // First, because scripts are plain text as well, and Office files with
        // macros are documents.
        if programTypes.contains(where: type.conforms) { return false }
        if documentTypes.contains(where: type.conforms) { return true }

        // The rest of the data and markup goes by name. The system has no type
        // for some of it, and XML and property lists share theirs with
        // configuration profiles and Java launchers.
        //
        // The name counts only where the system says nothing more exact than
        // that. A type code, which an archive can bring along, makes a file
        // called README an alias or an internet location, and the system then
        // opens what it points at.
        guard type.isDynamic || type == .data || type.conforms(to: .text) || type.conforms(to: .propertyList),
              let format = FileFormat.of(fileName: entry.name)
        else { return false }
        return format.category == .text || format.category == .data
            || format.language.map(markupLanguages.contains) ?? false
    }

    private static let programTypes: [UTType] = [.executable, .script]

    /// A web page is among them: the browser confines it as it does any site.
    private static let documentTypes: [UTType] = [
        .folder, .plainText, .rtf, .pdf, .html, .json, .yaml,
        .image, .audiovisualContent, .spreadsheet, .presentation, .compositeContent
    ]

    private static let markupLanguages: Set<CodeLanguage> = [.html, .vue, .css, .scss]

    /// Whether the file itself says which application opens it, as Finder has
    /// it do when the reader changes that for one file. An archive can bring
    /// the same mark along, and turn a text file into one that Terminal runs.
    private static func namesItsApplication(_ entry: IndexedEntry) -> Bool {
        entry.url.withUnsafeFileSystemRepresentation { path in
            path.map { getxattr($0, "com.apple.LaunchServices.OpenWith", nil, 0, 0, XATTR_NOFOLLOW) >= 0 } ?? false
        }
    }

    /// Shows an entry in its Finder window. A link is shown as the link.
    func reveal(_ entry: IndexedEntry) -> EntryActionOutcome {
        guard CurrentItem(of: entry) != nil else {
            return .refused(reason: Self.missingReason)
        }
        guard opener.reveal(entry.url) else {
            PreviewLog.stage("reveal", outcome: "refused")
            return .refused(reason: "未能在访达中显示此条目，可以改为拷贝路径。")
        }
        return .done
    }

    /// Finder's name for an application, without the extension it shows when
    /// the reader has asked to see every extension.
    private static func displayName(ofApplication url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path) as NSString
        return name.pathExtension == "app" ? name.deletingPathExtension : name as String
    }

    // MARK: - Context menu

    /// The menu for one entry, holding only what applies to its kind and what
    /// the panel is able to do.
    ///
    /// - Parameters:
    ///   - pasteboard: Where the copy items write.
    ///   - enterFolder: Called when the reader asks to go into a folder.
    ///   - report: Called on the main actor with the outcome of every other
    ///     item, once it is known.
    func menu(
        for entry: IndexedEntry,
        pasteboard: NSPasteboard = .general,
        enterFolder: @escaping (IndexedEntry) -> Void,
        report: @escaping (EntryActionOutcome) -> Void
    ) -> NSMenu {
        let menu = NSMenu()

        if entry.isDirectory {
            menu.addItem(EntryMenuItem(title: "进入此文件夹") { enterFolder(entry) })
        }
        if isOpeningAvailable {
            addOpeningItems(to: menu, for: entry, report: report)
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }

        menu.addItem(EntryMenuItem(title: "拷贝") { report(copyFiles([entry], to: pasteboard)) })
        menu.addItem(EntryMenuItem(title: "拷贝名称") { report(copyNames([entry], to: pasteboard)) })
        menu.addItem(EntryMenuItem(title: "拷贝路径") { report(copyPaths([entry], to: pasteboard)) })
        return menu
    }

    /// The items that hand the entry to another application. A link is only
    /// ever revealed, as the link.
    private func addOpeningItems(
        to menu: NSMenu,
        for entry: IndexedEntry,
        report: @escaping (EntryActionOutcome) -> Void
    ) {
        if CurrentItem(of: entry)?.isLink != true {
            menu.addItem(EntryMenuItem(title: "打开") {
                Task { report(await open(entry)) }
            })
            if let choices = applicationMenu(for: entry, report: report) {
                let item = NSMenuItem(title: "打开方式", action: nil, keyEquivalent: "")
                item.submenu = choices
                menu.addItem(item)
            }
        }
        menu.addItem(EntryMenuItem(title: "在访达中显示") { report(reveal(entry)) })
    }

    /// The candidates by name only: Quick Look's sandbox cannot reach the icon
    /// service, which leaves every application with the same generic picture.
    private func applicationMenu(
        for entry: IndexedEntry,
        report: @escaping (EntryActionOutcome) -> Void
    ) -> NSMenu? {
        let applications = applications(for: entry)
        guard !applications.isEmpty else { return nil }

        let menu = NSMenu()
        for application in applications {
            let title = application.isDefault ? "\(application.name)（默认）" : application.name
            menu.addItem(EntryMenuItem(title: title) {
                Task { report(await open(entry, with: application.url)) }
            })
            if application.isDefault, applications.count > 1 {
                menu.addItem(.separator())
            }
        }
        return menu
    }
}

/// A menu item that carries its own action, so the menu needs no target that
/// outlives it.
private final class EntryMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(runHandler), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("Entry menus are built in code")
    }

    @objc private func runHandler() {
        handler()
    }
}
