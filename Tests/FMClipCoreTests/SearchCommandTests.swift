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

    private func runCLI(_ args: [String]) throws -> (Int32, Data) {
        let process = Process()
        process.executableURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("fm-object-clip-cli")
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
