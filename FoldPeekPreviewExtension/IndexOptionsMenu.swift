import AppKit

/// Builds the menu behind the view-options button and carries out what is
/// chosen in it.
///
/// Order and hidden files go through the model, which has to list the folder
/// again; the rest are settings that whoever draws the list observes.
@MainActor
final class IndexOptionsMenu: NSObject {
    /// The text sizes offered, as multiples of the normal one.
    private static let textScales: [Double] = [0.75, 0.9, 1, 1.15, 1.3, 1.5, 2]

    var onExpandAll: (() -> Void)?
    var onCollapseAll: (() -> Void)?

    private let model: IndexModel
    private let preferences: Preferences

    init(model: IndexModel, preferences: Preferences) {
        self.model = model
        self.preferences = preferences
    }

    // MARK: - Contents

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        let order = model.order

        for (key, title) in [
            (EntrySortKey.name, "按名称"), (.dateModified, "按修改日期"), (.size, "按大小"), (.kind, "按种类")
        ] {
            menu.addItem(item(title, #selector(chooseSortKey), value: key, isOn: order.key == key))
        }
        menu.addItem(.separator())
        menu.addItem(item("升序", #selector(chooseDirection), value: true, isOn: order.ascending))
        menu.addItem(item("降序", #selector(chooseDirection), value: false, isOn: !order.ascending))
        menu.addItem(.separator())
        menu.addItem(item("文件夹排在前面", #selector(toggleFoldersFirst), isOn: order.foldersFirst))
        menu.addItem(item("显示隐藏文件", #selector(toggleHiddenFiles), isOn: model.showsHiddenFiles))
        menu.addItem(.separator())
        menu.addItem(submenu("文字大小", textScaleItems()))
        menu.addItem(submenu("行高", densityItems()))
        menu.addItem(.separator())
        menu.addItem(item("展开全部文件夹", #selector(expandAll)))
        menu.addItem(item("折叠全部文件夹", #selector(collapseAll)))
        return menu
    }

    private func textScaleItems() -> [NSMenuItem] {
        // A stored size that is not one of the steps still ticks its nearest.
        let current = Self.textScales.min {
            abs($0 - preferences.textScale) < abs($1 - preferences.textScale)
        }
        return Self.textScales.map { scale in
            let title = scale.formatted(.percent) + (scale == 1 ? "（标准）" : "")
            return item(title, #selector(chooseTextScale), value: scale, isOn: scale == current)
        }
    }

    private func densityItems() -> [NSMenuItem] {
        RowDensity.allCases.map { density in
            let title: String
            switch density {
            case .compact: title = "紧凑"
            case .regular: title = "标准"
            case .relaxed: title = "宽松"
            }
            return item(title, #selector(chooseDensity), value: density, isOn: preferences.rowDensity == density)
        }
    }

    private func item(_ title: String, _ action: Selector, value: Any? = nil, isOn: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = value
        item.state = isOn ? .on : .off
        return item
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu()
        menu.items = items
        item.submenu = menu
        return item
    }

    // MARK: - Choices

    @objc private func chooseSortKey(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? EntrySortKey else { return }
        model.order.key = key
    }

    @objc private func chooseDirection(_ sender: NSMenuItem) {
        guard let isAscending = sender.representedObject as? Bool else { return }
        model.order.ascending = isAscending
    }

    @objc private func toggleFoldersFirst() { model.order.foldersFirst.toggle() }

    @objc private func toggleHiddenFiles() { model.showsHiddenFiles.toggle() }

    @objc private func chooseTextScale(_ sender: NSMenuItem) {
        guard let scale = sender.representedObject as? Double else { return }
        preferences.textScale = scale
    }

    @objc private func chooseDensity(_ sender: NSMenuItem) {
        guard let density = sender.representedObject as? RowDensity else { return }
        preferences.rowDensity = density
    }

    @objc private func expandAll() { onExpandAll?() }

    @objc private func collapseAll() { onCollapseAll?() }
}
