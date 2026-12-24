import Foundation
import Testing

struct FolderTreeBudgetTests {
    @Test func stopsAtItsLimit() {
        let budget = FolderTreeBudget(limit: 3)

        budget.consume(2)
        #expect(budget.remaining == 1)
        #expect(!budget.isExhausted)

        budget.consume(5)
        #expect(budget.remaining == 0)
        #expect(budget.isExhausted)
    }

    // MARK: - As a tree spends it

    @Test func countsEveryEntryThatIsListed() throws {
        let tree = FolderTree(snapshot(folders: 2, files: 3), filter: "")
        #expect(tree.spent == 5)

        let folder = try #require(tree.topNodes.first)
        tree.adopt(snapshot(files: 7, under: "folder0"), for: folder)
        #expect(tree.spent == 12)
        #expect(tree.deepestLevel == 1)

        // What is there already is not taken in, or counted, a second time.
        tree.adopt(snapshot(files: 9, under: "folder0"), for: folder)
        #expect(folder.children?.count == 7)
        #expect(tree.spent == 12)
    }

    @Test func listsAsMuchOfAFolderAsIsLeft() throws {
        let tree = FolderTree(snapshot(folders: 3), filter: "")
        let limit = FolderTreeBudget.maximumTotalItems
        let nodes = tree.topNodes

        tree.adopt(snapshot(files: limit - 13, under: "folder0"), for: nodes[0])
        #expect(tree.budget.remaining == 10)

        tree.adopt(snapshot(files: 25, under: "folder1"), for: nodes[1])
        #expect(tree.budget.isExhausted)
        guard case .listed(10, isPartial: true) = nodes[1].listing(budget: tree.budget) else {
            Issue.record("not cut short")
            return
        }

        tree.adopt(snapshot(files: 1, under: "folder2"), for: nodes[2])
        #expect(!nodes[2].isLoaded)
        guard case .beyondBudget = nodes[2].listing(budget: tree.budget) else {
            Issue.record("looks read")
            return
        }
    }

    @Test func returnsWhatWasSpentOnAFolderThatDropsOut() throws {
        let tree = FolderTree(snapshot(folders: 2, files: 1), filter: "")
        let nodes = tree.topNodes
        tree.adopt(snapshot(files: 40, under: "folder0"), for: nodes[0])
        tree.adopt(snapshot(files: 5, under: "folder1"), for: nodes[1])
        #expect(tree.spent == 48)

        // The folder on show now lists its second folder and two new files.
        let second = nodes[1].item
        let files = snapshot(files: 3).items.dropFirst()
        let own = DirectorySnapshot(items: [second] + files, wasTruncated: true, errorMessage: nil)
        tree.replaceListings(own: own, inner: [
            (nodes[0], snapshot(files: 40, under: "folder0")),
            (nodes[1], snapshot(files: 6, under: "folder1"))
        ])

        #expect(tree.topNodes.contains { $0 === nodes[1] })
        #expect(!tree.topNodes.contains { $0 === nodes[0] })
        #expect(nodes[1].children?.count == 6)
        #expect(tree.spent == 9)
        #expect(tree.path(to: nodes[0]) == nil)
        #expect(tree.path(to: try #require(nodes[1].children?.last)) == ["folder1", "file5"])
    }

    /// Two folders were cut short, and there is room for one of them to grow.
    @Test func neverListsMoreThanTheLimitWhenListingsAreReplaced() throws {
        let tree = FolderTree(snapshot(folders: 3), filter: "")
        let nodes = tree.topNodes
        let limit = FolderTreeBudget.maximumTotalItems
        tree.adopt(snapshot(files: 10, under: "folder0"), for: nodes[0])
        tree.adopt(snapshot(files: 10, under: "folder1"), for: nodes[1])
        tree.adopt(snapshot(files: limit - 33, under: "folder2"), for: nodes[2])
        #expect(tree.budget.remaining == 10)

        tree.replaceListings(own: nil, inner: [
            (nodes[0], snapshot(files: 40, under: "folder0")),
            (nodes[1], snapshot(files: 40, under: "folder1"))
        ])

        #expect(nodes[0].children?.count == 20)
        #expect(nodes[1].children?.count == 10)
        #expect(tree.budget.isExhausted)
    }

    // MARK: - Samples

    private func snapshot(folders: Int = 0, files: Int = 0, under parent: String = "") -> DirectorySnapshot {
        func entry(_ name: String, isDirectory: Bool) -> IndexedEntry {
            IndexedEntry(
                url: URL(fileURLWithPath: "/disk/\(parent)/\(name)", isDirectory: isDirectory),
                name: name,
                isDirectory: isDirectory,
                isSymbolicLink: false,
                isPackage: false,
                size: isDirectory ? nil : 1,
                modificationDate: nil,
                kind: ""
            )
        }
        return DirectorySnapshot(
            items: (0..<folders).map { entry("folder\($0)", isDirectory: true) }
                + (0..<files).map { entry("file\($0)", isDirectory: false) },
            wasTruncated: false,
            errorMessage: nil
        )
    }
}

private extension FolderTree {
    var spent: Int { FolderTreeBudget.maximumTotalItems - budget.remaining }
}
