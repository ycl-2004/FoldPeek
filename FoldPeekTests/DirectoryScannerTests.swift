import Foundation
import Testing

struct DirectoryScannerTests {
    // MARK: - Order

    @Test func listsFoldersFirstInNaturalOrder() throws {
        try withTemporaryDirectory { root in
            for name in ["Folder 10", "Folder 2"] { try addFolder(name, in: root) }
            for name in ["a 10.txt", "a 2.txt"] { try addFile(name, in: root) }

            let snapshot = DirectoryScanner.scan(root, options: options())

            #expect(snapshot.errorMessage == nil)
            #expect(!snapshot.wasTruncated)
            #expect(snapshot.items.map(\.name) == ["Folder 2", "Folder 10", "a 2.txt", "a 10.txt"])
        }
    }

    /// `b` and `c` tie under every key but the name.
    @Test(arguments: [
        (EntrySortKey.name, true, ["dir", "a.txt", "b.md", "c.md"]),
        (.name, false, ["dir", "c.md", "b.md", "a.txt"]),
        (.dateModified, true, ["dir", "b.md", "c.md", "a.txt"]),
        (.dateModified, false, ["dir", "a.txt", "b.md", "c.md"]),
        (.size, true, ["dir", "a.txt", "b.md", "c.md"]),
        (.size, false, ["dir", "b.md", "c.md", "a.txt"])
    ])
    func ordersByEachKeyAndBreaksTiesByName(key: EntrySortKey, ascending: Bool, expected: [String]) throws {
        try withTemporaryDirectory { root in
            try addFolder("dir", in: root, modified: 500)
            try addFile("a.txt", in: root, bytes: 1, modified: 300)
            try addFile("b.md", in: root, bytes: 20, modified: 200)
            try addFile("c.md", in: root, bytes: 20, modified: 200)

            let snapshot = DirectoryScanner.scan(root, options: options(key, ascending: ascending))

            #expect(snapshot.items.map(\.name) == expected)
        }
    }

    /// The names of kinds depend on the system's language, so this goes by the
    /// kinds themselves.
    @Test(arguments: [true, false])
    func ordersByKindAndThenByName(ascending: Bool) throws {
        try withTemporaryDirectory { root in
            for name in ["1.png", "2.TXT", "3.png", "4.txt", "5", "6.png"] { try addFile(name, in: root) }

            let items = DirectoryScanner.scan(root, options: options(.kind, ascending: ascending)).items

            let kinds = items.map(\.kind)
            let runs = kinds.indices.filter { $0 == 0 || kinds[$0] != kinds[$0 - 1] }.map { kinds[$0] }
            #expect(runs.count == 3)
            #expect(runs == runs.sorted { ($0.localizedStandardCompare($1) == .orderedAscending) == ascending })
            #expect(items.filter { $0.url.pathExtension == "png" }.map(\.name) == ["1.png", "3.png", "6.png"])
            #expect(items.filter { $0.url.pathExtension.lowercased() == "txt" }.map(\.name) == ["2.TXT", "4.txt"])
        }
    }

    @Test func mixesFoldersInWhenAsked() throws {
        try withTemporaryDirectory { root in
            try addFolder("b", in: root, modified: 200)
            try addFile("a", in: root, bytes: 0, modified: 300)
            try addFile("c", in: root, bytes: 5, modified: 100)

            func names(_ key: EntrySortKey, ascending: Bool) -> [String] {
                DirectoryScanner.scan(root, options: options(key, ascending: ascending, foldersFirst: false))
                    .items.map(\.name)
            }

            #expect(names(.name, ascending: true) == ["a", "b", "c"])
            #expect(names(.dateModified, ascending: false) == ["a", "b", "c"])
            // A folder's size is unknown, which is less than an empty file's.
            #expect(names(.size, ascending: true) == ["b", "a", "c"])
            #expect(names(.size, ascending: false) == ["c", "a", "b"])
        }
    }

    @Test func keepsTheStartOfTheSortedFolderWhenCapped() throws {
        try withTemporaryDirectory { root in
            // The last names have the newest dates and the largest sizes.
            let count = DirectoryScanner.maximumItemCount + 3
            for index in 1...count {
                try addFile("f\(index)", in: root, bytes: index > 2_000 ? index - 2_000 : 0, modified: Double(index))
            }

            func ends(_ options: DirectoryScanner.Options) -> [String] {
                let snapshot = DirectoryScanner.scan(root, options: options)
                #expect(snapshot.wasTruncated)
                #expect(snapshot.items.count == DirectoryScanner.maximumItemCount)
                return [snapshot.items.first?.name ?? "", snapshot.items.last?.name ?? ""]
            }

            #expect(ends(options()) == ["f1", "f2000"])
            #expect(ends(options(.name, ascending: false)) == ["f2003", "f4"])
            #expect(ends(options(.dateModified, ascending: false)) == ["f2003", "f4"])
            #expect(ends(options(.size, ascending: false)) == ["f2003", "f1997"])
        }
    }

    // MARK: - Contents

    @Test func listsHiddenFilesOnlyWhenAsked() throws {
        try withTemporaryDirectory { root in
            try addFile(".secret", in: root)
            try addFolder(".config", in: root)
            try addFile("seen", in: root)

            #expect(DirectoryScanner.scan(root, options: options()).items.map(\.name) == ["seen"])
            #expect(
                DirectoryScanner.scan(root, options: options(includesHiddenFiles: true)).items.map(\.name)
                    == [".config", ".secret", "seen"]
            )
        }
    }

    @Test func readsTheFactsOfEachEntry() throws {
        try withTemporaryDirectory { root in
            // A package by its type, and no application: Launch Services can
            // register one, and keeps it when the folder is gone.
            try addFolder("Note.rtfd", in: root)
            try addFolder("plain", in: root)
            try addFile("a.txt", in: root, bytes: 12, modified: 1_000)

            let items = DirectoryScanner.scan(root, options: options()).items
            let package = try #require(items.first { $0.name == "Note.rtfd" })
            let folder = try #require(items.first { $0.name == "plain" })
            let file = try #require(items.first { $0.name == "a.txt" })

            #expect(package.isDirectory && package.isPackage && package.size == nil)
            #expect(folder.isDirectory && !folder.isPackage && folder.size == nil)
            #expect(!file.isDirectory && !file.isPackage && file.size == 12)
            #expect(file.modificationDate == Date(timeIntervalSince1970: 1_000))
            #expect(items.allSatisfy { !$0.isCloudPlaceholder })
        }
    }

    /// The system alone may set the flag on a file, so this goes by the flag.
    @Test func takesTheDatalessFlagForACloudPlaceholder() {
        var status = stat()
        #expect(!status.isDataless)
        status.st_flags = UInt32(SF_DATALESS) | UInt32(UF_HIDDEN)
        #expect(status.isDataless)
        status.st_flags = UInt32(UF_COMPRESSED)
        #expect(!status.isDataless)
    }

    @Test func namesEntriesBelowTheFolderAsItWasAskedFor() throws {
        try withTemporaryDirectory { root in
            let names = ["100% é.txt", "a:b #1?.txt", "图表.md"]
            for name in names { try addFile(name, in: root) }

            let items = DirectoryScanner.scan(root, options: options()).items

            #expect(Set(items.map(\.name)) == Set(names))
            #expect(items.allSatisfy { $0.url.deletingLastPathComponent().path == root.path })
            #expect(items.allSatisfy { FileManager.default.fileExists(atPath: $0.url.path) })
        }
    }

    // MARK: - Links and failures

    @Test func doesNotFollowASymbolicLinkToADirectory() throws {
        try withTemporaryDirectory { root in
            let listed = root.appendingPathComponent("listed", isDirectory: true)
            let target = root.appendingPathComponent("target", isDirectory: true)
            for directory in [listed, target] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            }
            try addFile("inside.txt", in: target)
            try FileManager.default.createSymbolicLink(
                at: listed.appendingPathComponent("link"),
                withDestinationURL: target
            )

            let snapshot = DirectoryScanner.scan(listed, options: options())

            #expect(snapshot.items.map(\.name) == ["link"])
            let link = try #require(snapshot.items.first)
            #expect(link.isSymbolicLink)
            #expect(!link.isDirectory)

            // Nor when the link stands where a folder was listed.
            let followed = DirectoryScanner.scan(link.url, options: options())
            #expect(followed.items.isEmpty)
            #expect(followed.errorMessage != nil)
        }
    }

    @Test func saysWhyAFolderCannotBeRead() throws {
        try withTemporaryDirectory { root in
            try addFolder("locked", in: root)
            let locked = root.appendingPathComponent("locked", isDirectory: true)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }

            for folder in [locked, root.appendingPathComponent("missing", isDirectory: true)] {
                let snapshot = DirectoryScanner.scan(folder, options: options())
                #expect(snapshot.items.isEmpty)
                #expect(snapshot.errorMessage != nil)
            }
        }
    }

    // MARK: - Samples

    private func options(
        _ key: EntrySortKey = .name,
        ascending: Bool = true,
        foldersFirst: Bool = true,
        includesHiddenFiles: Bool = false
    ) -> DirectoryScanner.Options {
        DirectoryScanner.Options(
            order: IndexOrder(key: key, ascending: ascending, foldersFirst: foldersFirst),
            includesHiddenFiles: includesHiddenFiles
        )
    }

    private func addFile(_ name: String, in folder: URL, bytes: Int = 1, modified: Double? = nil) throws {
        let url = folder.appendingPathComponent(name)
        try Data(count: bytes).write(to: url)
        try setDate(modified, of: url)
    }

    private func addFolder(_ name: String, in folder: URL, modified: Double? = nil) throws {
        let url = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        try setDate(modified, of: url)
    }

    private func setDate(_ seconds: Double?, of url: URL) throws {
        guard let seconds else { return }
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: seconds)],
            ofItemAtPath: url.path
        )
    }
}
