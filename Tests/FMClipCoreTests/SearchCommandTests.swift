import XCTest
@testable import FMClipCore

/// The two searches: by the shown name (the app and `find-name`) and in the full text (`find-text`, `list --search`).
final class SearchCommandTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// A script step clip whose word "zebrafish" is only in the XML, and a field clip.
    private func makeStore() throws -> (HistoryStore, HistoryEntry, HistoryEntry) {
        let store = try HistoryStore(folder: folder)
        let step = try store.add(Data("<Step name=\"Comment\"><Text>zebrafish</Text></Step>".utf8), cls: .XMSS,
                                 name: "Invoice - Create PDF", folder: "Invoicing")
        let field = try store.add(Data("<Field name=\"Total\"/>".utf8), cls: .XMFD, name: "Invoice totals",
                                  folder: "Invoicing")
        return (store, step, field)
    }

    func testMatchesNameUsesTheShownTitleInAnyCase() throws {
        let (store, step, _) = try makeStore()
        XCTAssertTrue(step.matchesName("create pdf"))
        XCTAssertTrue(step.matchesName("  INVOICE  "))
        XCTAssertTrue(step.matchesName(""))
        XCTAssertFalse(step.matchesName("zebrafish"))  // only in the XML

        try store.rename(id: step.id, to: "Make the PDF")
        let renamed = try XCTUnwrap(store.entry(id: step.id))
        XCTAssertTrue(renamed.matchesName("make the"))
        XCTAssertFalse(renamed.matchesName("Create PDF"))

        try store.rename(id: step.id, to: "")  // back to the automatic title
        let unnamed = try XCTUnwrap(store.entry(id: step.id))
        XCTAssertTrue(unnamed.matchesName(unnamed.title))
    }

    func testQueryScopes() throws {
        let (store, step, field) = try makeStore()
        XCTAssertEqual(store.query(search: "zebrafish").map(\.id), [step.id])  // the default is full text
        XCTAssertEqual(store.query(search: "zebrafish", searchIn: .fullText).map(\.id), [step.id])
        XCTAssertTrue(store.query(search: "zebrafish", searchIn: .name).isEmpty)
        XCTAssertEqual(Set(store.query(search: "invoice", searchIn: .name).map(\.id)), [step.id, field.id])
        XCTAssertEqual(store.query(cls: .XMFD, search: "invoice", searchIn: .name).map(\.id), [field.id])
    }

    func testFindNameAndFindTextCommands() throws {
        let (store, step, field) = try makeStore()

        func ids(_ args: [String]) throws -> [String] {
            let (status, data) = try runCLI(args + ["--json"])
            XCTAssertEqual(status, 0, "\(args)")
            let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
            return rows.compactMap { $0["id"] as? String }
        }

        // A word only in the XML: full text finds it, the name search does not.
        XCTAssertEqual(try ids(["find-text", "zebrafish"]), [step.id])
        XCTAssertEqual(try ids(["find-name", "zebrafish"]), [])
        XCTAssertEqual(try ids(["list", "--search", "zebrafish"]), [step.id])  // unchanged: full text

        // Any case and a part of the name, with the type filter and the folder.
        XCTAssertEqual(Set(try ids(["find-name", "INVOICE"])), [step.id, field.id])
        XCTAssertEqual(try ids(["find-name", "totals", "--folder", "Invoicing"]), [field.id])
        XCTAssertEqual(try ids(["find-name", "invoice", "--class", "XMSS"]), [step.id])

        // A renamed clip: found by its new name, not by its old one.
        try store.rename(id: step.id, to: "Make the PDF")
        XCTAssertEqual(try ids(["find-name", "make the"]), [step.id])
        XCTAssertEqual(try ids(["find-name", "Create PDF"]), [])

        // Text output: the same line as list gives for the entry, clip number included.
        let (status, data) = try runCLI(["find-name", "make"])
        XCTAssertEqual(status, 0)
        let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        let listed = String(decoding: try runCLI(["list"]).1, as: UTF8.self).split(separator: "\n").map(String.init)
        XCTAssertTrue(line.hasPrefix(step.id + "\t"))
        XCTAssertTrue(listed.contains(line), line)

        // Bad usage: no text, or --search with a find command.
        XCTAssertEqual(try runCLI(["find-name"]).0, 2)
        XCTAssertEqual(try runCLI(["find-text", "a", "--search", "b"]).0, 2)
    }

    func testOlderIndexAndFileRoundTrip() throws {
        let (store, step, field) = try makeStore()
        let index = folder.appendingPathComponent("index.json")
        XCTAssertFalse(try String(contentsOf: index, encoding: .utf8).contains("fmFile"))
        let reopened = try HistoryStore(folder: folder)
        XCTAssertNil(reopened.entry(id: step.id)?.fmFile)
        let xml = try store.data(for: step)
        XCTAssertEqual(try reopened.add(xml, cls: .XMSS, fmFile: " A\tB.FMP12 ").fmFile, "A B")
        XCTAssertEqual(try reopened.add(xml, cls: .XMSS, fmFile: "Other").fmFile, "A B")
        try reopened.setFileName(ids: [step.id, field.id], name: "Contacts")
        let saved = try HistoryStore(folder: folder)
        XCTAssertEqual(saved.entries.compactMap(\.fmFile), ["Contacts", "Contacts"])
        XCTAssertEqual(saved.entry(id: field.id)?.name, field.name)
        try saved.setFileName(ids: [step.id], name: "", clipName: "")
        XCTAssertNil(saved.entry(id: step.id)?.fmFile)
        XCTAssertEqual(saved.entry(id: step.id)?.displayTitle, step.title)
    }

    func testFileExtensionIsRemovedBeforeTruncation() throws {
        let (store, step, _) = try makeStore()
        let stem = String(repeating: "A", count: 196)
        let entry = try store.setFileName(ids: [step.id], name: " \(stem).FmP12\t")
        XCTAssertEqual(entry?.fmFile, stem)
        let long = String(repeating: "B", count: 210)
        XCTAssertEqual(try store.setFileName(ids: [step.id], name: long)?.fmFile, String(long.prefix(200)))
    }

    func testCLIShowTextAndLiteralFileNames() throws {
        let (_, step, _) = try makeStore()
        let (status, before) = try runCLI(["show", step.id])
        XCTAssertEqual(status, 0)
        XCTAssertFalse(String(decoding: before, as: UTF8.self).contains("fmFile:"))
        for name in ["-Inventory", "--help", "--"] {
            XCTAssertEqual(try runCLI(["set-file", step.id, "--", name]).0, 0)
            let json = try runCLI(["show", step.id, "--json"]).1
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
            XCTAssertEqual(fields["fmFile"] as? String, name)
            XCTAssertEqual(try runCLI(["show", step.id]).1, before)
        }
    }

    func testCLIFileMetadata() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let xml = folder.appendingPathComponent("steps.xml")
        try SnippetValidator.skeleton(.XMSS).write(to: xml, atomically: true, encoding: .utf8)
        func result(_ args: [String]) throws -> [String: Any] {
            let (status, data) = try runCLI(args + ["--json"])
            XCTAssertEqual(status, 0)
            let json = try JSONSerialization.jsonObject(with: data)
            return try XCTUnwrap((json as? [[String: Any]])?.first ?? json as? [String: Any])
        }
        let added = try result(["add", xml.path, "--class", "XMSS", "--name", "Invoice", "--fm-file", "Billing"])
        let id = try XCTUnwrap(added["id"] as? String)
        XCTAssertEqual(added["fmFile"] as? String, "Billing")
        _ = try result(["set-file", "--no-folder", "1", "Sales"])
        for command in [["list"], ["show", id], ["find-name", "Invoice"], ["find-text", "Invoice"]] {
            XCTAssertEqual(try result(command)["fmFile"] as? String, "Sales")
        }
        _ = try result(["set-file", id, ""])
        XCTAssertTrue(try result(["show", id])["fmFile"] is NSNull)
    }

    func testPinMetadataDoesNotChangeTextOutput() throws {
        let (store, step, field) = try makeStore()
        let commands = [["show", step.id], ["list"], ["find-name", "Invoice"], ["find-text", "zebrafish"], ["folders"]]
        func output(_ args: [String]) throws -> Data {
            let (status, data) = try runCLI(args)
            XCTAssertEqual(status, 0)
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("pinned"))
            return data
        }
        let before = try commands.map(output)
        try store.setPinned(ids: [step.id, field.id], true)
        try store.setFolderPinned("Invoicing", true)
        XCTAssertEqual(try commands.map(output), before)
    }

    func testPinCommandsAndJSON() throws {
        let (_, step, field) = try makeStore()
        func flag(_ args: [String]) throws -> Bool {
            let (status, data) = try runCLI(args + ["--json"])
            XCTAssertEqual(status, 0)
            let value = try JSONSerialization.jsonObject(with: data)
            let row = (value as? [[String: Any]])?.first ?? value as? [String: Any]
            return try XCTUnwrap(row?["pinned"] as? Bool)
        }
        XCTAssertNotEqual(try runCLI(["pin", step.id, "missing"]).0, 0)
        XCTAssertFalse(try flag(["show", step.id]))
        XCTAssertTrue(try flag(["pin", step.id, field.id]))
        XCTAssertTrue(try flag(["list"]))
        XCTAssertTrue(try flag(["find-name", "Invoice"]))
        XCTAssertTrue(try flag(["find-text", "zebrafish"]))
        XCTAssertFalse(try flag(["unpin", "--folder", "Invoicing", "1"]))
        XCTAssertFalse(try flag(["unpin", step.id, field.id]))
        XCTAssertTrue(try flag(["folder", "pin", "Invoicing"]))
        XCTAssertTrue(try flag(["folders"]))
        XCTAssertFalse(try flag(["folder", "unpin", "Invoicing"]))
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
}
