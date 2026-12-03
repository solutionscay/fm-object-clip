import AppKit
import XCTest
@testable import FMClipCore
@testable import FMObjectClip

/// The select-all-then-delete path of the window model (the bug: "delete does not work after Cmd+A").
final class AppModelDeleteTests: XCTestCase {
    var folder: URL!
    var store: HistoryStore!
    var undo: UndoManager!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fm-object-clip-tests-\(UUID().uuidString)")
        store = try HistoryStore(folder: folder)
        for i in 1...6 {
            try store.add(Data("<fmxmlsnippet><Step name=\"Test \(i)\"/></fmxmlsnippet>".utf8), cls: .XMSS,
                          name: "Project All \(i)", folder: "Project All")
        }
        try store.add(Data("<fmxmlsnippet><Step name=\"Other A\"/></fmxmlsnippet>".utf8), cls: .XMSS, name: "Other A")
        try store.add(Data("<fmxmlsnippet><Step name=\"Other B\"/></fmxmlsnippet>".utf8), cls: .XMSS, name: "Other B")
        undo = UndoManager()
        undo.groupsByEvent = false
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    var defaults: UserDefaults!

    func makeModel() -> AppModel {
        defaults = UserDefaults(suiteName: "fm-object-clip-tests-\(UUID().uuidString)")
        let model = AppModel(store: store, watch: false, defaults: defaults)
        model.undoManager = undo
        model.expandedFolders = []
        model.noFolderExpanded = true
        return model
    }

    func deleteSelected(_ model: AppModel) {
        undo.beginUndoGrouping()
        model.deleteSelected()
        undo.endUndoGrouping()
    }

    /// "Delete" in the question.
    func confirm(_ model: AppModel, dontAskAgain: Bool = false) {
        undo.beginUndoGrouping()
        model.confirmDelete(dontAskAgain: dontAskAgain)
        undo.endUndoGrouping()
    }

    func testSelectAllThenDeleteDeletesTheVisibleEntriesAfterOneQuestion() throws {
        let model = makeModel()
        model.search = "Project All"  // only the 6 test entries are visible
        model.selectAll()
        XCTAssertEqual(model.listSelection.count, 6)
        XCTAssertTrue(model.canDeleteSelection)
        XCTAssertEqual(model.deleteMenuTitle, "Delete 6 Entries…")

        deleteSelected(model)
        XCTAssertEqual(model.deleteRequest?.title, "Delete 6 entries?")  // one question for all the entries
        XCTAssertEqual(try HistoryStore(folder: folder).entries.count, 8)  // nothing goes before the answer
        confirm(model)
        XCTAssertNil(model.deleteRequest)
        XCTAssertEqual(try HistoryStore(folder: folder).entries.map(\.name), ["Other B", "Other A"])
        XCTAssertTrue(model.listSelection.isEmpty)

        // One Undo puts the 6 entries back, selected.
        undo.undo()
        XCTAssertEqual(try HistoryStore(folder: folder).entries.count, 8)
        XCTAssertEqual(model.listSelection.count, 6)
        XCTAssertEqual(model.deleteMenuTitle, "Delete 6 Entries…")
    }

    func testCancelDeletesNothing() throws {
        let model = makeModel()
        model.search = "Project All"
        model.selectAll()
        deleteSelected(model)
        model.cancelDelete()
        XCTAssertNil(model.deleteRequest)
        XCTAssertEqual(try HistoryStore(folder: folder).entries.count, 8)
        XCTAssertEqual(model.listSelection.count, 6)
    }

    func testSelectAllUsesTheOpenFoldersAndShiftClickSelectsAll() throws {
        let model = makeModel()
        // Project All is closed: Cmd+A selects only the 2 visible entries in No Folder.
        model.selectAll()
        XCTAssertEqual(model.deleteMenuTitle, "Delete 2 Entries…")

        // Open the folder, click the first entry, Shift+click the last: all 8 visible entries.
        model.expandedFolders = ["Project All"]
        let ids = model.visibleIDs
        XCTAssertEqual(ids.count, 8)
        model.click(ids.first!, modifiers: [])
        model.click(ids.last!, modifiers: .shift)
        XCTAssertEqual(model.listSelection.count, 8)
        deleteSelected(model)
        XCTAssertEqual(model.deleteRequest?.title, "Delete 8 entries?")
        confirm(model)
        XCTAssertTrue(try HistoryStore(folder: folder).entries.isEmpty)
    }

    func testOneEntryAsksWithItsName() throws {
        let model = makeModel()
        model.search = "Other A"
        model.selectAll()
        XCTAssertEqual(model.deleteMenuTitle, "Delete…")
        deleteSelected(model)
        XCTAssertEqual(model.deleteRequest?.title, "Delete “Other A”?")
        XCTAssertEqual(model.deleteRequest?.message(uncategorized: "Uncategorized"), "To put it back, select Edit > Undo (Cmd+Z).")
        XCTAssertEqual(try HistoryStore(folder: folder).entries.count, 8)
        confirm(model)
        XCTAssertEqual(try HistoryStore(folder: folder).entries.count, 7)
        undo.undo()
        XCTAssertEqual(try HistoryStore(folder: folder).entries.count, 8)
    }

    func testDoNotAskAgainDeletesAtOnceTheNextTime() throws {
        let model = makeModel()
        XCTAssertTrue(model.asksBeforeDelete)  // the default
        model.search = "Other A"
        model.selectAll()
        deleteSelected(model)
        confirm(model, dontAskAgain: true)
        XCTAssertFalse(model.asksBeforeDelete)
        XCTAssertEqual(defaults.object(forKey: AppModel.asksBeforeDeleteKey) as? Bool, false)  // kept between launches
        XCTAssertFalse(AppModel(store: store, watch: false, defaults: defaults).asksBeforeDelete)

        model.search = "Other B"
        model.selectAll()
        XCTAssertEqual(model.deleteMenuTitle, "Delete")  // no ellipsis: no question comes
        XCTAssertEqual(model.deleteFolderTitle, "Delete Folder")
        deleteSelected(model)  // no question now
        XCTAssertNil(model.deleteRequest)
        XCTAssertEqual(try HistoryStore(folder: folder).entries.count, 6)
        undo.undo()  // Undo stays
        XCTAssertEqual(try HistoryStore(folder: folder).entries.count, 7)

        model.asksBeforeDelete = true  // the toggle on the Settings page
        model.search = "Other B"
        model.selectAll()
        deleteSelected(model)
        XCTAssertNotNil(model.deleteRequest)
    }

    func testCancelWithTheCheckBoxKeepsTheQuestion() throws {
        let model = makeModel()
        model.search = "Other A"
        model.selectAll()
        deleteSelected(model)
        model.cancelDelete()
        XCTAssertTrue(model.asksBeforeDelete)
        XCTAssertEqual(try HistoryStore(folder: folder).entries.count, 8)
    }
}

/// The keyboard focus of the list (the bug "after select all, delete removes only one entry"). With the search field
/// as first responder, Cmd+A selected the search text and Cmd+Delete deleted the one selected entry.
final class ListFocusTests: XCTestCase {
    var folder: URL!
    var model: AppModel!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fm-object-clip-tests-\(UUID().uuidString)")
        let store = try HistoryStore(folder: folder)
        for i in 1...6 {
            try store.add(Data("<fmxmlsnippet><Step name=\"Focus \(i)\"/></fmxmlsnippet>".utf8), cls: .XMSS, name: "Focus \(i)")
        }
        model = AppModel(store: store, watch: false)
        model.expandedFolders = []
        model.noFolderExpanded = true
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    func testFocusListTakesTheFocusFromTheSearchField() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        let content = NSView(frame: window.contentLayoutRect)
        let search = NSTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 22))
        let listView = ListKeyView(frame: NSRect(x: 10, y: 50, width: 200, height: 200))
        content.addSubview(search)
        content.addSubview(listView)
        window.contentView = content
        listView.model = model
        model.listKeyView = listView

        XCTAssertTrue(window.makeFirstResponder(search))
        XCTAssertFalse(window.firstResponder === listView)
        model.focusList()
        XCTAssertTrue(window.firstResponder === listView)  // Cmd+A and Delete now go to the list
    }

    func testEditSelectAllAndEditDeleteActOnTheEntries() {
        let view = ListKeyView()
        view.model = model
        model.selection = model.visibleIDs.first  // one entry, as after a click

        let selectAll = NSMenuItem(title: "Select All", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        let delete = NSMenuItem(title: "Delete", action: #selector(ListKeyView.delete(_:)), keyEquivalent: "")
        XCTAssertTrue(view.validateMenuItem(selectAll))
        XCTAssertTrue(view.validateMenuItem(delete))

        view.selectAll(nil)  // Edit > Select All, or Cmd+A
        XCTAssertEqual(model.listSelection.count, 6)
        XCTAssertEqual(model.deleteMenuTitle, "Delete 6 Entries…")

        view.delete(nil)  // Edit > Delete
        XCTAssertEqual(model.deleteRequest?.title, "Delete 6 entries?")
        model.confirmDelete()
        XCTAssertTrue(model.entries.isEmpty)
        XCTAssertFalse(view.validateMenuItem(delete))  // nothing selected now
        XCTAssertFalse(view.validateMenuItem(selectAll))  // nothing to select
    }
}
