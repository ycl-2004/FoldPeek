import Foundation

/// How much height a row of the index takes.
enum RowDensity: String, CaseIterable {
    case compact
    case regular
    case relaxed
}

/// The reader's settings, kept between panels in the extension's own container.
///
/// Every value has a default, and a stored value that makes no sense reads as
/// that default, so nothing here can leave the panel unusable.
@MainActor
final class Preferences {
    /// The stored names. Changing a raw value forgets what was saved under it.
    enum Key: String, CaseIterable {
        case sortKey
        case sortsAscending
        case listsFoldersFirst
        case showsHiddenFiles
        case textScale
        case rowDensity
        case splitFraction
    }

    static let standard = Preferences()

    /// Posted on the main thread after a value has changed. `object` is the
    /// `Preferences`, and `changedKey(in:)` names the value. Panels in the same
    /// process hear each other; another process's change is seen on next read.
    static let didChangeNotification = Notification.Name("FoldPeekPreferencesDidChange")

    static let textScaleRange = 0.75...2.0

    nonisolated private static let changedKeyName = "key"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    nonisolated static func changedKey(in notification: Notification) -> Key? {
        notification.userInfo?[changedKeyName] as? Key
    }

    // MARK: - Order and contents of a listing

    var sortKey: EntrySortKey {
        get { choice(.sortKey) ?? .name }
        set { store(newValue.rawValue, for: .sortKey) }
    }

    var sortsAscending: Bool {
        get { value(.sortsAscending) ?? true }
        set { store(newValue, for: .sortsAscending) }
    }

    var listsFoldersFirst: Bool {
        get { value(.listsFoldersFirst) ?? true }
        set { store(newValue, for: .listsFoldersFirst) }
    }

    /// The three settings above as the scanner and the index take them. Only
    /// the parts that differ are stored and announced.
    var order: IndexOrder {
        get { IndexOrder(key: sortKey, ascending: sortsAscending, foldersFirst: listsFoldersFirst) }
        set {
            if newValue.key != sortKey { sortKey = newValue.key }
            if newValue.ascending != sortsAscending { sortsAscending = newValue.ascending }
            if newValue.foldersFirst != listsFoldersFirst { listsFoldersFirst = newValue.foldersFirst }
        }
    }

    var showsHiddenFiles: Bool {
        get { value(.showsHiddenFiles) ?? false }
        set { store(newValue, for: .showsHiddenFiles) }
    }

    // MARK: - Appearance

    /// A multiplier on the type sizes of the previewed text, held to
    /// `textScaleRange`.
    var textScale: Double {
        get { number(.textScale, in: Self.textScaleRange) ?? 1 }
        set { store(newValue.clamped(to: Self.textScaleRange), for: .textScale) }
    }

    var rowDensity: RowDensity {
        get { choice(.rowDensity) ?? .regular }
        set { store(newValue.rawValue, for: .rowDensity) }
    }

    /// The index's share of the panel's width. The panes' minimum widths still
    /// apply, so a narrow panel may show another share than the one stored.
    var splitFraction: Double {
        get { number(.splitFraction, in: 0...1) ?? 0.44 }
        set { store(newValue.clamped(to: 0...1), for: .splitFraction) }
    }

    // MARK: - Storage

    private func value<Value>(_ key: Key) -> Value? {
        defaults.object(forKey: key.rawValue) as? Value
    }

    private func choice<Choice: RawRepresentable>(_ key: Key) -> Choice? where Choice.RawValue == String {
        value(key).flatMap(Choice.init(rawValue:))
    }

    private func number(_ key: Key, in range: ClosedRange<Double>) -> Double? {
        let stored: Double? = value(key)
        return stored.flatMap { range.contains($0) ? $0 : nil }
    }

    private func store<Value: Equatable>(_ newValue: Value, for key: Key) {
        guard value(key) != newValue else { return }
        defaults.set(newValue, forKey: key.rawValue)
        NotificationCenter.default.post(
            name: Self.didChangeNotification,
            object: self,
            userInfo: [Self.changedKeyName: key]
        )
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
