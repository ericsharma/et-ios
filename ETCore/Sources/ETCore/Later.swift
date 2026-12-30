import Foundation

/// A task that waits for a date (Board #450): the times Later offers, and
/// what a row says of its date. etd keeps the time in UTC (Unix seconds) and
/// brings the task back then; the app picks and shows it in the device's
/// time zone, so a trip moves the words, never the moment.
public enum Later {
    public enum Choice: Hashable, Sendable, CaseIterable {
        case tonight, tomorrow, nextWeek
    }

    /// The hour of "tonight", and of a morning.
    static let evening = 19
    static let morning = 9

    /// Tonight at 19:00 while it is before 18:00, tomorrow at 9:00, and next
    /// Monday at 9:00 (the one after tomorrow).
    public static func choices(now: Date, calendar: Calendar) -> [(choice: Choice, date: Date)] {
        Choice.allCases.compactMap { choice in date(choice, now: now, calendar: calendar).map { (choice, $0) } }
    }

    public static func date(_ choice: Choice, now: Date, calendar: Calendar) -> Date? {
        let today = calendar.startOfDay(for: now)
        switch choice {
        case .tonight:
            guard calendar.component(.hour, from: now) < evening - 1 else { return nil }
            return calendar.date(bySettingHour: evening, minute: 0, second: 0, of: today)
        case .tomorrow:
            return calendar.date(byAdding: .day, value: 1, to: today).flatMap { at(morning, of: $0, calendar) }
        case .nextWeek:
            let after = calendar.date(byAdding: .day, value: 1, to: today) ?? today
            let monday = calendar.nextDate(after: after, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime)
            return monday.flatMap { at(morning, of: $0, calendar) }
        }
    }

    /// A day picked in a calendar: its morning, at 9:00 there.
    public static func morning(of day: Date, calendar: Calendar) -> Date {
        at(morning, of: day, calendar) ?? day
    }

    /// The menu's words: "Tonight, 7:00 PM", "Tomorrow, 9:00 AM", "Next week, Mon 9:00 AM".
    public static func label(_ choice: Choice, _ date: Date, calendar: Calendar) -> String {
        switch choice {
        case .tonight: "Tonight, \(format(date, "j:mm", calendar))"
        case .tomorrow: "Tomorrow, \(format(date, "j:mm", calendar))"
        case .nextWeek: "Next week, \(format(date, "EEE j:mm", calendar))"
        }
    }

    /// When it comes back, in the device's time: "today 7:00 PM", "tomorrow
    /// 9:00 AM", "Mon 9:00 AM" within a week, then "Feb 1" or "Feb 1, 2028".
    public static func text(_ until: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: until)).day ?? 0
        switch days {
        case ..<1: return "today \(format(until, "j:mm", calendar))"
        case 1: return "tomorrow \(format(until, "j:mm", calendar))"
        case 2..<7: return format(until, "EEE j:mm", calendar)
        default:
            let sameYear = calendar.component(.year, from: until) == calendar.component(.year, from: now)
            return format(until, sameYear ? "MMM d" : "MMM d, y", calendar)
        }
    }

    /// The closed row of the tasks that wait: "3 later".
    public static func count(_ n: Int) -> String {
        "\(n) later"
    }

    /// A Board whose etd does not know Later refuses the change.
    public static func error(_ text: String) -> String {
        text.contains("unknown variant") ? "Later needs etd 0.0.53 or newer on the Board's machine" : text
    }

    private static func at(_ hour: Int, of day: Date, _ calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: calendar.startOfDay(for: day))
    }

    private static func format(_ date: Date, _ template: String, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = calendar.locale ?? .current
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}
