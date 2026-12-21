import XCTest
@testable import FMClipCore
@testable import FMObjectClip

/// Clip notes: the store, `fmclip note`, `fmclip add --note`, Edit Info, and the text of the note band.
final class NoteTests: XCTestCase {
    var folder: URL!
    var store: HistoryStore!
    let xml = Data("<Step name=\"Comment\"><Text>zebrafish</Text></Step>".utf8)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fm-object-clip-tests-\(UUID().uuidString)")
        store = try HistoryStore(folder: folder.appendingPathComponent("history"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: - Store

    func testNoteIsTrimmedAndEmptyIsNil() throws {
        let entry = try store.add(xml, cls: .XMSS, note: "\n  First\n\n  second * _x_ \n ")
        XCTAssertEqual(entry.note, "First\n\n  second * _x_")
        XCTAssertTrue(entry.hasNote)
        let index = store.folder.appendingPathComponent("index.json")
        XCTAssertTrue(try String(contentsOf: index, encoding: .utf8).contains("\"note\""))
        for empty in ["", " \n\t "] {
            try store.updateInfo(id: entry.id, note: "Text")
            XCTAssertNil(try store.updateInfo(id: entry.id, note: empty)?.note)
        }
        XCTAssertFalse(try String(contentsOf: index, encoding: .utf8).contains("\"note\""))
        XCTAssertNil(try store.updateInfo(id: "missing", note: "Text"))
    }

    func testNoteStaysOnOtherChanges() throws {
        let id = try store.add(xml, cls: .XMSS, note: "Keep").id
        try store.rename(id: id, to: "New name")
        try store.setFileName(ids: [id], name: "Northwind")
        try store.move(id: id, to: "Folder")
        try store.setArchived(ids: [id], true)
        // A new capture, and an add with another note: the note of the user stays.
        XCTAssertEqual(try store.add(xml, cls: .XMSS).note, "Keep")
        XCTAssertEqual(try store.add(xml, cls: .XMSS, note: "Other").note, "Keep")
        let saved = try XCTUnwrap(HistoryStore(folder: store.folder).entry(id: id))
        XCTAssertEqual(saved.note, "Keep")
        XCTAssertEqual(saved.withID("other").note, "Keep")

        // Delete and Undo.
        try store.delete(id: id)
        XCTAssertEqual(try store.insert(saved, data: xml).note, "Keep")

        // An add fills a missing note.
        try store.updateInfo(id: id, note: "")
        XCTAssertEqual(try store.add(xml, cls: .XMSS, note: "Filled").note, "Filled")
    }

    func testBackupKeepsNote() throws {
        try store.add(xml, cls: .XMSS, note: "Line 1\nLine 2")
        let file = folder.appendingPathComponent("test.backup")
        try store.writeBackup(to: file)
        let backup = try Backup.read(from: file)
        let merged = try HistoryStore(folder: folder.appendingPathComponent("merged"))
        try merged.merge(backup)
        XCTAssertEqual(merged.entries.map(\.note), ["Line 1\nLine 2"])
        let replaced = try HistoryStore(folder: folder.appendingPathComponent("replaced"))
        _ = try replaced.replace(with: backup)
        XCTAssertEqual(replaced.entries.map(\.note), ["Line 1\nLine 2"])
    }

    func testSearchIncludesNote() throws {
        let entry = try store.add(xml, cls: .XMSS, name: "Invoice", note: "Needs the Portal layout")
        XCTAssertEqual(store.query(search: " portal ").map(\.id), [entry.id])
        XCTAssertTrue(store.query(search: "portal", searchIn: .name).isEmpty)
        XCTAssertTrue(entry.matchesSearch("portal"))
        XCTAssertTrue(entry.matchesSearch("invoice"))
        XCTAssertFalse(entry.matchesNote("invoice"))
        XCTAssertFalse(entry.matchesNote(" "))
        XCTAssertFalse(entry.matchesSearch("zebrafish"))
    }

    // MARK: - CLI

    func testNoteCommand() throws {
        let id = try store.add(xml, cls: .XMSS, name: "Invoice", folder: "Sales").id
        XCTAssertTrue(try json(["show", id])["note"] is NSNull)
        XCTAssertEqual(try json(["note", id, "  Paste first. "])["note"] as? String, "Paste first.")
        XCTAssertEqual(try json(["show", id])["note"] as? String, "Paste first.")
        XCTAssertEqual(try json(["note", id, "-"], stdin: "One\n* two\n\nthree\n")["note"] as? String, "One\n* two\n\nthree")
        XCTAssertEqual(try json(["find-text", "THREE"])["id"] as? String, id)
        XCTAssertEqual(try json(["note", "--folder", "Sales", "1", "--", "- item"])["note"] as? String, "- item")
        XCTAssertTrue(try json(["note", id, "--clear"])["note"] is NSNull)
        _ = try json(["note", id, "Again"])
        XCTAssertTrue(try json(["note", id, ""])["note"] is NSNull)

        XCTAssertEqual(try runCLI(["note", "missing", "Text"]).0, 3)
        for bad in [["note", id], ["note", id, "Text", "--clear"], ["rename", id, "X", "--clear"], ["list", "--note", "X"]] {
            XCTAssertEqual(try runCLI(bad).0, 2, "\(bad)")
        }
        XCTAssertEqual(try runCLI(["note", id, "-"], stdin: Data([0xFF, 0xFE])).0, 1)
    }

    func testAddNote() throws {
        let file = folder.appendingPathComponent("steps.xml")
        try SnippetValidator.skeleton(.XMSS).write(to: file, atomically: true, encoding: .utf8)
        let add = ["add", file.path, "--class", "XMSS", "--note"]
        let added = try json(add + ["-"], stdin: "From\nstdin\n")
        XCTAssertEqual(added["note"] as? String, "From\nstdin")
        XCTAssertEqual(try json(add + ["Second"])["note"] as? String, "From\nstdin")
        _ = try json(["note", XCTUnwrap(added["id"] as? String), "--clear"])
        XCTAssertEqual(try json(add + ["- item"])["note"] as? String, "- item")
    }

    func testNoteDoesNotChangeTextOutput() throws {
        let id = try store.add(xml, cls: .XMSS, name: "Invoice").id
        let commands = [["show", id], ["list"], ["find-name", "Invoice"], ["find-text", "zebrafish"], ["rename", id, "Invoice"]]
        let before = try commands.map { try runCLI($0).1 }
        let (status, output) = try runCLI(["note", id, "secret\ntext"])
        XCTAssertEqual(status, 0)
        XCTAssertFalse(String(decoding: output, as: UTF8.self).contains("secret"))
        XCTAssertEqual(try commands.map { try runCLI($0).1 }, before)
    }

    // MARK: - App

    func testEditInfoSavesNoteAndKeepsOtherWriters() throws {
        let id = try store.add(xml, cls: .XMSS, name: "Invoice", note: "Old").id
        let model = AppModel(store: store, watch: false)
        model.noFolderExpanded = true
        model.selection = id
        model.startRename()
        XCTAssertEqual(model.promptNote, "Old")
        model.promptNote = " New\nline \n"
        model.finishPrompt()
        XCTAssertEqual(store.entry(id: id)?.note, "New\nline")

        // The CLI changes the note while the sheet is open: a save of another field keeps that note.
        model.startRename()
        try HistoryStore(folder: store.folder).updateInfo(id: id, note: "CLI")
        model.promptText = "Renamed"
        model.finishPrompt()
        XCTAssertEqual(store.entry(id: id)?.note, "CLI")
        XCTAssertEqual(store.entry(id: id)?.name, "Renamed")

        model.startRename()
        model.promptNote = "  "
        model.finishPrompt()
        XCTAssertNil(store.entry(id: id)?.note)
    }

    func testAppSearchFindsNote() throws {
        let id = try store.add(xml, cls: .XMSS, name: "Invoice", note: "Portal").id
        let model = AppModel(store: store, watch: false)
        model.search = "portal"
        XCTAssertEqual(model.visibleIDs, [id])
        model.search = "zebrafish"
        XCTAssertTrue(model.visibleIDs.isEmpty)
    }

    func testNoteTextLinksAndMatches() throws {
        let note = "🙂 Portal *x*, https://example.com/a and file:///tmp/a.app\nportal"
        let ranges = NoteText.matches(of: " PORTAL ", in: note)
        XCTAssertEqual(ranges.map { String(note[$0]) }, ["Portal", "portal"])
        XCTAssertTrue(NoteText.matches(of: " ", in: note).isEmpty)
        let text = NoteText.attributed(note, highlighting: ranges)
        XCTAssertEqual(String(text.characters), note)
        XCTAssertEqual(text.runs.compactMap(\.link).map(\.absoluteString), ["https://example.com/a"])
        let marked = text.runs.filter { $0.backgroundColor != nil }.map { String(text[$0.range].characters) }
        XCTAssertEqual(marked, ["Portal", "portal"])
        XCTAssertEqual(NoteText.prefix(of: "a portals b", through: "a portals b".range(of: "portal")!), "a portals…")
        XCTAssertEqual(NoteText.prefix(of: "a portal", through: "a portal".range(of: "portal")!), "a portal")
    }

    // MARK: - Helpers

    private func json(_ args: [String], stdin: String = "") throws -> [String: Any] {
        let (status, data) = try runCLI(["--json"] + args, stdin: Data(stdin.utf8))
        XCTAssertEqual(status, 0, "\(args)")
        let value = try JSONSerialization.jsonObject(with: data)
        return try XCTUnwrap((value as? [[String: Any]])?.first ?? value as? [String: Any])
    }

    private func runCLI(_ args: [String], stdin: Data = Data()) throws -> (Int32, Data) {
        let process = Process()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("fmclip")
        process.arguments = ["--history", store.folder.path] + args
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        // Only the commands that read stdin get text. A write to a process that ended would raise SIGPIPE.
        if !stdin.isEmpty { try input.fileHandleForWriting.write(contentsOf: stdin) }
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, data)
    }
}
