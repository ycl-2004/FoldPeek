import AppKit

/// One way of filling the preview card: text, a picture, a PDF.
///
/// `PreviewPaneView` keeps its surfaces in one list and shows one at a time.
/// Pinning a surface to the card, hiding it, and unloading it follow from being
/// in that list, so a new surface is written on its own and added there.
@MainActor
protocol PreviewSurface: AnyObject {
    /// What goes on the card.
    var view: NSView { get }
    /// Whether the card's ruled grain shows behind the surface. False for
    /// content that carries its own paper, or that is long enough to read.
    var showsGrain: Bool { get }
    /// Lets go of the content. The pane calls this whenever another surface
    /// takes the card, so nothing off screen keeps a file mapped, a decoded
    /// picture in memory, or anything running.
    func unload()
}

extension PreviewSurface {
    var showsGrain: Bool { true }
}

extension PreviewSurface where Self: NSView {
    var view: NSView { self }
}

extension NSMenu {
    /// The context menu of a surface: these commands and nothing the system adds
    /// to them.
    static func commands(_ commands: [(title: String, action: Selector, isEnabled: Bool)], target: AnyObject) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.allowsContextMenuPlugIns = false
        for command in commands {
            let item = NSMenuItem(title: command.title, action: command.action, keyEquivalent: "")
            item.target = target
            item.isEnabled = command.isEnabled
            menu.addItem(item)
        }
        return menu
    }
}

// MARK: - Placeholder

/// A symbol and a sentence, for when there is no content to show.
final class PlaceholderSurface: NSView, PreviewSurface {
    private let icon = NSImageView()
    private let label = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(frame: .zero)

        icon.imageScaling = .scaleNone

        label.alignment = .center
        label.font = PaperTheme.serif(12)
        label.textColor = PaperTheme.inkSoft
        label.maximumNumberOfLines = 0
        label.yieldToSplitDivider()

        let stack = NSStackView(views: [icon, label])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 16
        addSubview(stack)

        // A wrapping label that yields to the divider has no width of its own, so it
        // asks for the widest one below the divider's priorities. The stack's hugging
        // ranks lower still, or it would squeeze the text to the width of the icon.
        let widestMessage: CGFloat = 300
        let preferredWidth = label.widthAnchor.constraint(equalToConstant: widestMessage)
        preferredWidth.priority = NSLayoutConstraint.Priority(240)
        stack.setHuggingPriority(.fittingSizeCompression, for: .horizontal)
        NSLayoutConstraint.activate([
            preferredWidth,
            label.widthAnchor.constraint(lessThanOrEqualToConstant: widestMessage),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(symbol: String, message: String, tint: NSColor) {
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 30, weight: .light))
        icon.contentTintColor = tint
        label.stringValue = message
    }

    func unload() {
        label.stringValue = ""
    }
}

// MARK: - Picture

/// An image file, fitted to the card and never enlarged.
final class ImageSurface: PreviewSurface {
    private let imageView = NSImageView()
    private let scrollView = NSScrollView()

    var view: NSView { scrollView }

    init() {
        imageView.imageScaling = .scaleProportionallyDown
        imageView.imageAlignment = .alignCenter
        imageView.autoresizingMask = [.width, .height]

        scrollView.documentView = imageView
        scrollView.hasVerticalScroller = false
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
    }

    func show(_ image: NSImage) {
        imageView.image = image
    }

    func unload() {
        imageView.image = nil
    }
}
