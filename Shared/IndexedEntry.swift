import Foundation

/// The attribute a folder's entries can be ordered by.
enum EntrySortKey: String, CaseIterable, Sendable {
    case name
    case dateModified
    case size
    case kind
}

/// How the entries of one folder are ordered. The scanner and the index both
/// go by it, so a listing cut short and one rearranged in memory agree.
struct IndexOrder: Equatable, Sendable {
    var key: EntrySortKey
    var ascending: Bool
    var foldersFirst: Bool

    /// Whether `left` is listed above `right`.
    ///
    /// Entries the key does not tell apart go by name from A to Z, whichever
    /// way the key runs. No two entries of a folder compare equal, so the same
    /// folder always comes out the same way.
    func places(_ left: IndexedEntry, before right: IndexedEntry) -> Bool {
        if foldersFirst, left.isDirectory != right.isDirectory { return left.isDirectory }

        let byKey: ComparisonResult
        switch key {
        case .name:
            byKey = left.name.localizedStandardCompare(right.name)
        case .dateModified:
            byKey = Self.compare(left.modificationDate, right.modificationDate)
        case .size:
            byKey = Self.compare(left.size, right.size)
        case .kind:
            // Most neighbours share a kind, and finding that out is cheap.
            byKey = left.kind == right.kind ? .orderedSame : left.kind.localizedStandardCompare(right.kind)
        }
        if byKey != .orderedSame { return (byKey == .orderedAscending) == ascending }

        let byName = left.name.localizedStandardCompare(right.name)
        return byName == .orderedSame ? left.name < right.name : byName == .orderedAscending
    }

    /// An entry without the value, such as a folder's size, counts as the
    /// smallest.
    private static func compare<Value: Comparable>(_ left: Value?, _ right: Value?) -> ComparisonResult {
        switch (left, right) {
        case (nil, nil): return .orderedSame
        case (nil, _): return .orderedAscending
        case (_, nil): return .orderedDescending
        case let (left?, right?):
            return left == right ? .orderedSame : left < right ? .orderedAscending : .orderedDescending
        }
    }
}

struct IndexedEntry: Sendable {
    var url: URL
    let name: String
    let isDirectory: Bool
    let isSymbolicLink: Bool
    /// A folder the system presents as one file, such as an application. It is
    /// listed and opened like any other folder.
    let isPackage: Bool
    /// The bytes in a file; nil for a folder.
    let size: Int64?
    let modificationDate: Date?
    var kind: String
    /// True when a cloud service holds the contents and only the name and
    /// attributes are on this disk. Reading such an entry downloads it.
    var isCloudPlaceholder = false

    var formattedSize: String {
        guard let size else { return "--" }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var formattedModificationDate: String {
        guard let modificationDate else { return "--" }
        return Self.timestampFormatter.string(from: modificationDate)
    }

    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

extension IndexedEntry {
    /// A link is never a folder, whatever it points at. A value that was not
    /// read counts as absent.
    init(url: URL, values: URLResourceValues) {
        let link = values.isSymbolicLink ?? false
        let folder = (values.isDirectory ?? false) && !link
        self.init(
            url: url,
            name: url.lastPathComponent,
            isDirectory: folder,
            isSymbolicLink: link,
            isPackage: folder && values.isPackage ?? false,
            size: folder ? nil : values.fileSize.map(Int64.init),
            modificationDate: values.contentModificationDate,
            kind: link ? FileCategory.symbolicLink.title : (values.localizedTypeDescription ?? "项目")
        )
    }
}

extension stat {
    /// The entry at `url` itself as it is now, not what a link there points at,
    /// and not the values a scanned URL has cached. Nil when there is none.
    init?(entryAt url: URL) {
        self.init()
        let result = url.withUnsafeFileSystemRepresentation { path in
            path.map { lstat($0, &self) }
        }
        guard result == 0 else { return nil }
    }

    /// Set by the system on an entry whose contents are not on this disk,
    /// whichever cloud service keeps them. Foundation's own keys answer for
    /// iCloud alone.
    var isDataless: Bool { st_flags & UInt32(SF_DATALESS) != 0 }
}
