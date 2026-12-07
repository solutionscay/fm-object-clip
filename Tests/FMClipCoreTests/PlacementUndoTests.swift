import XCTest
@testable import FMClipCore
@testable import FMObjectClip

final class PlacementUndoTests: XCTestCase {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let undo = UndoManager()
    var store: HistoryStore!
    var model: AppModel!

    override func setUpWithError() throws {
        store = try HistoryStore(folder: directory, limit: 2)
        model = AppModel(store: store, watch: false, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        undo.groupsByEvent = false
        model.undoManager = undo
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    func add(_ name: String, folder: String?, order: Int? = nil) throws -> HistoryEntry {
        let entry = try store.add(Data("<Step name=\"\(name)\"/>".utf8), cls: .XMSS, name: name,
                                  folder: folder, order: order)
        model.refresh()
        return entry
    }

    func perform(_ change: () -> Void) {
        undo.beginUndoGrouping()
        change()
        undo.endUndoGrouping()
        XCTAssertNil(model.errorMessage)
    }

    /// Check persisted metadata as well as the current selection on both passes.
    func checkUndoRedo(before: [HistoryEntry], selected: Set<String>, action: String,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let after = store.entries
        XCTAssertNotEqual(after, before, file: file, line: line)
        XCTAssertEqual(undo.undoActionName, action, file: file, line: line)
        undo.undo()
        XCTAssertEqual(try HistoryStore(folder: directory).entries, before, file: file, line: line)
        XCTAssertEqual(model.listSelection.ids, selected, file: file, line: line)
        XCTAssertEqual(undo.redoActionName, action, file: file, line: line)
        undo.redo()
        XCTAssertEqual(try HistoryStore(folder: directory).entries, after, file: file, line: line)
        XCTAssertEqual(model.listSelection.ids, selected, file: file, line: line)
    }

    func testNewFolderMoveRestoresOriginalHintAndLeavesDestinationAvailable() throws {
        let entry = try add("A", folder: nil, order: 17)
        let before = store.entries
        model.prompt = .newFolder(moveEntries: [entry.id])
        model.promptText = "New"
        perform { model.finishPrompt() }
        XCTAssertEqual(store.entry(id: entry.id)?.folder, "New")
        XCTAssertNil(store.entry(id: entry.id)?.position)
        try checkUndoRedo(before: before, selected: [entry.id], action: "Move to Folder")
        undo.undo()
        XCTAssertTrue(store.folders.contains("New"))
    }

    func testSheetMovesEntriesFromDifferentFoldersAndUndoesTrim() throws {
        let a = try add("A", folder: "First", order: 16)
        let b = try add("B", folder: "Second")
        let x = try add("X", folder: nil, order: 10)
        let y = try add("Y", folder: nil)
        let bytes = try [x, y].map { try store.data(for: $0) }
        let before = store.entries
        model.startMove(ids: [a.id, b.id])
        perform { model.finishMove(to: .uncategorized) }
        XCTAssertEqual(Set(store.entries.map(\.id)), [a.id, b.id])
        try checkUndoRedo(before: before, selected: [a.id, b.id], action: "Move 2 Entries to Uncategorized")
        undo.undo()
        XCTAssertEqual(try [x, y].map { try store.data(for: $0) }, bytes)
    }

    func testReorderRestoresEveryRenumberedClipAndSkipsSelfDrop() throws {
        let a = try add("A", folder: "F", order: 10)
        let b = try add("B", folder: "F", order: 50)
        let c = try add("C", folder: "F")
        let before = store.entries
        model.place(ids: [c.id], relativeTo: c.id, after: false)
        XCTAssertFalse(undo.canUndo)
        perform { model.place(ids: [c.id], relativeTo: b.id, after: false) }
        XCTAssertEqual([a, c, b].map { store.entry(id: $0.id)?.position }, [0, 1, 2])
        try checkUndoRedo(before: before, selected: [c.id], action: "Reorder")
    }

    func testDragIntoAnotherFolderAtAPosition() throws {
        let a = try add("A", folder: "Source", order: 70)
        let b = try add("B", folder: "Target", order: 10)
        let c = try add("C", folder: "Target")
        let before = store.entries
        perform { model.place(ids: [a.id], relativeTo: b.id, after: true) }
        XCTAssertEqual(store.entry(id: a.id)?.folder, "Target")
        XCTAssertEqual([b, a, c].map { store.entry(id: $0.id)?.position }, [0, 1, 2])
        try checkUndoRedo(before: before, selected: [a.id], action: "Reorder")
    }

    func testDropIntoUncategorizedRestoresRenumberedTrimVictim() throws {
        let a = try add("A", folder: "Source", order: 20)
        let anchor = try add("B", folder: nil, order: 15)
        _ = try add("C", folder: nil, order: 30)
        let before = store.entries
        perform { model.place(ids: [a.id], relativeTo: anchor.id, after: true) }
        XCTAssertNil(store.entry(id: anchor.id))
        try checkUndoRedo(before: before, selected: [a.id], action: "Reorder")
    }

    func testHeaderDropSnapshotsDiskAndPreservesLaterRename() throws {
        let a = try add("A", folder: "Old", order: 15)
        let other = try HistoryStore(folder: directory)
        try other.move(id: a.id, to: "Latest")
        perform { model.move(ids: [a.id], to: "Destination") }
        try other.rename(id: a.id, to: "Renamed elsewhere")
        undo.undo()
        XCTAssertEqual(store.entry(id: a.id)?.folder, "Latest")
        XCTAssertNil(store.entry(id: a.id)?.position)
        XCTAssertEqual(store.entry(id: a.id)?.name, "Renamed elsewhere")
        undo.redo()
        XCTAssertEqual(store.entry(id: a.id)?.name, "Renamed elsewhere")
        undo.removeAllActions()
        model.move(ids: [a.id], to: "Destination")
        XCTAssertFalse(undo.canUndo)
    }
}
