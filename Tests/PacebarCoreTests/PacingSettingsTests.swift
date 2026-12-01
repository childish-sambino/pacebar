import Foundation
import Testing

@testable import PacebarCore

private func rows(_ response: UsageResponse) -> [UsageRow] {
    UsageRows.make(from: response, locale: usEnglish)
}

@Suite struct PacingSettingsTests {
    @Test func aProAccountWithCreditsKeepsItsRowsByDefault() throws {
        let made = rows(Fixtures.proWithSpend())
        let applied = PacingSettings.default.apply(to: made, timeZone: centralTime, locale: usEnglish, fetchedAt: Fixtures.now)
        #expect(applied == made)
        let spend = try #require(applied.first { $0.isSpend })
        #expect(spend.spendPacing == nil)
        #expect(spend.resetsAt == nil)
        #expect(spend.windowLength == nil)
        #expect(spend.clock == .calendar)
    }

    @Test func optingInPutsAProSpendRowOnWorkTimeAndOptingOutRestoresIt() throws {
        let state = Fixtures.state(.proWithSpend)
        let opted = state.repaced(Fixtures.paceSettings, timeZone: centralTime)
        let spend = try #require(opted.rows.first { $0.isSpend })
        #expect(spend.spendPacing?.usesWorkTime == true)
        #expect(spend.clock.isWorkTime)
        #expect(spend.resetsAt == moment(2026, 12, 1, in: utcZone))
        #expect(opted.repaced(.default, timeZone: centralTime).rows == state.rows)
    }

    @Test func aSpendOnlyAccountGetsCalendarDollarPacingWithADerivedReset() throws {
        let reset = moment(2025, 12, 1, in: utcZone)
        for response in [Fixtures.spendNullReset(usedMinor: 63000, percent: 63), noLimits(Fixtures.spendNullReset(usedMinor: 63000, percent: 63))] {
            let applied = PacingSettings.default.apply(to: rows(response), timeZone: centralTime, locale: usEnglish, fetchedAt: Fixtures.paceNow)
            let spend = try #require(applied.first)
            #expect(spend.resetsAt == reset)
            #expect(spend.clock == .calendar)
            #expect(spend.spendPacing == SpendPacing(usesWorkTime: false, timeZone: centralTime))
            #expect(spend.windowLength == TimeInterval(30 * 86400))
        }
    }

    private func noLimits(_ response: UsageResponse) -> UsageResponse {
        var copy = response
        copy.limits = nil
        return copy
    }

    @Test func theWeeklyChoiceReachesEveryWeekButNeverTheSession() throws {
        let response = try UsageResponse.decode(Data(Fixtures.scopedWeeklyJSON.utf8))
        var settings = PacingSettings.default
        settings.weeklyByWorkTime = true
        let applied = settings.apply(to: rows(response), timeZone: centralTime, locale: usEnglish, fetchedAt: Fixtures.now)
        #expect(applied.count == 4)
        for row in applied {
            #expect(row.clock.isWorkTime == (row.role != .session), "\(row.id)")
        }
        // Every day unchecked leaves nothing to count, so pacing stays on the calendar.
        settings.schedule.weekdays = []
        let none = settings.apply(to: rows(response), timeZone: centralTime, locale: usEnglish, fetchedAt: Fixtures.now)
        #expect(none.allSatisfy { $0.clock == .calendar })
    }

    @Test func aWeeklyWorkNotchHoldsStillOverTheWeekend() throws {
        let resets = moment(2026, 12, 2, 11, in: utcZone)
        let row = UsageRow(id: "weekly/weekly_all", title: "Weekly", role: .weekly, percent: 30, resetsAt: resets, windowLength: Window.week)
        var settings = PacingSettings.default
        settings.weeklyByWorkTime = true
        let paced = settings.apply(to: [row], timeZone: centralTime, locale: usEnglish, fetchedAt: Fixtures.now)[0]
        let saturday = try #require(paced.pace(now: moment(2026, 11, 28, 9))).elapsedFraction
        let sunday = try #require(paced.pace(now: moment(2026, 11, 29, 21))).elapsedFraction
        #expect(saturday == sunday)
        let calendarNotch = try #require(row.pace(now: moment(2026, 11, 29, 21))).elapsedFraction
        #expect(calendarNotch > saturday)
    }

    @Test func aWeeklyWorkClockProjectsInWorkdays() throws {
        // The week runs Wed Nov 25 05:00 to Wed Dec 2 05:00 Central: five 9-to-5 workdays.
        let row = UsageRow(
            id: "weekly/weekly_all", title: "Weekly", role: .weekly, percent: 45, resetsAt: moment(2026, 12, 2, 11, in: utcZone),
            windowLength: Window.week
        )
        let schedule = WorkSchedule(usesHours: true)
        let paced = PacingSettings(schedule: schedule, weeklyByWorkTime: true)
            .apply(to: [row], timeZone: centralTime, locale: usEnglish, fetchedAt: Fixtures.now)[0]
        // Thu 1 PM is 1.5 of 5 workdays in, so 45% is 30% a day and lands on 150%.
        let now = moment(2026, 11, 26, 13)
        let pace = try #require(paced.pace(now: now))
        #expect(abs(pace.elapsedFraction - 0.3) < 1e-9)
        #expect(abs(try #require(pace.projectedPercent) - 150) < 1e-9)
        // The last 55% takes 1.83 workdays: half of Thu, all of Fri, then a third of Mon, skipping the weekend.
        let hit = try #require(pace.limitHitAt)
        #expect(abs(hit.timeIntervalSince(moment(2026, 11, 30, 11, 40))) < 1)
        // The calendar reading of the same row has half the week left and a different hit.
        let calendarHit = try #require(row.pace(now: now)?.limitHitAt)
        #expect(abs(calendarHit.timeIntervalSince(hit)) > 3600)
    }

    @Test func savedSettingsDecodeLeniently() throws {
        #expect(PacingSettings.decode(nil) == .default)
        #expect(PacingSettings.decode(Data("{}".utf8)) == .default)
        #expect(PacingSettings.decode(Data("not json".utf8)) == .default)
        let json = #"{"monthlyByWorkTime": true, "schedule": {"daysOff": [{"first": "2025-11-27", "last": "2025-11-28"}, {"first": "soon", "last": "later"}], "usesHours": "yes"}}"#
        let settings = PacingSettings.decode(Data(json.utf8))
        #expect(settings.monthlyByWorkTime)
        #expect(settings.schedule.daysOff == [DayOffRange(first: LocalDate(year: 2025, month: 11, day: 27), last: LocalDate(year: 2025, month: 11, day: 28))])
        #expect(!settings.schedule.usesHours)
    }

    @Test func settingsRoundTripThroughJSON() throws {
        let data = try JSONEncoder().encode(Fixtures.sampleSettings)
        #expect(try JSONDecoder().decode(PacingSettings.self, from: data) == Fixtures.sampleSettings)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("2025-12-24"))
    }

    @Test func daysOffAreLocalDatesWithInclusiveEnds() throws {
        #expect(LocalDate(string: "2025-02-30") != nil)  // Only the shape is checked, not the calendar.
        #expect(LocalDate(string: "2025-13-01") == nil)
        #expect(LocalDate(string: "25-1-1") == nil)
        let reversed = DayOffRange(first: LocalDate(year: 2025, month: 12, day: 2), last: LocalDate(year: 2025, month: 11, day: 28))
        #expect(reversed.first == LocalDate(year: 2025, month: 11, day: 28))
        #expect(reversed.contains(LocalDate(year: 2025, month: 12, day: 2)))
        #expect(!reversed.contains(LocalDate(year: 2025, month: 12, day: 3)))
    }

    @Test func pastDaysOffDropOutOfTheList() {
        let schedule = Fixtures.sampleSettings.schedule
        // Dec 3 minus 8 days is earlier than the UTC month start (Nov 30 in Chicago), so the cutoff is the earlier day.
        let early = PacingSettings.daysOffCutoff(now: moment(2025, 12, 3, 12), timeZone: centralTime)
        #expect(early == LocalDate(year: 2025, month: 11, day: 25))
        #expect(schedule.pruningDaysOff(endedBefore: early).daysOff.count == 2)
        // Later in the month the UTC month start wins, and Thanksgiving week is behind every window.
        let late = PacingSettings.daysOffCutoff(now: moment(2025, 12, 20, 12), timeZone: centralTime)
        #expect(late == LocalDate(year: 2025, month: 11, day: 30))
        #expect(schedule.pruningDaysOff(endedBefore: late).daysOff.map(\.first.description) == ["2025-12-24"])
    }

    @Test func settingsOnlyOffersTheChoicesAnAccountHas() {
        let pro = Fixtures.state(.normal)
        #expect(pro.hasWeeklyRow && !pro.hasSpendRow && !pro.isSpendOnly)
        let credits = Fixtures.state(.proWithSpend)
        #expect(credits.hasWeeklyRow && credits.hasSpendRow && !credits.isSpendOnly)
        let team = Fixtures.state(.spendOnly)
        #expect(!team.hasWeeklyRow && team.hasSpendRow && team.isSpendOnly)
    }
}
