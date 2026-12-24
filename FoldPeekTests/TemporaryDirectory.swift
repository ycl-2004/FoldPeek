import Foundation
import Testing

/// An empty folder of a test's own, which goes when the test lets go of it.
final class TemporaryDirectory {
    let url: URL

    private static let namePrefix = "FoldPeekTests-"

    /// Clears away, once in a run, what earlier runs left when they were stopped
    /// halfway. No run takes an hour, so one that is still going keeps its own.
    private static let clearsLeftovers: Void = removeLeftovers(
        in: FileManager.default.temporaryDirectory, before: Date(timeIntervalSinceNow: -3_600)
    )

    init() throws {
        Self.clearsLeftovers
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent(Self.namePrefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { Self.remove(url) }

    fileprivate static func removeLeftovers(in folder: URL, before date: Date) {
        let entries = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.creationDateKey]
        )
        for entry in entries ?? [] where entry.lastPathComponent.hasPrefix(namePrefix) {
            guard let created = try? entry.resourceValues(forKeys: [.creationDateKey]).creationDate,
                  created < date
            else { continue }
            remove(entry)
        }
    }

    fileprivate static func remove(_ folder: URL) {
        guard (try? FileManager.default.removeItem(at: folder)) == nil else { return }
        // A test that ended early can leave a folder locked, and what is in it
        // cannot be removed until it is open again.
        unlockFolders(from: folder)
        try? FileManager.default.removeItem(at: folder)
    }

    private static func unlockFolders(from folder: URL) {
        // False for a link to a folder, which leads out of here.
        guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return }
        chmod(folder.path, 0o700)
        let entries = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        for entry in entries ?? [] { unlockFolders(from: entry) }
    }
}

/// Runs `body` with a fresh, empty directory and removes it afterwards.
func withTemporaryDirectory<Result>(_ body: (URL) throws -> Result) throws -> Result {
    let directory = try TemporaryDirectory()
    return try withExtendedLifetime(directory) { try body(directory.url) }
}

struct TemporaryDirectoryTests {
    @Test func goesWithWhatIsInItEvenALockedFolder() throws {
        try withTemporaryDirectory { outside in
            let kept = outside.appendingPathComponent("kept", isDirectory: true)
            try FileManager.default.createDirectory(at: kept, withIntermediateDirectories: true)
            #expect(chmod(kept.path, 0o500) == 0)

            var directory: TemporaryDirectory? = try TemporaryDirectory()
            let url = try #require(directory?.url)
            let inner = url.appendingPathComponent("locked/inner", isDirectory: true)
            try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(
                at: url.appendingPathComponent("link"), withDestinationURL: kept
            )
            #expect(chmod(inner.deletingLastPathComponent().path, 0) == 0)

            directory = nil
            #expect(!FileManager.default.fileExists(atPath: url.path))
            var status = stat()
            #expect(stat(kept.path, &status) == 0 && status.st_mode & 0o777 == 0o500)
        }
    }

    @Test func clearsAwayOnlyOldFoldersOfTheseTests() throws {
        try withTemporaryDirectory { root in
            let names = ["FoldPeekTests-old", "FoldPeekTests-new", "Other-old"]
            for name in names {
                let folder = root.appendingPathComponent(name, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let age: TimeInterval = name.hasSuffix("old") ? 7_200 : 0
                try FileManager.default.setAttributes(
                    [.creationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: folder.path
                )
            }

            TemporaryDirectory.removeLeftovers(in: root, before: Date(timeIntervalSinceNow: -3_600))
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
                == ["FoldPeekTests-new", "Other-old"])
        }
    }
}
