import Foundation

/// The short time of a list row: the time for today, "Yesterday", else a short date ("Nov 18"), with the year for an
/// earlier year ("Nov 18, 2025").
public enum ShortTime {
    public static func format(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        let formatters = Formatters.shared(calendar: calendar, locale: locale)
        if calendar.isDate(date, inSameDayAs: now) { return formatters.time.string(from: date) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return (sameYear ? formatters.day : formatters.dayAndYear).string(from: date)
    }

    /// A date formatter is slow to make, and each row of the list needs one. The set stays until the calendar, the
    /// time zone or the locale changes. The day is not part of it: `format` compares the day at each call.
    private struct Formatters {
        let calendar: Calendar, locale: Locale
        let time: DateFormatter, day: DateFormatter, dayAndYear: DateFormatter

        private init(calendar: Calendar, locale: Locale) {
            func make(_ set: (DateFormatter) -> Void) -> DateFormatter {
                let f = DateFormatter()
                f.calendar = calendar
                f.timeZone = calendar.timeZone
                f.locale = locale
                set(f)
                return f
            }
            self.calendar = calendar
            self.locale = locale
            time = make { $0.dateStyle = .none; $0.timeStyle = .short }
            day = make { $0.setLocalizedDateFormatFromTemplate("MMMd") }
            dayAndYear = make { $0.setLocalizedDateFormatFromTemplate("MMMdyyyy") }
        }

        private static let lock = NSLock()
        private static var last: Formatters?
        /// How many sets were made, for the tests.
        static var made = 0

        static func reset() {
            lock.lock()
            defer { lock.unlock() }
            last = nil
        }

        /// It lives as long as the process, so the reset does not need a list on screen. No queue: the reset is done
        /// before the post returns, and each view that shows its times again after it gets new formatters.
        private static let observers: [NSObjectProtocol] =
            [NSLocale.currentLocaleDidChangeNotification, .NSSystemTimeZoneDidChange, .NSCalendarDayChanged].map {
                NotificationCenter.default.addObserver(forName: $0, object: nil, queue: nil) { _ in reset() }
            }

        static func shared(calendar: Calendar, locale: Locale) -> Formatters {
            _ = observers
            lock.lock()
            defer { lock.unlock() }
            if let last, last.calendar == calendar, last.locale == locale { return last }
            let new = Formatters(calendar: calendar, locale: locale)
            last = new
            made += 1
            return new
        }
    }

    static var formatterSets: Int { Formatters.made }

    /// Makes new formatters at the next time. A change of the region settings, the time zone or the day does this too:
    /// the 24-hour clock can change without a new locale.
    public static func resetFormatters() { Formatters.reset() }

    private static func parser(_ options: ISO8601DateFormatter.Options) -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = options
        return f
    }
    private static let fractional = parser([.withInternetDateTime, .withFractionalSeconds])
    private static let whole = parser([.withInternetDateTime])

    /// The date of a time with fractional seconds, as the app writes it. Nil for another form.
    public static func parseFractional(_ iso: String) -> Date? { fractional.date(from: iso) }

    /// The date of an ISO 8601 time from index.json (with or without fractional seconds).
    public static func parse(_ iso: String) -> Date? {
        fractional.date(from: iso) ?? whole.date(from: iso)
    }
}
