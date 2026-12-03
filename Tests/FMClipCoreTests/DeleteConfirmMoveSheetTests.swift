import XCTest
@testable import FMClipCore
@testable import FMObjectClip

/// Delete Folder with the question and Undo, the "Don’t ask again" switch, and the Move to Folder sheet.
final class DeleteFolderConfirmTests: XCTestCase {
    var folder: URL!
    var store: HistoryStore!
    var undo: UndoManager!
    var defaults: UserDefaults!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fm-object-clip-tests-\(UUID().uuidString)")
        store = try HistoryStore(folder: folder)
        try store.makeFolder("First")
        for i in 1...3 {
            try store.add(Data("<fmxmlsnippet><Step name=\"Job \(i)\"/></fmxmlsnippet>".utf8), cls: .XMSS,
                          name: "Job \(i)", folder: "DR1")
        }
        try store.makeFolder("Last")
        try store.add(Data("<fmxmlsnippet><Step name=\"Loose\"/></fmxmlsnippet>".utf8), cls: .XMSS, name: "Loose")
        undo = UndoManager()
        undo.groupsByEvent = false
        defaults = UserDefaults(suiteName: "fm-object-clip-tests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    func makeModel() -> AppModel {
        let model = AppModel(store: store, watch: false, defaults: defaults)
        model.undoManager = undo
        model.expandedFolders = ["DR1"]
        return model
    }

    func grouped(_ body: () -> Void) {
        undo.beginUndoGrouping()
        body()
        undo.endUndoGrouping()
    }

    func testTheQuestionNamesTheFolderAndCountsItsEntries() {
        let model = makeModel()
        model.requestDeleteFolder("dr1")  // the case of the letters does not matter
        XCTAssertEqual(model.deleteRequest, .folder(name: "DR1", count: 3, archived: false, archivedEntries: 0))
        XCTAssertEqual(model.deleteRequest?.title, "Delete the folder “DR1”?")
        XCTAssertEqual(model.deleteRequest?.message(uncategorized: "Loose Items"),
                       "Its 3 entries move to Loose Items. To put the folder back, select Edit > Undo (Cmd+Z).")
        XCTAssertEqual(store.folders, ["First", "DR1", "Last"])  // nothing changes before the answer
        model.cancelDelete()
        XCTAssertEqual(store.folders, ["First", "DR1", "Last"])
    }

    func testTheQuestionCountsArchivedEntriesApart() throws {
        let job = store.entries.first { $0.name == "Job 1" }!
        try store.setArchived(ids: [job.id], true)
        let model = makeModel()
        model.requestDeleteFolder("DR1")
        XCTAssertEqual(model.deleteRequest, .folder(name: "DR1", count: 3, archived: false, archivedEntries: 1))
        XCTAssertEqual(model.deleteRequest?.message(uncategorized: "U"),
                       "2 entries move to U. 1 archived entry stays in the archive, in no folder. To put the folder back, select Edit > Undo (Cmd+Z).")
        grouped { model.confirmDelete() }
        XCTAssertNil(store.entry(id: job.id)?.folder)
        XCTAssertTrue(store.entry(id: job.id)!.isArchivedEntry)  // it stays in the archive
    }

    func testMessagesForAnEmptyAndAnArchivedFolder() {
        XCTAssertEqual(DeleteRequest.folder(name: "A", count: 0, archived: false, archivedEntries: 0).message(uncategorized: "U"),
                       "The folder is empty. To put the folder back, select Edit > Undo (Cmd+Z).")
        XCTAssertEqual(DeleteRequest.folder(name: "A", count: 1, archived: false, archivedEntries: 0).message(uncategorized: "U"),
                       "Its entry moves to U. To put the folder back, select Edit > Undo (Cmd+Z).")
        XCTAssertEqual(DeleteRequest.folder(name: "A", count: 2, archived: true, archivedEntries: 0).message(uncategorized: "U"),
                       "Its 2 entries stay in the archive, in no folder. To put the folder back, select Edit > Undo (Cmd+Z).")
        XCTAssertEqual(DeleteRequest.folder(name: "A", count: 3, archived: false, archivedEntries: 1).message(uncategorized: "U"),
                       "2 entries move to U. 1 archived entry stays in the archive, in no folder. To put the folder back, select Edit > Undo (Cmd+Z).")
        XCTAssertEqual(DeleteRequest.folder(name: "A", count: 3, archived: false, archivedEntries: 2).message(uncategorized: "U"),
                       "1 entry moves to U. 2 archived entries stay in the archive, in no folder. To put the folder back, select Edit > Undo (Cmd+Z).")
        XCTAssertEqual(DeleteRequest.folder(name: "A", count: 2, archived: false, archivedEntries: 2).message(uncategorized: "U"),
                       "Its 2 entries stay in the archive, in no folder. To put the folder back, select Edit > Undo (Cmd+Z).")
        XCTAssertEqual(DeleteRequest.entries(ids: ["a", "b", "c"], title: "").title, "Delete 3 entries?")
        XCTAssertEqual(DeleteRequest.entries(ids: ["a"], title: "Job").title, "Delete “Job”?")
    }

    func testReturnDeletesEntriesAndCancelsAFolderDelete() {
        // Entries: Delete is the default button (Undo puts them back). A folder: Cancel is the default button.
        XCTAssertTrue(DeleteRequest.entries(ids: ["a"], title: "Job").deleteIsDefault)
        XCTAssertTrue(DeleteRequest.entries(ids: ["a", "b"], title: "").deleteIsDefault)
        XCTAssertFalse(DeleteRequest.folder(name: "A", count: 2, archived: false, archivedEntries: 0).deleteIsDefault)
        XCTAssertFalse(DeleteRequest.folder(name: "A", count: 0, archived: true, archivedEntries: 0).deleteIsDefault)
    }

    func testDeleteFolderThenUndoPutsItBackAtItsPlace() throws {
        let model = makeModel()
        model.requestDeleteFolder("DR1")
        grouped { model.confirmDelete() }
        XCTAssertEqual(store.folders, ["First", "Last"])
        XCTAssertEqual(store.entries.filter { $0.folder == nil }.count, 4)
        XCTAssertEqual(undo.undoActionName, "Delete Folder “DR1”")

        undo.undo()
        XCTAssertEqual(store.folders, ["First", "DR1", "Last"])
        XCTAssertEqual(Set(store.entries.filter { $0.folder == "DR1" }.map(\.name)), ["Job 1", "Job 2", "Job 3"])
        XCTAssertTrue(model.expandedFolders.contains("DR1"))

        undo.redo()
        XCTAssertEqual(store.folders, ["First", "Last"])
    }

    func testUndoKeepsTheArchiveMarks() throws {
        let model = makeModel()
        try store.setFolderArchived("DR1", true)
        let one = store.entries.first { $0.name == "Job 1" }!
        model.refresh()
        model.requestDeleteFolder("DR1")
        XCTAssertEqual(model.deleteRequest, .folder(name: "DR1", count: 3, archived: true, archivedEntries: 0))
        grouped { model.confirmDelete() }
        XCTAssertTrue(store.entries.filter { $0.name?.hasPrefix("Job") == true }.allSatisfy(\.isArchivedEntry))

        undo.undo()
        XCTAssertEqual(store.folders, ["First", "DR1", "Last"])
        XCTAssertEqual(store.archivedFolders, ["DR1"])
        XCTAssertEqual(store.entry(id: one.id)?.folder, "DR1")
        XCTAssertFalse(store.entry(id: one.id)!.isArchivedEntry)  // archived by its folder, as before
    }

    func testFolderDeleteAtTheLimitKeepsTheEntriesOfTheFolder() throws {
        try store.updateSettings { $0.uncategorizedLimit = 10 }
        for i in 1...9 {
            try store.add(Data("<fmxmlsnippet><Step name=\"Fill \(i)\"/></fmxmlsnippet>".utf8), cls: .XMSS, name: "Fill \(i)")
        }
        let model = makeModel()
        XCTAssertEqual(model.uncategorizedCount, 10)
        let jobs = store.entries.filter { $0.folder == "DR1" }
        model.requestDeleteFolder("DR1")
        grouped { model.confirmDelete() }
        // The entries of the folder stay (and their files). The limit deleted the 3 oldest other entries in no folder.
        XCTAssertEqual(store.entries.count, 10)
        for job in jobs {
            XCTAssertNotNil(store.entry(id: job.id))
            XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL(for: job).path))
        }
        XCTAssertNil(store.entries.first { $0.name == "Loose" })

        undo.undo()
        XCTAssertEqual(store.entries.filter { $0.folder == "DR1" }.count, 3)
    }

    func testFolderDeleteKeepsItsNewerEntriesAndTheOldestOthersGo() throws {
        let s = try HistoryStore(folder: folder.appendingPathComponent("newer"), limit: 5)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 1...5 {
            try s.add(Data("<fmxmlsnippet><Step name=\"Old \(i)\"/></fmxmlsnippet>".utf8), cls: .XMSS, name: "Old \(i)",
                      now: start.addingTimeInterval(Double(i)))
        }
        var newer: [HistoryEntry] = []
        for i in 1...3 {
            newer.append(try s.add(Data("<fmxmlsnippet><Step name=\"New \(i)\"/></fmxmlsnippet>".utf8), cls: .XMSS,
                                   name: "New \(i)", folder: "Recent", now: start.addingTimeInterval(Double(10 + i))))
        }
        XCTAssertEqual(s.uncategorizedCount, 5)

        XCTAssertEqual(try s.deleteFolder("Recent"), 3)
        XCTAssertEqual(s.uncategorizedCount, 5)
        for entry in newer {
            XCTAssertNotNil(s.entry(id: entry.id))
            XCTAssertTrue(FileManager.default.fileExists(atPath: s.fileURL(for: entry).path))
        }
        XCTAssertEqual(Set(s.entries.compactMap(\.name)), ["New 1", "New 2", "New 3", "Old 4", "Old 5"])
    }

    func testNoQuestionWhenTheUserTurnedItOff() {
        let model = makeModel()
        model.asksBeforeDelete = false
        grouped { model.requestDeleteFolder("DR1") }
        XCTAssertNil(model.deleteRequest)
        XCTAssertEqual(store.folders, ["First", "Last"])
        undo.undo()
        XCTAssertEqual(store.folders, ["First", "DR1", "Last"])
    }

    func testDoNotAskAgainOnAFolder() {
        let model = makeModel()
        model.requestDeleteFolder("Last")
        grouped { model.confirmDelete(dontAskAgain: true) }
        XCTAssertFalse(model.asksBeforeDelete)
        XCTAssertEqual(store.folders, ["First", "DR1"])
    }

    func testArchiveBouncesTheToolbarButtonAndEachChangeTaps() {
        let model = makeModel()
        let id = store.entries.first { $0.name == "Loose" }!.id
        grouped { model.setArchived(ids: [id], true) }
        XCTAssertEqual(model.archiveBounce, 1)
        XCTAssertEqual(model.changeTick, 1)
        model.showArchived = true
        grouped { model.unarchive(ids: [id]) }
        XCTAssertEqual(model.archiveBounce, 1)  // no bounce for an unarchive
        XCTAssertEqual(model.changeTick, 2)
        grouped { model.setFolderArchived("Last", true) }
        XCTAssertEqual(model.archiveBounce, 2)
    }
}

final class MoveTargetsTests: XCTestCase {
    let folders = ["A", "B", "C", "D", "E", "F", "G"]

    func names(_ list: [MoveTarget]) -> [String] { list.map { $0.folder ?? "-" } }

    func testRecentFoldersComeFirstThenTheOthersThenUncategorized() {
        let r = MoveTargets.items(folders: folders, recent: ["C", "Gone", "A"], query: "", uncategorized: "Uncategorized",
                                  current: ["B"])
        XCTAssertEqual(names(r.recent), ["C", "A"])  // a recent folder that does not exist now is skipped
        XCTAssertEqual(names(r.others), ["D", "E", "F", "G", "-"])  // B has all the entries: not in the list
    }

    func testAtMostFiveRecentFolders() {
        let r = MoveTargets.items(folders: folders, recent: ["G", "F", "E", "D", "C", "B"], query: "", uncategorized: "U",
                                  current: [nil])
        XCTAssertEqual(names(r.recent), ["G", "F", "E", "D", "C"])
        XCTAssertEqual(names(r.others), ["A", "B"])  // all the entries are in no folder: no uncategorized item
    }

    func testTheSearchFiltersFoldersAndUncategorized() {
        let list = ["Invoices", "CRM", "Snippets old", "snip"]
        let r = MoveTargets.items(folders: list, recent: ["snip"], query: " SNIP ", uncategorized: "Uncategorized",
                                  current: ["CRM"])
        XCTAssertEqual(names(r.recent), ["snip"])
        XCTAssertEqual(names(r.others), ["Snippets old"])
        let u = MoveTargets.items(folders: list, recent: [], query: "uncat", uncategorized: "Uncategorized", current: ["CRM"])
        XCTAssertEqual(u.others, [.uncategorized])
    }

    func testEntriesFromManyGroupsShowAllTargets() {
        let r = MoveTargets.items(folders: ["A", "B"], recent: [], query: "", uncategorized: "U", current: ["A", nil])
        XCTAssertEqual(names(r.others), ["A", "B", "-"])
    }

    func testNotingPutsTheFolderFirstOnce() {
        XCTAssertEqual(MoveTargets.noting("B", in: ["A", "B", "C"]), ["B", "A", "C"])
        XCTAssertEqual(MoveTargets.noting("Z", in: (1...10).map(String.init), max: 10).count, 10)
        XCTAssertEqual(MoveTargets.noting("Z", in: (1...10).map(String.init), max: 10).first, "Z")
    }
}

final class MoveSheetModelTests: XCTestCase {
    var folder: URL!
    var store: HistoryStore!
    var model: AppModel!
    var defaults: UserDefaults!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fm-object-clip-tests-\(UUID().uuidString)")
        store = try HistoryStore(folder: folder)
        for name in ["CRM", "Invoices", "Old"] { try store.makeFolder(name) }
        try store.setFolderArchived("Old", true)
        for i in 1...3 {
            try store.add(Data("<fmxmlsnippet><Step name=\"M \(i)\"/></fmxmlsnippet>".utf8), cls: .XMSS, name: "M \(i)")
        }
        defaults = UserDefaults(suiteName: "fm-object-clip-tests-\(UUID().uuidString)")
        model = AppModel(store: store, watch: false, defaults: defaults)
        model.expandedFolders = []
        model.noFolderExpanded = true
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    func testTheSheetMovesTheSelectedEntriesAndRemembersTheFolder() {
        model.selectAll()
        model.startMoveSelected()
        XCTAssertEqual(model.moveRequest?.heading, "Move 3 entries to:")
        let items = model.moveSheetItems(query: "")
        XCTAssertEqual(items.recent, [])
        XCTAssertEqual(items.others, [.folder("CRM"), .folder("Invoices")])  // no archived folder in the main list

        model.finishMove(to: .folder("Invoices"))
        XCTAssertNil(model.moveRequest)
        XCTAssertEqual(store.entries.filter { $0.folder == "Invoices" }.count, 3)
        XCTAssertEqual(model.listSelection.count, 3)  // the entries stay selected, in their open folder
        XCTAssertTrue(model.expandedFolders.contains("Invoices"))
        XCTAssertEqual(model.recentFolders, ["Invoices"])
        XCTAssertEqual(defaults.stringArray(forKey: AppModel.recentFoldersKey), ["Invoices"])

        // The next time: the recent folder first, the folder of the entries is not offered, the group is.
        model.startMoveSelected()
        let next = model.moveSheetItems(query: "")
        XCTAssertEqual(next.recent, [])
        XCTAssertEqual(next.others, [.folder("CRM"), .uncategorized])
        model.finishMove(to: .uncategorized)
        XCTAssertEqual(store.entries.filter { $0.folder == nil }.count, 3)
        XCTAssertEqual(model.recentFolders, ["Invoices"])  // the group is not a recent folder
    }

    func testOneEntryHeadingAndCancel() {
        model.selection = model.visibleIDs.first
        model.startMoveSelected()
        XCTAssertEqual(model.moveRequest?.heading, "Move “M 3” to:")
        model.moveRequest = nil  // Cancel or Escape
        XCTAssertTrue(store.entries.allSatisfy { $0.folder == nil })
    }

    func testContextMenuUsesTheFinderRule() {
        let ids = model.visibleIDs
        model.selectAll()
        model.contextStartMove(ids[1])
        XCTAssertEqual(model.moveRequest?.ids.count, 3)
        model.click(ids[0], modifiers: [])
        model.contextStartMove(ids[2])
        XCTAssertEqual(model.moveRequest?.ids, [ids[2]])
    }

    func testRecentMoveTargetsSkipArchivedAndRenamedFolders() {
        model.recentFolders = ["Old", "CRM", "Gone"]
        XCTAssertEqual(model.recentMoveTargets, ["CRM"])
        model.startRenameFolder("CRM")
        model.promptText = "Clients"
        model.finishPrompt()
        XCTAssertEqual(model.recentFolders, ["Old", "Clients", "Gone"])
        XCTAssertEqual(model.recentMoveTargets, ["Clients"])
    }

    func testNewFolderFromTheSheetAsksForTheNameWithTheSearchText() {
        model.selectAll()
        model.startMoveSelected()
        let ids = model.moveRequest!.ids
        model.moveToNewFolder(name: "DR9")
        XCTAssertNil(model.moveRequest)
        let shown = expectation(description: "prompt")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { shown.fulfill() }
        wait(for: [shown], timeout: 2)
        XCTAssertEqual(model.promptText, "DR9")
        guard case .newFolder(let moving) = model.prompt else { return XCTFail("no New Folder prompt") }
        XCTAssertEqual(moving, ids)
        model.finishPrompt()
        XCTAssertEqual(store.entries.filter { $0.folder == "DR9" }.count, 3)
        XCTAssertEqual(model.recentFolders, ["DR9"])
    }

    func testDragOfASelectedRowMovesAllTheSelectedEntries() {
        let ids = model.visibleIDs
        model.click(ids[0], modifiers: [])
        model.click(ids[1], modifiers: .command)
        XCTAssertEqual(Set(model.dragIDs(for: ids[1])), Set(ids[0...1]))
        XCTAssertEqual(model.dragIDs(for: ids[2]), [ids[2]])  // a row outside the selection drags alone

        let text = model.dragIDs(for: ids[0]).joined(separator: "\n")
        XCTAssertEqual(AppModel.droppedIDs(text + "\n\n"), model.dragIDs(for: ids[0]))
        XCTAssertEqual(AppModel.droppedIDs(ids[2]), [ids[2]])  // the old one-id drag text still works
        model.move(ids: AppModel.droppedIDs(text), to: "CRM")
        XCTAssertEqual(store.entries.filter { $0.folder == "CRM" }.count, 2)
        XCTAssertEqual(model.recentFolders, ["CRM"])
    }
}
