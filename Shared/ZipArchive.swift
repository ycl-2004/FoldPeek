import Compression
import Foundation
import zlib

/// A bounded, read-only reader for the ZIP containers that document formats are
/// built on.
///
/// It reads the central directory once, keeps the entry table in memory, and
/// fetches an entry's bytes only when asked for by name. Nothing is written,
/// no path stored inside the archive is ever acted on, and every dimension the
/// file controls — directory size, entry count, entry size — is capped before
/// any allocation follows from it.
///
/// Entry names are matched without regard to case, as the names of the parts of
/// a document package are.
final class ZipArchive {
    /// Caps the entry table built from one archive.
    static let maximumEntryCount = 8_192
    /// Caps a single entry inflated into memory.
    static let maximumEntryBytes = 32 * 1024 * 1024
    /// Caps the central directory read while building the entry table.
    static let maximumDirectoryBytes = 8 * 1024 * 1024
    /// How far back from the end the end-of-central-directory record is sought.
    private static let maximumTrailerBytes = 66 * 1024

    private struct Entry {
        let compressionMethod: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
        /// The CRC-32 of the inflated bytes.
        let checksum: UInt32
    }

    /// Names are lowercased here.
    private struct EntryTable {
        var entries: [String: Entry] = [:]
        /// Entries listed as larger than `maximumEntryBytes`, which are never read.
        var oversized: Set<String> = []
        /// What all records together inflate to, those of one name included.
        /// Nil when the directory leaves a size out or ends early.
        var inflatedByteCount: Int? = 0
    }

    /// Up to `count` bytes of the archive from `offset` on.
    private typealias Reader = (_ offset: Int, _ count: Int) throws -> Data

    private let read: Reader
    private let table: EntryTable
    /// How many bytes the entries inflate to beyond the size of the file, which
    /// is negative when they take less. Nil when the directory does not account
    /// for every one of them.
    let expansion: Int?

    // MARK: - Opening

    /// Reads the parts it needs from the file as they are asked for.
    convenience init?(url: URL) {
        guard let file = LocalFile(url: url) else { return nil }
        self.init(byteCount: Int(file.byteSize)) { try file.read(from: Int64($0), upToCount: $1) }
    }

    /// An archive already in memory.
    convenience init?(data: Data) {
        self.init(byteCount: data.count) { Data(data.dropFirst($0).prefix($1)) }
    }

    private init?(byteCount: Int, read: @escaping Reader) {
        guard let directory = try? Self.centralDirectory(ofArchiveOf: byteCount, read: read) else { return nil }
        let table = Self.entryTable(in: directory)
        guard !table.entries.isEmpty else { return nil }
        self.read = read
        self.table = table
        expansion = table.inflatedByteCount.map { $0 - byteCount }
    }

    // MARK: - Reading

    /// True when the archive lists the entry but it is past `maximumEntryBytes`,
    /// so a caller can say "too large" rather than "missing".
    func isOversized(_ name: String) -> Bool {
        table.oversized.contains(name.lowercased())
    }

    /// How many bytes `data(for:)` would return, going by the directory. Nil for
    /// an entry it would not read.
    func listedSize(of name: String) -> Int? {
        table.entries[name.lowercased()]?.uncompressedSize
    }

    /// The entry's bytes, inflated when the archive stored it deflated. Nil when
    /// they are not the ones the archive was made from: a damaged entry must not
    /// pass for a different document.
    func data(for name: String) -> Data? {
        guard let entry = table.entries[name.lowercased()] else { return nil }

        // The local header repeats the name and extra lengths, and only it
        // gives the true offset of the data.
        guard let header = try? read(entry.localHeaderOffset, 30),
              header.count == 30,
              Self.readUInt32(header, at: 0) == 0x0403_4B50
        else { return nil }

        let nameLength = Int(Self.readUInt16(header, at: 26))
        let extraLength = Int(Self.readUInt16(header, at: 28))
        let dataOffset = entry.localHeaderOffset + 30 + nameLength + extraLength

        guard let payload = try? read(dataOffset, entry.compressedSize),
              payload.count == entry.compressedSize
        else { return nil }

        let contents: Data?
        switch entry.compressionMethod {
        case 0: contents = payload
        case 8: contents = Self.inflate(payload, to: entry.uncompressedSize)
        default: contents = nil
        }
        guard let contents, contents.count == entry.uncompressedSize,
              Self.checksum(contents) == entry.checksum
        else { return nil }
        return contents
    }

    private static func checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { buffer in
            UInt32(crc32(0, buffer.bindMemory(to: UInt8.self).baseAddress, uInt(buffer.count)))
        }
    }

    /// Raw DEFLATE, which is what `COMPRESSION_ZLIB` decodes when handed a
    /// buffer with no zlib wrapper — the form ZIP stores.
    private static func inflate(_ payload: Data, to capacity: Int) -> Data? {
        guard capacity > 0, capacity <= maximumEntryBytes else { return nil }

        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { destination -> Int in
            guard let destinationBase = destination.bindMemory(to: UInt8.self).baseAddress else {
                return 0
            }
            return payload.withUnsafeBytes { source -> Int in
                guard let sourceBase = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    destinationBase, capacity,
                    sourceBase, payload.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }

        guard written > 0 else { return nil }
        return output.prefix(written)
    }

    // MARK: - Archive structure

    private static func centralDirectory(ofArchiveOf byteCount: Int, read: Reader) throws -> Data {
        guard byteCount > 22 else { throw ReadError.malformed }

        let trailerLength = min(byteCount, maximumTrailerBytes)
        let trailer = try read(byteCount - trailerLength, trailerLength)
        guard trailer.count >= 22 else { throw ReadError.malformed }

        // The record ends the file, but a trailing comment can push it back, so
        // the signature is searched for from the end.
        var recordStart: Int?
        var index = trailer.count - 22
        while index >= 0 {
            if trailer[trailer.startIndex + index] == 0x50,
               readUInt32(trailer, at: index) == 0x0605_4B50 {
                recordStart = index
                break
            }
            index -= 1
        }
        guard let recordStart else { throw ReadError.malformed }

        let directorySize = Int(readUInt32(trailer, at: recordStart + 12))
        let directoryOffset = Int(readUInt32(trailer, at: recordStart + 16))
        guard directorySize > 0,
              directorySize <= maximumDirectoryBytes,
              directoryOffset < byteCount
        else { throw ReadError.unsupported }

        let directory = try read(directoryOffset, directorySize)
        guard directory.count == directorySize else { throw ReadError.malformed }
        return directory
    }

    /// Walks the central directory once and records every entry it can bound.
    private static func entryTable(in directory: Data) -> EntryTable {
        var table = EntryTable()
        var cursor = 0

        while cursor + 46 <= directory.count,
              table.entries.count + table.oversized.count < maximumEntryCount {
            guard readUInt32(directory, at: cursor) == 0x0201_4B50 else { break }

            let nameLength = Int(readUInt16(directory, at: cursor + 28))
            let extraLength = Int(readUInt16(directory, at: cursor + 30))
            let commentLength = Int(readUInt16(directory, at: cursor + 32))
            let nameStart = cursor + 46
            guard nameLength > 0, nameStart + nameLength <= directory.count else { break }

            let compressed = Int(readUInt32(directory, at: cursor + 20))
            let uncompressed = Int(readUInt32(directory, at: cursor + 24))
            let nameData = directory[
                (directory.startIndex + nameStart)..<(directory.startIndex + nameStart + nameLength)
            ]

            // A 0xFFFFFFFF size means ZIP64, which this reader does not decode;
            // such an entry is skipped rather than guessed at, and its real
            // size stays unknown.
            let isZIP64 = compressed == 0xFFFF_FFFF || uncompressed == 0xFFFF_FFFF
            table.inflatedByteCount = isZIP64 ? nil : table.inflatedByteCount.map { $0 + uncompressed }
            if !isZIP64, let name = String(data: nameData, encoding: .utf8)?.lowercased(),
               table.entries[name] == nil, !table.oversized.contains(name) {
                if compressed <= maximumEntryBytes, uncompressed <= maximumEntryBytes {
                    table.entries[name] = Entry(
                        compressionMethod: readUInt16(directory, at: cursor + 10),
                        compressedSize: compressed,
                        uncompressedSize: uncompressed,
                        localHeaderOffset: Int(readUInt32(directory, at: cursor + 42)),
                        checksum: readUInt32(directory, at: cursor + 16)
                    )
                } else {
                    table.oversized.insert(name)
                }
            }

            cursor = nameStart + nameLength + extraLength + commentLength
        }
        if cursor != directory.count { table.inflatedByteCount = nil }
        return table
    }

    // MARK: - Little-endian field reads

    private static func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        guard base + 2 <= data.endIndex else { return 0 }
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        guard base + 4 <= data.endIndex else { return 0 }
        return UInt32(data[base])
            | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16)
            | (UInt32(data[base + 3]) << 24)
    }

    private enum ReadError: Error {
        case malformed
        case unsupported
    }
}
