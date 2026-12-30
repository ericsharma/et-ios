import Foundation
import Testing
@testable import ETCore

@Suite struct LaterTests {
    /// Foundation puts a narrow no-break space before AM and PM.
    func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ")
    }

    func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    /// 2026-12-30 (a Wednesday) at `hour`:`minute` in New York.
    func newYork(_ hour: Int, _ minute: Int = 0, day: Int = 30) -> Date {
        calendar("America/New_York").date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test func tonightTomorrowAndNextWeekInTheDevicesTime() {
        let ny = calendar("America/New_York")
        let choices = Later.choices(now: newYork(10), calendar: ny)
        #expect(choices.map(\.choice) == [.tonight, .tomorrow, .nextWeek])
        #expect(choices.map(\.date) == [newYork(19), newYork(9, day: 31), ny.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 9))!])
        #expect(choices.map { plain(Later.label($0.choice, $0.date, calendar: ny)) } == ["Tonight, 7:00 PM", "Tomorrow, 9:00 AM", "Next week, Mon 9:00 AM"])
        // From 18:00 tonight is no choice.
        #expect(Later.choices(now: newYork(18, 5), calendar: ny).map(\.choice) == [.tomorrow, .nextWeek])
    }

    /// On a Sunday, next week is the Monday after tomorrow, not tomorrow.
    @Test func nextWeekIsNeverTomorrow() {
        let ny = calendar("America/New_York")
        let sunday = ny.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 20))!
        let next = Later.date(.nextWeek, now: sunday, calendar: ny)
        #expect(next == ny.date(from: DateComponents(year: 2027, month: 1, day: 11, hour: 9)))
    }

    @Test func aDatePickedIsItsMorning() {
        let ny = calendar("America/New_York")
        let day = ny.date(from: DateComponents(year: 2027, month: 2, day: 1, hour: 15))!
        #expect(Later.morning(of: day, calendar: ny) == ny.date(from: DateComponents(year: 2027, month: 2, day: 1, hour: 9)))
    }

    /// The same moment, read on a trip: the words follow the device's zone.
    @Test func aTripMovesTheWordsNotTheMoment() {
        let until = newYork(9, day: 31)
        #expect(plain(Later.text(until, now: newYork(10), calendar: calendar("America/New_York"))) == "tomorrow 9:00 AM")
        #expect(plain(Later.text(until, now: newYork(10), calendar: calendar("Europe/Paris"))) == "tomorrow 3:00 PM")
        #expect(plain(Later.text(until, now: newYork(10), calendar: calendar("Asia/Tokyo"))) == "today 11:00 PM")
    }

    @Test func farDatesSayTheDay() {
        let ny = calendar("America/New_York")
        let now = newYork(10)
        #expect(plain(Later.text(newYork(19), now: now, calendar: ny)) == "today 7:00 PM")
        #expect(plain(Later.text(ny.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 9))!, now: now, calendar: ny)) == "Mon 9:00 AM")
        #expect(plain(Later.text(ny.date(from: DateComponents(year: 2027, month: 2, day: 1, hour: 9))!, now: now, calendar: ny)) == "Feb 1, 2027")
        let march = ny.date(from: DateComponents(year: 2027, month: 3, day: 1, hour: 9))!
        #expect(plain(Later.text(march, now: ny.date(from: DateComponents(year: 2027, month: 1, day: 10))!, calendar: ny)) == "Mar 1")
        #expect(Later.count(3) == "3 later")
    }

    @Test func anOlderBoardSaysWhatItNeeds() {
        #expect(Later.error("unknown variant `later`, expected one of `claim`, …") == "Later needs etd 0.0.53 or newer on the Board's machine")
        #expect(Later.error("#3 is done; reopen it first") == "#3 is done; reopen it first")
    }
}
