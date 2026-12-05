import AppKit
import XCTest
@testable import FMClipCore
@testable import FMObjectClip

final class EntryOrderTests: XCTestCase {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let board = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))

    override func tearDown() {
        board.releaseGlobally()
        try? FileManager.default.removeItem(at: folder)
    }

    func testOrderFlavorAndLateMetadataOnCapture() throws {
        let store = try HistoryStore(folder: folder)
        let model = AppModel(store: store, watch: false)
        let watcher = ClipboardWatcher(pasteboard: board, onCapture: model.capture)
        XCTAssertEqual(FMPasteboard.orderType.rawValue, "CorePasteboardFlavorType 0x464F504F")
        let xml = Samples.data(for: .XMSS)
        board.declareTypes([FMClass.XMSS.pasteboardType, FMPasteboard.nameType, FMPasteboard.orderType], owner: nil)
        board.setData(xml, forType: FMClass.XMSS.pasteboardType)
        board.setData(Data("01 Invoice".utf8), forType: FMPasteboard.nameType)
        XCTAssertTrue(watcher.poll().isEmpty)
        board.setData(Data(" 007\n".utf8), forType: FMPasteboard.orderType)
        XCTAssertTrue(watcher.poll().isEmpty)
        XCTAssertEqual(watcher.poll().first?.order, 7)
        let entry = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(entry.order, 7)
        model.copyName(entry, to: board)
        XCTAssertEqual(board.string(forType: .string), "01 Invoice")
        try store.copy(entry, to: board)
        XCTAssertEqual(FMPasteboard.read(board).first?.data, xml)
        XCTAssertNil(FMPasteboard.readOrder(board))

        // An explicit order alone counts as new metadata, even after restoring the same XML.
        model.capture([FMObject(cls: .XMSS, data: xml, order: 9)])
        XCTAssertEqual(store.entry(id: entry.id)?.order, 9)
        model.capture([FMObject(cls: .XMSS, data: xml)])
        XCTAssertEqual(store.entry(id: entry.id)?.order, 9)
    }

    func testInvalidOrderFlavorIsIgnored() {
        let invalid = ["", "0", "-1", "+2", "1.5", "1\n2", "12x", "２", String(Int.max) + "0"]
        for bytes in invalid.map({ Data($0.utf8) }) + [Data([0xff])] {
            board.declareTypes([FMPasteboard.orderType, FMClass.XMSS.pasteboardType], owner: nil)
            board.setData(bytes, forType: FMPasteboard.orderType)
            board.setData(Samples.data(for: .XMSS), forType: FMClass.XMSS.pasteboardType)
            let objects = FMPasteboard.read(board)
            XCTAssertEqual(objects.count, 1)
            XCTAssertNil(objects.first?.order)
        }
    }

    func testNumbersControlFolderOrderAndDragRenumbers() throws {
        let store = try HistoryStore(folder: folder)
        func add(_ name: String, order: Int? = nil) throws -> HistoryEntry {
            try store.add(Data("<Step name=\"\(name)\"/>".utf8), cls: .XMSS, name: name, folder: "F", order: order)
        }
        let a = try add("A"), b = try add("B")
        XCTAssertEqual(HistoryTree.ordered(store.entries).map(\.id), [a.id, b.id])
        let c = try add("C", order: 30), d = try add("D", order: 2), e = try add("E", order: 2)
        XCTAssertEqual(HistoryTree.ordered(store.entries).map(\.id), [e.id, d.id, c.id, b.id, a.id])
        try store.place(ids: [a.id, b.id], relativeTo: c.id, after: false)
        let backup = try Backup.decode(store.makeBackup().encoded())
        let restored = try HistoryStore(folder: folder.appendingPathComponent("restored"))
        try restored.replace(with: backup)
        let rows = HistoryTree.ordered(restored.entries)
        XCTAssertEqual(rows.map(\.id), [e.id, d.id, a.id, b.id, c.id])
        XCTAssertEqual(rows.map(\.order), [1, 2, 3, 4, 5])
    }

    func testLegacyIndexAndZeroBasedDragPosition() throws {
        let store = try HistoryStore(folder: folder)
        let entry = try store.add(Samples.data(for: .XMSS), cls: .XMSS)
        let index = folder.appendingPathComponent("index.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [[String: Any]])
        XCTAssertNil(json[0]["position"])
        let reopened = try HistoryStore(folder: folder)
        XCTAssertNil(try XCTUnwrap(reopened.entry(id: entry.id)).order)
        json[0]["position"] = 0
        try JSONSerialization.data(withJSONObject: json).write(to: index)
        try reopened.reload()
        XCTAssertEqual(reopened.entry(id: entry.id)?.order, 1)
    }

    func testCLIAddOrder() throws {
        let store = try HistoryStore(folder: folder)
        let input = folder.appendingPathComponent("sample.input")
        try Samples.data(for: .XMSS).write(to: input)
        let cli = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("fm-object-clip-cli")
        func run(_ value: String) throws -> (Int32, Data) {
            let process = Process()
            process.executableURL = cli
            process.arguments = ["--history", folder.path, "--json", "add", input.path, "--class", "XMSS",
                                 "--name", "Invoice", "--order", value]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, data)
        }
        let (status, output) = try run("015")
        XCTAssertEqual(status, 0)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? [String: Any])
        XCTAssertEqual(json["order"] as? Int, 15)
        XCTAssertEqual(json["name"] as? String, "Invoice")
        XCTAssertEqual(try run("-1").0, 2)
        try store.reload()
        XCTAssertEqual(store.entries.first?.order, 15)
    }
}
