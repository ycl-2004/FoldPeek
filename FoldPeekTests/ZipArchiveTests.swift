import Compression
import Foundation
import Testing
import zlib

struct ZipArchiveTests {
    @Test func readsStoredAndDeflatedEntries() throws {
        let stored = Data("stored bytes".utf8)
        let deflated = Data(String(repeating: "deflated bytes ", count: 200).utf8)
        let sample = SampleArchive([
            SampleArchive.Entry(name: "stored.txt", contents: stored),
            try .deflated(name: "folder/deflated.txt", contents: deflated)
        ])

        try withArchive(sample) { archive in
            #expect(archive.data(for: "stored.txt") == stored)
            #expect(archive.data(for: "folder/deflated.txt") == deflated)
            #expect(archive.data(for: "missing.txt") == nil)
            #expect(archive.listedSize(of: "stored.txt") == stored.count)
            #expect(archive.listedSize(of: "folder/deflated.txt") == deflated.count)
            #expect(archive.listedSize(of: "missing.txt") == nil)
        }
    }

    /// The names of the parts of a document package do not tell case apart.
    @Test func matchesNamesWithoutRegardToCase() throws {
        var large = SampleArchive.Entry.text("Large.xml", "a")
        large.listedSize = UInt32(ZipArchive.maximumEntryBytes) + 1

        try withArchive(SampleArchive([.text("xl/SharedStrings.xml", "a"), large])) { archive in
            #expect(archive.data(for: "xl/sharedStrings.xml") == Data("a".utf8))
            #expect(archive.listedSize(of: "XL/SHAREDSTRINGS.XML") == 1)
            #expect(archive.isOversized("large.xml"))
        }
    }

    @Test func findsTheDirectoryBehindATrailingComment() throws {
        var sample = SampleArchive([.text("a.txt", "a")])
        sample.comment = Data(repeating: UInt8(ascii: "x"), count: Int(UInt16.max))

        try withArchive(sample) { archive in
            #expect(archive.data(for: "a.txt") == Data("a".utf8))
        }
    }

    @Test func keepsTheFirstOfTwoEntriesWithOneName() throws {
        try withArchive(SampleArchive([.text("a.txt", "first"), .text("a.txt", "second")])) { archive in
            #expect(archive.data(for: "a.txt") == Data("first".utf8))
        }
    }

    // MARK: - Limits

    @Test func tellsAnOversizedEntryFromAMissingOne() throws {
        var large = SampleArchive.Entry.text("large.xml", "a")
        large.listedSize = UInt32(ZipArchive.maximumEntryBytes) + 1

        try withArchive(SampleArchive([large, .text("small.xml", "b")])) { archive in
            #expect(archive.isOversized("large.xml"))
            #expect(archive.data(for: "large.xml") == nil)
            #expect(!archive.isOversized("small.xml"))
            #expect(!archive.isOversized("missing.xml"))
            #expect(archive.listedSize(of: "large.xml") == nil)
            #expect(archive.data(for: "small.xml") == Data("b".utf8))
        }
    }

    @Test func readsAnEntryAtTheSizeLimit() throws {
        let contents = Data(repeating: 65, count: ZipArchive.maximumEntryBytes)

        try withArchive(SampleArchive([.deflated(name: "a.xml", contents: contents)])) { archive in
            #expect(!archive.isOversized("a.xml"))
            // Compared outside the expectation, which would print them.
            let isWhole = archive.data(for: "a.xml") == contents
            #expect(isWhole)
        }
    }

    /// A size of 0xFFFFFFFF says the real one is in a ZIP64 record, which is
    /// not read, so nothing is known about how large the entry is.
    @Test func leavesOutAZIP64EntryWithoutCallingItOversized() throws {
        var entry = SampleArchive.Entry.text("large.xml", "a")
        entry.listedSize = .max

        try withArchive(SampleArchive([entry, .text("small.xml", "b")])) { archive in
            #expect(archive.data(for: "small.xml") == Data("b".utf8))
            #expect(archive.data(for: "large.xml") == nil)
            #expect(!archive.isOversized("large.xml"))
        }
    }

    @Test func listsNoMoreEntriesThanTheLimit() throws {
        let limit = ZipArchive.maximumEntryCount
        let entries = (0..<(limit + 8)).map { SampleArchive.Entry.text("\($0)", "a") }

        try withArchive(SampleArchive(entries)) { archive in
            #expect(archive.data(for: "0") != nil)
            #expect(archive.data(for: "\(limit - 1)") != nil)
            #expect(archive.data(for: "\(limit)") == nil)
            #expect(archive.data(for: "\(limit + 7)") == nil)
        }
    }

    @Test func refusesADirectoryOverTheSizeLimit() throws {
        let comment = Data(count: Int(UInt16.max))
        let count = ZipArchive.maximumDirectoryBytes / comment.count
        func sample(entryCount: Int) -> SampleArchive {
            SampleArchive((0..<entryCount).map { index in
                var entry = SampleArchive.Entry.text("\(index)", "")
                entry.comment = comment
                return entry
            })
        }

        try withTemporaryDirectory { root in
            let url = root.appendingPathComponent("sample.zip")
            try sample(entryCount: count - 1).data.write(to: url)
            #expect(ZipArchive(url: url) != nil)
            try sample(entryCount: count + 1).data.write(to: url)
            #expect(ZipArchive(url: url) == nil)
        }
    }

    // MARK: - Expansion

    @Test func saysHowFarItInflatesBeyondItsOwnSize() throws {
        let contents = Data(count: 1 << 20)
        let sample = SampleArchive([
            .text("a.txt", "abc"), try .deflated(name: "b", contents: contents), try .deflated(name: "c", contents: contents)
        ])

        try withArchive(sample) { archive in
            #expect(archive.expansion == 3 + 2 * contents.count - sample.data.count)
        }
        let stored = SampleArchive([SampleArchive.Entry(name: "photo", contents: contents)])
        try withArchive(stored) { archive in
            let expansion = try #require(archive.expansion)
            #expect(expansion < 0)
        }
    }

    /// Another reader may take the second of two entries with one name, or one
    /// this reader refuses.
    @Test func countsEveryRecordTowardsTheExpansion() throws {
        var second = SampleArchive.Entry.text("a.xml", "a")
        second.listedSize = 1 << 30
        let sample = SampleArchive([.text("a.xml", "a"), second])

        try withArchive(sample) { archive in
            #expect(archive.data(for: "a.xml") == Data("a".utf8))
            #expect(archive.expansion == 1 + 1 << 30 - sample.data.count)
        }
    }

    @Test func leavesTheExpansionOpenWhenTheDirectoryDoesNotTell() throws {
        var unknown = SampleArchive.Entry.text("large.xml", "a")
        unknown.listedSize = .max
        try withArchive(SampleArchive([.text("a", "a"), unknown])) { archive in
            #expect(archive.expansion == nil)
        }

        let pastTheLimit = (0...ZipArchive.maximumEntryCount).map { SampleArchive.Entry.text("\($0)", "a") }
        try withArchive(SampleArchive(pastTheLimit)) { archive in
            #expect(archive.expansion == nil)
        }
        try withArchive(SampleArchive(pastTheLimit.dropLast())) { archive in
            #expect(archive.expansion != nil)
        }
    }

    // MARK: - An archive in memory

    @Test func readsAnArchiveInMemoryLikeAFile() throws {
        let sample = SampleArchive([
            .text("a.txt", "abc"), try .deflated(name: "b", contents: Data(repeating: 7, count: 5_000))
        ])
        // A part of other data, whose first index is not zero.
        let part = (Data(count: 9) + sample.data).dropFirst(9)
        let archive = try #require(ZipArchive(data: part))

        #expect(archive.data(for: "a.txt") == Data("abc".utf8))
        #expect(archive.data(for: "b") == Data(repeating: 7, count: 5_000))
        #expect(archive.expansion == 5_003 - sample.data.count)
        #expect(ZipArchive(data: Data()) == nil)
        #expect(ZipArchive(data: Data("no archive".utf8)) == nil)
    }

    // MARK: - Damaged archives

    @Test func declinesAFileThatIsNoArchive() throws {
        let whole = SampleArchive([.text("a.txt", "a")]).data
        let damaged = [
            Data(),
            Data("PK".utf8),
            Data(repeating: UInt8(ascii: "P"), count: 200_000),
            // Without its end record, and with nothing but its end record.
            whole.dropLast(4),
            whole.suffix(22),
            SampleArchive([]).data
        ]

        try withTemporaryDirectory { root in
            #expect(ZipArchive(url: root.appendingPathComponent("missing.zip")) == nil)
            for bytes in damaged {
                let url = root.appendingPathComponent("sample.zip")
                try bytes.write(to: url)
                #expect(ZipArchive(url: url) == nil, "\(bytes.count) bytes")
            }
        }
    }

    @Test func declinesAnEntryItCannotRead() throws {
        var unknownMethod = SampleArchive.Entry.text("unknown method", "a")
        unknownMethod.method = 12
        var notDeflated = SampleArchive.Entry.text("not deflated", "plain")
        notDeflated.method = 8
        var pastTheEnd = SampleArchive.Entry.text("past the end", "a")
        pastTheEnd.listedOffset = 1 << 30
        var misplaced = SampleArchive.Entry.text("misplaced", "a")
        misplaced.listedOffset = 1
        let entries = [unknownMethod, notDeflated, pastTheEnd, misplaced]

        try withArchive(SampleArchive(entries + [.text("sound", "b")])) { archive in
            for entry in entries {
                #expect(archive.listedSize(of: entry.name) == entry.contents.count)
                #expect(archive.data(for: entry.name) == nil, "\(entry.name)")
            }
            #expect(archive.data(for: "sound") == Data("b".utf8))
        }
    }

    /// Most flipped bits leave a stream that still inflates, to something else.
    @Test func declinesAnEntryWhoseBytesChanged() throws {
        let contents = Data((0..<2_000).map { "row \($0 * 7919 % 10_007)\n" }.joined().utf8)
        let deflated = try SampleArchive.Entry.deflated(name: "a", contents: contents)
        let payload = try #require(deflated.payload)
        let changes = stride(from: 0, to: payload.count, by: payload.count / 40).map { ("deflated", $0) }
            + [("stored", 0), ("stored", contents.count - 1)]

        for (form, offset) in changes {
            var entry = form == "stored" ? SampleArchive.Entry(name: "a", contents: contents) : deflated
            var bytes = entry.payload ?? contents
            bytes[bytes.startIndex + offset] ^= 0x10
            entry.payload = bytes

            try withArchive(SampleArchive([entry])) { archive in
                let isDeclined = archive.data(for: "a") == nil
                #expect(isDeclined, "\(form) byte \(offset)")
            }
        }
    }

    @Test(arguments: [1, 499, 501, 100_000])
    func declinesAnEntryThatIsNotTheSizeListed(size: UInt32) throws {
        let contents = Data(repeating: 65, count: 500)
        for entry in [SampleArchive.Entry(name: "a", contents: contents), try .deflated(name: "a", contents: contents)] {
            var entry = entry
            entry.listedSize = size
            try withArchive(SampleArchive([entry])) { archive in
                #expect(archive.data(for: "a") == nil)
            }
        }
    }

    private func withArchive(_ sample: SampleArchive, _ body: (ZipArchive) throws -> Void) throws {
        try withTemporaryDirectory { root in
            let url = root.appendingPathComponent("sample.zip")
            try sample.data.write(to: url)
            try body(try #require(ZipArchive(url: url)))
        }
    }
}

/// A ZIP file assembled in memory, for every test that needs one.
struct SampleArchive {
    struct Entry {
        let name: String
        let contents: Data
        /// The bytes stored in the archive, when they are not the contents.
        var payload: Data?
        /// 0 for stored, 8 for deflated.
        var method: UInt16 = 0
        /// The inflated size to list instead of the real one.
        var listedSize: UInt32?
        /// The size to list for the payload instead of the real one.
        var listedPayloadSize: UInt32?
        /// The position to list instead of the real one.
        var listedOffset: UInt32?
        var comment = Data()

        static func text(_ name: String, _ text: String) -> Entry {
            Entry(name: name, contents: Data(text.utf8))
        }

        /// Holds the contents as raw DEFLATE, the form a ZIP entry stores.
        static func deflated(name: String, contents: Data) throws -> Entry {
            var output = Data(count: contents.count + 64)
            let written = output.withUnsafeMutableBytes { destination in
                contents.withUnsafeBytes { source in
                    compression_encode_buffer(
                        destination.bindMemory(to: UInt8.self).baseAddress!, destination.count,
                        source.bindMemory(to: UInt8.self).baseAddress!, source.count,
                        nil, COMPRESSION_ZLIB
                    )
                }
            }
            try #require(written > 0)
            return Entry(name: name, contents: contents, payload: output.prefix(written), method: 8)
        }
    }

    var entries: [Entry]
    /// The comment after the end record.
    var comment = Data()

    init(_ entries: [Entry]) {
        self.entries = entries
    }

    var data: Data {
        let (body, directory) = parts()
        return body + directory + endRecord(directory: directory, at: UInt32(body.count))
    }

    /// Writes the archive with a hole in front of its directory, which makes a
    /// large file without taking up the disk.
    func write(to url: URL, directoryAt offset: UInt32) throws {
        let (body, directory) = parts()
        try body.write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(offset))
        try handle.write(contentsOf: directory + endRecord(directory: directory, at: offset))
    }

    /// Local headers with their payloads, and the central directory.
    private func parts() -> (body: Data, directory: Data) {
        var body = Data()
        var directory = Data()

        for entry in entries {
            let name = Data(entry.name.utf8)
            let payload = entry.payload ?? entry.contents
            let offset = entry.listedOffset ?? UInt32(body.count)
            // Version needed through extra length: identical in both headers.
            var common = Data()
            common.append(littleEndian: UInt16(20))
            common.append(littleEndian: UInt16(0))
            common.append(littleEndian: entry.method)
            common.append(littleEndian: UInt32(0))
            common.append(littleEndian: Self.checksum(entry.contents))
            common.append(littleEndian: entry.listedPayloadSize ?? UInt32(payload.count))
            common.append(littleEndian: entry.listedSize ?? UInt32(entry.contents.count))
            common.append(littleEndian: UInt16(name.count))
            common.append(littleEndian: UInt16(0))

            body.append(littleEndian: UInt32(0x0403_4B50))
            body.append(common)
            body.append(name)
            body.append(payload)

            directory.append(littleEndian: UInt32(0x0201_4B50))
            directory.append(littleEndian: UInt16(20))
            directory.append(common)
            directory.append(littleEndian: UInt16(entry.comment.count))
            // Disk number, internal and external attributes.
            directory.append(Data(count: 8))
            directory.append(littleEndian: offset)
            directory.append(name)
            directory.append(entry.comment)
        }
        return (body, directory)
    }

    private func endRecord(directory: Data, at offset: UInt32) -> Data {
        var record = Data()
        record.append(littleEndian: UInt32(0x0605_4B50))
        record.append(Data(count: 4))
        record.append(littleEndian: UInt16(entries.count))
        record.append(littleEndian: UInt16(entries.count))
        record.append(littleEndian: UInt32(directory.count))
        record.append(littleEndian: offset)
        record.append(littleEndian: UInt16(comment.count))
        record.append(comment)
        return record
    }

    private static func checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { buffer in
            UInt32(crc32(0, buffer.bindMemory(to: UInt8.self).baseAddress, uInt(buffer.count)))
        }
    }
}

private extension Data {
    mutating func append<Value: FixedWidthInteger>(littleEndian value: Value) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
