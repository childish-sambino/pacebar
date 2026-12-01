import Foundation
import Testing

@testable import PacebarCore

private let allWeek: Set<Int> = Set(1...7)
private let weekdaysOnly: Set<Int> = Set(2...6)

private func clock(_ schedule: WorkSchedule, weekdays: Set<Int> = weekdaysOnly, zone: TimeZone = centralTime) -> WorkClock {
    WorkClock(schedule: schedule, weekdays: weekdays, timeZone: zone)
}

@Suite struct WorkClockTests {
    @Test func goldenMonthCountsWorkdaysMinusDaysOff() {
        let work = clock(Fixtures.paceSettings.schedule)
        let start = moment(2025, 11, 1, in: utcZone)
        let end = moment(2025, 12, 1, in: utcZone)
        // 20 Mon-Fri days in the period, less Thanksgiving and the day after.
        #expect(work.days(from: start, to: end) == 18)
        // Nov 3-7, 10-14, and 17 are done, and 5 of 8 hours of Nov 18.
        #expect(abs(work.days(from: start, to: Fixtures.paceNow) - 11.625) < 1e-9)
    }

    @Test func aDaylightSavingDayCountsAsOneWorkday() {
        let work = clock(WorkSchedule(), weekdays: allWeek)
        // The day is 23 hours long, so noon has passed 11 of them.
        #expect(abs(work.days(from: moment(2026, 3, 8), to: moment(2026, 3, 8, 12)) - 11.0 / 23) < 1e-9)
        // The day is 25 hours long, and noon is 13 of them in.
        #expect(abs(work.days(from: moment(2026, 11, 1), to: moment(2026, 11, 1, 12)) - 13.0 / 25) < 1e-9)
    }

    @Test func aZoneThatSkipsMidnightStillCountsEveryDayOnce() {
        // Chile's clocks jump from 24:00 to 01:00 on Sep 6, 2026, so that day has no midnight.
        let santiago = TimeZone(identifier: "America/Santiago")!
        let work = clock(WorkSchedule(), weekdays: allWeek, zone: santiago)
        #expect(work.days(from: moment(2026, 9, 1, in: santiago), to: moment(2026, 10, 1, in: santiago)) == 30)
        let landed = work.date(after: moment(2026, 9, 1, in: santiago), accruingDays: 10, notAfter: moment(2026, 10, 1, in: santiago))
        #expect(landed == moment(2026, 9, 11, in: santiago))
    }

    @Test func aPeriodThatStartsMidLocalDayCountsItsShare() {
        // The UTC month starts at 11:00 in Sydney, so Dec 1's 9-17 window is two hours in.
        let sydney = TimeZone(identifier: "Australia/Sydney")!
        let work = clock(Fixtures.paceSettings.schedule.withHours(), zone: sydney)
        #expect(work.days(from: moment(2026, 11, 1, in: utcZone), to: moment(2026, 12, 1, in: utcZone)) == 21.25)
    }

    @Test func wholeDaysCountTheLocalMonthEdges() {
        let work = clock(WorkSchedule())
        // Oct 31 evening is a Saturday, and Nov 30 is a Monday that ends at 6 PM Central.
        #expect(work.days(from: moment(2026, 11, 1, in: utcZone), to: moment(2026, 12, 1, in: utcZone)) == 20.75)
    }

    @Test func theInverseLandsOnTheSameClock() throws {
        let work = clock(Fixtures.paceSettings.schedule)
        let limit = moment(2025, 12, 1, in: utcZone)
        let landed = try #require(work.date(after: Fixtures.paceNow, accruingDays: 2.055, notAfter: limit))
        #expect(abs(landed.timeIntervalSince(moment(2025, 11, 20, 14, 26).addingTimeInterval(24))) < 1)
        #expect(work.date(after: Fixtures.paceNow, accruingDays: 30, notAfter: limit) == nil)
        #expect(work.date(after: Fixtures.paceNow, accruingDays: 0, notAfter: limit) == Fixtures.paceNow)
    }

    @Test func aScheduleWithNoWorkInTheWindowStopsSearching() {
        let work = clock(WorkSchedule(), weekdays: [])
        #expect(work.days(from: moment(2025, 11, 1), to: moment(2025, 12, 1)) == 0)
        #expect(work.date(after: moment(2025, 11, 1), accruingDays: 1, notAfter: moment(2027, 1, 1)) == nil)
    }

    @Test func invalidHoursFallBackToWholeDays() {
        var schedule = WorkSchedule(usesHours: true, startMinute: 1020, endMinute: 540)
        // Tue Nov 18, 2025 12:00 is half a whole day in, not 3 of 8 hours.
        #expect(abs(clock(schedule).days(from: moment(2025, 11, 18), to: moment(2025, 11, 18, 12)) - 0.5) < 1e-9)
        // 16:00 to the end of the day is a valid window, and 20:00 is halfway through it.
        schedule.startMinute = 960
        schedule.endMinute = 1440
        #expect(abs(clock(schedule).days(from: moment(2025, 11, 18, 16), to: moment(2025, 11, 18, 20)) - 0.5) < 1e-9)
        #expect(clock(schedule).days(from: moment(2025, 11, 18), to: moment(2025, 11, 18, 16)) == 0)
    }

    @Test func localeSetsTheDefaultWorkdays() {
        func calendar(_ id: String) -> Calendar {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = centralTime
            calendar.locale = Locale(identifier: id)
            return calendar
        }
        #expect(WorkSchedule().resolvedWeekdays(calendar: calendar("en_US")) == [2, 3, 4, 5, 6])
        // Israel's weekend is Friday and Saturday.
        #expect(WorkSchedule().resolvedWeekdays(calendar: calendar("he_IL")) == [1, 2, 3, 4, 5])
        #expect(WorkSchedule(weekdays: [7]).resolvedWeekdays(calendar: calendar("en_US")) == [7])
    }
}

extension WorkSchedule {
    fileprivate func withHours() -> WorkSchedule {
        var copy = self
        copy.usesHours = true
        return copy
    }
}
