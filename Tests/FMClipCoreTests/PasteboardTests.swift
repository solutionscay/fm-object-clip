import AppKit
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

    /// An app that promised its data and does not answer blocks a read. So a check with nothing new must not read.
    func testWatcherDoesNotReadAnUnchangedPasteboard() {
        let owner = PromisingOwner()
        pasteboard.declareTypes([FMClass.XMSS.pasteboardType], owner: owner)
        let watcher = ClipboardWatcher(pasteboard: pasteboard) { _ in }
        for _ in 0..<3 { XCTAssertEqual(watcher.poll(), []) }
        XCTAssertEqual(owner.requests, 0)

        pasteboard.declareTypes([FMClass.XMSS.pasteboardType], owner: owner)
        watcher.settle()
        let settled = owner.requests
        XCTAssertGreaterThan(settled, 0)  // a change is read until it settles
        for _ in 0..<3 { XCTAssertEqual(watcher.poll(), []) }
        XCTAssertEqual(owner.requests, settled)
    }
}

/// Promises data and never gives it, so each read asks again.
private final class PromisingOwner: NSObject {
    var requests = 0
    @objc func pasteboard(_ sender: NSPasteboard, provideDataForType type: NSPasteboard.PasteboardType) { requests += 1 }
}
