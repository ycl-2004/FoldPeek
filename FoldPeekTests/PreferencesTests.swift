import Foundation
import Testing

@MainActor
struct PreferencesTests {
    private let defaults = MemoryDefaults()

    @Test func startsFromTheDefaults() {
        expectDefaults(Preferences(defaults: defaults))
    }

    @Test func remembersEveryValue() {
        let preferences = Preferences(defaults: defaults)
        preferences.sortKey = .size
        preferences.sortsAscending = false
        preferences.listsFoldersFirst = false
        preferences.showsHiddenFiles = true
        preferences.textScale = 1.25
        preferences.rowDensity = .compact
        preferences.splitFraction = 0.5

        let later = Preferences(defaults: defaults)
        #expect(later.sortKey == .size)
        #expect(!later.sortsAscending)
        #expect(!later.listsFoldersFirst)
        #expect(later.showsHiddenFiles)
        #expect(later.textScale == 1.25)
        #expect(later.rowDensity == .compact)
        #expect(later.splitFraction == 0.5)
    }

    @Test func keepsTheOrderAsItsThreeParts() {
        let preferences = Preferences(defaults: defaults)

        for key in EntrySortKey.allCases {
            let order = IndexOrder(key: key, ascending: false, foldersFirst: false)
            preferences.order = order
            #expect(preferences.order == order)
            #expect(preferences.sortKey == key)
        }
        #expect(!preferences.sortsAscending)
        #expect(!preferences.listsFoldersFirst)
    }

    @Test func readsNonsenseAsTheDefaults() {
        for nonsense: Any in ["sideways", ["a", "list"], Data([1, 2, 3])] {
            for key in Preferences.Key.allCases { defaults.set(nonsense, forKey: key.rawValue) }
            expectDefaults(Preferences(defaults: defaults))
        }
    }

    @Test func holdsNumbersToTheirRange() {
        let preferences = Preferences(defaults: defaults)

        preferences.textScale = 9
        preferences.splitFraction = -1
        #expect(preferences.textScale == Preferences.textScaleRange.upperBound)
        #expect(preferences.splitFraction == 0)

        for stored in [-3, 40, .infinity, .nan] as [Double] {
            defaults.set(stored, forKey: Preferences.Key.textScale.rawValue)
            defaults.set(stored, forKey: Preferences.Key.splitFraction.rawValue)
            #expect(preferences.textScale == 1)
            #expect(preferences.splitFraction == 0.44)
        }
    }

    @Test func announcesAChangeOnceAndOnlyWhenThereIsOne() {
        let preferences = Preferences(defaults: defaults)
        var changes: [Preferences.Key?] = []
        let observer = NotificationCenter.default.addObserver(
            forName: Preferences.didChangeNotification, object: preferences, queue: nil
        ) { changes.append(Preferences.changedKey(in: $0)) }
        defer { NotificationCenter.default.removeObserver(observer) }

        preferences.sortKey = .kind
        preferences.sortKey = .kind
        preferences.order = IndexOrder(key: .kind, ascending: false, foldersFirst: true)

        #expect(changes == [.sortKey, .sortsAscending])
    }

    private func expectDefaults(_ preferences: Preferences, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(
            preferences.order == IndexOrder(key: .name, ascending: true, foldersFirst: true),
            sourceLocation: sourceLocation
        )
        #expect(!preferences.showsHiddenFiles, sourceLocation: sourceLocation)
        #expect(preferences.textScale == 1, sourceLocation: sourceLocation)
        #expect(preferences.rowDensity == .regular, sourceLocation: sourceLocation)
        #expect(preferences.splitFraction == 0.44, sourceLocation: sourceLocation)
    }
}

/// Settings that are gone with the test. A real suite leaves a file behind in
/// the preferences folder, even once it has been emptied. Values pass through a
/// property list, as they do in a real one.
final class MemoryDefaults: UserDefaults {
    private var stored: [String: Data] = [:]

    override func object(forKey defaultName: String) -> Any? {
        guard let data = stored[defaultName],
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any]
        else { return nil }
        return list.first
    }

    override func set(_ value: Any?, forKey defaultName: String) {
        stored[defaultName] = value.flatMap {
            try? PropertyListSerialization.data(fromPropertyList: [$0], format: .binary, options: 0)
        }
    }
}
