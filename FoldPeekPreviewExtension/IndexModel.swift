import Foundation
import UniformTypeIdentifiers

/// The figures under the index. The view words them.
struct IndexStatistics: Equatable {
    /// Why the index holds less than the folder does.
    enum Shortfall: Equatable {
        case capped(at: Int)
        case partlyUnreadable
        case outOfBudget(limit: Int)
    }

    /// The own entries of the folder on show and the size of its files, or
    /// while filtering, every match at any loaded depth and the size of those.
    let entries: EntryTally
    let groups: Int
    let deepestLevel: Int
    let shortfall: Shortfall?
}

/// What the index lists: the folder on show, the part of its tree that has been
/// read, and what the filter leaves of it.
///
/// Every directory read and every rule about what a row stands for goes through
/// here. Directories are read away from the main thread; what they held is
/// taken in on it. The model knows no views; whoever draws it sets `onChange`.
@MainActor
final class IndexModel {
    enum Change {
        /// Another folder is on show, or the same one read afresh, so no row
        /// from before is left.
        case folder
        /// The same folder, with other rows or the same rows elsewhere.
        case rows
        /// This folder's children arrived, or it could not be read. Its row is
        /// to be opened if there is something to show.
        case node(FolderNode)
    }

    /// Why there are no rows at all.
    enum Vacancy: Equatable {
        /// Nothing in the folder but, unless `showsHiddenFiles`, hidden files.
        case emptyFolder
        case unreadable(reason: String)
        case noMatches
    }

    typealias Scan = @Sendable (URL, DirectoryScanner.Options) -> DirectorySnapshot

    /// A folder being read, and whether the reader asked to open it. Reading
    /// every folder at once goes through many nobody is waiting for.
    private struct Load {
        let task: Task<Void, Never>
        var isRequested: Bool
    }

    /// How many folders are read at a time when all of them are. Most of a read
    /// is spent waiting for the system.
    private static let readsAtOnce = 4

    var onChange: ((Change) -> Void)?

    private let preferences: Preferences
    private let scan: Scan

    /// The place on show, and the one last asked for. They differ while a
    /// folder is being read.
    private var place: FolderPlace?
    private var requestedPlace: FolderPlace?
    private var opening: Task<Void, Never>?

    private var tree = FolderTree(
        DirectorySnapshot(items: [], wasTruncated: false, errorMessage: nil),
        filter: ""
    )
    private var loads: [FolderNode: Load] = [:]
    private var rereading: Task<Void, Never>?

    /// Without `preferences` the reader's own are used. `scan` is replaced in
    /// tests only.
    init(preferences: Preferences? = nil, scan: @escaping Scan = DirectoryScanner.scan) {
        let preferences = preferences ?? .standard
        self.preferences = preferences
        self.scan = scan
        order = preferences.order
        showsHiddenFiles = preferences.showsHiddenFiles
    }

    // MARK: - Settings

    /// How every listing is ordered. What is loaded is rearranged at once;
    /// listings that were cut short are read again and follow.
    var order: IndexOrder {
        didSet {
            guard order != oldValue else { return }
            preferences.order = order
            let partial = tree.sort(by: order)
            onChange?(.rows)
            reread(partial)
        }
    }

    /// Whether files the system hides are listed. Changing it reads the folder
    /// on show again and keeps the filter.
    var showsHiddenFiles: Bool {
        didSet {
            guard showsHiddenFiles != oldValue else { return }
            preferences.showsHiddenFiles = showsHiddenFiles
            guard let requestedPlace else { return }
            go(to: requestedPlace, keepsFilter: requestedPlace == place)
        }
    }

    private var options: DirectoryScanner.Options {
        DirectoryScanner.Options(order: order, includesHiddenFiles: showsHiddenFiles)
    }

    // MARK: - The folder on show

    /// Puts `folder` on show as the one to stay within, with a fresh history,
    /// budget and filter. If another folder is asked for in the meantime, this
    /// one is dropped.
    func open(_ folder: URL) async {
        await go(to: FolderPlace(base: folder)).value
    }

    /// The folder on show; nil until the first one has been read.
    var rootURL: URL? { place?.folder }

    /// The groups with at least one row left, in display order.
    var visibleGroups: [IndexGroup] { tree.visibleGroups }

    /// Nil as well while no folder has been read yet.
    var vacancy: Vacancy? {
        guard place != nil, tree.visibleGroups.isEmpty else { return nil }
        guard tree.isEmpty else { return .noMatches }
        return tree.errorMessage.map { .unreadable(reason: $0) } ?? .emptyFolder
    }

    // MARK: - Moving inside the previewed folder

    /// The folder Quick Look asked to preview. Navigation never leaves it.
    var baseURL: URL? { place?.base }

    /// The folders from `baseURL` down to `rootURL`, both included.
    var trail: [URL] { place?.trail ?? [] }

    // These answer for the place last asked for, so that pressing Back twice in
    // a row goes back two folders even while the first is still being read.

    var canGoBack: Bool { requestedPlace?.canStep(by: -1) ?? false }
    var canGoForward: Bool { requestedPlace?.canStep(by: 1) ?? false }
    var canGoUp: Bool { requestedPlace?.path.isEmpty == false }

    /// Puts a listed folder on show. Links and files stay where they are.
    func enter(_ node: FolderNode) {
        guard node.item.isDirectory, let path = tree.path(to: node) else { return }
        visit { $0.path + path }
    }

    /// Puts a folder of `trail` on show.
    func show(_ url: URL) {
        guard let level = trail.firstIndex(of: url) else { return }
        visit { Array($0.path.prefix(level)) }
    }

    func goUp() {
        guard canGoUp, var next = requestedPlace else { return }
        next.visit(next.path.dropLast())
        go(to: next)
    }

    func goBack() { step(by: -1) }

    func goForward() { step(by: 1) }

    private func step(by offset: Int) {
        guard var next = requestedPlace, next.canStep(by: offset) else { return }
        next.step(by: offset)
        go(to: next)
    }

    /// Goes on from the place on show, which is what the reader acted on. While
    /// Quick Look is bringing in another folder, that one is waited for.
    private func visit(_ path: (FolderPlace) -> [String]) {
        guard var next = place, next.base == requestedPlace?.base else { return }
        next.visit(path(next))
        guard next != requestedPlace else { return }
        go(to: next)
    }

    /// Reads the folder at `next` and puts it on show with a fresh budget. The
    /// folder asked for before it is dropped if it has not arrived yet.
    @discardableResult
    private func go(to next: FolderPlace, keepsFilter: Bool = false) -> Task<Void, Never> {
        opening?.cancel()
        requestedPlace = next
        let task = Task {
            let snapshot = await read(next.folder)
            guard !Task.isCancelled else { return }
            opening = nil
            rereading?.cancel()
            place = next
            tree = FolderTree(snapshot, filter: keepsFilter ? tree.filterText : "")
            onChange?(.folder)
        }
        opening = task
        return task
    }

    // MARK: - Reading

    /// Lists `folder` away from the main thread, in the order and with the
    /// files that are wanted once it is done: if that changed on the way, it is
    /// listed again, unless the task around it has been cancelled.
    ///
    /// Reading blocks, on a slow volume for long, so it runs on a dispatch
    /// queue and not on one of the few threads all Swift tasks share.
    private func read(_ folder: URL) async -> DirectorySnapshot {
        while true {
            let options = options
            let snapshot = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async { [scan] in
                    // Such a queue does not say when it frees what one read
                    // leaves behind, and there may be thousands in a row.
                    continuation.resume(returning: autoreleasepool { scan(folder, options) })
                }
            }
            if options == self.options || Task.isCancelled { return snapshot }
        }
    }

    /// Reads the listings that fell short again, in the order now set, and
    /// swaps them in together: views count on the rows staying as they are
    /// until they hear of a change.
    private func reread(_ folders: [FolderNode]) {
        let previous = rereading
        previous?.cancel()
        guard let place, tree.isCapped || !folders.isEmpty else { return }

        let tree = tree
        rereading = Task {
            // One read of a folder at a time.
            await previous?.value
            let own = tree.isCapped && !Task.isCancelled ? await read(place.folder) : nil
            var inner: [(node: FolderNode, snapshot: DirectorySnapshot)] = []
            for node in folders where !Task.isCancelled {
                inner.append((node, await read(node.item.url)))
            }
            guard !Task.isCancelled else { return }
            tree.replaceListings(own: own, inner: inner)
            onChange?(.rows)
        }
    }

    // MARK: - Folders in the list

    func listing(of node: FolderNode) -> FolderNode.Listing {
        node.listing(budget: tree.budget)
    }

    /// Before loading, any eligible directory can be opened; afterwards the
    /// real child count decides, so an empty folder stops offering to.
    func isExpandable(_ node: FolderNode) -> Bool {
        node.isLoaded ? !node.visibleChildren.isEmpty : node.isExpandable
    }

    /// Out of budget, an unread folder stays shut and the pane says why, rather
    /// than opening onto nothing.
    func mayExpand(_ node: FolderNode) -> Bool {
        if case .beyondBudget = listing(of: node) { return false }
        return true
    }

    func isLoadingChildren(of node: FolderNode) -> Bool {
        loads[node] != nil
    }

    /// Starts reading one level of children and returns at once; `.node` tells
    /// when they are there. A folder that has been read, is being read, or may
    /// not be opened is left alone.
    func requestChildren(of node: FolderNode) {
        guard mayLoad(node), tree.path(to: node) != nil else { return }
        if loads[node] == nil { load(node) }
        loads[node]?.isRequested = true
    }

    /// Reads every folder in the list, the upper levels first, until the depth
    /// cap or the budget ends it, and then announces the rows once. Folders
    /// whose contents are in the cloud are passed over: looking into one
    /// downloads its listing. Stops without a word when another folder is asked
    /// for or the task around it is cancelled.
    func loadAllChildren() async {
        while let opening { await opening.value }

        let tree = tree
        var level = tree.topNodes
        while !level.isEmpty {
            let folders = level.filter { !$0.item.isCloudPlaceholder }
            for start in stride(from: 0, to: folders.count, by: Self.readsAtOnce) {
                let next = folders.dropFirst(start).prefix(Self.readsAtOnce).filter(mayLoad)
                let reads = next.map { loads[$0]?.task ?? load($0) }
                for read in reads { await read.value }
                guard self.tree === tree, opening == nil, !Task.isCancelled else { return }
            }
            level = level.flatMap { $0.children ?? [] }
        }

        // What was read may answer the filter in folders that it had hidden.
        tree.applyFilter()
        onChange?(.rows)
    }

    private func mayLoad(_ node: FolderNode) -> Bool {
        !node.isLoaded && node.isExpandable && !tree.budget.isExhausted
    }

    @discardableResult
    private func load(_ node: FolderNode) -> Task<Void, Never> {
        let filterText = filterText
        let task = Task {
            let snapshot = await read(node.item.url)
            let load = loads.removeValue(forKey: node)
            // The row may be gone: another folder is on show, or the listing it
            // was in has been read again.
            guard let load, tree.path(to: node) != nil else { return }

            tree.adopt(snapshot, for: node)
            guard load.isRequested else { return }
            if tree.filterText != filterText {
                // The filter of now may have hidden the folder for want of what
                // has just been found in it.
                tree.applyFilter()
                onChange?(.rows)
            }
            onChange?(.node(node))
        }
        loads[node] = Load(task: task, isRequested: false)
        return task
    }

    // MARK: - Filtering

    var filterText: String { tree.filterText }

    /// Narrows the rows to entries whose name contains `text`, among those
    /// already read.
    func setFilter(_ text: String) {
        tree.setFilter(text)
        onChange?(.rows)
    }

    // MARK: - First selection

    /// What to select when the folder on show opens: its read-me if there is
    /// one, or else the first file with contents FoldPeek itself can show. Nil
    /// when there is neither.
    var preferredInitialNode: FolderNode? {
        let files = visibleGroups.flatMap(\.visibleNodes).filter { Self.canShow($0.item) }
        // Of README.md and README.zh-TW.md, the one without a language in its
        // name is the main one.
        let readMe = files
            .filter { Self.isReadMe($0.item) }
            .min { $0.item.name.count < $1.item.name.count }
        return readMe ?? files.first
    }

    private static func isReadMe(_ entry: IndexedEntry) -> Bool {
        let category = FileCategory.of(entry)
        return (category == .text || category == .document) && entry.name.lowercased().hasPrefix("readme")
    }

    /// Whether FoldPeek has its own way to show the file, going by its name as
    /// `FilePreviewLoader` goes by its type. Formats left to the system's
    /// thumbnails often come out with no picture, which makes a poor start.
    private static func canShow(_ entry: IndexedEntry) -> Bool {
        guard !entry.isCloudPlaceholder, entry.size != 0 else { return false }
        switch FileCategory.of(entry) {
        case .image, .code, .text:
            return true
        case .document, .spreadsheet, .presentation, .data:
            if let format = FileFormat.of(fileName: entry.name),
               format.documentType != nil || format.embedsPreview || format.language != nil {
                return true
            }
            guard let type = UTType(filenameExtension: entry.url.pathExtension) else { return false }
            return type.conforms(to: .pdf) || type.conforms(to: .text)
        case .folder, .symbolicLink, .video, .audio, .archive, .other:
            return false
        }
    }

    // MARK: - Footer

    var statistics: IndexStatistics {
        IndexStatistics(
            entries: tree.filterText.isEmpty ? tree.ownEntries : tree.matches,
            groups: tree.visibleGroups.count,
            deepestLevel: tree.deepestLevel,
            shortfall: shortfall
        )
    }

    private var shortfall: IndexStatistics.Shortfall? {
        if tree.budget.isExhausted { return .outOfBudget(limit: FolderTreeBudget.maximumTotalItems) }
        if tree.isCapped { return .capped(at: DirectoryScanner.maximumItemCount) }
        if tree.errorMessage != nil, !tree.isEmpty { return .partlyUnreadable }
        return nil
    }
}

/// Where the reader is inside the previewed folder, and how they got there.
///
/// Folders are kept as the names that lead to them from `base`, so a place
/// outside it cannot be written down.
private struct FolderPlace: Equatable {
    let base: URL
    private var visited: [[String]] = [[]]
    private var position = 0

    init(base: URL) {
        self.base = base
    }

    /// The names from `base` to the folder; empty at `base` itself.
    var path: [String] { visited[position] }

    var folder: URL { trail.last ?? base }

    var trail: [URL] {
        path.reduce(into: [base]) { trail, name in
            trail.append((trail.last ?? base).appendingPathComponent(name, isDirectory: true))
        }
    }

    /// Moves on to another folder. What had been gone back from is forgotten.
    mutating func visit(_ path: [String]) {
        guard path != self.path else { return }
        visited.removeSubrange((position + 1)...)
        visited.append(path)
        position += 1
    }

    func canStep(by offset: Int) -> Bool {
        visited.indices.contains(position + offset)
    }

    mutating func step(by offset: Int) {
        position += offset
    }
}
