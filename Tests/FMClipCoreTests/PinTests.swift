import XCTest
@testable import FMClipCore
@testable import FMObjectClip

final class PinTests: XCTestCase {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var store: HistoryStore!

    override func setUpWithError() throws {
        store = try HistoryStore(folder: root, limit: 2)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func add(_ name: String, folder: String? = nil) throws -> HistoryEntry {
        try store.add(Data("<Step name=\"\(name)\"/>".utf8), cls: .XMSS, name: name, folder: folder)
    }

    func testOlderIndexAndFolderFile() throws {
        let e = try add("First", folder: "Work")
        let index = root.appendingPathComponent("index.json")
        let pins = root.appendingPathComponent("pinned-folders.json")
        XCTAssertFalse(try String(contentsOf: index, encoding: .utf8).contains("pinned"))
        XCTAssertNil(try HistoryStore(folder: root).entry(id: e.id)?.pinned)
        XCTAssertThrowsError(try store.setPinned(ids: [e.id, "missing"], true))
        XCTAssertFalse(store.entries[0].isPinned)
        try store.setPinned(ids: [e.id], true)
        try store.setFolderPinned("work", true)
        XCTAssertEqual(try JSONDecoder().decode([String].self, from: Data(contentsOf: pins)), ["Work"])
        try Data(#"["Work","Missing"]"#.utf8).write(to: pins)
        let other = try HistoryStore(folder: root)
        XCTAssertEqual(other.pinnedFolders, ["Work"])
        XCTAssertTrue(other.entries[0].isPinned)
        try other.renameFolder("Work", to: "Renamed")
        XCTAssertEqual(try HistoryStore(folder: root).pinnedFolders, ["Renamed"])
        try other.deleteFolder("Renamed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: pins.path))
        XCTAssertTrue(other.entries[0].isPinned)
        try other.setPinned(ids: [e.id], false)
        XCTAssertFalse(try String(contentsOf: index, encoding: .utf8).contains("pinned"))
    }

    func testPinsSurviveTrimAndRecapture() throws {
        let kept = try add("Keep")
        try store.setPinned(ids: [kept.id], true)
        for i in 1...5 { _ = try add("Step \(i)") }
        XCTAssertEqual(store.uncategorizedCount, 2)
        XCTAssertEqual(store.entries.count, 3)
        XCTAssertTrue(try add("Keep").isPinned)
    }

    func testBackupMergeAndReplace() throws {
        let clip = try add("Keep", folder: "Work")
        try store.setPinned(ids: [clip.id], true)
        try store.setFolderPinned("Work", true)
        let backup = try Backup.decode(store.makeBackup().encoded())
        for replace in [true, false] {
            let dest = root.appendingPathComponent(UUID().uuidString)
            let target = try HistoryStore(folder: dest)
            if replace { _ = try target.replace(with: backup) }
            else { _ = try target.merge(backup) }
            let saved = try HistoryStore(folder: dest)
            XCTAssertEqual(saved.pinnedFolders, ["Work"])
            XCTAssertTrue(saved.entries[0].isPinned)
        }
    }

    func testSectionsFiltersSelectionAndArchive() throws {
        let ten = try add("Report 10", folder: "A")
        let two = try add("Report 2", folder: "B")
        let other = try add("Other", folder: "A")
        try store.setPinned(ids: [ten.id, two.id], true)
        try store.setFolderPinned("B", true)
        let model = AppModel(store: store, watch: false, defaults: UserDefaults(suiteName: UUID().uuidString)!)
        model.expandedFolders = ["A", "B"]
        XCTAssertEqual(model.rows.prefix(4).map(\.id), ["pinned", "pin:" + two.id, "pin:" + ten.id, "folder:B"])
        XCTAssertEqual(model.visibleIDs, [two.id, ten.id, other.id])
        model.click(two.id, modifiers: [])
        model.moveSelection(by: 1, extend: false)
        XCTAssertEqual(model.selected?.id, ten.id)
        model.selectAll()
        XCTAssertEqual(model.selectedEntries.count, 3)
        model.pinnedExpanded = false
        model.search = "Report 2"
        XCTAssertEqual(model.rows.map(\.id), ["pinned", "pin:" + two.id, "folder:B", two.id])
        model.search = "Other"
        XCTAssertFalse(model.rows.map(\.id).contains("pinned"))
        model.search = ""
        model.filter = .XMFD
        XCTAssertTrue(model.rows.isEmpty)
        model.filter = nil
        try store.setFolderArchived("B", true)
        model.refresh()
        model.showArchived = true
        XCTAssertFalse(model.rows.map(\.id).contains("pinned"))
        XCTAssertEqual(model.filtered.map(\.id), [two.id])
        XCTAssertTrue(model.filtered[0].isPinned)
    }

    func testFolderBoundaryAndOrder() throws {
        for f in ["A", "B", "C", "D"] { try store.makeFolder(f) }
        for f in ["B", "D"] { try store.setFolderPinned(f, true) }
        let model = AppModel(store: store, watch: false)
        XCTAssertEqual(model.visibleFolderRows, ["B", "D", "A", "C"])
        XCTAssertFalse(model.canMoveFolder("D", by: 1))
        XCTAssertFalse(model.canMoveFolder("A", by: -1))
        XCTAssertNil(FolderOrder.dropIndex(folders: store.folders, dragged: "D", target: "A", after: true,
                                           pinned: Set(store.pinnedFolders)))
        model.moveFolder("D", by: -1)
        XCTAssertEqual(store.folders, ["A", "D", "C", "B"])
        XCTAssertEqual(model.visibleFolderRows, ["D", "B", "A", "C"])
    }

    func testPinUndoAndFolderDeletionRestore() throws {
        let entry = try add("Keep", folder: "Work")
        try store.setPinned(ids: [entry.id], true)
        let model = AppModel(store: store, watch: false)
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo
        model.selectedFolder = "Work"
        XCTAssertEqual(model.pinMenuTitle, "Pin Folder")
        undo.beginUndoGrouping()
        model.toggleSelectionPin()
        undo.endUndoGrouping()
        XCTAssertEqual(model.pinMenuTitle, "Unpin Folder")
        undo.undo()
        XCTAssertTrue(model.pinnedFolders.isEmpty)
        undo.redo()
        XCTAssertEqual(model.pinnedFolders, ["Work"])
        undo.beginUndoGrouping()
        model.deleteFolder("Work")
        undo.endUndoGrouping()
        XCTAssertTrue(model.pinnedFolders.isEmpty)
        XCTAssertTrue(model.entries[0].isPinned)
        undo.undo()
        XCTAssertEqual(model.pinnedFolders, ["Work"])
        XCTAssertEqual(model.entries[0].folder, "Work")
        XCTAssertTrue(model.entries[0].isPinned)
    }

    func testPinnedSectionRemembersCollapseAndTracksArchive() throws {
        let entry = try add("Work")
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let model = AppModel(store: store, watch: false, defaults: defaults)
        let cli = try HistoryStore(folder: root)
        try cli.setPinned(ids: [entry.id], true)
        XCTAssertTrue(model.reloadFromDisk())
        XCTAssertEqual(model.rows.first?.id, "pinned")
        model.pinnedExpanded = false
        XCTAssertFalse(AppModel(store: store, watch: false, defaults: defaults).pinnedExpanded)
        XCTAssertFalse(model.rows.contains { $0.id == "pin:" + entry.id })
        try cli.setArchived(ids: [entry.id], true)
        XCTAssertTrue(model.reloadFromDisk())
        XCTAssertFalse(model.rows.contains { $0.id == "pinned" })
        try cli.setArchived(ids: [entry.id], false)
        XCTAssertTrue(model.reloadFromDisk())
        XCTAssertEqual(model.rows.first?.id, "pinned")
    }

    func testMixedPinUndoAndDelete() throws {
        let a = try add("A", folder: "Work")
        let b = try add("B", folder: "Work")
        try store.setPinned(ids: [a.id], true)
        let model = AppModel(store: store, watch: false)
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo
        model.expandedFolders = ["Work"]
        model.selectAll()
        XCTAssertEqual(model.pinMenuTitle, "Pin")
        undo.beginUndoGrouping()
        model.toggleSelectionPin()
        undo.endUndoGrouping()
        XCTAssertEqual(model.pinMenuTitle, "Unpin")
        undo.undo()
        XCTAssertTrue(store.entry(id: a.id)!.isPinned)
        XCTAssertFalse(store.entry(id: b.id)!.isPinned)
        undo.beginUndoGrouping()
        model.delete(a.id)
        undo.endUndoGrouping()
        XCTAssertFalse(model.visibleIDs.contains(a.id))
        undo.undo()
        XCTAssertTrue(store.entry(id: a.id)!.isPinned)
    }
}
