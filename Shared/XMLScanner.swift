import Foundation

/// A forward-only scanner over the XML inside a document container.
///
/// This is deliberately not a general XML parser. It recognises elements,
/// attributes, character data, CDATA sections, comments, and the five
/// predefined entities — and nothing else. It has no DTD support and defines
/// no entities of its own, so the entity-expansion attacks that general parsers
/// must defend against have nothing here to expand. Unknown constructs are
/// skipped rather than interpreted.
///
/// Namespaces are not resolved. Some producers prefix a whole document
/// (`x:workbook`, `x:row`), so elements under the root element's prefix are
/// reported by their local name. Any other prefix stays, so an extension
/// element that shares a local name is not mistaken for the real one.
///
/// It never resolves a reference, never fetches anything, and never acts on a
/// value it reads. Callers get tokens; what they mean is the caller's business.
///
/// A scan ends early when its task is cancelled, since nobody is waiting for the
/// rest. A caller checks the task before it trusts what the tokens added up to.
struct XMLScanner {
    enum Token {
        case start(name: String, attributes: [String: String], isSelfClosing: Bool)
        case end(name: String)
        case text(String)
    }

    /// Caps the bytes one run of text or one attribute value may contribute, so
    /// a single pathological run cannot grow without bound.
    static let maximumTextLength = 1 << 20
    /// Attributes kept per element, several times what any element read here
    /// has. The rest are stepped over.
    static let maximumAttributes = 64
    /// Bytes between the `&` and the `;` of the longest reference recognised.
    private static let maximumReferenceLength = 10
    /// How far the scan goes between two looks at whether its task is cancelled.
    private static let bytesPerCancellationCheck = 1 << 16

    /// True when the document goes on past the bytes the scan may take.
    let isCutShort: Bool
    /// The document in UTF-8.
    private let bytes: [UInt8]
    /// How far the scan has come.
    private(set) var index = 0
    private var nextCancellationCheck = 0
    /// The root element's namespace prefix with its colon, empty when it has
    /// none, and nil until the root has been read.
    private var rootPrefix: String?

    init(_ data: Data, maximumBytes: Int = .max) {
        isCutShort = data.count > maximumBytes
        bytes = Self.utf8(data.prefix(maximumBytes))
    }

    /// XML is stored as UTF-8, or as UTF-16 behind a byte-order mark. UTF-16
    /// that cannot be decoded leaves nothing to scan.
    private static func utf8(_ data: Data) -> [UInt8] {
        guard data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) else { return [UInt8](data) }
        return String(data: data, encoding: .utf16).map { [UInt8]($0.utf8) } ?? []
    }

    mutating func next() -> Token? {
        while index < bytes.count {
            if index >= nextCancellationCheck {
                if Task.isCancelled { return nil }
                nextCancellationCheck = index + Self.bytesPerCancellationCheck
            }
            if bytes[index] == UInt8(ascii: "<") {
                if let token = readMarkup() { return token }
                continue
            }
            if let token = readText() { return token }
        }
        return nil
    }

    // MARK: - Markup

    private mutating func readMarkup() -> Token? {
        let start = index
        index += 1  // consume '<'
        guard index < bytes.count else { return nil }

        switch bytes[index] {
        case UInt8(ascii: "?"):
            skipUntil(">")
            return nil
        case UInt8(ascii: "!"):
            return readDeclarationOrComment()
        case UInt8(ascii: "/"):
            index += 1
            let name = readName()
            skipUntil(">")
            return name.isEmpty ? nil : .end(name: withoutRootPrefix(name))
        default:
            break
        }

        let name = readName()
        guard !name.isEmpty else {
            index = start + 1
            return nil
        }
        if rootPrefix == nil {
            rootPrefix = name.firstIndex(of: ":").map { String(name[...$0]) } ?? ""
        }

        var attributes: [String: String] = [:]
        var isSelfClosing = false

        while index < bytes.count {
            skipWhitespace()
            guard index < bytes.count else { break }

            if bytes[index] == UInt8(ascii: "/") {
                isSelfClosing = true
                index += 1
                continue
            }
            if bytes[index] == UInt8(ascii: ">") {
                index += 1
                break
            }

            let attributeName = nameRange()
            guard !attributeName.isEmpty else {
                // Not a name and not a terminator: step over it so a malformed
                // tag cannot stall the scan.
                index += 1
                continue
            }
            var value = index..<index
            skipWhitespace()
            if index < bytes.count, bytes[index] == UInt8(ascii: "=") {
                index += 1
                skipWhitespace()
                value = quotedRange()
            }
            if attributes.count < Self.maximumAttributes {
                attributes[String(decoding: bytes[attributeName], as: UTF8.self)] = decodedText(in: value)
            }
        }

        return .start(
            name: withoutRootPrefix(name),
            attributes: attributes,
            isSelfClosing: isSelfClosing
        )
    }

    private func withoutRootPrefix(_ name: String) -> String {
        guard let rootPrefix, !rootPrefix.isEmpty, name.hasPrefix(rootPrefix) else { return name }
        return String(name.dropFirst(rootPrefix.count))
    }

    /// Comments, CDATA, and DOCTYPE. CDATA is the only one whose contents are
    /// kept; a DOCTYPE is skipped entirely, which is what makes an entity
    /// declaration a no-op here.
    private mutating func readDeclarationOrComment() -> Token? {
        if matches("!--") {
            index += 3
            while index + 2 < bytes.count {
                if bytes[index] == UInt8(ascii: "-"),
                   bytes[index + 1] == UInt8(ascii: "-"),
                   bytes[index + 2] == UInt8(ascii: ">") {
                    index += 3
                    return nil
                }
                index += 1
            }
            index = bytes.count
            return nil
        }

        if matches("![CDATA[") {
            index += 8
            let start = index
            while index + 2 < bytes.count {
                if bytes[index] == UInt8(ascii: "]"),
                   bytes[index + 1] == UInt8(ascii: "]"),
                   bytes[index + 2] == UInt8(ascii: ">") {
                    let content = start..<index
                    index += 3
                    return verbatimText(in: content)
                }
                index += 1
            }
            index = bytes.count
            return verbatimText(in: start..<index)
        }

        // A DOCTYPE may carry a bracketed internal subset; both it and the
        // declaration are stepped over without being read.
        var depth = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "[") { depth += 1 }
            if byte == UInt8(ascii: "]") { depth -= 1 }
            if byte == UInt8(ascii: ">"), depth <= 0 {
                index += 1
                return nil
            }
            index += 1
        }
        return nil
    }

    // MARK: - Text

    private func verbatimText(in range: Range<Int>) -> Token? {
        let content = bytes[range].prefix(Self.maximumTextLength)
        return content.isEmpty ? nil : .text(String(decoding: content, as: UTF8.self))
    }

    private mutating func readText() -> Token? {
        let start = index
        while index < bytes.count, bytes[index] != UInt8(ascii: "<") { index += 1 }
        return start == index ? nil : .text(decodedText(in: start..<index))
    }

    /// The text in a range with its references decoded. Only the five predefined
    /// entities and numeric character references are; any other is left as
    /// written rather than looked up.
    ///
    /// This goes by bytes, not by `Character`: a reference can stand right before
    /// a combining mark or a joiner, which would make one `Character` of its
    /// semicolon and what follows.
    private func decodedText(in range: Range<Int>) -> String {
        var rest = bytes[range].prefix(Self.maximumTextLength)
        var output: [UInt8] = []
        while let ampersand = rest.firstIndex(of: UInt8(ascii: "&")) {
            output += rest[..<ampersand]
            rest = rest[(ampersand + 1)...]
            // Looking no further than the longest reference, or the next
            // ampersand, keeps a long run of bare ones linear.
            let reference = rest.prefix(Self.maximumReferenceLength)
                .prefix { $0 != UInt8(ascii: ";") && $0 != UInt8(ascii: "&") }
            guard reference.endIndex < rest.endIndex, rest[reference.endIndex] == UInt8(ascii: ";"),
                  let scalar = Self.scalar(for: String(decoding: reference, as: UTF8.self))
            else {
                output.append(UInt8(ascii: "&"))
                continue
            }
            output += String(scalar).utf8
            rest = rest[(reference.endIndex + 1)...]
        }
        return output.isEmpty
            ? String(decoding: rest, as: UTF8.self)
            : String(decoding: output + rest, as: UTF8.self)
    }

    /// The character a reference stands for, given what is between its `&` and
    /// its `;`.
    private static func scalar(for reference: String) -> Unicode.Scalar? {
        switch reference {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        default:
            guard reference.hasPrefix("#") else { return nil }
            let number = reference.dropFirst()
            let isHex = number.hasPrefix("x") || number.hasPrefix("X")
            let digits = isHex ? number.dropFirst() : number
            // The conversion alone would also take a sign.
            guard digits.first?.isHexDigit == true, let value = UInt32(digits, radix: isHex ? 16 : 10) else {
                return nil
            }
            return Unicode.Scalar(value)
        }
    }

    // MARK: - Primitives

    private mutating func readName() -> String {
        String(decoding: bytes[nameRange()], as: UTF8.self)
    }

    /// Steps over a name and says where it was.
    private mutating func nameRange() -> Range<Int> {
        let start = index
        while index < bytes.count {
            let byte = bytes[index]
            let isNameByte = (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A)
                || (byte >= 0x30 && byte <= 0x39)
                || byte == UInt8(ascii: ":") || byte == UInt8(ascii: "_")
                || byte == UInt8(ascii: "-") || byte == UInt8(ascii: ".")
                || byte >= 0x80
            guard isNameByte else { break }
            index += 1
        }
        return start..<index
    }

    /// Steps over a quoted value and says where its text was. Empty when there
    /// is no quote here.
    private mutating func quotedRange() -> Range<Int> {
        guard index < bytes.count,
              bytes[index] == UInt8(ascii: "\"") || bytes[index] == UInt8(ascii: "'")
        else { return index..<index }
        let quote = bytes[index]
        index += 1

        let start = index
        while index < bytes.count, bytes[index] != quote { index += 1 }
        let end = index
        if index < bytes.count { index += 1 }
        return start..<end
    }

    private mutating func skipWhitespace() {
        while index < bytes.count, bytes[index] <= 0x20 { index += 1 }
    }

    private mutating func skipUntil(_ terminator: Character) {
        let byte = terminator.asciiValue ?? UInt8(ascii: ">")
        while index < bytes.count, bytes[index] != byte { index += 1 }
        if index < bytes.count { index += 1 }
    }

    private func matches(_ prefix: String) -> Bool {
        bytes[index...].starts(with: prefix.utf8)
    }
}
