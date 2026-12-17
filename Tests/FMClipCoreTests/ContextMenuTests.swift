import AppKit
import SwiftUI
import XCTest
@testable import FMClipCore
@testable import FMObjectClip

/// The context menu of an entry row obeys the Finder rule (the bug: "Cmd+A, then right-click > Delete deletes one").
final class ContextMenuTests: XCTestCase {
    var folder: URL!
    var store: HistoryStore!
    var undo: UndoManager!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fm-object-clip-tests-\(UUID().uuidString)")
        store = try HistoryStore(folder: folder)
        for i in 1...4 {
            try store.add(Data("<fmxmlsnippet><Step name=\"RC \(i)\"/></fmxmlsnippet>".utf8), cls: .XMSS,
                          name: "Project RC \(i)", folder: "Project RC")
        }
        try store.add(Data("<fmxmlsnippet><Step name=\"Other\"/></fmxmlsnippet>".utf8), cls: .XMSS, name: "Other")
        _ = try store.makeFolder("Target")
        undo = UndoManager()
        undo.groupsByEvent = false
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func makeModel() -> AppModel {
        let model = AppModel(store: store, watch: false)
        model.undoManager = undo
        model.expandedFolders = ["Project RC"]
        model.noFolderExpanded = false  // only the 4 test entries are visible
        return model
    }

    func testReopeningGroupRestoresOnlyItsPreviousSelection() throws {
        let model = makeModel()
        let id = try XCTUnwrap(model.visibleIDs.first)
        model.click(id, modifiers: [])
        model.toggleGroup("Project RC")
        XCTAssertEqual(model.selectedFolder, "Project RC")
        XCTAssertFalse(model.canDeleteSelection)

        model.toggleGroup("Project RC")
        XCTAssertEqual(model.selected?.id, id)
        XCTAssertNil(model.selectedFolder)

        model.collapseCurrentGroup()
        model.expandCurrentGroup()
        XCTAssertEqual(model.selected?.id, id)

        model.toggleGroup("Project RC")
        model.toggleGroup("Target")
        model.toggleGroup("Project RC")
        XCTAssertNil(model.selection)
    }

    func testEditInfoPreservesConcurrentChangesAndAllowsExplicitClears() throws {
        let model = makeModel()
        let id = try XCTUnwrap(model.visibleIDs.first)
        model.click(id, modifiers: [])
        model.contextFile(id, name: "Before")
        let other = try HistoryStore(folder: folder)

        model.startRename()
        try other.setFileName(ids: [id], name: "CLI update")
        XCTAssertTrue(model.reloadFromDisk())
        model.promptText = ""
        model.finishPrompt()
        XCTAssertNil(store.entry(id: id)?.name)
        XCTAssertEqual(store.entry(id: id)?.fmFile, "CLI update")

        model.startRename()
        try other.rename(id: id, to: "External name")
        model.promptFile = ""
        model.finishPrompt()
        XCTAssertNil(store.entry(id: id)?.fmFile)
        XCTAssertEqual(store.entry(id: id)?.name, "External name")

        model.startRename()
        try other.setFileName(ids: [id], name: "New file", clipName: "New name")
        model.finishPrompt()
        let disk = try HistoryStore(folder: folder)
        XCTAssertEqual(disk.entry(id: id)?.fmFile, "New file")
        XCTAssertEqual(disk.entry(id: id)?.name, "New name")
    }

    func testFileMenuAndOtherPreserveSelectionAndNames() throws {
        let model = makeModel()
        model.selectAll()
        let ids = Set(model.visibleIDs)
        let row = try XCTUnwrap(ids.first)
        let names = model.selectedEntries.map(\.name)
        model.otherFile(row)
        model.promptFile = "Accounts"
        model.finishPrompt()
        XCTAssertEqual(model.fileNames, ["Accounts"])
        XCTAssertEqual(model.selectedEntries.map(\.name), names)
        XCTAssertEqual(model.selectedEntries.compactMap(\.fmFile).count, ids.count)
        model.contextFile(row, name: nil)
        XCTAssertTrue(model.fileNames.isEmpty)
        XCTAssertEqual(model.listSelection.ids, ids)
    }

    func testScriptTypeCountsOnlyWholeScripts() throws {
        let script = "<Script name='A'><Step><Script name='Reference'/></Step></Script>"
        let model = makeModel()
        for (body, expected) in [(script, "Script"), (script + script, "Scripts")] {
            let entry = try store.add(Data("<fmxmlsnippet>\(body)</fmxmlsnippet>".utf8), cls: .XMSC)
            XCTAssertEqual(model.typeLabel(entry), expected)
        }
    }

    func testRightClickInTheSelectionActsOnAllAndKeepsTheSelection() throws {
        let model = makeModel()
        model.selectAll()
        let all = Set(model.visibleIDs)
        XCTAssertEqual(all.count, 4)
        let row = model.visibleIDs[2]

        model.contextClick(row)
        XCTAssertEqual(model.listSelection.ids, all)  // the right-click did not change the selection
        XCTAssertEqual(model.contextDeleteTitle(for: row), "Delete 4 Entries…")
        XCTAssertTrue(model.contextActsOnMany(row))  // Copy, Rename and Save As are disabled

        model.contextDelete(row)
        XCTAssertEqual(model.deleteRequest?.title, "Delete 4 entries?")
        undo.beginUndoGrouping()
        model.confirmDelete()
        undo.endUndoGrouping()
        XCTAssertEqual(try HistoryStore(folder: folder).entries.map(\.name), ["Other"])

        undo.undo()  // one Cmd+Z puts all 4 back
        XCTAssertEqual(try HistoryStore(folder: folder).entries.count, 5)
    }

    func testRightClickOutsideTheSelectionSelectsOnlyThatRow() {
        let model = makeModel()
        let ids = model.visibleIDs
        model.click(ids[0], modifiers: [])
        model.click(ids[1], modifiers: .command)
        XCTAssertEqual(model.listSelection.count, 2)

        model.contextClick(ids[3])
        XCTAssertEqual(model.listSelection.ids, [ids[3]])
        XCTAssertEqual(model.contextDeleteTitle(for: ids[3]), "Delete…")
        XCTAssertFalse(model.contextActsOnMany(ids[3]))

        model.contextDelete(ids[3])
        XCTAssertEqual(model.deleteRequest, .entries(ids: [ids[3]], title: store.entry(id: ids[3])!.displayTitle))
        undo.beginUndoGrouping()
        model.confirmDelete()
        undo.endUndoGrouping()
        XCTAssertEqual(store.entries.count, 4)
        XCTAssertNil(store.entry(id: ids[3]))
    }

    func testTitlesBeforeTheRightClickMatchTheAction() {
        // SwiftUI can build the menu before the right-click: a row outside a multi-selection still shows "Delete".
        let model = makeModel()
        let ids = model.visibleIDs
        model.selectAll()
        model.click(ids[0], modifiers: .command)  // ids[0] is not in the selection now
        XCTAssertEqual(model.contextDeleteTitle(for: ids[0]), "Delete…")
        XCTAssertEqual(model.contextDeleteTitle(for: ids[1]), "Delete 3 Entries…")
    }

    func testMoveToFolderInTheSelectionMovesAll() throws {
        let model = makeModel()
        model.selectAll()
        undo.beginUndoGrouping()
        model.contextMove(model.visibleIDs[1], to: "Target")
        undo.endUndoGrouping()
        let moved = try HistoryStore(folder: folder).entries.filter { $0.folder == "Target" }
        XCTAssertEqual(moved.count, 4)
        XCTAssertEqual(model.listSelection.count, 4)
    }

    func testRenameReopensWithTheSavedNameAfterCancel() throws {
        let model = makeModel()
        let id = try XCTUnwrap(model.visibleIDs.first)
        let name = try XCTUnwrap(store.entry(id: id)?.name)

        model.contextRename(id)
        XCTAssertEqual(model.promptText, name)
        model.prompt = nil

        model.startRename()
        XCTAssertEqual(model.promptText, name)
        model.promptText = "Unsaved edit"
        model.prompt = nil

        model.startRename()
        XCTAssertEqual(model.promptText, name)
    }

    func testCopyRenameSaveDoNothingForMany() {
        let model = makeModel()
        model.selectAll()
        model.contextRename(model.visibleIDs[0])
        XCTAssertNil(model.prompt)
        XCTAssertEqual(model.listSelection.count, 4)
    }

    /// The menu that AppKit opens for a right-click on a row.
    private func rowMenu(_ model: AppModel, _ entry: HistoryEntry) throws -> NSMenu {
        let view = NSHostingView(rootView: Color.gray.frame(width: 200, height: 40)
            .contextMenu { EntryMenu(entry: entry) }.environmentObject(model))
        view.frame = NSRect(x: 0, y: 0, width: 200, height: 40)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 100, y: 20), modifierFlags: [],
                                                     timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                     eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(view.menu(for: event))
        menu.delegate?.menuNeedsUpdate?(menu)
        return menu
    }

    /// The menu that opens shows the targets of now, and its items act on them.
    func testTheRowMenuActsOnTheSelectionWhenItOpens() throws {
        let model = makeModel()
        let entry = try XCTUnwrap(model.filtered.first)
        var menu = try rowMenu(model, entry)
        XCTAssertNotNil(menu.item(withTitle: "Archive"))
        XCTAssertEqual(menu.item(withTitle: "Edit Info…")?.isEnabled, true)

        model.selectAll()
        menu = try rowMenu(model, entry)
        XCTAssertEqual(menu.item(withTitle: "Edit Info…")?.isEnabled, false)
        undo.beginUndoGrouping()
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Archive 4 Entries"))
        undo.endUndoGrouping()
        XCTAssertEqual(store.entries.filter(\.isArchivedEntry).count, 4)
        XCTAssertFalse(try XCTUnwrap(store.entries.first { $0.name == "Other" }).isArchivedEntry)
    }
}
