import AppKit
import XCTest
@testable import FMClipCore

final class SnippetTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func check(_ body: String) -> [SnippetValidator.Finding] {
        SnippetValidator.validate(Data(SnippetValidator.wrap(body, cls: .XMSS).utf8), cls: .XMSS)
    }

    private func body(_ name: String) throws -> String {
        let xml = try XCTUnwrap(StepCatalog.lookup(name)).template.xml
        let root = try XCTUnwrap(XMLDocument(xmlString: xml).rootElement())
        return try XCTUnwrap(root.elements(forName: "Step").first).xmlString
    }

    func testCatalogAndTemplates() throws {
        let steps = StepCatalog.all
        XCTAssertEqual(Set(steps.map(\.name)).count, 216)
        XCTAssertEqual(Set(steps.map(\.id)).count, 216)
        XCTAssertEqual(StepCatalog.lookup(" configure rag account ")?.name, "Configure RAG Account")
        XCTAssertEqual(StepCatalog.lookup("Go to Record/Request/Page")?.id, 16)
        let vendor = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ThirdParty/agentic-fm")
        XCTAssertEqual(try String(contentsOf: vendor.appendingPathComponent("step-catalog-en.json")), StepData.catalog)
        var files = 0
        let paths = try XCTUnwrap(FileManager.default.enumerator(atPath: vendor.appendingPathComponent("steps").path))
        for case let path as String in paths where path.hasSuffix(".xml") {
            files += 1
            let xml = try String(contentsOf: vendor.appendingPathComponent("steps/" + path))
            let root = try XCTUnwrap(XMLDocument(xmlString: xml).rootElement())
            let node = try XCTUnwrap(root.elements(forName: "Step").first)
            let step = try XCTUnwrap(StepCatalog.lookup(Titles.attr(node, "name") ?? ""))
            XCTAssertEqual(StepData.templates[step.id], xml)
            XCTAssertEqual(Titles.attr(node, "id"), String(step.id))
            // A block template contains one step. Give it its required neighbors.
            var snippet = step.template.xml
            if let block = step.blockPair {
                var names = block.partners
                names.insert(step.name, at: block.role == "open" ? 0 : 1)
                snippet = SnippetValidator.wrap(try names.map(body).joined(), cls: .XMSS)
            }
            let findings = SnippetValidator.validate(Data(snippet.utf8), cls: .XMSS)
            XCTAssertTrue(findings.isEmpty, "\(step.name): \(findings.map(\.line))")
        }
        XCTAssertEqual(files, 216)
    }

    func testStructure() throws {
        for cls in FMClass.allCases {
            let data = Data(SnippetValidator.skeleton(cls).utf8)
            XCTAssertTrue(SnippetValidator.validate(data, cls: cls).isEmpty)
        }
        XCTAssertEqual(SnippetValidator.validate(Data("<bad>".utf8), cls: .XMSS).first?.rule, "S001")
        XCTAssertEqual(SnippetValidator.validate(Data("<wrong/>".utf8), cls: .XMSS).first?.rule, "S002")
        XCTAssertEqual(check("<Field/>").first?.rule, "S020")
        XCTAssertEqual(check("<Script/>").first?.rule, "S003")
        XCTAssertEqual(check("").first?.rule, "S010")
        XCTAssertTrue(check("<Step/>").allSatisfy { $0.level == "warning" })
        XCTAssertTrue(check(##"<Step enable="True" id="89" name="# (comment)"/>"##).isEmpty)
        let unknown = try check(body("Set Variable") + #"<Step name="Bad" enable="True" id="1"/>"#)
        XCTAssertEqual(unknown.first?.rule, "S008")
        XCTAssertEqual(unknown.first?.step, 2)
        XCTAssertNil(unknown.first?.hint)
        XCTAssertNil(StepCatalog.lookup("Set Varible"))
        let missing = check(#"<Step name="Set Variable" enable="True" id="141"><Value/></Step>"#)
        XCTAssertEqual(missing.map(\.rule), ["S014", "S014"])
        XCTAssertTrue(missing.allSatisfy { $0.level == "warning" && $0.name == "Set Variable" })
        let warnings = check(#"<Step name="Set Error Capture" enable="True" id="0"><Set state="bad"/><Other/></Step>"#)
        XCTAssertEqual(Set(warnings.map(\.rule)), ["S012", "S013", "S016"])
        XCTAssertTrue(warnings.allSatisfy { $0.level == "warning" })
    }

    func testBlocks() throws {
        XCTAssertEqual(try check(body("If")).first?.rule, "S005")
        XCTAssertEqual(try check(body("End Loop")).first?.rule, "S005")
        let crossing = try ["Open Transaction", "If", "Commit Transaction", "End If"].map(body).joined()
        XCTAssertTrue(check(crossing).isEmpty)
        XCTAssertEqual(try check(body("Exit Loop If")).first?.level, "warning")
        for names in [["If"], ["End Loop"], ["Else"], ["If", "Else", "Else", "End If"], ["Loop", "If", "End Loop", "End If"]] {
            XCTAssertTrue(try check(names.map(body).joined()).contains { $0.level == "error" })
        }
        XCTAssertEqual(try check(body("Exit Loop If")).first?.rule, "S007")
        XCTAssertEqual(try check(["If", "Else", "Else If", "End If"].map(body).joined()).first?.rule, "S006")
        XCTAssertTrue(try check(["Loop", "If", "Exit Loop If", "End If", "End Loop"].map(body).joined()).isEmpty)
    }

    func testCopyBacksAndNewStepPassValidateAndAdd() throws {
        // FileMaker 26.0.3 copy-backs from agentic-fm, get-folder-path c01 and new-window CURR.
        let folderPath = #"""
        <Step enable="True" id="181" name="Get Folder Path">
          <AllowFolderCreation state="True"/>
          <DisableStepCollapsed state="False"/>
          <Name>$result</Name>
        </Step>
        """#
        let window = #"""
        <Step enable="True" id="122" name="New Window">
          <DisableStepCollapsed state="False"/>
          <LayoutDestination value="CurrentLayout"/>
          <NewWndStyles DimParentWindow="No" Toolbars="Yes" MenuBar="Yes" Style="Document" Close="Yes" Minimize="Yes" Maximize="Yes" Resize="Yes" Styles="1076299266"/>
        </Step>
        """#
        let newer = #"<Step id="0" enable="True" name="Set Variable by Name"/>"#
        let input = folder.appendingPathComponent("sample.xml")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (step, rules) in [(folderPath, ["S014", "S014", "S014"]), (window, ["S014"]), (newer, ["S008"])] {
            XCTAssertEqual(check(step).map(\.rule), rules)
            try Data(SnippetValidator.wrap(step, cls: .XMSS).utf8).write(to: input)
            for command in ["validate", "add"] {
                XCTAssertEqual(try runCLI([command, input.path, "--class", "XMSS"]).0, 0)
            }
        }
    }

    func testBlockExamplesComeFromHistory() throws {
        let store = try HistoryStore(folder: folder)
        let names = ["If", "Else If", "Else", "End If", "Loop", "End Loop"]
        let xml = SnippetValidator.wrap(try names.map(body).joined(), cls: .XMSS)
        let entry = try store.add(Data(xml.utf8), cls: .XMSS)
        for name in names {
            let result = try runCLI(["example-step", name, "--json"])
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: result.1) as? [String: String])
            XCTAssertTrue(json["source"]?.contains(entry.id) == true, name)
        }
    }

    func testExampleSkipsHistoryWithWarnings() throws {
        let store = try HistoryStore(folder: folder)
        let step = try XCTUnwrap(StepCatalog.lookup("Set Window Title"))
        let current = #"""
        <Step enable="True" id="124" name="Set Window Title">
          <Window value="Current"/><Name><Calculation>"Sample"</Calculation></Name>
        </Step>
        """#
        XCTAssertEqual(check(current).map(\.rule), ["S014"])
        try store.add(Data(SnippetValidator.wrap(current, cls: .XMSS).utf8), cls: .XMSS)
        let result = try runCLI(["example-step", "set window title"])
        XCTAssertEqual(String(decoding: result.1, as: UTF8.self), step.template.xml + "\n")
        let older = try store.add(Data(step.template.xml.utf8), cls: .XMSS, now: .distantPast)
        XCTAssertTrue(step.example(in: store)?.source.contains(older.id) == true)
    }

    func testHistoryAndForcedTemplate() throws {
        let store = try HistoryStore(folder: folder)
        let name = "# (comment)"
        XCTAssertNil(StepCatalog.lookup(name)?.example(in: store))
        let xml = SnippetValidator.skeleton(.XMSS)
        try store.add(Data(xml.utf8), cls: .XMSS, now: .distantPast)
        let newer = xml.replacingOccurrences(of: "replace me", with: "newer").replacingOccurrences(of: "True", with: "False")
        let entry = try store.add(Data(newer.utf8), cls: .XMSS, source: "cli")
        try store.setArchived(ids: [entry.id], true)
        let result = try runCLI(["example-step", name, "--json"])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: result.1) as? [String: String])
        XCTAssertTrue(json["source"]?.contains(entry.id) == true)
        XCTAssertTrue(json["xml"]?.contains("newer") == true)
        let forced = try runCLI(["example-step", name, "--template"])
        XCTAssertEqual(String(decoding: forced.1, as: UTF8.self), StepCatalog.lookup(name)!.template.xml + "\n")
    }

    func testCLIAddAndValidate() throws {
        let store = try HistoryStore(folder: folder)
        let input = folder.appendingPathComponent("bad.input")
        try Data("<broken>".utf8).write(to: input)
        let args = [input.path, "--class", "XMSS"]
        let result = try runCLI(["validate", "--json"] + args)
        XCTAssertEqual(result.0, 1)
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: result.1) as? [String: Any])
        XCTAssertEqual(report["errors"] as? Int, 1)
        XCTAssertEqual(try runCLI(["add"] + args).0, 1)
        try store.reload()
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(try runCLI(["add", "--force"] + args).0, 0)
        let warning = SnippetValidator.skeleton(.XMSS).replacingOccurrences(of: "89", with: "0")
        try Data(warning.utf8).write(to: input)
        XCTAssertEqual(try runCLI(["add"] + args).0, 0)
        try store.reload()
        XCTAssertEqual(store.entries.count, 2)
    }

    func testWholeScripts() {
        let single = Samples.data(for: .XMSC)
        XCTAssertEqual(Titles.title(for: .XMSC, data: single, time: "T"), "Agentic-fm Menu")
        XCTAssertEqual(Summary.summary(for: .XMSC, data: single), "#")

        let first = #"<Script name="A"><Step name="Perform Script"><Script name="Ref"/></Step></Script>"#
        let second = #"<Script name="B"><Step name="Beep" enable="False"/></Script>"#
        for body in [first + second, "<Group>\(first)<Group>\(second)</Group></Group>"] {
            let data = Data(SnippetValidator.wrap(body, cls: .XMSC).utf8)
            XCTAssertTrue(SnippetValidator.validate(data, cls: .XMSC).isEmpty)
            XCTAssertEqual(check(body).first?.rule, "S003")
            XCTAssertEqual(Titles.title(for: .XMSC, data: data, time: "T"), "A + 1 more")
            XCTAssertEqual(Summary.summary(for: .XMSC, data: data), "A\nPerform Script [ \"Ref\" … ]\nB\n// Beep")
        }
        for body in ["<Group/>", "<Script/>"] {
            let data = Data(SnippetValidator.wrap(body, cls: .XMSC).utf8)
            XCTAssertTrue(SnippetValidator.validate(data, cls: .XMSC).isEmpty)
            XCTAssertEqual(Titles.title(for: .XMSC, data: data, time: "T"), "XMSC T")
        }
        for body in ["<Step/>", "<Script/><Step/>", "<Field/>"] {
            let data = Data(SnippetValidator.wrap(body, cls: .XMSC).utf8)
            XCTAssertEqual(Titles.title(for: .XMSC, data: data, time: "T"), "XMSC T")
            XCTAssertEqual(SnippetValidator.validate(data, cls: .XMSC).first?.rule, "S020")
        }
    }

    func testOnlyWholeScriptsSkipCommentWarnings() {
        for cls in FMClass.allCases {
            let end = cls == .XMSC ? "</Script>" : "</fmxmlsnippet>"
            let xml = SnippetValidator.skeleton(cls).replacingOccurrences(of: end, with: "<!-- note -->" + end)
            let data = Data(xml.utf8)
            XCTAssertEqual(SnippetValidator.validate(data, cls: cls).map(\.rule), cls == .XMSC ? [] : ["S011"])
        }
    }

    func testScriptRoundTrip() throws {
        let store = try HistoryStore(folder: folder)
        let input = folder.appendingPathComponent("script.xml")
        let data = Samples.data(for: .XMSC)
        try data.write(to: input)
        let skeleton = try runCLI(["skeleton", "--class", "XMSC"])
        XCTAssertEqual(skeleton.0, 0)
        XCTAssertEqual(skeleton.1, try runCLI(["skeleton", "XMSC"]).1)
        XCTAssertEqual(try runCLI(["validate", input.path, "--class", "XMSS"]).0, 1)
        for command in ["validate", "add"] {
            XCTAssertEqual(try runCLI([command, input.path, "--class", "XMSC"]).0, 0)
        }
        try store.reload()
        let entry = try XCTUnwrap(store.entries.first)
        let list = try runCLI(["list", "--class", "XMSC"]).1
        XCTAssertTrue(String(decoding: list, as: UTF8.self).contains(entry.id))
        XCTAssertEqual(try runCLI(["xml", entry.id]).1, data)

        let board = NSPasteboard(name: .init("fm-object-clip-tests-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let watcher = ClipboardWatcher(pasteboard: board) { _ in }
        XCTAssertNotNil(try store.copy(entry, to: board))
        XCTAssertEqual(watcher.settle(), [FMObject(cls: .XMSC, data: data)])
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
