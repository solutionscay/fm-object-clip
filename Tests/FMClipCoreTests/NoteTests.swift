import SwiftUI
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

    /// An index and a backup from before notes: they open with no note, and the first change keeps the other fields.
    func testOlderIndexAndBackupHaveNoNote() throws {
        try writeOlderHistory()
        let old = try HistoryStore(folder: store.folder)
        let entry = try XCTUnwrap(old.entry(id: olderID))
        XCTAssertNil(entry.note)
        let backup = try old.makeBackup()
        let data = try backup.encoded()
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"note\""))
        let target = try HistoryStore(folder: folder.appendingPathComponent("target"))
        try target.merge(Backup.decode(data))
        XCTAssertEqual(target.entries.map(\.note), [nil])

        try old.updateInfo(id: olderID, note: "New")
        var expected = entry
        expected.note = "New"
        XCTAssertEqual(try HistoryStore(folder: store.folder).entry(id: olderID), expected)
    }

    func testMergeFillsOnlyMissingNotes() throws {
        let other = Data("<Step name=\"Beep\"/>".utf8)
        let source = try HistoryStore(folder: folder.appendingPathComponent("source"))
        try source.add(xml, cls: .XMSS, name: "Backup name", note: "From backup")
        try source.add(other, cls: .XMSS, note: "Also from backup")
        let backup = try source.makeBackup()

        let empty = try store.add(xml, cls: .XMSS, name: "Mine")
        let noted = try store.add(other, cls: .XMSS, note: "Mine")
        let result = try store.merge(backup)
        XCTAssertEqual(result, HistoryStore.MergeResult(added: 0, skippedDuplicates: 2, foldersAdded: 0))
        // On disk too, although the merge added no clip.
        let saved = try HistoryStore(folder: store.folder)
        XCTAssertEqual(saved.entry(id: empty.id)?.note, "From backup")
        XCTAssertEqual(saved.entry(id: empty.id)?.name, "Mine")
        XCTAssertEqual(saved.entry(id: empty.id)?.time, empty.time)
        XCTAssertEqual(saved.entry(id: noted.id)?.note, "Mine")

        // A backup with no note never clears one.
        try source.updateInfo(id: source.entries[0].id, note: "")
        try source.updateInfo(id: source.entries[1].id, note: "")
        try store.merge(source.makeBackup())
        XCTAssertEqual(Set(store.entries.map(\.note)), ["From backup", "Mine"])
    }

    func testFailedMergeFillsNoNote() throws {
        let source = try HistoryStore(folder: folder.appendingPathComponent("source"))
        try source.add(xml, cls: .XMSS, note: "From backup")
        var backup = try source.makeBackup()
        try store.add(xml, cls: .XMSS)
        let index = store.folder.appendingPathComponent("index.json")
        let before = try Data(contentsOf: index), entries = store.entries

        // No new clip: the write of the index fails.
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.folder.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.folder.path) }
        XCTAssertThrowsError(try store.merge(backup))
        XCTAssertEqual(store.entries, entries)
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.folder.path)

        // A new clip after the duplicate: the write of its XML file fails (its folder does not exist).
        let data = Data("<Step name=\"Beep\"/>".utf8)
        backup.items.append(Backup.Item(entry: HistoryEntry(id: "missing/x", cls: .XMSS, time: "2026-01-01T00:00:00.000Z", title: "x",
                                                            titleVersion: Titles.version, sha256: HistoryStore.sha256(data),
                                                            source: "cli"), data: data))
        XCTAssertThrowsError(try store.merge(backup))
        XCTAssertEqual(store.entries, entries)
        XCTAssertEqual(try Data(contentsOf: index), before)
    }

    func testMergeWithIDCollisionKeepsNotes() throws {
        let source = try HistoryStore(folder: folder.appendingPathComponent("source"))
        let entry = try source.add(xml, cls: .XMSS, note: "From backup")
        let mine = HistoryEntry(id: entry.id, cls: .XMSS, time: entry.time, title: "x", titleVersion: Titles.version,
                                sha256: "other", source: "cli", note: "Mine", name: nil, folder: nil, canonical: nil)
        try store.insert(mine, data: Data("<Step name=\"Beep\"/>".utf8))
        XCTAssertEqual(try store.merge(source.makeBackup()).added, 1)
        XCTAssertEqual(store.entry(id: entry.id)?.note, "Mine")
        XCTAssertEqual(store.entries.first { $0.id != entry.id }?.note, "From backup")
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
    }

    /// Each refused command writes only to stderr and keeps the note.
    func testRefusedNoteCommandsKeepTheNote() throws {
        let id = try store.add(xml, cls: .XMSS, note: "Keep").id
        let bytes = try Data(contentsOf: store.folder.appendingPathComponent("index.json"))
        let cases: [([String], Data, Int32, String)] = [
            (["note", id, "--clear=false"], Data(), 2, "--clear takes no value"),
            (["note", id, "--clear="], Data(), 2, "--clear takes no value"),
            (["note", id, "Text", "--clear"], Data(), 2, "usage: fmclip note"),
            (["note", id], Data(), 2, "usage: fmclip note"),
            (["rename", id, "X", "--clear"], Data(), 2, "--clear is only valid with note"),
            (["note", "missing", "Text"], Data(), 3, "no entry with the id missing"),
            (["note", id, "-"], Data([0xFF, 0xFE]), 1, "not UTF-8"),
        ]
        for (args, stdin, status, message) in cases {
            let (code, output, errors) = try runCLIWithErrors(args, stdin: stdin)
            XCTAssertEqual(code, status, "\(args)")
            XCTAssertTrue(output.isEmpty, "\(args)")
            XCTAssertTrue(errors.contains(message), errors)
            XCTAssertEqual(try Data(contentsOf: store.folder.appendingPathComponent("index.json")), bytes, "\(args)")
        }
    }

    func testEmptyStdinClearsTheNote() throws {
        let id = try store.add(xml, cls: .XMSS, note: "Text").id
        XCTAssertTrue(try json(["note", id, "-"])["note"] is NSNull)
    }

    /// The text output of version 1.2.10 for this history, byte for byte, with and without a note.
    func testTextOutputIsTheSameAsBeforeNotes() throws {
        try writeOlderHistory()
        let row = "\(olderID)\tXMSS\t2026-11-01T10:00:00.000Z\tSales\tInvoice"
        let show = """
        archived: false
        autoTitle: Step 1
        bytes: 50
        canonical: k
        class: XMSS
        file: \(store.folder.path)/\(olderID).xml
        folder: Sales
        id: \(olderID)
        name: Invoice
        number: 1
        order: -
        sha256: \(HistoryStore.sha256(xml))
        source: cli
        time: 2026-11-01T10:00:00.000Z
        title: Invoice
        type: Script Steps

        """
        let expected: [([String], String)] = [
            (["list"], row + "\t1\n"), (["find-name", "invoice"], row + "\t1\n"), (["find-text", "zebrafish"], row + "\t1\n"),
            (["show", olderID], show), (["folders"], "Sales\t1\n"),
        ]
        for note in ["", "secret\ntext"] {
            let (status, output) = try runCLI(["note", olderID, note])
            XCTAssertEqual(status, 0)
            XCTAssertEqual(String(decoding: output, as: UTF8.self), row + "\n")
            for (args, text) in expected { XCTAssertEqual(String(decoding: try runCLI(args).1, as: UTF8.self), text) }
        }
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
    }

    func testOnlyWebAndMailLinksOpen() {
        func links(_ note: String) -> [String] { NoteText.attributed(note).runs.compactMap(\.link).map(\.absoluteString) }
        XCTAssertEqual(links("See http://example.com/a"), ["http://example.com/a"])
        XCTAssertEqual(links("See HTTPS://example.com/a").map { $0.lowercased() }, ["https://example.com/a"])
        XCTAssertEqual(links("Write to help@example.com"), ["mailto:help@example.com"])
        for other in ["fmp://$/Invoices?script=Delete", "x-custom-app://run", "file:///tmp/a.app", "ftp://example.com/a"] {
            XCTAssertEqual(links("Open \(other) now"), [], other)
        }
    }

    private let malformed = ["https:///path", "http://?q=a", "http://:80/a", "http://example.com:0/a",
                             "http://example.com:99999/a", "http://example.com:99999999999999999999/a"]

    func testMalformedWebLinksAreNotLinks() {
        func links(_ note: String) -> [String] { NoteText.attributed(note).runs.compactMap(\.link).map(\.absoluteString) }
        for text in malformed { XCTAssertEqual(links("Open \(text) now"), [], text) }
        for text in ["http://example.com:65535/a", "http://example.com:/a", "http://[::1]:80/a", "https://example.com?q=a"] {
            XCTAssertEqual(links("Open \(text) now"), [text])
        }
    }

    /// The action that the band puts in the environment, with a recorder in place of the workspace.
    @MainActor func testLinkAction() throws {
        var opened: [String] = [], accepted = true
        let action = NoteText.linkAction { opened.append($0.absoluteString); return accepted }
        func open(_ text: String) throws -> Bool? {
            var result: Bool?
            action(try XCTUnwrap(URL(string: text))) { result = $0 }
            return result
        }
        let allowed = ["http://example.com/a", "HTTPS://example.com:8443/a", "MAILTO:help@example.com"]
        for text in allowed { XCTAssertEqual(try open(text), true, text) }
        XCTAssertEqual(opened, allowed, "each link opens one time")

        opened = []
        for text in ["fmp://$/Invoices?script=Delete", "x-custom-app://run", "file:///tmp/a.app", "ftp://example.com/a", "example.com"] + malformed {
            XCTAssertEqual(try open(text), false, text)
        }
        XCTAssertEqual(opened, [], "a refused link does not get to the opener")

        accepted = false
        XCTAssertEqual(try open("https://example.com/a"), false)
        XCTAssertEqual(opened, ["https://example.com/a"], "a failed open is not tried again")
    }

    func testMatchPlaceInTheBand() throws {
        func place(_ search: String, _ note: String, _ width: CGFloat = 300) throws -> NoteLayout.Place {
            try XCTUnwrap(NoteLayout.place(of: XCTUnwrap(NoteText.matches(of: search, in: note).first), in: note, width: width, lines: 3))
        }
        // One long word over many lines: a match at its start shows, a match at its end does not.
        let url = "https://example.com/start" + String(repeating: "abcdefghij", count: 30) + "finish"
        XCTAssertGreaterThan(NoteLayout.height(of: url, width: 300), 17 * 5)
        XCTAssertFalse(try place("example", url).hidden)
        XCTAssertLessThan(try place("example", url).midY, 17)
        XCTAssertTrue(try place("finish", url).hidden)
        XCTAssertGreaterThan(try place("finish", url).midY, 17 * 5)

        let lines = "one\ntwo\nthree\nfour\nfive"
        XCTAssertFalse(try place("three", lines).hidden)
        XCTAssertTrue(try place("four", lines).hidden)
        XCTAssertEqual(try place("four", lines).midY, 17 * 3 + 8, accuracy: 3)
        XCTAssertFalse(try place("three", "one\ntwo\nthree").hidden)
        // The ellipsis at the end of line 3 covers the match.
        let words = "one\ntwo\n" + String(repeating: "word ", count: 40)
        XCTAssertFalse(try place("word", words).hidden)
        XCTAssertNil(NoteLayout.place(of: words.startIndex..<words.endIndex, in: words, width: 0, lines: 3))
    }

    /// The place of a match comes from TextKit, and the band is a SwiftUI Text: both must break the lines at the same words.
    @MainActor func testNoteLayoutAgreesWithSwiftUI() {
        let notes = ["Used by the Count Sheet layout and by Reorder - Nightly Check. Do not call it from a portal row: the commit drops the record lock.",
                     "https://example.com/start/" + String(repeating: "abcdefghij", count: 30) + "?a=1&b=2",
                     "A_long_identifier_" + String(repeating: "Stock_Movements::Quantity_", count: 12) + " and words after it",
                     "one\n\nthree 🙂 emoji and * marks _here_\nfour, a longer line that wraps on narrow bands only"]
        for note in notes {
            for width in stride(from: CGFloat(200), through: 680, by: 24) {
                let view = NSHostingView(rootView: Text(verbatim: note).font(.system(size: 13)).lineSpacing(1)
                    .fixedSize(horizontal: false, vertical: true).frame(width: width))
                XCTAssertEqual(view.fittingSize.height, NoteLayout.height(of: note, width: width), accuracy: 4, "\(width) \(note.prefix(20))")
            }
        }
    }

    // MARK: - Helpers

    private func json(_ args: [String], stdin: String = "") throws -> [String: Any] {
        let (status, data) = try runCLI(["--json"] + args, stdin: Data(stdin.utf8))
        XCTAssertEqual(status, 0, "\(args)")
        let value = try JSONSerialization.jsonObject(with: data)
        return try XCTUnwrap((value as? [[String: Any]])?.first ?? value as? [String: Any])
    }

    private func runCLI(_ args: [String], stdin: Data = Data()) throws -> (Int32, Data) {
        let (status, output, _) = try runCLIWithErrors(args, stdin: stdin)
        return (status, output)
    }

    private func runCLIWithErrors(_ args: [String], stdin: Data = Data()) throws -> (Int32, Data, String) {
        let process = Process()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("fmclip")
        process.arguments = ["--history", store.folder.path] + args
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        // Only the commands that read stdin get text. A write to a process that ended would raise SIGPIPE.
        if !stdin.isEmpty { try input.fileHandleForWriting.write(contentsOf: stdin) }
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let message = errors.fileHandleForReading.readDataToEndOfFile()  // short, so it fits in the pipe
        process.waitUntilExit()
        return (process.terminationStatus, data, String(decoding: message, as: UTF8.self))
    }

    private let olderID = "20261101-100000-aaaaaaaa"

    /// A history as version 1.2.10 wrote it.
    private func writeOlderHistory() throws {
        let index = """
        [{"canonical":"k","class":"XMSS","folder":"Sales","id":"\(olderID)","name":"Invoice","sha256":"\(HistoryStore.sha256(xml))","source":"cli",
        "time":"2026-11-01T10:00:00.000Z","title":"Step 1","titleVersion":\(Titles.version)}]
        """
        try index.write(to: store.folder.appendingPathComponent("index.json"), atomically: true, encoding: .utf8)
        try "[\"Sales\"]".write(to: store.folder.appendingPathComponent("folders.json"), atomically: true, encoding: .utf8)
        try xml.write(to: store.folder.appendingPathComponent("\(olderID).xml"))
    }
}
