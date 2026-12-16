import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import FMClipCore

final class PasteboardTests: XCTestCase {
    var pasteboard: NSPasteboard!

    override func setUp() {
        // A private, named pasteboard. The tests never use the general clipboard.
        pasteboard = NSPasteboard(name: NSPasteboard.Name("fm-object-clip-tests-\(UUID().uuidString)"))
    }

    override func tearDown() {
        pasteboard.releaseGlobally()
    }

    func testClassList() {
        XCTAssertEqual(FMClass.allCases.map(\.rawValue), ["XMSS", "XMTB", "XMFD", "XML2", "XMSC"])
    }

    func testTypeNames() {
        XCTAssertEqual(FMClass.XMSC.pasteboardType.rawValue, "CorePasteboardFlavorType 0x584D5343")
        XCTAssertEqual(FMClass.XMSS.pasteboardType.rawValue, "CorePasteboardFlavorType 0x584D5353")
        XCTAssertEqual(FMClass.XMTB.pasteboardType.rawValue, "CorePasteboardFlavorType 0x584D5442")
        XCTAssertEqual(FMClass.XMFD.pasteboardType.rawValue, "CorePasteboardFlavorType 0x584D4644")
        XCTAssertEqual(FMClass.XML2.pasteboardType.rawValue, "CorePasteboardFlavorType 0x584D4C32")
    }

    func testWriteAndReadEachClass() throws {
        for cls in FMClass.allCases {
            let data = Samples.data(for: cls)
            XCTAssertNotNil(FMPasteboard.write(data, as: cls, to: pasteboard))
            XCTAssertEqual(FMPasteboard.read(pasteboard), [FMObject(cls: cls, data: data)])
        }
    }

    func testWatcherReadsDynamicScriptTypesAndMetadata() throws {
        var captured: [FMObject] = []
        let watcher = ClipboardWatcher(pasteboard: pasteboard) { captured += $0 }
        let xml = Samples.data(for: .XMSC)
        let flavor = "CorePasteboardFlavorType 0x584D5343"
        for (tag, value) in [("com.apple.ostype", "XMSC"), ("com.apple.nspboard-type", flavor)] {
            let item = NSPasteboardItem()
            func put(_ data: Data, _ code: String, _ tagClass: String = "com.apple.ostype") throws {
                let type = try XCTUnwrap(UTType(tag: code, tagClass: UTTagClass(rawValue: tagClass), conformingTo: nil))
                XCTAssertTrue(item.setData(data, forType: .init(type.identifier)))
            }
            try put(xml, value, tag)
            try put(Data("Contacts".utf8), "FOPN")
            try put(Data("CRM".utf8), "FOPF")
            try put(Data("3".utf8), "FOPO")
            pasteboard.clearContents()
            XCTAssertTrue(pasteboard.writeObjects([item]))
            XCTAssertEqual(watcher.settle(), [FMObject(cls: .XMSC, data: xml, name: "Contacts", folder: "CRM", order: 3)])
            XCTAssertTrue(watcher.poll().isEmpty)
        }
        XCTAssertEqual(captured.count, 2)
    }

    func testDeclaredScriptCanArriveAfterTwoEmptyPolls() {
        let watcher = ClipboardWatcher(pasteboard: pasteboard) { _ in }
        let type = NSPasteboard.PasteboardType("CorePasteboardFlavorType 0x584D5343")
        let count = pasteboard.declareTypes([type], owner: nil)
        XCTAssertTrue(watcher.settle().isEmpty)
        let xml = Samples.data(for: .XMSC)
        XCTAssertTrue(pasteboard.setData(xml, forType: type))
        XCTAssertEqual(pasteboard.changeCount, count)
        XCTAssertEqual(watcher.settle(), [FMObject(cls: .XMSC, data: xml)])
        XCTAssertTrue(watcher.poll().isEmpty)
    }

    func testUnreadableScriptDoesNotExtendTheDeadline() {
        let watcher = ClipboardWatcher(pasteboard: pasteboard) { _ in XCTFail("Late script captured") }
        var clock = Date(timeIntervalSince1970: 1000)
        watcher.now = { clock }
        let type = FMClass.XMSC.pasteboardType
        pasteboard.declareTypes([type], owner: nil)
        watcher.poll()
        clock.addTimeInterval(ClipboardWatcher.maxWait + 0.1)
        watcher.poll()
        pasteboard.setData(Samples.data(for: .XMSC), forType: type)
        XCTAssertTrue(watcher.settle().isEmpty)
    }

    func testPlainTextIsIgnored() {
        pasteboard.clearContents()
        pasteboard.setString("<fmxmlsnippet/>", forType: .string)
        XCTAssertEqual(FMPasteboard.read(pasteboard), [])
    }

    func testWatcherCapturesOnlyNewFileMakerContents() throws {
        var captured: [FMObject] = []
        let watcher = ClipboardWatcher(pasteboard: pasteboard) { captured += $0 }
        XCTAssertEqual(watcher.poll(), [])  // no change

        pasteboard.clearContents()
        pasteboard.setString("plain text", forType: .string)
        XCTAssertEqual(watcher.settle(), [])
        XCTAssertTrue(captured.isEmpty)

        let data = Samples.data(for: .XMSS)
        FMPasteboard.write(data, as: .XMSS, to: pasteboard)
        XCTAssertEqual(watcher.settle().map(\.cls), [.XMSS])
        XCTAssertEqual(watcher.poll(), [])  // same change count
        XCTAssertEqual(captured.count, 1)

        let count = FMPasteboard.write(data, as: .XMSS, to: pasteboard)!
        watcher.ignore(changeCount: count)
        XCTAssertEqual(watcher.settle(), [])
        XCTAssertEqual(captured.count, 1)
    }
}
