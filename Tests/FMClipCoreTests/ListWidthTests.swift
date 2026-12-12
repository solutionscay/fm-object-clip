import CoreGraphics
import XCTest
@testable import FMObjectClip

/// The width math of the resizable list (PR #28).
final class ListWidthTests: XCTestCase {
    func testLimitLeavesTheDetailPaneItsMinimumWidth() {
        // The 760 pt minimum window: 760 - 400 - 1 = 359.
        XCTAssertEqual(ListWidth.limit(in: 760), 359)
        XCTAssertEqual(ListWidth.limit(in: 1001), 600)
        XCTAssertEqual(ListWidth.limit(in: 2000), 600)
        // Narrower than the list minimum plus the detail minimum: the list keeps its minimum.
        XCTAssertEqual(ListWidth.limit(in: 500), 340)
    }

    func testFractionalWindowWidthDoesNotOverflow() {
        // The review's case: at 760.5 pt the old code rounded 359.5 up to 360, and the right edge was at 761 pt.
        for total: CGFloat in [760.25, 760.5, 760.75, 800.5, 1000.5] {
            let list = ListWidth.shown(600, in: total)
            XCTAssertLessThanOrEqual(list + ListWidth.divider + ListWidth.minDetail, total, "window \(total)")
            XCTAssertEqual(list, list.rounded(), "whole points at \(total)")
        }
        XCTAssertEqual(ListWidth.shown(600, in: 760.5), 359)
    }

    func testShownClampsAfterRounding() {
        XCTAssertEqual(ListWidth.shown(450.4, in: 1200), 450)
        XCTAssertEqual(ListWidth.shown(450.6, in: 1200), 451)
        XCTAssertEqual(ListWidth.shown(100, in: 1200), 340)
        XCTAssertEqual(ListWidth.shown(599.7, in: 1200), 600)
        XCTAssertEqual(ListWidth.shown(700, in: 1200), 600)
        // A window resize changes only the shown width.
        XCTAssertEqual(ListWidth.shown(600, in: 760), 359)
    }

    func testDraggedIsStartPlusTranslationClamped() {
        let limit = ListWidth.limit(in: 1200)
        XCTAssertEqual(ListWidth.dragged(from: 340, by: 20, limit: limit), 360)
        XCTAssertEqual(ListWidth.dragged(from: 340, by: 60.4, limit: limit), 400)
        XCTAssertEqual(ListWidth.dragged(from: 340, by: -50, limit: limit), 340)
        XCTAssertEqual(ListWidth.dragged(from: 500, by: 300, limit: limit), 600)
        XCTAssertEqual(ListWidth.dragged(from: 359, by: 1000, limit: ListWidth.limit(in: 760.5)), 359)
    }

    func testCommitOnlyAfterARealWidthChange() {
        // No live width: the drag never changed the width (for example a vertical-only drag).
        XCTAssertNil(ListWidth.committed(from: 359, to: nil))
        // Back where it started, or held at a clamped edge.
        XCTAssertNil(ListWidth.committed(from: 359, to: 359))
        XCTAssertEqual(ListWidth.committed(from: 340, to: 400), 400)
        XCTAssertEqual(ListWidth.committed(from: 359, to: 340), 340)
    }

    func testVerticalDragInANarrowWindowKeepsTheStoredWidth() {
        // The review's probe: 600 stored, window at 760, a 10 pt vertical drag. Shown width 359, translation 0.
        let total: CGFloat = 760
        let start = ListWidth.shown(600, in: total)
        let live = ListWidth.dragged(from: start, by: 0, limit: ListWidth.limit(in: total))
        XCTAssertEqual(live, start)
        // The handle sets no live width when it equals the start, so nothing is committed.
        let dragWidth: CGFloat? = live != start ? live : nil
        XCTAssertNil(ListWidth.committed(from: start, to: dragWidth))
    }
}
