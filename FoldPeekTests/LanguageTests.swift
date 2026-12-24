import AppKit
import CoreText
import Testing

/// The interface is Simplified Chinese on every Mac, whatever its reader's
/// language list says. Where a comma stands is not measured here: CoreText
/// settles that with the first Han text of the process, whichever test sets it.
struct LanguageTests {
    /// macOS words kinds of files and dates for a bundle in a language that
    /// bundle declares. The app, the extension, and this bundle all take theirs
    /// from the project.
    @Test func theProjectDeclaresSimplifiedChineseAlone() {
        let bundle = Bundle(for: FoldPeekPreviewController.self)
        #expect(bundle.developmentLocalization == "zh-Hans")
        #expect(bundle.localizations == ["zh-Hans"])
        #expect(bundle.preferredLocalizations == ["zh-Hans"])
    }

    /// Everything else goes by the list the process was launched with.
    @Test func readsAsSimplifiedChineseOnceLoaded() {
        #expect(Locale.preferredLanguages == ["zh-Hans"])
    }

    /// Songti, the system's own choice for a serif, sets a mark within a
    /// sentence half as wide again.
    @Test func setsPunctuationOfTheSerifOneCharacterWide() {
        for font in [
            PaperTheme.serif(12), PaperTheme.serif(12, weight: .medium), PaperTheme.serif(21, weight: .semibold),
            PaperTheme.serifItalic(12), PaperTheme.serifItalic(12, weight: .semibold),
            PaperTheme.scaled(PaperTheme.serif(12), by: 1.5)
        ] {
            let character = width(of: "你", in: font)
            for mark in ["，", "。", "、", "；", "："] {
                #expect(abs(width(of: "你\(mark)你", in: font) - 3 * character) < 0.1 * character, "\(font.fontName) \(mark)")
            }
        }
    }

    private func width(of text: String, in font: NSFont) -> CGFloat {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }
}
