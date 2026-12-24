import AppKit
import Foundation

/// Reads word-processing documents through AppKit's own readers and re-types
/// the result onto the paper surface.
///
/// FoldPeek does not parse these formats itself. It hands the file to the
/// reader macOS already ships, then throws away everything the document says
/// about its own appearance: fonts become the project's faces, colours give way
/// wherever they would not read on cream paper, and link attributes are
/// stripped so no destination is ever clickable.
enum RichDocumentReader {
    /// Whole-file readers hold the document in memory, so the cap is the file.
    static let maximumFileBytes: Int64 = 32 * 1024 * 1024
    /// Caps what DOCX and ODT, which are ZIP packages, inflate to beyond the
    /// size of the file. Pictures hardly shrink when zipped, so an illustrated
    /// document stays far below this; the text of a long one fits in it.
    static let maximumExpansion = 16 * 1024 * 1024
    /// Caps the characters laid out, the way Markdown rendering is capped.
    static let maximumCharacters = 400_000

    /// Documents are read one at a time and off the main thread. AppKit cannot
    /// be stopped halfway through one, and a file made for it can take seconds.
    /// Only its HTML reader needs the main thread, and that is never used.
    @globalActor actor Reading {
        static let shared = Reading()
    }

    /// `type` comes from the file's extension, by way of `FileFormat`, and is
    /// always passed on: AppKit must never choose a reader from the bytes.
    ///
    /// The file is read once and whole, so the package that was measured is the
    /// one AppKit unpacks.
    @Reading
    static func read(
        url: URL,
        type: NSAttributedString.DocumentType,
        byteSize: Int64?
    ) -> (text: NSAttributedString, isTruncated: Bool)? {
        // A read can wait behind another one for longer than the selection that
        // asked for it lasts, so a file already left behind is not parsed.
        if Task.isCancelled { return nil }
        if let byteSize, byteSize > maximumFileBytes { return nil }
        guard let contents = LocalFile(url: url)?.contents(upTo: maximumFileBytes) else { return nil }
        if isPackage(type) {
            guard let expansion = ZipArchive(data: contents)?.expansion, expansion <= maximumExpansion else { return nil }
        }

        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [
            .documentType: type
        ]
        guard let document = try? NSAttributedString(data: contents, options: options, documentAttributes: nil),
              document.length > 0
        else { return nil }

        let isTruncated = document.length > maximumCharacters
        let bounded = isTruncated
            ? document.attributedSubstring(from: NSRange(location: 0, length: maximumCharacters))
            : document

        let restyled = restyle(bounded)
        guard restyled.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            return nil
        }
        return (restyled, isTruncated)
    }

    /// Whether `read` declines a document for what it would inflate to, so that
    /// a caller can say so. False for a package that hides its sizes, which is
    /// declined as well.
    static func inflatesTooFar(url: URL, type: NSAttributedString.DocumentType) -> Bool {
        guard isPackage(type), let expansion = ZipArchive(url: url)?.expansion else { return false }
        return expansion > maximumExpansion
    }

    private static func isPackage(_ type: NSAttributedString.DocumentType) -> Bool {
        type == .officeOpenXML || type == .openDocument
    }

    // MARK: - Re-typing

    /// What a document may say that has no place here. Links are never made
    /// clickable, matching the Markdown renderer, and pictures are left out.
    /// Outlines, shadows, and lines with a colour of their own would each need
    /// that colour checked against the paper.
    private static let discardedAttributes: [NSAttributedString.Key] = [
        .link, .toolTip, .cursor, .attachment,
        .strokeWidth, .strokeColor, .shadow, .underlineColor, .strikethroughColor
    ]

    /// `source` is a document just read and held by nobody else: its table cells
    /// are shared objects, which are repainted in place.
    static func restyle(_ source: NSAttributedString) -> NSAttributedString {
        let output = NSMutableAttributedString(attributedString: source)
        let whole = NSRange(location: 0, length: output.length)
        for key in discardedAttributes { output.removeAttribute(key, range: whole) }

        // Ranges are collected first: re-attributing a string mid-enumeration
        // invalidates the run the enumeration is standing on.
        var runs: [(NSRange, [NSAttributedString.Key: Any])] = []
        output.enumerateAttributes(in: whole, options: []) { attributes, range, _ in
            runs.append((range, attributes))
        }

        for (range, attributes) in runs {
            let runFill = paperFill(replacing: attributes[.backgroundColor] as? NSColor)
            if let runFill {
                output.addAttribute(.backgroundColor, value: runFill, range: range)
            } else {
                output.removeAttribute(.backgroundColor, range: range)
            }
            let cellFill = repaintCells(around: attributes[.paragraphStyle] as? NSParagraphStyle)

            output.addAttribute(
                .font,
                value: paperFont(matching: attributes[.font] as? NSFont),
                range: range
            )
            output.addAttribute(
                .foregroundColor,
                value: readableInk(
                    attributes[.foregroundColor] as? NSColor,
                    on: runFill ?? cellFill ?? PaperTheme.paper
                ),
                range: range
            )
        }

        return output
    }

    /// Keeps the document's structure — bold, italic, monospace, relative size —
    /// and drops its typeface for the project's own.
    private static func paperFont(matching font: NSFont?) -> NSFont {
        guard let font else { return PaperTheme.serif(12) }

        // Very large display type and near-invisible fine print both break the
        // reading measure, so the document's scale is clamped, not obeyed.
        let size = min(max(font.pointSize, 9), 28)
        let traits = font.fontDescriptor.symbolicTraits
        let weight: NSFont.Weight = traits.contains(.bold) ? .semibold : .regular
        if traits.contains(.monoSpace) { return PaperTheme.mono(size, weight: weight) }
        return traits.contains(.italic)
            ? PaperTheme.serifItalic(size, weight: weight)
            : PaperTheme.serif(size, weight: weight)
    }

    /// A highlight or a shaded cell still shows as one, in the one tint the
    /// theme has for it. White is how a document spells "no fill", and it and
    /// the greys next to it are dropped.
    private static func paperFill(replacing color: NSColor?) -> NSColor? {
        guard let color = color?.usingColorSpace(.sRGB), color.alphaComponent > 0 else { return nil }
        let isNearlyWhite = min(color.redComponent, color.greenComponent, color.blueComponent) > 0.9
        return isNearlyWhite ? nil : PaperTheme.surfaceMuted
    }

    /// Repaints the table cells a paragraph lies in, and returns the fill behind
    /// its text. A cell is met once for every run in it; the theme's tint stands
    /// for itself, so meeting it again changes nothing.
    private static func repaintCells(around style: NSParagraphStyle?) -> NSColor? {
        var fill: NSColor?
        for block in style?.textBlocks ?? [] {
            for area in [(block as? NSTextTableBlock)?.table, block] {
                guard let area else { continue }
                area.backgroundColor = paperFill(replacing: area.backgroundColor)
                fill = area.backgroundColor ?? fill
            }
        }
        return fill
    }

    /// The least contrast text may have, WCAG's minimum for large type.
    private static let minimumContrast = 3.0

    /// Paper is cream, not white. Text written light — on a dark fill, for a
    /// dark theme, or as a watermark — would be unreadable here, so a colour too
    /// close to what it is set on becomes ink.
    private static func readableInk(_ color: NSColor?, on surface: NSColor) -> NSColor {
        guard let color = color?.usingColorSpace(.sRGB)?.withAlphaComponent(1) else { return PaperTheme.ink }
        let luminances = [luminance(of: color), luminance(of: surface)].sorted()
        let contrast = (luminances[1] + 0.05) / (luminances[0] + 0.05)
        return contrast < minimumContrast ? PaperTheme.ink : color
    }

    /// Relative luminance as WCAG defines it, of a colour in sRGB.
    private static func luminance(of color: NSColor) -> Double {
        func linear(_ component: CGFloat) -> Double {
            component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.redComponent)
            + 0.7152 * linear(color.greenComponent)
            + 0.0722 * linear(color.blueComponent)
    }
}
