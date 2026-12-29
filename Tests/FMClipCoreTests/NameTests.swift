import AppKit
import XCTest
@testable import FMClipCore
@testable import FMObjectClip

final class NameTests: XCTestCase {
    var folder: URL!
    var pasteboard: NSPasteboard!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fm-object-clip-tests-\(UUID().uuidString)")
        pasteboard = NSPasteboard(name: NSPasteboard.Name("fm-object-clip-tests-\(UUID().uuidString)"))
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        pasteboard.releaseGlobally()
    }

    func indexItems() throws -> [[String: String]] {
        (try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("index.json"))) as! [[String: Any]]).map { $0.mapValues { "\($0)" } }
    }

    func testAddWithName() throws {
        let data = Samples.data(for: .XMSS)
        let store = try HistoryStore(folder: folder)
        let e = try store.add(data, cls: .XMSS, name: "  Count contacts – no email \n")
        XCTAssertEqual(e.name, "Count contacts – no email")  // trimmed
        XCTAssertEqual(e.displayTitle, "Count contacts – no email")
        XCTAssertTrue(e.title.hasPrefix("# PURPOSE"))  // the automatic title stays
        XCTAssertEqual(try Data(contentsOf: store.fileURL(for: e)), data)  // the name does not change the bytes
        XCTAssertEqual(try indexItems()[0]["name"], "Count contacts – no email")
        XCTAssertEqual(try HistoryStore(folder: folder).entries[0].name, "Count contacts – no email")
    }

    func testAddWithoutName() throws {
        let store = try HistoryStore(folder: folder)
        let e = try store.add(Samples.data(for: .XML2), cls: .XML2, name: "   ")  // an empty name is no name
        XCTAssertNil(e.name)
        XCTAssertEqual(e.displayTitle, "4 layout objects")
        XCTAssertNil(try indexItems()[0]["name"])
    }

    func testToolbarAndViewMenuFilters() throws {
        XCTAssertEqual(AppModel.filters.map { $0?.label ?? "All" }, ["All", "Scripts", "Tables", "Fields", "Layout"])
        let store = try HistoryStore(folder: folder)
        for cls in FMClass.allCases { try store.add(Samples.data(for: cls), cls: cls) }
        let model = AppModel(store: store, watch: false)
        XCTAssertEqual(Set(store.entries.filter(model.matches).map(\.cls)), Set(FMClass.allCases))
        model.filter = .XMSC
        XCTAssertEqual(Set(model.filtered.map(\.cls)), [.XMSC, .XMSS])
        for cls in [FMClass.XMTB, .XMFD, .XML2] {
            model.filter = cls
            XCTAssertEqual(model.filtered.map(\.cls), [cls])
        }
    }

    func testFolderDisclosureWhileFiltering() throws {
        let model = AppModel(store: try HistoryStore(folder: folder), watch: false)
        func row() -> GroupRow {
            GroupRow(model: model, feedback: ListDropFeedback(), folder: "Work", count: 1, expanded: true, filtering: model.isFiltering)
        }
        let hint = "Clear the filter or search to collapse folders"
        model.filter = .XMSC
        XCTAssertFalse(row().canToggle)
        XCTAssertEqual(row().disclosureHelp, hint)
        model.filter = nil
        model.search = "Invoice"
        XCTAssertFalse(row().canToggle)
        XCTAssertEqual(row().disclosureHelp, hint)
        model.search = ""
        XCTAssertTrue(row().canToggle)
        XCTAssertEqual(row().disclosureHelp, "Click to collapse")
    }

    func testShowHiddenCapture() throws {
        let model = AppModel(store: try HistoryStore(folder: folder), watch: false)
        model.filter = .XMSC
        model.capture([FMObject(cls: .XMSS, data: Samples.data(for: .XMSS))])
        XCTAssertNil(model.notice)
        model.capture([FMObject(cls: .XML2, data: Samples.data(for: .XML2))])
        XCTAssertEqual(model.notice, "New clip hidden by filter")
        XCTAssertEqual(model.noticeEntryID, model.entries.first?.id)

        model.search = "Invoice"
        model.capture([FMObject(cls: .XMSC, data: Samples.data(for: .XMSC), name: "Print", folder: "Work")])
        let id = try XCTUnwrap(model.entries.first?.id)
        XCTAssertEqual(model.noticeEntryID, id)
        XCTAssertFalse(model.visibleIDs.contains(id))
        model.expandedFolders.remove("Work")
        model.showHiddenClip()
        XCTAssertNil(model.filter)
        XCTAssertEqual(model.search, "")
        XCTAssertTrue(model.visibleIDs.contains(id))
        XCTAssertEqual(model.selection, id)
        XCTAssertNil(model.notice)
        XCTAssertNil(model.noticeEntryID)
    }

    func testToolbarSearchMatchesOnlyTheDisplayedTitle() throws {
        let store = try HistoryStore(folder: folder)
        let clip = try store.add(Samples.data(for: .XMSS), cls: .XMSS)
        let model = AppModel(store: store, watch: false)
        model.search = "purpose"
        XCTAssertEqual(model.visibleIDs, [clip.id])

        try store.rename(id: clip.id, to: "Email audit")
        model.refresh()
        XCTAssertTrue(model.visibleIDs.isEmpty)
        model.search = "Contacts::Email"
        XCTAssertTrue(model.visibleIDs.isEmpty)
        model.search = "  AUD  "
        XCTAssertEqual(model.visibleIDs, [clip.id])
        model.filter = .XMFD
        XCTAssertTrue(model.visibleIDs.isEmpty)
    }

    func testSameXMLWithNewNameUpdatesTheName() throws {
        let store = try HistoryStore(folder: folder)
        let data = Samples.data(for: .XMFD)
        let first = try store.add(data, cls: .XMFD, name: "Fields v1")
        try store.add(Samples.data(for: .XMTB), cls: .XMTB)
        let again = try store.add(data, cls: .XMFD, name: "Fields v2")
        XCTAssertEqual(again.id, first.id)
        XCTAssertEqual(store.entries.count, 2)
        XCTAssertEqual(store.entries[0].id, first.id)  // moved to the top
        XCTAssertEqual(store.entries[0].name, "Fields v2")

        // A capture with no name keeps the name.
        try store.add(data, cls: .XMFD, name: nil)
        XCTAssertEqual(store.entries[0].name, "Fields v2")
        XCTAssertEqual(store.entries.count, 2)
    }

    func testRename() throws {
        let store = try HistoryStore(folder: folder)
        let data = Samples.data(for: .XMTB)
        let e = try store.add(data, cls: .XMTB)
        XCTAssertEqual(try store.rename(id: e.id, to: " Contact tables ")?.displayTitle, "Contact tables")
        XCTAssertEqual(try HistoryStore(folder: folder).entries[0].name, "Contact tables")
        XCTAssertEqual(try Data(contentsOf: store.fileURL(for: e)), data)

        XCTAssertEqual(try store.rename(id: e.id, to: "")?.displayTitle, "Contacts, Email Addresses")
        XCTAssertNil(try HistoryStore(folder: folder).entries[0].name)
        XCTAssertNil(try store.rename(id: "no-such-id", to: "x"))
    }

    func testCopyPutsOnlyTheFileMakerClass() throws {
        let store = try HistoryStore(folder: folder)
        let data = Samples.data(for: .XMSS)
        let e = try store.add(data, cls: .XMSS, name: "Named steps")
        try store.copy(e, to: pasteboard)
        XCTAssertEqual(FMPasteboard.read(pasteboard), [FMObject(cls: .XMSS, data: data)])
        XCTAssertEqual(pasteboard.data(forType: FMClass.XMSS.pasteboardType), data)
    }
}
