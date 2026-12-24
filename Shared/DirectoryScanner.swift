import Foundation

struct DirectorySnapshot: Sendable {
    let items: [IndexedEntry]
    /// True when the folder holds entries beyond `items`.
    let wasTruncated: Bool
    let errorMessage: String?
}

enum DirectoryScanner {
    /// What a listing holds and how it is arranged.
    struct Options: Equatable, Sendable {
        var order: IndexOrder
        var includesHiddenFiles: Bool
    }

    /// Bounds Quick Look memory use for unusually large directories.
    static let maximumItemCount = 2_000
    /// Bounds the pass that decides which entries those are.
    static let maximumEnumeratedCount = 50_000

    /// Read for every entry, because any of them may decide the order. The file
    /// system hands them over together with the names.
    private static let attributeKeys: Set<URLResourceKey> = [
        .isDirectoryKey,
        .isSymbolicLinkKey,
        .isPackageKey,
        .fileSizeKey,
        .contentModificationDateKey
    ]

    /// Lists one level of `folderURL`. Blocks for as long as the disk takes, so
    /// it is not for the main thread. A link is not followed: the enumerator
    /// refuses one, also where a folder has been swapped for it.
    @Sendable static func scan(_ folderURL: URL, options: Options) -> DirectorySnapshot {
        var snapshot = failure(nil)
        var coordinatorError: NSError?

        NSFileCoordinator().coordinate(
            readingItemAt: folderURL,
            options: [.withoutChanges],
            error: &coordinatorError
        ) { readURL in
            snapshot = scanSingleLevel(readURL, listedAs: folderURL, options: options)
        }

        if let coordinatorError, snapshot.errorMessage == nil {
            return DirectorySnapshot(
                items: snapshot.items,
                wasTruncated: snapshot.wasTruncated,
                errorMessage: coordinatorError.localizedDescription
            )
        }

        return snapshot
    }

    private static func failure(_ message: String?) -> DirectorySnapshot {
        DirectorySnapshot(items: [], wasTruncated: false, errorMessage: message)
    }

    /// Lists the folder at `folderURL`, which is where file coordination says
    /// the one asked for as `requestedURL` is to be read.
    private static func scanSingleLevel(
        _ folderURL: URL,
        listedAs requestedURL: URL,
        options: Options
    ) -> DirectorySnapshot {
        var enumerationError: Error?
        var enumeration: FileManager.DirectoryEnumerationOptions = [
            .skipsPackageDescendants,
            .skipsSubdirectoryDescendants
        ]
        if !options.includesHiddenFiles { enumeration.insert(.skipsHiddenFiles) }

        guard let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: Array(attributeKeys),
            options: enumeration,
            errorHandler: { _, error in
                if enumerationError == nil { enumerationError = error }
                return true
            }
        ) else {
            return failure("系统没有返回目录内容。")
        }

        // Every entry is read and ordered before the cap applies, so a capped
        // listing is the start of the sorted folder rather than whatever the
        // file system happened to return first.
        var entries: [IndexedEntry] = []
        var wasTruncated = false

        for case let url as URL in enumerator {
            if entries.count >= maximumEnumeratedCount {
                wasTruncated = true
                break
            }
            guard let values = try? url.resourceValues(forKeys: attributeKeys) else { continue }
            entries.append(IndexedEntry(url: url, values: values))
        }

        var kinds = KindReader()
        if options.order.key == .kind {
            for index in entries.indices { kinds.describe(&entries[index]) }
        }
        entries.sort(by: options.order.places)

        if entries.count > maximumItemCount {
            wasTruncated = true
            entries.removeSubrange(maximumItemCount...)
        }

        for index in entries.indices {
            if options.order.key != .kind { kinds.describe(&entries[index]) }
            // The enumerator's own URLs carry attributes that go stale, and lie
            // in /private/tmp for a folder asked for as /tmp.
            entries[index].url = requestedURL.appendingPathComponent(
                entries[index].name,
                isDirectory: entries[index].isDirectory
            )
            entries[index].isCloudPlaceholder = stat(entryAt: entries[index].url)?.isDataless ?? false
        }

        return DirectorySnapshot(
            items: entries,
            wasTruncated: wasTruncated,
            errorMessage: enumerationError?.localizedDescription
        )
    }
}

/// Fills in the system's name for each entry's type.
///
/// Asking the system is the slowest part of a scan by far. For a file with an
/// extension the answer depends on nothing else, so it is asked once for each.
private struct KindReader {
    private var kindByExtension: [String: String] = [:]

    mutating func describe(_ entry: inout IndexedEntry) {
        guard !entry.isSymbolicLink else { return }

        let pathExtension = entry.isDirectory ? "" : entry.url.pathExtension.lowercased()
        if let known = kindByExtension[pathExtension] {
            entry.kind = known
            return
        }
        guard let values = try? entry.url.resourceValues(forKeys: [.localizedTypeDescriptionKey]),
              let kind = values.localizedTypeDescription
        else { return }
        entry.kind = kind
        if !pathExtension.isEmpty { kindByExtension[pathExtension] = kind }
    }
}
