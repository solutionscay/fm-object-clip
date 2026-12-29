import AppKit
import XCTest
@testable import FMClipCore
@testable import FMObjectClip

/// The archive: archived entries and archived folders, in the store, the tree, the backup and the window model.
final class ArchiveTests: XCTestCase {
    var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fm-object-clip-tests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    func xml(_ i: Int) -> Data {
        Data("<fmxmlsnippet><Step name=\"Step \(i)\"/></fmxmlsnippet>".utf8)
    }

    var archivedFoldersFile: URL { folder.appendingPathComponent("archived-folders.json") }

    // MARK: - Store

    func testArchiveEntriesKeepsFolderNameAndBytes() throws {
        let store = try HistoryStore(folder: folder)
        let a = try store.add(xml(1), cls: .XMSS, name: "One", folder: "DR1")
        let b = try store.add(xml(2), cls: .XMSS)
        let changed = try store.setArchived(ids: [a.id, b.id, "no-such-id"], true)
        XCTAssertEqual(Set(changed.map(\.id)), [a.id, b.id])
        XCTAssertEqual(store.entry(id: a.id)?.folder, "DR1")
        XCTAssertEqual(store.entry(id: a.id)?.name, "One")
        XCTAssertEqual(try store.data(for: store.entry(id: a.id)!), xml(1))
        XCTAssertTrue(store.isArchived(store.entry(id: b.id)!))
        // A second archive changes nothing.
        XCTAssertEqual(try store.setArchived(ids: [a.id], true), [])

        // The flag stays after the store opens again, and is not in the index for an active entry.
        let again = try HistoryStore(folder: folder)
        XCTAssertEqual(again.entry(id: a.id)?.archived, true)
        try again.setArchived(ids: [a.id], false)
        let index = try String(contentsOf: folder.appendingPathComponent("index.json"))
        XCTAssertEqual(index.components(separatedBy: "\"archived\"").count - 1, 1)  // only b
    }

    func testArchiveFolderRenameAndDelete() throws {
        let store = try HistoryStore(folder: folder)
        let e = try store.add(xml(1), cls: .XMSS, folder: "DR1")
        try store.makeFolder("DR2")
        XCTAssertEqual(try store.setFolderArchived("dr1", true), "DR1")
        XCTAssertEqual(store.archivedFolders, ["DR1"])
        XCTAssertTrue(store.isFolderArchived("DR1"))
        XCTAssertTrue(store.isArchived(store.entry(id: e.id)!))  // the entry of an archived folder is archived
        XCTAssertNil(store.entry(id: e.id)?.archived)  // with no flag of its own
        XCTAssertEqual(store.folders, ["DR1", "DR2"])  // folders.json keeps its format and the order
        XCTAssertTrue(FileManager.default.fileExists(atPath: archivedFoldersFile.path))

        try store.renameFolder("DR1", to: "DR1 done")
        XCTAssertEqual(store.archivedFolders, ["DR1 done"])
        XCTAssertEqual(try HistoryStore(folder: folder).archivedFolders, ["DR1 done"])

        // A deleted archived folder: its entries stay archived, in no folder.
        try store.deleteFolder("DR1 done")
        XCTAssertEqual(store.archivedFolders, [])
        XCTAssertNil(store.entry(id: e.id)?.folder)
        XCTAssertEqual(store.entry(id: e.id)?.archived, true)
        // With no archived folder, the file goes.
        XCTAssertFalse(FileManager.default.fileExists(atPath: archivedFoldersFile.path))

        XCTAssertThrowsError(try store.setFolderArchived("nope", true)) {
            XCTAssertEqual($0 as? HistoryStore.FolderError, .notFound("nope"))
        }
    }

    func testUnarchiveFolder() throws {
        let store = try HistoryStore(folder: folder)
        try store.makeFolder("DR1")
        try store.setFolderArchived("DR1", true)
        try store.setFolderArchived("DR1", false)
        XCTAssertEqual(store.archivedFolders, [])
        XCTAssertFalse(store.isFolderArchived("DR1"))
    }

    func testUnknownArchivedFolderNamesAreIgnored() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"["DR1", "Gone"]"#.utf8).write(to: archivedFoldersFile)
        try Data(#"["DR1"]"#.utf8).write(to: folder.appendingPathComponent("folders.json"))
        let store = try HistoryStore(folder: folder)
        XCTAssertEqual(store.archivedFolders, ["DR1"])
    }

    func testLimitDoesNotCountOrDeleteArchivedEntries() throws {
        let store = try HistoryStore(folder: folder, limit: 2)
        let old = try store.add(xml(1), cls: .XMSS, now: Date(timeIntervalSince1970: 1))
        try store.setArchived(ids: [old.id], true)
        XCTAssertEqual(store.uncategorizedCount, 0)
        var added: [HistoryEntry] = []
        for i in 2...5 { added.append(try store.add(xml(i), cls: .XMSS, now: Date(timeIntervalSince1970: Double(i)))) }
        XCTAssertNotNil(store.entry(id: old.id))  // the oldest entry stays: it is archived
        XCTAssertEqual(store.uncategorizedCount, 2)
        XCTAssertEqual(store.entries.count, 3)

        // An unarchive (also the Undo of Archive) applies the limit, but never deletes the entry that it puts back:
        // the oldest other uncategorized entry goes.
        try store.setArchived(ids: [old.id], false)
        XCTAssertNotNil(store.entry(id: old.id))
        XCTAssertNil(store.entry(id: added[2].id))
        XCTAssertNotNil(store.entry(id: added[3].id))
        XCTAssertEqual(store.uncategorizedCount, 2)
    }

    func testModelUndoOfArchiveAtTheLimitKeepsTheEntry() throws {
        let store = try HistoryStore(folder: folder, limit: 2)
        let old = try store.add(xml(1), cls: .XMSS, now: Date(timeIntervalSince1970: 1))
        let mid = try store.add(xml(2), cls: .XMSS, now: Date(timeIntervalSince1970: 2))
        let model = AppModel(store: store, watch: false)
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo
        undo.beginUndoGrouping()
        model.setArchived(ids: [old.id], true)
        undo.endUndoGrouping()
        // A new capture fills the uncategorized group again, then Undo puts the archived entry back.
        let newer = try store.add(xml(3), cls: .XMSS, now: Date(timeIntervalSince1970: 3))
        undo.undo()
        XCTAssertNotNil(store.entry(id: old.id))
        XCTAssertFalse(store.isArchived(store.entry(id: old.id)!))
        XCTAssertNil(store.entry(id: mid.id))  // the oldest other uncategorized entry goes
        XCTAssertNotNil(store.entry(id: newer.id))
        XCTAssertEqual(store.uncategorizedCount, 2)
    }

    func testMoveToNoFolderAtTheLimitKeepsTheMovedEntry() throws {
        let store = try HistoryStore(folder: folder, limit: 1)
        let old = try store.add(xml(1), cls: .XMSS, folder: "DR1", now: Date(timeIntervalSince1970: 1))
        let other = try store.add(xml(2), cls: .XMSS, now: Date(timeIntervalSince1970: 2))
        try store.move(ids: [old.id], to: nil)
        XCTAssertNotNil(store.entry(id: old.id))
        XCTAssertNil(store.entry(id: other.id))
        XCTAssertEqual(store.uncategorizedCount, 1)
    }

    func testCaptureOfAnArchivedObjectPutsItBackInTheMainList() throws {
        let store = try HistoryStore(folder: folder)
        let a = try store.add(xml(1), cls: .XMSS)
        try store.setArchived(ids: [a.id], true)
        let again = try store.add(xml(1), cls: .XMSS)
        XCTAssertEqual(again.id, a.id)
        XCTAssertNil(again.archived)

        // In an archived folder: the folder comes back too.
        let b = try store.add(xml(2), cls: .XMSS, folder: "DR1")
        try store.setFolderArchived("DR1", true)
        try store.add(xml(2), cls: .XMSS)
        XCTAssertFalse(store.isFolderArchived("DR1"))
        XCTAssertFalse(store.isArchived(store.entry(id: b.id)!))

        // A new object with --folder of an archived folder: the folder comes back.
        try store.setFolderArchived("DR1", true)
        try store.add(xml(3), cls: .XMSS, folder: "DR1")
        XCTAssertFalse(store.isFolderArchived("DR1"))
    }

    func testCopyFromTheArchiveDoesNotUnarchive() throws {
        let store = try HistoryStore(folder: folder)
        let a = try store.add(xml(1), cls: .XMSS)
        try store.setArchived(ids: [a.id], true)
        let board = NSPasteboard(name: NSPasteboard.Name("fm-object-clip-tests-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        try store.copy(store.entry(id: a.id)!, to: board)
        // FileMaker Pro writes the clipboard again when you paste: the entry stays archived.
        try store.add(xml(1), cls: .XMSS)
        XCTAssertEqual(store.entry(id: a.id)?.archived, true)
    }

    func testQueryByArchiveScope() throws {
        let store = try HistoryStore(folder: folder)
        let a = try store.add(xml(1), cls: .XMSS)
        let b = try store.add(xml(2), cls: .XMSS, folder: "DR1")
        let c = try store.add(xml(3), cls: .XMSS)
        try store.setArchived(ids: [a.id], true)
        try store.setFolderArchived("DR1", true)
        XCTAssertEqual(store.query(archive: .active).map(\.id), [c.id])
        XCTAssertEqual(Set(store.query(archive: .archived).map(\.id)), [a.id, b.id])
        XCTAssertEqual(store.query().count, 3)  // the default keeps all the entries
    }

    // MARK: - Tree

    func entry(_ id: String, folder: String? = nil, archived: Bool = false) -> HistoryEntry {
        HistoryEntry(id: id, cls: .XMSS, time: "T", title: id, sha256: id, source: "clipboard", name: nil, folder: folder,
                     archived: archived ? true : nil)
    }

    func testTreeMainListHidesArchivedItems() {
        let entries = [entry("a", folder: "A"), entry("b", folder: "A", archived: true), entry("c", folder: "Old"),
                       entry("d"), entry("e", archived: true)]
        let rows = HistoryTree.rows(entries: entries, folders: ["A", "Old", "Empty"], expanded: ["A", "Old"],
                                    active: false, archivedFolders: ["Old"], showArchived: false) { _ in true }
        XCTAssertEqual(rows.map(\.id), ["folder:A", "entry:a", "folder:Empty", "section:no-folder", "entry:d"])
        XCTAssertEqual(rows[0].kind, .folder(name: "A", count: 1, expanded: true))
    }

    func testTreeArchiveViewShowsOnlyArchivedItems() {
        let entries = [entry("a", folder: "A"), entry("b", folder: "A", archived: true), entry("c", folder: "Old"),
                       entry("d"), entry("e", archived: true), entry("f", folder: "B")]
        let rows = HistoryTree.rows(entries: entries, folders: ["A", "B", "Old", "Old empty"], expanded: ["A", "Old"],
                                    active: false, archivedFolders: ["Old", "Old empty"], showArchived: true) { _ in true }
        // The archived folders first (also empty), then the active folders with archived entries, then no folder.
        XCTAssertEqual(rows.map(\.id), ["folder:Old", "entry:c", "folder:Old empty", "folder:A", "entry:b", "section:no-folder", "entry:e"])
    }

    // MARK: - Backup

    func testBackupKeepsTheArchive() throws {
        let store = try HistoryStore(folder: folder)
        let a = try store.add(xml(1), cls: .XMSS)
        try store.add(xml(2), cls: .XMSS, folder: "Old")
        try store.makeFolder("Live")
        try store.setArchived(ids: [a.id], true)
        try store.setFolderArchived("Old", true)
        let data = try store.makeBackup().encoded()
        let backup = try Backup.decode(data)
        XCTAssertEqual(backup.archivedFolders, ["Old"])
        XCTAssertEqual(backup.items.first { $0.entry.id == a.id }?.entry.archived, true)

        // Replace: the archive comes back.
        let other = try HistoryStore(folder: folder.appendingPathComponent("other"))
        try other.replace(with: backup)
        XCTAssertEqual(other.archivedFolders, ["Old"])
        XCTAssertEqual(other.entry(id: a.id)?.archived, true)

        // Merge: a new folder keeps its state from the backup; a folder that exists keeps its own state.
        let merged = try HistoryStore(folder: folder.appendingPathComponent("merged"))
        try merged.makeFolder("Live")
        try merged.merge(backup)
        XCTAssertEqual(merged.archivedFolders, ["Old"])
        XCTAssertFalse(merged.isFolderArchived("Live"))
    }

    func testBackupFromAnEarlierVersionHasNoArchive() throws {
        let json = #"{"format":"fm-object-clip-backup","version":1,"created":"","folders":["A"],"settings":null,"entries":[]}"#
        let backup = try Backup.decode(Data(json.utf8))
        XCTAssertEqual(backup.archivedFolders, [])
    }

    // MARK: - Window model

    func testModelArchiveUndoAndViews() throws {
        let store = try HistoryStore(folder: folder)
        let a = try store.add(xml(1), cls: .XMSS, folder: "DR1")
        let b = try store.add(xml(2), cls: .XMSS)
        let undo = UndoManager()
        undo.groupsByEvent = false
        let model = AppModel(store: store, watch: false)
        model.undoManager = undo
        model.expandedFolders = ["DR1"]

        model.selection = b.id
        XCTAssertEqual(model.archiveMenuTitle, "Archive")
        undo.beginUndoGrouping()
        model.archiveSelected()
        undo.endUndoGrouping()
        XCTAssertEqual(store.entry(id: b.id)?.archived, true)
        XCTAssertFalse(model.visibleIDs.contains(b.id))
        XCTAssertNil(model.selection)  // the archived entry left the list
        XCTAssertEqual(undo.undoActionName, "Archive “\(b.displayTitle)”")
        undo.undo()
        XCTAssertNil(store.entry(id: b.id)?.archived)
        XCTAssertTrue(model.visibleIDs.contains(b.id))

        undo.beginUndoGrouping()
        model.setFolderArchived("DR1", true)
        undo.endUndoGrouping()
        XCTAssertFalse(model.visibleIDs.contains(a.id))
        XCTAssertEqual(model.moveTargets, [])  // the main list never offers an archived folder
        model.showArchived = true
        XCTAssertEqual(model.visibleIDs, [a.id])
        XCTAssertEqual(model.moveTargets, ["DR1"])
        // Unarchive of an entry in an archived folder can act: it moves the entry to the uncategorized group.
        model.selection = a.id
        XCTAssertTrue(model.canArchiveSelection)
        XCTAssertEqual(model.archiveMenuTitle, "Unarchive")
        undo.undo()
        XCTAssertFalse(model.isFolderArchived("DR1"))
        XCTAssertEqual(model.visibleIDs, [])
    }

    // MARK: - Unarchive of an entry in an archived folder

    func testUnarchiveEntryInArchivedFolderMovesItToUncategorized() throws {
        let store = try HistoryStore(folder: folder)
        let a = try store.add(xml(1), cls: .XMSS, name: "In folder", folder: "DR1")
        let b = try store.add(xml(2), cls: .XMSS, name: "Also in folder", folder: "DR1")
        let loose = try store.add(xml(3), cls: .XMSS, name: "Loose")
        try store.setArchived(ids: [loose.id], true)
        try store.setFolderArchived("DR1", true)

        let result = try store.unarchive(ids: [a.id, loose.id, "no-such-id"])
        XCTAssertEqual(Set(result.changed.map(\.id)), [a.id, loose.id])
        XCTAssertEqual(result.movedToUncategorized.map(\.entry.id), [a.id])
        XCTAssertEqual(result.movedToUncategorized.map(\.from), ["DR1"])
        XCTAssertNil(store.entry(id: a.id)?.folder)
        XCTAssertNil(store.entry(id: a.id)?.archived)
        XCTAssertFalse(store.isArchived(store.entry(id: a.id)!))
        XCTAssertNil(store.entry(id: loose.id)?.archived)
        // The folder and its other entries stay archived.
        XCTAssertTrue(store.isFolderArchived("DR1"))
        XCTAssertEqual(store.entry(id: b.id)?.folder, "DR1")
        XCTAssertTrue(store.isArchived(store.entry(id: b.id)!))

        // The change is on disk.
        let again = try HistoryStore(folder: folder)
        XCTAssertNil(again.entry(id: a.id)?.folder)
        XCTAssertEqual(again.archivedFolders, ["DR1"])

        // Restore puts the entries back as they were.
        try store.restoreArchiveState(result.previous)
        XCTAssertEqual(store.entry(id: a.id)?.folder, "DR1")
        XCTAssertNil(store.entry(id: a.id)?.archived)
        XCTAssertTrue(store.isArchived(store.entry(id: a.id)!))
        XCTAssertEqual(store.entry(id: loose.id)?.archived, true)
        XCTAssertNil(store.entry(id: loose.id)?.folder)
    }

    func testUnarchiveOfAnEntryArchivedItselfInAnArchivedFolder() throws {
        // The entry was archived first, then its folder. Unarchive moves it out and clears its own mark; Undo
        // puts back both.
        let store = try HistoryStore(folder: folder)
        let a = try store.add(xml(1), cls: .XMSS, folder: "DR1")
        try store.setArchived(ids: [a.id], true)
        try store.setFolderArchived("DR1", true)
        let result = try store.unarchive(ids: [a.id])
        XCTAssertEqual(result.movedToUncategorized.map(\.entry.id), [a.id])
        XCTAssertNil(store.entry(id: a.id)?.folder)
        XCTAssertNil(store.entry(id: a.id)?.archived)
        try store.restoreArchiveState(result.previous)
        XCTAssertEqual(store.entry(id: a.id)?.folder, "DR1")
        XCTAssertEqual(store.entry(id: a.id)?.archived, true)
    }

    func testUnarchiveSkipsActiveEntriesAndKeepsTheEntriesItPutsBack() throws {
        let store = try HistoryStore(folder: folder, limit: 2)
        let old = try store.add(xml(1), cls: .XMSS, folder: "DR1")
        try store.setFolderArchived("DR1", true)
        let n1 = try store.add(xml(2), cls: .XMSS)
        let n2 = try store.add(xml(3), cls: .XMSS)
        XCTAssertTrue(try store.unarchive(ids: [n1.id]).changed.isEmpty)  // not archived: nothing to do
        // The limit is 2 and the moved entry is the oldest: the limit deletes another uncategorized entry, not it.
        try store.unarchive(ids: [old.id])
        XCTAssertNotNil(store.entry(id: old.id))
        XCTAssertNil(store.entry(id: old.id)?.folder)
        XCTAssertEqual(store.uncategorizedCount, 2)
        XCTAssertNil(store.entry(id: n1.id))
        XCTAssertNotNil(store.entry(id: n2.id))
    }

    func testRestoreMakesADeletedFolderAgain() throws {
        let store = try HistoryStore(folder: folder)
        let a = try store.add(xml(1), cls: .XMSS, folder: "DR1")
        let b = try store.add(xml(2), cls: .XMSS, folder: "DR1")
        try store.setFolderArchived("DR1", true)
        let result = try store.unarchive(ids: [a.id])
        try store.delete(ids: [b.id])
        try store.deleteFolder("DR1")
        try store.restoreArchiveState(result.previous)
        XCTAssertEqual(store.entry(id: a.id)?.folder, "DR1")
        XCTAssertTrue(store.folders.contains("DR1"))
    }

    func testModelUnarchiveInArchivedFolderShowsNoteAndUndoes() throws {
        let store = try HistoryStore(folder: folder)
        let a = try store.add(xml(1), cls: .XMSS, name: "Entry A", folder: "DR1")
        let b = try store.add(xml(2), cls: .XMSS, folder: "DR1")
        try store.setFolderArchived("DR1", true)
        let undo = UndoManager()
        undo.groupsByEvent = false
        let model = AppModel(store: store, watch: false)
        model.undoManager = undo
        model.showArchived = true
        model.expandedFolders = ["DR1"]
        XCTAssertEqual(Set(model.visibleIDs), [a.id, b.id])

        XCTAssertEqual(model.contextArchiveTitle(for: a.id), "Unarchive")
        XCTAssertTrue(model.contextCanArchive(a.id))
        undo.beginUndoGrouping()
        model.contextArchive(a.id)
        undo.endUndoGrouping()
        XCTAssertNil(store.entry(id: a.id)?.folder)
        XCTAssertTrue(model.isFolderArchived("DR1"))
        XCTAssertEqual(model.notice, "Moved to Uncategorized")
        XCTAssertEqual(model.visibleIDs, [b.id])  // a.id left the archive view
        XCTAssertEqual(undo.undoActionName, "Unarchive “Entry A”")

        undo.undo()
        XCTAssertEqual(store.entry(id: a.id)?.folder, "DR1")
        XCTAssertTrue(model.isArchived(store.entry(id: a.id)!))
        XCTAssertEqual(Set(model.visibleIDs), [a.id, b.id])

        undo.redo()
        XCTAssertNil(store.entry(id: a.id)?.folder)
        XCTAssertFalse(model.isArchived(store.entry(id: a.id)!))

        // The note uses the label of the group from Settings, and counts the entries.
        model.setUncategorizedName("Loose")
        undo.beginUndoGrouping()
        model.selection = b.id
        model.archiveSelected()
        undo.endUndoGrouping()
        XCTAssertEqual(model.notice, "Moved to Loose")
    }

    func testModelUnarchiveOfAnArchivedEntryShowsNoNote() throws {
        let store = try HistoryStore(folder: folder)
        let a = try store.add(xml(1), cls: .XMSS)
        try store.setArchived(ids: [a.id], true)
        let model = AppModel(store: store, watch: false)
        model.showArchived = true
        model.selection = a.id
        model.archiveSelected()
        XCTAssertNil(store.entry(id: a.id)?.archived)
        XCTAssertNil(model.notice)
    }

    func testCLIUnarchiveSaysMovedToUncategorized() throws {
        let cli = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("fmclip")
        guard FileManager.default.isExecutableFile(atPath: cli.path) else { throw XCTSkip("fmclip is not built") }
        let store = try HistoryStore(folder: folder)
        let a = try store.add(xml(1), cls: .XMSS, folder: "DR1")
        let b = try store.add(xml(2), cls: .XMSS, folder: "DR1")
        try store.setFolderArchived("DR1", true)

        func run(_ args: [String]) throws -> String {
            let p = Process()
            p.executableURL = cli
            p.arguments = ["--history", folder.path] + args
            let out = Pipe()
            p.standardOutput = out
            try p.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus, 0)
            return String(decoding: data, as: UTF8.self)
        }

        let text = try run(["unarchive", a.id])
        XCTAssertTrue(text.hasPrefix(a.id + "\t"), text)
        XCTAssertTrue(text.contains("\t-\t"), text)  // no folder now
        XCTAssertTrue(text.contains("moved to Uncategorized (the folder DR1 stays archived)"), text)

        let json = try run(["--json", "unarchive", b.id])
        let list = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        XCTAssertEqual(list.first?["movedFrom"] as? String, "DR1")
        XCTAssertTrue(list.first?["folder"] is NSNull)
        XCTAssertEqual(list.first?["archived"] as? Bool, false)

        let check = try HistoryStore(folder: folder)
        XCTAssertTrue(check.isFolderArchived("DR1"))
        XCTAssertNil(check.entry(id: a.id)?.folder)
    }

    func testModelMoveFolderStepsOverTheOtherView() throws {
        let store = try HistoryStore(folder: folder)
        for name in ["A", "B", "C"] { try store.makeFolder(name) }
        try store.setFolderArchived("B", true)
        let model = AppModel(store: store, watch: false)
        XCTAssertEqual(model.orderedFolders, ["A", "C"])
        XCTAssertTrue(model.canMoveFolder("C", by: -1))
        model.moveFolder("C", by: -1)
        XCTAssertEqual(model.folders, ["C", "A", "B"])
        XCTAssertFalse(model.canMoveFolder("C", by: -1))
        model.showArchived = true
        XCTAssertEqual(model.orderedFolders, ["B"])
        XCTAssertFalse(model.canMoveFolder("B", by: 1))
    }

    func testCopyNameAndPage() throws {
        let store = try HistoryStore(folder: folder)
        let a = try store.add(xml(1), cls: .XMSS, name: "Invoice - Create PDF")
        let model = AppModel(store: store, watch: false)
        let board = NSPasteboard(name: NSPasteboard.Name("fm-object-clip-tests-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        model.copyName(a, to: board)
        XCTAssertEqual(board.string(forType: .string), "Invoice - Create PDF")
        XCTAssertNil(board.data(forType: FMClass.XMSS.pasteboardType))  // only the name, as plain text
        XCTAssertEqual(model.nameCopiedID, a.id)

        XCTAssertEqual(model.page, .history)
        model.showSettings()
        XCTAssertEqual(model.page, .settings)
        model.showHistory()
        XCTAssertEqual(model.page, .history)
    }

    func testObjectNames() {
        XCTAssertEqual(FMClass.allCases.map(\.objectName), ["Script Steps", "Tables", "Fields", "Layout Objects", "Script"])
    }
}
