import Foundation
import Testing
@testable import ETCore

struct OpenedTimesTests {
    private let now = Date(timeIntervalSince1970: 1_766_650_000.5)

    @Test func anotherDeviceOpenedItLater() {
        var opened = OpenedTimes(["hub/a": now, "hub/b": now.addingTimeInterval(-60)])
        opened.take(["hub/a": 1_766_649_000, "hub/b": 1_766_649_990, "hub/c": 1_766_649_980])
        #expect(opened["hub/a"] == now) // this device's is newer
        #expect(opened["hub/b"] == Date(timeIntervalSince1970: 1_766_649_990))
        #expect(opened["hub/c"] == Date(timeIntervalSince1970: 1_766_649_980))
        #expect(opened.due(now: now) == ["hub/a": 1_766_650_000])
    }

    @Test func eachTimeIsSentOnce() {
        var opened = OpenedTimes()
        opened.mark("hub/a", now: now)
        #expect(opened.due(now: now).isEmpty) // the Board has not answered, or is older
        opened.take([:])
        let due = opened.due(now: now)
        #expect(due == ["hub/a": 1_766_650_000])
        opened.sent(due)
        opened.take(["hub/a": 1_766_649_900]) // its clock is behind
        #expect(opened.due(now: now).isEmpty)
        opened.mark("hub/a", now: now.addingTimeInterval(5))
        #expect(opened.due(now: now) == ["hub/a": 1_766_650_005])
        opened.take(nil)
        #expect(opened.due(now: now).isEmpty)
    }

    @Test func oldTimesStayHere() {
        var opened = OpenedTimes(["hub/old": now.addingTimeInterval(-2 * 86400), "hub/gone": now.addingTimeInterval(-15 * 86400)])
        opened.take([:])
        #expect(opened.due(now: now).isEmpty)
        opened.mark("hub/a", now: now)
        #expect(Set(opened.times.keys) == ["hub/old", "hub/a"])
        for i in 0..<150 { opened.mark("hub/s\(i)", now: now) }
        #expect(opened.due(now: now).count == OpenedTimes.most)
    }
}
