import Foundation
import Testing

@testable import PacebarCore

private func lines(_ row: UsageRow, now: Date = Fixtures.paceNow) throws -> (money: String, pace: String, secondary: String?, reset: String) {
    let spend = try #require(row.spendPace(now: now))
    let pace = SpendText.paceLine(spend, now: now, locale: usEnglish)
    return (
        plain(SpendText.moneyLine(spend, locale: usEnglish)), plain(pace.primary), pace.secondary.map(plain),
        plain(SpendText.resetLine(resetsAt: spend.resetsAt, now: now, timeZone: centralTime, locale: usEnglish, blocked: false))
    )
}

@Suite struct SpendPaceTests {
    @Test func onPaceLeadsWithWhatIsLeftToday() throws {
        let row = spendRow(usedMinor: 63000)
        let text = try lines(row)
        #expect(text.money == "$630 of $1,000 · 6.4 workdays left")
        #expect(text.pace == "$37 left today · on pace")
        #expect(text.secondary == nil)
        #expect(text.reset == "Resets Nov 30 at 6:00 PM")
        let spend = try #require(row.spendPace(now: Fixtures.paceNow))
        #expect(abs(spend.elapsedFraction - 11.625 / 18) < 1e-9)
        #expect(row.projection(now: Fixtures.paceNow, timeZone: centralTime, locale: usEnglish) == nil)
    }

    @Test func overPaceSaysWhenPausingGetsBack() throws {
        let row = spendRow(usedMinor: 76000)
        let text = try lines(row)
        #expect(text.pace == "$114 over pace")
        #expect(text.secondary == "Back on pace Thu 2:26 PM if you pause")
        // Over pace tints the row, but the threshold level is still normal.
        #expect(row.displayLevel(now: Fixtures.paceNow) == .warning)
        #expect(row.level == .normal)
        #expect(row.pace(now: Fixtures.paceNow)?.isAhead == true)
    }

    @Test func underPaceSaysHowFarUnder() throws {
        #expect(try lines(spendRow(usedMinor: 40000)).pace == "$267 left today · $246 under pace")
    }

    @Test func aSpentDayReadsNothingLeft() throws {
        // The day's share is already used, so the allowance is negative.
        #expect(try lines(spendRow(usedMinor: 68000)).pace == "Nothing left today · on pace")
        // Thirty cents left rounds to $0 at whole-dollar precision.
        #expect(try lines(spendRow(usedMinor: 66640)).pace == "Nothing left today · on pace")
    }

    @Test func theBandHasAOneDayFloorEarlyInThePeriod() throws {
        // Tue Dec 1, 2026 10:00 CST: 15% of the expected amount is about $4, but a day's share is $43.
        let now = moment(2026, 12, 1, 10)
        let onPace = spendRow(usedMinor: 7000, settings: workweek, now: now)
        let over = spendRow(usedMinor: 7500, settings: workweek, now: now)
        #expect(try #require(onPace.spendPace(now: now)).status == .onPace)
        #expect(try #require(over.spendPace(now: now)).status == .over)
    }

    @Test func noWorkdaysLeftDropsTheLeftTodayClause() throws {
        var schedule = WorkSchedule()
        schedule.daysOff = [DayOffRange(first: LocalDate(year: 2026, month: 11, day: 30), last: LocalDate(year: 2026, month: 11, day: 30))]
        let now = moment(2026, 11, 28, 12)
        let row = spendRow(usedMinor: 50000, settings: PacingSettings(schedule: schedule, monthlyByWorkTime: true), now: now)
        let text = try lines(row, now: now)
        #expect(text.money == "$500 of $1,000 · no workdays left")
        #expect(text.pace == "$500 under pace")
        #expect(text.reset == "Resets Nov 30 at 6:00 PM")
        #expect(try #require(row.spendPace(now: now)).elapsedFraction == 1)
    }

    @Test func withinADayOfTheResetTheCaptionUsesTheClock() throws {
        let now = moment(2026, 11, 30, 9)
        let row = spendRow(usedMinor: 90000, settings: workweek, now: now)
        #expect(try lines(row, now: now).reset == "Resets at 6:00 PM, in 9 h")
    }

    @Test func aSpendOnlyAccountPacesByTheCalendarOutOfTheBox() throws {
        let state = Fixtures.state(.spendOnly)
        let row = try #require(state.rows.first)
        let text = try lines(row, now: Fixtures.now)
        #expect(text.money == "$271 of $500 · 2 days left")
        #expect(text.pace == "$195 left today · $185 under pace")
        #expect(text.reset == "Resets Dec 1")
    }

    @Test func limitsUnderOneHundredKeepCents() throws {
        let row = spendRow(usedMinor: 1250, limitMinor: 5000)
        #expect(try lines(row).money.hasPrefix("$12.50 of $50.00 · "))
    }

    @Test func theMenuBarTooltipAndSpokenLabelCarryThePace() {
        let state = Fixtures.state(.spendOnPace)
        let label = state.label(now: Fixtures.paceNow)
        #expect(label.help == "Monthly spend: $630 of $1,000. On pace, $37 left today.")
        #expect(label.accessibilityText == "Claude usage: Monthly spend: $630 of $1,000. On pace, $37 left today.")
        #expect(label.segments == ["$630"])
        // Stale numbers keep the sentence and say they are out of date. What is left today holds all day.
        let stale = state.label(now: Fixtures.paceNow.addingTimeInterval(16 * 60))
        #expect(stale.dimmed)
        #expect(stale.help == "Monthly spend: $630 of $1,000. On pace, $37 left today. Out of date.")
        // A Pro account keeps the usual tooltip.
        #expect(Fixtures.state(.proWithSpend).label(now: Fixtures.now).help == "5-hour · weekly")
    }

    @Test func staleNumbersKeepThePaceButNotTheWayBack() throws {
        let row = spendRow(usedMinor: 76000)
        let spend = try #require(row.spendPace(now: Fixtures.paceNow))
        let line = SpendText.paceLine(spend, now: Fixtures.paceNow, locale: usEnglish, isStale: true)
        #expect(plain(line.primary) == "$114 over pace")
        #expect(line.secondary == nil)
        let spoken = row.accessibilityLabel(now: Fixtures.paceNow, timeZone: centralTime, locale: usEnglish, isStale: true)
        #expect(plain(spoken) == "Monthly spend: $760 of $1,000. $114 over pace. Resets Nov 30 at 6:00 PM. Out of date.")
    }

    @Test func overPaceSpeaksTheWayBack() throws {
        let row = spendRow(usedMinor: 76000)
        let label = row.accessibilityLabel(now: Fixtures.paceNow, timeZone: centralTime, locale: usEnglish, isStale: false)
        #expect(plain(label) == "Monthly spend: $760 of $1,000. $114 over pace, back on pace Thu 2:26 PM if you pause. Resets Nov 30 at 6:00 PM.")
    }
}
