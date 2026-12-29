import XCTest
@testable import FMClipCore

final class ShortTimeTests: XCTestCase {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    let locale = Locale(identifier: "en_US")

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func format(_ d: Date) -> String {
        ShortTime.format(d, now: date(2026, 11, 20, 15, 0), calendar: calendar, locale: locale)
    }

    func testToday() {
        XCTAssertEqual(format(date(2026, 11, 20, 9, 5)).replacingOccurrences(of: "\u{202F}", with: " "), "9:05 AM")
    }

    func testYesterday() {
        XCTAssertEqual(format(date(2026, 11, 19, 23, 59)), "Yesterday")
        XCTAssertEqual(format(date(2026, 11, 19, 0, 1)), "Yesterday")
    }

    func testThisYear() {
        XCTAssertEqual(format(date(2026, 11, 18)), "Nov 18")
        XCTAssertEqual(format(date(2026, 1, 2)), "Jan 2")
    }

    func testEarlierYear() {
        XCTAssertEqual(format(date(2025, 11, 18)), "Nov 18, 2025")
    }

    func testParse() {
        XCTAssertNotNil(ShortTime.parse("2026-11-20T17:21:29.755Z"))
        XCTAssertNotNil(ShortTime.parse("2026-11-20T17:21:29Z"))
        XCTAssertNil(ShortTime.parse("not a time"))
    }

    /// The formatters stay between calls. Another time zone, locale or day must still change the text.
    func testTheSharedFormattersFollowTheRegionAndTheDay() {
        let at = date(2026, 11, 20, 15, 0)
        func text(_ calendar: Calendar, _ locale: String, now: Date) -> String {
            ShortTime.format(at, now: now, calendar: calendar, locale: Locale(identifier: locale))
        }
        var other = calendar
        other.timeZone = TimeZone(secondsFromGMT: calendar.timeZone.secondsFromGMT(for: at) + 3600)!
        let first = text(calendar, "en_GB", now: at)
        XCTAssertEqual(first, "15:00")
        XCTAssertEqual(text(other, "en_GB", now: at), "16:00")
        XCTAssertNotEqual(text(calendar, "en_US", now: at), first)
        XCTAssertEqual(text(calendar, "en_GB", now: at), first)
        XCTAssertEqual(text(calendar, "en_GB", now: at.addingTimeInterval(86400)), "Yesterday")
        XCTAssertEqual(text(calendar, "en_GB", now: at.addingTimeInterval(3 * 86400)), "20 Nov")
        XCTAssertEqual(text(calendar, "en_GB", now: at.addingTimeInterval(400 * 86400)), "20 Nov 2026")
    }

    /// The 24-hour clock can change with the same locale. Then only the notification tells it, and no list is on
    /// screen here. A formatter that comes from the store after each one is a new formatter.
    func testARegionChangeWithTheSameLocaleMakesNewFormatters() {
        _ = format(date(2026, 11, 20, 15, 0))
        for name in [NSLocale.currentLocaleDidChangeNotification, .NSSystemTimeZoneDidChange, .NSCalendarDayChanged] {
            let before = ShortTime.formatterSets
            _ = format(date(2026, 11, 20, 15, 0))
            XCTAssertEqual(ShortTime.formatterSets, before, "the set stays between calls")
            NotificationCenter.default.post(name: name, object: nil)
            _ = format(date(2026, 11, 20, 15, 0))
            XCTAssertEqual(ShortTime.formatterSets, before + 1, name.rawValue)
        }
    }
}
