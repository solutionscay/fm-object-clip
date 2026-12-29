import XCTest
@testable import FMClipCore

final class HistoryTreeTests: XCTestCase {
    func entry(_ id: String, _ cls: FMClass, folder: String? = nil, name: String? = nil) -> HistoryEntry {
        HistoryEntry(id: id, cls: cls, time: "T", title: id, sha256: id, source: "clipboard", name: name, folder: folder)
    }

    lazy var entries = [
        entry("a", .XMSS, folder: "Project A"),
        entry("b", .XMFD, folder: "Project A"),
        entry("c", .XMTB, folder: "Project B"),
        entry("d", .XML2),
        entry("e", .XMFD),
    ]
    let folders = ["Project A", "Project B", "Unused"]

    func ids(_ rows: [TreeRow]) -> [String] { rows.map(\.id) }

    func testCollapsedFoldersShowOnlyTheFolderRows() {
        let rows = HistoryTree.rows(entries: entries, folders: folders, expanded: [], active: false) { _ in true }
        XCTAssertEqual(ids(rows), ["folder:Project A", "folder:Project B", "folder:Unused", "section:no-folder", "entry:d", "entry:e"])
        XCTAssertEqual(rows[0].kind, .folder(name: "Project A", count: 2, expanded: false))
        XCTAssertEqual(rows[2].kind, .folder(name: "Unused", count: 0, expanded: false))  // empty folders show
        XCTAssertEqual(rows[3].kind, .noFolder(count: 2, expanded: true))  // "No Folder" is open by default
        XCTAssertEqual(rows[4].kind, .entry(NumberedEntry(entry: entries[3], number: 1), indented: true))  // each entry is under a group row
    }

    func testExpandedFolderShowsItsEntriesIndented() {
        let rows = HistoryTree.rows(entries: entries, folders: folders, expanded: ["Project A"], active: false) { _ in true }
        XCTAssertEqual(ids(rows), ["folder:Project A", "entry:a", "entry:b", "folder:Project B", "folder:Unused", "section:no-folder", "entry:d", "entry:e"])
        XCTAssertEqual(rows[0].kind, .folder(name: "Project A", count: 2, expanded: true))
        XCTAssertEqual(rows[1].kind, .entry(NumberedEntry(entry: entries[0], number: 1), indented: true))
    }

    func testFilterShowsOnlyFoldersWithAMatchExpanded() {
        let fields = { (e: HistoryEntry) in e.cls == .XMFD }
        let rows = HistoryTree.rows(entries: entries, folders: folders, expanded: [], active: true, matches: fields)
        XCTAssertEqual(ids(rows), ["folder:Project A", "entry:b", "section:no-folder", "entry:e"])  // Project B and Unused have no match
        XCTAssertEqual(rows[0].kind, .folder(name: "Project A", count: 1, expanded: true))  // expanded, count of matches
    }

    func testSearchWithNoMatch() {
        let rows = HistoryTree.rows(entries: entries, folders: folders, expanded: ["Project A"], active: true) { _ in false }
        XCTAssertEqual(rows, [])
    }

    func testEntryWithAnUnknownFolderShowsAtTheTopLevel() {
        let stray = [entry("x", .XMSS, folder: "Gone")]
        let rows = HistoryTree.rows(entries: stray, folders: [], expanded: [], active: false) { _ in true }
        XCTAssertEqual(ids(rows), ["section:no-folder", "entry:x"])
    }

    func testNoFolderGroupCollapsed() {
        let rows = HistoryTree.rows(entries: entries, folders: folders, expanded: [], noFolderExpanded: false, active: false) { _ in true }
        XCTAssertEqual(ids(rows), ["folder:Project A", "folder:Project B", "folder:Unused", "section:no-folder"])
        XCTAssertEqual(rows[3].kind, .noFolder(count: 2, expanded: false))
    }

    func testNoFolderGroupOpensWhileFiltering() {
        let layout = { (e: HistoryEntry) in e.cls == .XML2 }
        let rows = HistoryTree.rows(entries: entries, folders: folders, expanded: [], noFolderExpanded: false, active: true, matches: layout)
        XCTAssertEqual(ids(rows), ["section:no-folder", "entry:d"])
        XCTAssertEqual(rows[0].kind, .noFolder(count: 1, expanded: true))
    }

    func testEmptyNoFolderGroupAcceptsDrops() {
        let inFolders = Array(entries.prefix(3))
        let rows = HistoryTree.rows(entries: inFolders, folders: folders, expanded: [], active: false) { _ in true }
        XCTAssertEqual(rows.last?.kind, .noFolder(count: 0, expanded: true))
    }

    func testFirstRecordControlsArchiveSearchPinsAndNumbering() {
        var first = entry("shared", .XMSS, folder: "A")
        first.title = "Original"
        first.pinned = true
        var later = entry("shared", .XMSS, folder: "B")
        later.title = "Needle"
        later.archived = true
        let peer = entry("peer", .XMSS, folder: "A")
        let input = [first, later, peer]
        let groups = ["A", "B", "A"]
        func rows(archived: Bool, search: String = "") -> [TreeRow.Kind] {
            HistoryTree.rows(entries: input, folders: groups, expanded: Set(groups), active: !search.isEmpty,
                             showArchived: archived) { $0.matchesSearch(search) }.map(\.kind)
        }
        let second = TreeRow.Kind.entry(NumberedEntry(entry: peer, number: 2), indented: true)
        XCTAssertEqual(rows(archived: false), [
            .pinned(count: 1, expanded: true), .shortcut(first),
            .folder(name: "A", count: 2, expanded: true),
            .entry(NumberedEntry(entry: first, number: 1), indented: true), second,
            .folder(name: "B", count: 0, expanded: true), .noFolder(count: 0, expanded: true)
        ])
        XCTAssertTrue(rows(archived: true).isEmpty)
        for archived in [false, true] {
            XCTAssertTrue(rows(archived: archived, search: "Needle").isEmpty)
        }
        XCTAssertEqual(rows(archived: false, search: "peer"), [.folder(name: "A", count: 1, expanded: true), second])
        XCTAssertEqual(input, [first, later, peer])
        XCTAssertEqual(groups, ["A", "B", "A"])
    }

    func testRowIDsAreUniqueAcrossKindsAndDuplicateRecords() {
        var pin = entry("x", .XMSS, folder: "no-folder")
        pin.pinned = true
        let collisions = ["no-folder", "section:pinned", "folder:no-folder", "pin:x", "entry:x"]
        let input = [pin, pin] + collisions.map { entry($0, .XMSS) }
        let rows = HistoryTree.rows(entries: input, folders: ["no-folder", "no-folder"],
                                    expanded: ["no-folder"], active: false) { _ in true }
        XCTAssertEqual(Set(ids(rows)).count, rows.count)
        XCTAssertEqual(rows.map(\.kind).prefix(3), [.pinned(count: 1, expanded: true), .shortcut(pin),
                                                   .folder(name: "no-folder", count: 1, expanded: true)])
        XCTAssertEqual(rows.compactMap(\.entry).map(\.id), [pin.id, pin.id] + collisions)
        XCTAssertEqual(rows.count, collisions.count + 5)
    }
}
