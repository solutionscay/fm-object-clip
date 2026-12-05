import SwiftUI
import XCTest
@testable import FMClipCore
@testable import FMObjectClip

/// The fixes from the UI check of #3/#5: the drop operation of a group row, the limit text, and the footer path.
final class UICheckFixTests: XCTestCase {
    func testOnlyTheCurrentDropTargetCanUpdateOrExit() {
        let feedback = ListDropFeedback()
        let first = ListDropTarget(row: .clip("Invoice 7"), edge: .bottom)
        let header = ListDropTarget(row: .header("Customers"), edge: nil)
        let second = ListDropTarget(row: .clip("Customer 1"), edge: .bottom)
        feedback.enter(first)
        feedback.enter(header)
        feedback.exit(first.row)
        XCTAssertEqual(feedback.target, header)
        feedback.enter(second)
        feedback.update(first)
        feedback.exit(header.row)
        XCTAssertEqual(feedback.target, second)
        feedback.exit(second.row)
        feedback.update(second)
        XCTAssertNil(feedback.target)

        feedback.enter(second)
        feedback.clear() // Drop, cancellation, list change or disappearance.
        feedback.update(second)
        XCTAssertNil(feedback.target)
    }

    func testClipAndFolderDropsAtTheSectionBoundary() {
        let header = DropRow.header("Customers")
        func target(_ row: DropRow, folderDrag: Bool, y: CGFloat) -> ListDropTarget? {
            ListDropTarget.resolve(row: row, folderDrag: folderDrag, y: y, middle: 14, previous: nil)
        }
        XCTAssertEqual(target(.clip("Invoice 7"), folderDrag: false, y: 27),
                       ListDropTarget(row: .clip("Invoice 7"), edge: .bottom))
        XCTAssertEqual(target(header, folderDrag: false, y: 0), ListDropTarget(row: header, edge: nil))
        XCTAssertEqual(target(header, folderDrag: false, y: 27), ListDropTarget(row: header, edge: nil))
        XCTAssertEqual(target(header, folderDrag: true, y: 0)?.edge, .top)
        XCTAssertEqual(target(header, folderDrag: true, y: 27)?.edge, .bottom)
        XCTAssertEqual(target(.header(nil), folderDrag: true, y: 27)?.edge, .top)
        XCTAssertNil(target(.clip("Invoice 7"), folderDrag: true, y: 27))
    }

    func testCrossingTheMidpointDoesNotFlicker() throws {
        let feedback = ListDropFeedback()
        defer { feedback.clear() }
        let row = DropRow.clip("Invoice 7")
        func target(at y: CGFloat) throws -> ListDropTarget {
            try XCTUnwrap(ListDropTarget.resolve(row: row, folderDrag: false, y: y,
                                                 middle: 14, previous: feedback.target))
        }
        var changes: [VerticalEdge?] = []
        let observation = feedback.$target.sink { changes.append($0?.edge) }
        defer { observation.cancel() }
        feedback.enter(try target(at: 10))
        for y: CGFloat in [13, 14, 15, 14, 17, 15, 14, 13, 11] {
            feedback.update(try target(at: y))
        }
        XCTAssertEqual(changes, [nil, .top, .bottom, .top])
    }

    func testLimitFromText() {
        XCTAssertEqual(ClipSettings.limit(fromText: "1000"), 1000)
        XCTAssertEqual(ClipSettings.limit(fromText: " 1 000 "), 1000)
        XCTAssertEqual(ClipSettings.limit(fromText: "1,000"), 1000)
        XCTAssertEqual(ClipSettings.limit(fromText: "1"), 10)  // clamped to the range
        XCTAssertEqual(ClipSettings.limit(fromText: "999999"), 100_000)
        XCTAssertNil(ClipSettings.limit(fromText: ""))
        XCTAssertNil(ClipSettings.limit(fromText: "abc"))
        XCTAssertNil(ClipSettings.limit(fromText: "10.5"))
    }

    func testFooterShortPath() {
        let home = "/Users/demo"
        XCTAssertEqual(HistoryOverrideNote.shortPath(URL(fileURLWithPath: "/Users/demo/Desktop/demo/history"), home: home),
                       "~/Desktop/demo/history")
        XCTAssertEqual(HistoryOverrideNote.shortPath(URL(fileURLWithPath: "/Users/demo"), home: home), "~")
        XCTAssertEqual(HistoryOverrideNote.shortPath(URL(fileURLWithPath: "/Users/demonstration/h"), home: home),
                       "/Users/demonstration/h")
        XCTAssertEqual(HistoryOverrideNote.shortPath(URL(fileURLWithPath: "/tmp/history"), home: home), "/tmp/history")
    }
}
