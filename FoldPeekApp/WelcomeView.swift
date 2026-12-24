import AppKit
import SwiftUI

/// The host app's only page, read once after installing: how to turn the
/// Quick Look extension on, and what it shows once it is on.
///
/// Simplified Chinese leads and English sits beneath each statement, so one
/// page serves both readers without a language setting.
struct WelcomeView: View {
    private let workspace: any ApplicationOpening
    private let version: String?

    @State private var settingsFailedToOpen = false

    init(
        workspace: any ApplicationOpening = NSWorkspace.shared,
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary
    ) {
        self.workspace = workspace
        version = Self.versionText(from: infoDictionary)
    }

    var body: some View {
        // The page scrolls because a small window, not the content, sets the
        // minimum size.
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                PaperSection(title: WelcomeCopy.stepsTitle) { steps }
                PaperSection(title: WelcomeCopy.featuresTitle) { features }
                footer
            }
            .padding(24)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .frame(minWidth: 560, minHeight: 420)
        .background(HostTheme.cream)
        // The paper palette is fixed, so the button and the title bar stay in
        // the light appearance it is drawn for.
        .preferredColorScheme(.light)
    }

    /// The version and build as macOS writes them in an About panel, or nil
    /// when the bundle does not state both.
    static func versionText(from infoDictionary: [String: Any]?) -> String? {
        guard
            let version = infoDictionary?["CFBundleShortVersionString"] as? String,
            let build = infoDictionary?[kCFBundleVersionKey as String] as? String
        else { return nil }
        return "版本 \(version) (\(build))"
    }

    // MARK: - Header and footer

    private var header: some View {
        HStack(spacing: 18) {
            Image("FoldPeekMark")
                .resizable()
                .interpolation(.high)
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: "FoldPeek")
                    .font(.system(size: 30, weight: .bold, design: .serif))
                    .foregroundColor(HostTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                BilingualLabel(WelcomeCopy.summary)
            }
        }
    }

    private var footer: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            BilingualLabel(WelcomeCopy.boundaries, size: 11.5)
            Spacer(minLength: 0)
            if let version {
                Text(simplifiedChinese: version)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(HostTheme.inkSoft)
                    // Selectable, so a problem report can quote it exactly.
                    .textSelection(.enabled)
                    .fixedSize()
            }
        }
    }

    // MARK: - Turning the extension on

    private var steps: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(WelcomeCopy.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(verbatim: "\(index + 1)")
                        .font(.system(size: 17, weight: .semibold, design: .serif))
                        .foregroundColor(HostTheme.wine)
                        .frame(width: 14, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 10) {
                        BilingualLabel(step.text)
                        if step.happensInSettings {
                            settingsButton
                        }
                    }
                }
            }

            BilingualLabel(WelcomeCopy.otherExtensions)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    HostTheme.denimTint,
                    in: RoundedRectangle(cornerRadius: HostTheme.rowCornerRadius)
                )
        }
    }

    @ViewBuilder
    private var settingsButton: some View {
        Button {
            settingsFailedToOpen = !ExtensionSettings.open(using: workspace)
        } label: {
            Text(simplifiedChinese: WelcomeCopy.openSettings)
                .font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 6)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(HostTheme.denim)

        if settingsFailedToOpen {
            BilingualLabel(WelcomeCopy.settingsFailedToOpen, size: 12)
        }
    }

    // MARK: - What it shows

    private var features: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 200), spacing: 16, alignment: .topLeading)],
            alignment: .leading,
            spacing: 12
        ) {
            ForEach(WelcomeCopy.features, id: \.symbol) { feature in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: feature.symbol)
                        .foregroundColor(HostTheme.denim)
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    BilingualLabel(feature.text)
                }
            }
        }
    }
}

// MARK: - Copy

/// One statement in both of the page's languages.
struct BilingualText {
    let chinese: String
    let english: String
}

/// One line of the setup instructions.
struct SetupStep {
    let text: BilingualText
    /// The step that takes place in System Settings carries the button there.
    var happensInSettings = false
}

/// Everything the page says, in reading order.
enum WelcomeCopy {
    static let summary = BilingualText(
        chinese: "在访达里选中文件夹，按空格键，直接看到里面有什么。",
        english: "Select a folder in Finder, press Space, and see what is inside."
    )

    static let stepsTitle = BilingualText(chinese: "启用", english: "Turn it on")

    /// The place in System Settings is given for both layouts macOS has used,
    /// because the app supports releases on either side of the move.
    static let steps = [
        SetupStep(text: BilingualText(
            chinese: "把 FoldPeek 放进「应用程序」文件夹，之后不要再移动它。",
            english: "Keep FoldPeek in the Applications folder and leave it there."
        )),
        SetupStep(
            text: BilingualText(
                chinese: "在系统设置里找到「快速查看」扩展列表，打开 FoldPeek 的开关。\n"
                    + "位置：通用 → 登录项与扩展；macOS 13 和 14 是隐私与安全性 → 扩展。",
                english: "In System Settings, find the Quick Look extensions and turn on FoldPeek.\n"
                    + "General → Login Items & Extensions; on macOS 13 and 14, Privacy & Security → Extensions."
            ),
            happensInSettings: true
        ),
        SetupStep(text: BilingualText(
            chinese: "回到访达，选中任意文件夹，按空格键。",
            english: "Back in Finder, select any folder and press Space."
        ))
    ]

    static let openSettings = "打开系统设置 Open System Settings"

    static let settingsFailedToOpen = BilingualText(
        chinese: "无法打开系统设置，请从屏幕左上角的苹果菜单打开。",
        english: "System Settings did not open. Choose it from the Apple menu."
    )

    static let otherExtensions = BilingualText(
        chinese: "如果文件夹预览不是这种米色纸面，请在同一个列表里关掉其他文件夹预览扩展。",
        english: "If the folder preview does not look like this paper page, "
            + "turn off other folder-preview extensions in the same list."
    )

    static let featuresTitle = BilingualText(chinese: "能看什么", english: "What it shows")

    static let features: [(symbol: String, text: BilingualText)] = [
        ("list.bullet.indent", BilingualText(
            chinese: "按种类分组的索引，可以过滤",
            english: "Filterable index, grouped by kind"
        )),
        ("chevron.left.forwardslash.chevron.right", BilingualText(
            chinese: "代码和 Markdown",
            english: "Code and Markdown"
        )),
        ("doc.richtext", BilingualText(
            chinese: "Word 和 RTF 文档",
            english: "Word and RTF documents"
        )),
        ("tablecells", BilingualText(
            chinese: "Excel 工作表和 CSV 表格",
            english: "Excel sheets and CSV tables"
        )),
        ("photo.on.rectangle", BilingualText(
            chinese: "PDF 和图片",
            english: "PDF and images"
        )),
        ("play.rectangle", BilingualText(
            chinese: "音频和视频",
            english: "Audio and video"
        ))
    ]

    static let boundaries = BilingualText(
        chinese: "只读取，不修改你的文件；不联网，不在后台运行。",
        english: "Never changes your files. No network, nothing in the background."
    )
}

// MARK: - System Settings

/// What this page asks of the system. `NSWorkspace` is the real one; a test
/// passes its own, so nothing opens.
protocol ApplicationOpening {
    func open(_ url: URL) -> Bool
    func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL?
}

extension NSWorkspace: ApplicationOpening {}

/// The way to the list where the extension is switched on.
enum ExtensionSettings {
    /// The address System Settings itself uses for one kind of extension. Apple
    /// does not document it, so a release that ignores the query, or the whole
    /// address, still has to leave the reader in System Settings.
    static let paneURL = URL(
        string: "x-apple.systempreferences:com.apple.ExtensionsPreferences"
            + "?extensionPointIdentifier=com.apple.quicklook.preview"
    )!

    static let applicationIdentifier = "com.apple.systempreferences"

    /// Opens the extensions pane, or System Settings alone when the address is
    /// refused. Returns false when neither opened.
    static func open(using workspace: any ApplicationOpening) -> Bool {
        if workspace.open(paneURL) { return true }
        guard let application = workspace.urlForApplication(withBundleIdentifier: applicationIdentifier) else {
            return false
        }
        return workspace.open(application)
    }
}

// MARK: - Paper components

/// A titled sheet: wine diamond, serif title, hairline edge.
private struct PaperSection<Content: View>: View {
    let title: BilingualText
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Rectangle()
                    .fill(HostTheme.wine)
                    .frame(width: 6, height: 6)
                    .rotationEffect(.degrees(45))
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }
                    .accessibilityHidden(true)
                Text(simplifiedChinese: title.chinese)
                    .font(.system(size: 17, weight: .semibold, design: .serif))
                    .foregroundColor(HostTheme.ink)
                Text(verbatim: title.english)
                    .font(.system(size: 13, design: .serif))
                    .foregroundColor(HostTheme.inkSoft)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(HostTheme.paper, in: RoundedRectangle(cornerRadius: HostTheme.cardCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: HostTheme.cardCornerRadius)
                .strokeBorder(HostTheme.hairline)
        )
    }
}

/// Chinese in ink with its English beneath in soft ink.
private struct BilingualLabel: View {
    private let text: BilingualText
    private let size: CGFloat

    init(_ text: BilingualText, size: CGFloat = 13) {
        self.text = text
        self.size = size
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(simplifiedChinese: text.chinese)
                .font(.system(size: size))
                .foregroundColor(HostTheme.ink)
            Text(verbatim: text.english)
                .font(.system(size: size - 1.5))
                .foregroundColor(HostTheme.inkSoft)
        }
        .lineSpacing(2)
        .fixedSize(horizontal: false, vertical: true)
        // Both languages make one statement, so they are read out as one.
        .accessibilityElement(children: .combine)
    }
}

private extension Text {
    /// Copy marked as Simplified Chinese. Unmarked, Han text follows the
    /// reader's language list, whatever the bundle declares, and a Mac that
    /// lists Traditional Chinese first centres this page's punctuation. The
    /// extension settles this in `ProcessLanguage.m`, for the file names and pages it
    /// cannot mark one by one.
    init(simplifiedChinese string: String) {
        var text = AttributedString(string)
        text.languageIdentifier = "zh-Hans"
        self.init(text)
    }
}

/// The extension's paper tokens, for the few roles this page has.
///
/// The host target does not compile the extension's sources, so the values are
/// repeated here under the names they have in `PaperTheme`, which owns them.
private enum HostTheme {
    static let cream = srgb(0xFA, 0xF6, 0xEB)
    static let paper = srgb(0xFF, 0xFD, 0xF8)
    static let ink = srgb(0x1A, 0x1A, 0x2E)
    static let inkSoft = srgb(0x62, 0x62, 0x72)
    static let wine = srgb(0xB2, 0x3A, 0x48)
    static let denim = srgb(0x3B, 0x6E, 0xA5)
    static let denimTint = srgb(0xEE, 0xF4, 0xFA)
    static let hairline = ink.opacity(0.12)

    static let cardCornerRadius: CGFloat = 12
    static let rowCornerRadius: CGFloat = 8

    private static func srgb(_ red: Int, _ green: Int, _ blue: Int) -> Color {
        Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255)
    }
}
