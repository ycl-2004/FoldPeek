import Foundation

/// Turns a binary property list into the XML form of the same data.
///
/// The system's own serializer reads and writes both forms; what this adds is a
/// bound on the text between them. A few hundred bytes can describe a list that
/// names one object a billion times over, which is small as objects and endless
/// as text, so the list is cut down before it is written, never after.
enum PropertyListReader {
    /// The bytes a binary property list opens with.
    static let signature = Data("bplist".utf8)
    /// The whole file is held in memory while it is read. The worst arrangement
    /// tried, 13 MB of empty arrays, took about 150 MB.
    static let maximumFileBytes: Int64 = 16 * 1024 * 1024

    /// Longer strings are cut, and longer data is named by its size.
    private static let maximumStringLength = 4_000
    private static let maximumDataBytes = 1_024
    /// Lists nested deeper than this are left out. Each level is one more
    /// column of indentation, and settings files rarely reach ten.
    private static let maximumDepth = 32

    /// - Parameter maximumCharacters: about how much text to write. Tags count,
    ///   so the result stays near it whatever the list holds.
    /// - Returns: the XML, and whether anything was left out. Nil when the bytes
    ///   are not a property list.
    static func xml(from data: Data, maximumCharacters: Int) -> (text: String, isPartial: Bool)? {
        guard let list = try? PropertyListSerialization.propertyList(from: data, format: nil) else { return nil }

        var cutter = Cutter(remaining: maximumCharacters)
        let excerpt = cutter.excerpt(of: list, depth: 0)
        guard let written = try? PropertyListSerialization.data(fromPropertyList: excerpt, format: .xml, options: 0)
        else { return nil }
        return (String(decoding: written, as: UTF8.self), cutter.isPartial)
    }

    /// Copies a property list until the text it would print as is used up.
    private struct Cutter {
        /// The characters still to be spent.
        var remaining: Int
        private(set) var isPartial = false

        init(remaining: Int) {
            self.remaining = remaining
        }

        mutating func excerpt(of value: Any, depth: Int) -> Any {
            // A pair of tags, a line break, and the indentation of both lines.
            remaining -= 24 + depth * 2

            switch value {
            case let dictionary as [String: Any]:
                guard hasRoom(at: depth, for: dictionary.count) else { return Self.omitted(dictionary.count) }
                var copy: [String: Any] = [:]
                // In the order they are printed, so what is cut is the end.
                for key in dictionary.keys.sorted() {
                    guard remaining > 0 else {
                        isPartial = true
                        copy["…"] = Self.omitted(dictionary.count - copy.count)
                        break
                    }
                    copy[text(key)] = dictionary[key].map { excerpt(of: $0, depth: depth + 1) }
                }
                return copy

            case let array as [Any]:
                guard hasRoom(at: depth, for: array.count) else { return Self.omitted(array.count) }
                var copy: [Any] = []
                for element in array {
                    guard remaining > 0 else {
                        isPartial = true
                        copy.append(Self.omitted(array.count - copy.count))
                        break
                    }
                    copy.append(excerpt(of: element, depth: depth + 1))
                }
                return copy

            case let string as String:
                return text(string)

            case let data as Data:
                guard data.count > PropertyListReader.maximumDataBytes else {
                    remaining -= data.count * 4 / 3
                    return data
                }
                isPartial = true
                let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
                return "（数据 \(size)，未显示）"

            default:
                // A number, a truth value, a date, or the reference an archive
                // keeps to another of its objects.
                return value
            }
        }

        private mutating func hasRoom(at depth: Int, for count: Int) -> Bool {
            if count == 0 || depth < PropertyListReader.maximumDepth { return true }
            isPartial = true
            return false
        }

        private static func omitted(_ count: Int) -> String {
            "（还有 \(count) 项未显示）"
        }

        /// A null cannot be written in XML, and one would fail the whole list.
        private mutating func text(_ string: String) -> String {
            var text = string
            let whole = string as NSString
            if whole.length > PropertyListReader.maximumStringLength {
                isPartial = true
                // Never cuts inside a character that takes several code units.
                let end = whole.rangeOfComposedCharacterSequence(at: PropertyListReader.maximumStringLength).location
                text = whole.substring(to: end) + "…"
            }
            remaining -= text.utf16.count
            return text.replacingOccurrences(of: "\0", with: "\u{FFFD}")
        }
    }
}
