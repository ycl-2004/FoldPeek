import Foundation

/// A shared ceiling on how much of a tree one preview may materialize.
///
/// Each folder put on show gets its own budget, and the tree of the one before
/// it is let go. Without it, a deep or wide hierarchy could be expanded until
/// the extension exhausts memory.
final class FolderTreeBudget {
    static let maximumTotalItems = 20_000

    private(set) var remaining: Int

    init(limit: Int = FolderTreeBudget.maximumTotalItems) {
        remaining = limit
    }

    var isExhausted: Bool { remaining <= 0 }

    func consume(_ count: Int) {
        remaining = max(0, remaining - count)
    }
}

/// Folders and files, counted apart, and what the files add up to.
struct EntryTally: Equatable {
    private(set) var folders = 0
    private(set) var files = 0
    /// The sizes of the counted files. Folders are not looked into.
    private(set) var byteCount: Int64 = 0

    mutating func add(_ entry: IndexedEntry) {
        if entry.isDirectory {
            folders += 1
        } else {
            files += 1
            // A sparse file may claim any size, so a few can exceed the type.
            let sum = byteCount.addingReportingOverflow(entry.size ?? 0)
            byteCount = sum.overflow ? .max : sum.partialValue
        }
    }
}

/// The folder on show and as much of its tree as has been read.
///
/// It arranges what it is given and never reads the disk; `IndexModel` does
/// that. Everything that describes one folder on show lives here, so opening
/// another starts from nothing by making a new tree.
final class FolderTree {
    /// The groups with at least one row left, in display order.
    private(set) var visibleGroups: [IndexGroup] = []
    private(set) var filterText: String
    private(set) var budget = FolderTreeBudget()
    /// The entries whose name answers the filter, at any depth that was read.
    private(set) var matches = EntryTally()
    /// The entries of the folder on show itself.
    private(set) var ownEntries = EntryTally()
    private(set) var deepestLevel = 0
    /// True when the folder on show holds entries that were not listed.
    private(set) var isCapped = false
    private(set) var errorMessage: String?

    private var groups: [IndexGroup] = []

    init(_ snapshot: DirectorySnapshot, filter: String) {
        filterText = filter
        list(snapshot)
        recount()
        applyFilter()
    }

    /// True when the folder on show lists nothing, whatever the filter.
    var isEmpty: Bool { groups.isEmpty }

    /// Every entry of the folder on show, filtered out or not.
    var topNodes: [FolderNode] { groups.flatMap(\.nodes) }

    /// The names that lead from the folder on show to `node`, or nil when the
    /// node is not part of this tree.
    func path(to node: FolderNode) -> [String]? {
        let path = node.item.url.pathComponents.suffix(node.depth + 1)
        var siblings = topNodes
        for name in path.dropLast() {
            siblings = siblings.first { $0.item.name == name }?.children ?? []
        }
        return siblings.contains { $0 === node } ? Array(path) : nil
    }

    // MARK: - Taking in what was read

    /// Puts the contents of a folder under its node, as far as the budget goes.
    /// With none left the folder stays unread rather than looking empty.
    func adopt(_ snapshot: DirectorySnapshot, for node: FolderNode) {
        guard !node.isLoaded, !budget.isExhausted else { return }

        node.adopt(snapshot, limit: budget.remaining)
        guard let children = node.children, !children.isEmpty else { return }
        budget.consume(children.count)
        deepestLevel = max(deepestLevel, node.depth + 1)
        node.filterChildren(filterText, matches: &matches)
    }

    /// Replaces listings that fell short with ones read in another order. An
    /// entry listed before and after keeps its node, and with it whatever was
    /// read beneath it; a view that knows rows by object keeps them open.
    ///
    /// - Parameters:
    ///   - own: The folder on show, if its own listing is one of them.
    ///   - inner: Folders further down, with what each now lists.
    func replaceListings(own: DirectorySnapshot?, inner: [(node: FolderNode, snapshot: DirectorySnapshot)]) {
        if let own {
            list(own)
            recount()
        }
        for (node, snapshot) in inner where path(to: node) != nil {
            // What it listed before makes room for what it lists now.
            node.adopt(snapshot, limit: budget.remaining + (node.children?.count ?? 0))
            recount()
        }
        applyFilter()
    }

    private func list(_ snapshot: DirectorySnapshot) {
        let nodes = FolderNode.nodes(for: snapshot.items, depth: 0, reusing: topNodes)
        groups = IndexGroup.group(nodes, reusing: groups)
        ownEntries = snapshot.items.reduce(into: EntryTally()) { $0.add($1) }
        isCapped = snapshot.wasTruncated
        errorMessage = snapshot.errorMessage
    }

    /// Works out the budget and the depth from the tree as it stands. A folder
    /// that dropped out of its listing took what was read beneath it along.
    private func recount() {
        budget = FolderTreeBudget()
        deepestLevel = 0
        measure(topNodes, level: 0)
    }

    private func measure(_ nodes: [FolderNode], level: Int) {
        guard !nodes.isEmpty else { return }
        budget.consume(nodes.count)
        deepestLevel = max(deepestLevel, level)
        nodes.forEach { measure($0.children ?? [], level: level + 1) }
    }

    // MARK: - Arranging

    /// Puts every listing in order. Listings that fell short hold the start of
    /// their folder in the order they were read in, and are returned so that
    /// they can be read again.
    func sort(by order: IndexOrder) -> [FolderNode] {
        var partial: [FolderNode] = []
        groups.forEach { $0.sort(by: order, partial: &partial) }
        applyFilter()
        return partial
    }

    /// With no entries there is nothing to narrow.
    func setFilter(_ text: String) {
        guard !groups.isEmpty else { return }
        filterText = text
        applyFilter()
    }

    /// Works out the visible rows and the matches from everything read so far.
    func applyFilter() {
        matches = EntryTally()
        visibleGroups = groups.filter { $0.applyFilter(filterText, matches: &matches) }
    }
}

/// One heading in the index, holding the root-level rows of a single category.
///
/// Grouping applies to the previewed folder's own contents only. Expanding a
/// folder still lists its children in one plain run, so a deep tree never
/// stacks headings inside headings.
///
/// Rows are `NSObject`s because the outline view hashes and compares them on
/// every reload. For a plain Swift class each of those looks up conformances at
/// run time, which over 20,000 rows takes longer than all the rest.
final class IndexGroup: NSObject {
    let category: FileCategory
    private(set) var nodes: [FolderNode] = []
    /// Nodes surviving the current filter — what the outline view shows.
    private(set) var visibleNodes: [FolderNode] = []

    private init(category: FileCategory) {
        self.category = category
    }

    /// Partitions already-sorted rows into headed groups, dropping the empties.
    /// The scanner's order is preserved inside each group. A category that
    /// `existing` has a heading for keeps it. The visible rows are stale until
    /// the filter is applied.
    static func group(_ nodes: [FolderNode], reusing existing: [IndexGroup]) -> [IndexGroup] {
        var buckets: [FileCategory: [FolderNode]] = [:]
        for node in nodes {
            buckets[FileCategory.of(node.item), default: []].append(node)
        }
        return FileCategory.allCases.compactMap { category in
            guard let members = buckets[category] else { return nil }
            let group = existing.first { $0.category == category } ?? IndexGroup(category: category)
            group.nodes = members
            return group
        }
    }

    /// Puts the group and everything beneath it in order, and adds the folders
    /// whose listing fell short to `partial`. The visible rows are stale until
    /// the filter is applied again.
    func sort(by order: IndexOrder, partial: inout [FolderNode]) {
        nodes.sort { order.places($0.item, before: $1.item) }
        nodes.forEach { $0.sortChildren(by: order, partial: &partial) }
    }

    /// Narrows the group to the query, adds every match to `matches`, and
    /// reports whether anything survived.
    func applyFilter(_ query: String, matches: inout EntryTally) -> Bool {
        visibleNodes = nodes.filter {
            $0.applyFilter(query, insideMatch: query.isEmpty, matches: &matches)
        }
        return !visibleNodes.isEmpty
    }
}

/// One row in the index; children are loaded only when expanded. An `NSObject`
/// for the same reason `IndexGroup` is.
final class FolderNode: NSObject {
    /// How many levels below the previewed folder may be opened.
    static let maximumDepth = 8

    private(set) var item: IndexedEntry
    let depth: Int

    private(set) var children: [FolderNode]?
    /// Children after the current filter — what the outline view actually shows.
    private(set) var visibleChildren: [FolderNode] = []
    /// True when the folder holds entries that were not listed.
    private var wasTruncated = false
    private var loadErrorMessage: String?
    /// True while nothing beneath this node is filtered out: no query is set,
    /// or the name of this folder or of one around it answers the query.
    private var showsEveryChild = true

    init(item: IndexedEntry, depth: Int) {
        self.item = item
        self.depth = depth
    }

    /// Rows for `items`, in the same order. An entry that `existing` already
    /// has a row for keeps that row and takes on its new attributes.
    static func nodes(
        for items: some Sequence<IndexedEntry>,
        depth: Int,
        reusing existing: [FolderNode]
    ) -> [FolderNode] {
        let known = Dictionary(existing.map { ($0.item.name, $0) }, uniquingKeysWith: { first, _ in first })
        return items.map { item in
            guard let node = known[item.name], node.item.isDirectory == item.isDirectory else {
                return FolderNode(item: item, depth: depth)
            }
            node.item = item
            return node
        }
    }

    /// Directories can be opened, but never symbolic links and never past the depth cap.
    var isExpandable: Bool {
        item.isDirectory && !item.isSymbolicLink && depth < Self.maximumDepth
    }

    var isLoaded: Bool { children != nil }

    /// How much is known about a folder's contents. The row and the pane both
    /// describe it, so the rules that decide it live here.
    enum Listing {
        case unread
        case beyondDepthCap
        /// Not opened, and the panel has no budget left to open it.
        case beyondBudget
        case unreadable(reason: String)
        /// `isPartial` when the folder holds more than was listed, in which
        /// case `count` is not its total.
        case listed(count: Int, isPartial: Bool)
    }

    func listing(budget: FolderTreeBudget) -> Listing {
        guard let children else {
            if !isExpandable { return .beyondDepthCap }
            return budget.isExhausted ? .beyondBudget : .unread
        }
        if children.isEmpty, let loadErrorMessage {
            return .unreadable(reason: loadErrorMessage)
        }
        return .listed(count: children.count, isPartial: wasTruncated || loadErrorMessage != nil)
    }

    /// Takes one level of children from a scan of this folder, and no more than
    /// `limit` of them.
    func adopt(_ snapshot: DirectorySnapshot, limit: Int) {
        let listed = Self.nodes(for: snapshot.items.prefix(limit), depth: depth + 1, reusing: children ?? [])
        children = listed
        visibleChildren = listed
        wasTruncated = snapshot.wasTruncated || listed.count < snapshot.items.count
        loadErrorMessage = snapshot.errorMessage
    }

    /// Puts everything read beneath this node in order, and adds each folder
    /// whose listing fell short to `partial`.
    func sortChildren(by order: IndexOrder, partial: inout [FolderNode]) {
        guard children != nil else { return }
        if wasTruncated { partial.append(self) }
        children?.sort { order.places($0.item, before: $1.item) }
        children?.forEach { $0.sortChildren(by: order, partial: &partial) }
    }

    // MARK: - Filtering

    /// Decides whether this node stays on screen, narrows everything beneath
    /// it, and adds each entry whose own name answers the query to `matches`.
    ///
    /// One walk does all three, over children that are already loaded, so a
    /// keystroke costs one comparison per entry and never reads a directory.
    func applyFilter(_ query: String, insideMatch: Bool, matches: inout EntryTally) -> Bool {
        let isMatch = answers(query)
        if isMatch { matches.add(item) }

        // A matching folder reveals everything already read beneath it.
        showsEveryChild = insideMatch || isMatch
        filterChildren(query, matches: &matches)
        return showsEveryChild || !visibleChildren.isEmpty
    }

    /// The part of the walk below this node, which is all that a folder opened
    /// under a filter still needs.
    func filterChildren(_ query: String, matches: inout EntryTally) {
        visibleChildren = (children ?? []).filter {
            $0.applyFilter(query, insideMatch: showsEveryChild, matches: &matches)
        }
    }

    /// `NSString` makes the same comparison as `String` in a fraction of the
    /// time, which is what a keystroke over a full budget is made of.
    private func answers(_ query: String) -> Bool {
        !query.isEmpty && (item.name as NSString).localizedCaseInsensitiveContains(query)
    }
}
