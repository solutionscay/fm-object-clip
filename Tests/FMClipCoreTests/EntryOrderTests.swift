import AppKit
import XCTest
@testable import FMClipCore
@testable import FMObjectClip
@testable import fmclip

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
        XCTAssertEqual(entry.sortHint, 7)
        model.copyName(entry, to: board)
        XCTAssertEqual(board.string(forType: .string), "01 Invoice")
        try store.copy(entry, to: board)
        XCTAssertEqual(FMPasteboard.read(board).first?.data, xml)
        XCTAssertNil(FMPasteboard.readOrder(board))

        // An explicit order alone counts as new metadata, even after restoring the same XML.
        model.capture([FMObject(cls: .XMSS, data: xml, order: 9)])
        XCTAssertEqual(store.entry(id: entry.id)?.sortHint, 9)
        model.capture([FMObject(cls: .XMSS, data: xml)])
        XCTAssertEqual(store.entry(id: entry.id)?.sortHint, 9)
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
        XCTAssertEqual(rows.map(\.sortHint), [1, 2, 3, 4, 5])
    }

    func testPlacementChangesOnlyFirstRecordsAndPreservesDuplicatesOnDisk() throws {
        let store = try HistoryStore(folder: folder)
        let anchor = try store.add(Data("<Step name=\"A\"/>".utf8), cls: .XMSS, folder: "F")
        let moving = try store.add(Data("<Step name=\"B\"/>".utf8), cls: .XMSS, folder: "G")
        var laterAnchor = anchor, laterMoving = moving
        laterAnchor.name = "Other anchor"
        laterMoving.position = 7
        let original = store.entries + [laterAnchor, laterMoving]
        let index = folder.appendingPathComponent("index.json")
        try JSONEncoder().encode(original).write(to: index)
        try store.reload()

        let undo = try store.place(ids: [moving.id, moving.id], relativeTo: anchor.id, after: false)
        try store.reload()
        XCTAssertEqual(store.entry(id: moving.id)?.folder, "F")
        XCTAssertEqual(store.entry(id: moving.id)?.position, 0)
        XCTAssertEqual(store.entry(id: anchor.id)?.position, 1)
        XCTAssertEqual(Array(store.entries.suffix(2)), [laterAnchor, laterMoving])
        _ = try store.restorePlacement(undo, keeping: [])
        try store.reload()
        XCTAssertEqual(store.entries, original)
        _ = try store.moveWithUndo(ids: [moving.id], to: "F")
        try store.reload()
        XCTAssertEqual(store.entries.last, laterMoving)
        XCTAssertEqual(store.entries.count, original.count)
    }

    func testPlacementTrimPreservesSharedPayload() throws {
        let store = try HistoryStore(folder: folder, limit: 1)
        let xml = Samples.data(for: .XMSS)
        let anchor = try store.add(xml, cls: .XMSS)
        let moving = try store.add(Data("<Step name=\"B\"/>".utf8), cls: .XMSS, folder: "G")
        let index = folder.appendingPathComponent("index.json")
        try JSONEncoder().encode(store.entries + [anchor]).write(to: index)
        try store.reload()
        XCTAssertEqual(store.uncategorizedCount, 1)
        try store.place(ids: [moving.id], relativeTo: anchor.id, after: true)
        try store.reload()
        XCTAssertEqual(store.entries.last, anchor)
        XCTAssertEqual(store.entries.count, 3)
        XCTAssertEqual(try store.data(for: anchor), xml)
    }

    func testLegacyIndexAndZeroBasedDragPosition() throws {
        let store = try HistoryStore(folder: folder)
        let entry = try store.add(Samples.data(for: .XMSS), cls: .XMSS)
        let index = folder.appendingPathComponent("index.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [[String: Any]])
        XCTAssertNil(json[0]["position"])
        let reopened = try HistoryStore(folder: folder)
        XCTAssertNil(try XCTUnwrap(reopened.entry(id: entry.id)).sortHint)
        json[0]["position"] = 0
        try JSONSerialization.data(withJSONObject: json).write(to: index)
        try reopened.reload()
        XCTAssertEqual(reopened.entry(id: entry.id)?.sortHint, 1)
    }

    func testCLIAddOrder() throws {
        let store = try HistoryStore(folder: folder)
        let input = folder.appendingPathComponent("sample.input")
        try Samples.data(for: .XMSS).write(to: input)
        func run(_ value: String) throws -> (Int32, Data) {
            try runCLI(["--json", "add", input.path, "--class", "XMSS", "--name", "Invoice", "--order", value])
        }
        let (status, output) = try run("015")
        XCTAssertEqual(status, 0)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: output) as? [String: Any])
        XCTAssertEqual(json["order"] as? Int, 15)
        XCTAssertEqual(json["name"] as? String, "Invoice")
        XCTAssertEqual(try run("-1").0, 2)
        try store.reload()
        XCTAssertEqual(store.entries.first?.sortHint, 15)
    }

    private func runCLI(_ args: [String]) throws -> (Int32, Data) {
        let process = Process()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("fmclip")
        process.arguments = ["--history", folder.path] + args
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }

    func testFolderNumbersTrackChangesAndIgnoreViewFilters() throws {
        let store = try HistoryStore(folder: folder)
        func add(_ name: String, hint: Int? = nil) throws -> HistoryEntry {
            try store.add(Data("<Step name=\"\(name)\"/>".utf8), cls: .XMSS, name: name, folder: "F", order: hint)
        }
        func check(_ expected: [HistoryEntry], folder: String? = "F", archived: Bool = false,
                   file: StaticString = #filePath, line: UInt = #line) {
            let rows = HistoryTree.rows(entries: store.entries, folders: store.folders, expanded: ["F"],
                                        active: false, archivedFolders: Set(store.archivedFolders),
                                        showArchived: archived) { _ in true }
            let clips = rows.compactMap { row -> NumberedEntry? in
                guard case .entry(let clip, _) = row.kind, clip.entry.folder == folder else { return nil }
                return clip
            }
            XCTAssertEqual(clips.map { $0.entry.id }, expected.map(\.id), file: file, line: line)
            XCTAssertEqual(clips.map(\.number), expected.indices.map { $0 + 1 }, file: file, line: line)
        }
        let a = try add("A"), b = try add("B", hint: 20), c = try add("C", hint: 20)
        check([c, b, a])
        try store.delete(id: c.id)
        check([b, a])
        try store.move(id: b.id, to: nil)
        check([a])
        check([b], folder: nil)
        let d = try add("D")
        try store.place(ids: [d.id], relativeTo: a.id, after: false)
        check([d, a])
        let model = AppModel(store: store, watch: false)
        model.search = "A"
        let found = model.rows.compactMap { row -> Int? in
            guard case .entry(let clip, _) = row.kind, clip.entry.id == a.id else { return nil }
            return clip.number
        }
        XCTAssertEqual(found, [2])
        try store.setArchived(ids: [d.id], true)
        check([a])
        check([d], archived: true)
        let e = try add("E", hint: 1)
        check([e, a])
        try store.setFolderArchived("F", true)
        check([])
        check([e, d, a], archived: true)
    }

    func testCLIListsAndAddressesTheSameFolderNumbers() throws {
        let store = try HistoryStore(folder: folder)
        let a = try store.add(Data("<A/>".utf8), cls: .XMFD, name: "A", folder: "Invoicing", order: 100)
        let b = try store.add(Data("<B/>".utf8), cls: .XMSS, name: "B", folder: "Invoicing", order: 100)
        let old = try store.add(Data("<Old/>".utf8), cls: .XMSS, folder: "Invoicing", order: 1)
        try store.setArchived(ids: [old.id], true)
        let loose = try store.add(Data("<Loose/>".utf8), cls: .XMSS)

        func listing(_ flags: [String]) throws -> [[String: Any]] {
            let (status, data) = try runCLI(["--json", "list"] + flags)
            XCTAssertEqual(status, 0)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        }
        let all = try listing([])
        XCTAssertEqual(all.compactMap { $0["id"] as? String }, [b.id, a.id, loose.id])
        XCTAssertEqual(all.compactMap { $0["number"] as? Int }, [1, 2, 1])
        XCTAssertEqual(try listing(["--limit", "1"]).first?["id"] as? String, b.id)
        let filtered = try listing(["--folder", "Invoicing", "--class", "XMFD", "--limit", "1"])
        XCTAssertEqual(filtered.compactMap { $0["number"] as? Int }, [2])
        let (_, text) = try runCLI(["list", "--folder", "Invoicing"])
        XCTAssertEqual(String(decoding: text, as: UTF8.self).split(separator: "\n").map { $0.split(separator: "\t").last }, ["1", "2"])
        XCTAssertEqual(try listing(["--archived"]).first?["id"] as? String, old.id)
        XCTAssertEqual(try runCLI(["xml", "--no-folder", "1"]).1, try store.data(for: loose))
        XCTAssertEqual(try runCLI(["xml", a.id]).1, try store.data(for: a))
        let (status, data) = try runCLI(["--json", "show", "--folder", "invoicing", "2"])
        XCTAssertEqual(status, 0)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["id"] as? String, a.id)
        XCTAssertEqual(try runCLI(["show", "--folder", "Invoicing", "3"]).0, 3)
        XCTAssertEqual(try runCLI(["show", "--no-folder", "0"]).0, 2)
        try fmclip.run(Arguments(["--history", folder.path, "restore", "--folder", "Invoicing", "2"]),
                                   pasteboard: board)
        XCTAssertEqual(FMPasteboard.read(board), [FMObject(cls: a.cls, data: try store.data(for: a))])
        XCTAssertEqual(try runCLI(["xml", "--archived", "--folder", "Invoicing", "1"]).1, try store.data(for: old))
    }
}
