import Foundation

/// A regular file whose contents are on this disk, open for reading.
///
/// This is the one way a previewed file is opened. A listing is soon out of
/// date: what was a file when the folder was read can be a link or a pipe by
/// the time it is opened. So the file is opened first and checked afterwards,
/// and what was checked is what is read, whatever takes its place in the folder.
/// Opening does not follow a link at the end of the path, nor wait for the
/// writer of a pipe.
///
/// AVFoundation and the system's thumbnail service open a path by themselves.
/// All that can be done for them is `isPresent(at:)`, right before they do.
final class LocalFile {
    /// The size of the file when it was opened, in bytes.
    let byteSize: Int64
    private let handle: FileHandle

    /// Nil for anything but a regular file on this disk that may be read.
    init?(url: URL) {
        // Merely opening a pipe already lets its writer go on.
        guard Self.isPresent(at: url) else { return nil }
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) } ?? -1
        }
        guard descriptor >= 0 else { return nil }
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)

        var status = stat()
        guard fstat(descriptor, &status) == 0, status.isRegularLocalFile else { return nil }
        byteSize = status.st_size
    }

    /// Whether such a file is at `url` at this moment.
    static func isPresent(at url: URL) -> Bool {
        url.isFileURL && stat(entryAt: url)?.isRegularLocalFile == true
    }

    // MARK: - Reading

    /// Up to `count` bytes, starting at `offset`. There are fewer where the file
    /// ends, and none past its end.
    func read(from offset: Int64 = 0, upToCount count: Int) throws -> Data {
        try handle.seek(toOffset: UInt64(offset))
        return try handle.read(upToCount: count) ?? Data()
    }

    /// The whole file in memory. Nil when it is larger than `limit`, or cannot
    /// be read.
    func contents(upTo limit: Int64) -> Data? {
        guard byteSize <= limit else { return nil }
        // No more than the size that was checked, even if the file has grown.
        return try? read(upToCount: Int(byteSize))
    }

    /// The whole file without reading it: the system brings in the parts that
    /// are used and may drop them again. Nil when the file is empty or larger
    /// than `limit`.
    func mappedContents(upTo limit: Int64) -> Data? {
        guard byteSize <= limit else { return nil }
        // Foundation maps a path only, not a file that is already open. Bytes
        // that are gone when they are used, because the file was cut short or
        // its volume removed, read as zeros and do not end the process.
        let start = mmap(
            nil, Int(byteSize), PROT_READ, MAP_PRIVATE | MAP_RESILIENT_MEDIA, handle.fileDescriptor, 0
        )
        guard let start, start != MAP_FAILED else { return nil }
        return Data(bytesNoCopy: start, count: Int(byteSize), deallocator: .unmap)
    }
}

extension stat {
    /// A regular file, not a link to one, whose contents are on this disk. One
    /// that a cloud service has evicted is downloaded by reading it.
    var isRegularLocalFile: Bool { st_mode & S_IFMT == S_IFREG && !isDataless }
}
