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

    @Test func overPaceSaysWhenPausingGetsBackToEven() throws {
        let row = spendRow(usedMinor: 76000)
        let text = try lines(row)
        #expect(text.pace == "$114 over pace")
        #expect(text.secondary == "Back to even Thu 2:26 PM if you pause")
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

    @Test func staleNumbersKeepThePaceButNotTheWayBackToEven() throws {
        let row = spendRow(usedMinor: 76000)
        let spend = try #require(row.spendPace(now: Fixtures.paceNow))
        let line = SpendText.paceLine(spend, now: Fixtures.paceNow, locale: usEnglish, isStale: true)
        #expect(plain(line.primary) == "$114 over pace")
        #expect(line.secondary == nil)
        let spoken = row.accessibilityLabel(now: Fixtures.paceNow, timeZone: centralTime, locale: usEnglish, isStale: true)
        #expect(plain(spoken) == "Monthly spend: $760 of $1,000. $114 over pace. Resets Nov 30 at 6:00 PM. Out of date.")
    }

    @Test func overPaceSpeaksTheWayBackToEven() throws {
        let row = spendRow(usedMinor: 76000)
        let label = row.accessibilityLabel(now: Fixtures.paceNow, timeZone: centralTime, locale: usEnglish, isStale: false)
        #expect(plain(label) == "Monthly spend: $760 of $1,000. $114 over pace, back to even Thu 2:26 PM if you pause. Resets Nov 30 at 6:00 PM.")
    }

    /// After hours on the 9-to-5 schedule, where the even share is $55.56 a day.
    private let tuesdayEvening = moment(2025, 11, 18, 20)

    @Test func aSpentDayShowsWhenPausingGetsBackToEven() throws {
        let row = spendRow(usedMinor: 68000)
        let text = try lines(row)
        #expect(text.pace == "Nothing left today · on pace")
        #expect(text.secondary == "Back to even Wed 10:55 AM if you pause")
        let sentence = row.accessibilityLabel(now: Fixtures.paceNow, timeZone: centralTime, locale: usEnglish, isStale: false)
        #expect(plain(sentence) == "Monthly spend: $680 of $1,000. On pace, nothing left today, back to even Wed 10:55 AM if you pause. Resets Nov 30 at 6:00 PM.")
    }

    @Test func moneyLeftTodayShowsNoTimeEvenWhenAhead() throws {
        // $600 is $5 past the even share on the calendar clock, with $8 still to spend today.
        let now = moment(2025, 11, 18, 14)
        let row = spendRow(usedMinor: 60000, settings: .default, now: now)
        let spend = try #require(row.spendPace(now: now))
        #expect(spend.delta > 0 && spend.status == .onPace)
        #expect(try lines(row, now: now).pace == "$8 left today · on pace")
        #expect(try lines(row, now: now).secondary == nil)
        #expect(plain(SpendText.sentence(title: "Monthly spend", spend, now: now, locale: usEnglish)) == "Monthly spend: $600 of $1,000. On pace, $8 left today.")
        #expect(SpendText.label(.leftToday, row: row, spend, locale: usEnglish).segments == ["$8 left"])
    }

    @Test func aWorkdayEndingAt5SendsTheCatchUpToTheNextMorning() throws {
        // Mon Nov 17, 2 PM on an 8-to-5 clock: 10.67 of 20 workdays are done, so the day's share ($550) is
        // spent at $555. The $21.67 gap is 0.43 of a workday, of which 0.33 is left today and 0.9 hours falls on Tuesday.
        var schedule = WorkSchedule()
        schedule.usesHours = true
        schedule.startMinute = 8 * 60
        schedule.endMinute = 17 * 60
        let now = moment(2025, 11, 17, 14)
        let row = spendRow(usedMinor: 55500, settings: PacingSettings(schedule: schedule, monthlyByWorkTime: true), now: now)
        let spend = try #require(row.spendPace(now: now))
        let back = try #require(spend.backToEvenAt)
        #expect(back > moment(2025, 11, 18, 8))
        #expect(back < moment(2025, 11, 18, 12))
        let line = SpendText.paceLine(spend, now: now, locale: usEnglish)
        #expect(line.primary == "Nothing left today · on pace")
        #expect(line.secondary.map(plain) == "Back to even Tue 8:54 AM if you pause")
    }

    @Test func aGapThatRoundsToZeroShowsNoTime() throws {
        // Tue 8 PM, after hours: the 12 workdays done earn $666.67. Spending $0.33 past that rounds to $0.
        let rounds = spendRow(usedMinor: 66700, now: tuesdayEvening)
        let spend = try #require(rounds.spendPace(now: tuesdayEvening))
        #expect(spend.delta > 0)
        #expect(SpendText.paceLine(spend, now: tuesdayEvening, locale: usEnglish).secondary == nil)
        #expect(SpendText.label(.leftToday, row: rounds, spend, locale: usEnglish).segments == ["Off hours"])
        // Just before 5 PM the same tiny gap also finds today's share spent.
        let late = moment(2025, 11, 18, 16, 59)
        let probe = try #require(spendRow(usedMinor: 0, now: late).spendPace(now: late))
        let tiny = spendRow(usedMinor: Int(((probe.expected + 0.4) * 100).rounded()), now: late)
        let tinySpend = try #require(tiny.spendPace(now: late))
        #expect(SpendText.paceLine(tinySpend, now: late, locale: usEnglish).primary == "Nothing left today · on pace")
        #expect(SpendText.paceLine(tinySpend, now: late, locale: usEnglish).secondary == nil)
        #expect(SpendText.label(.leftToday, row: tiny, tinySpend, locale: usEnglish).segments == ["$0 left"])
    }

    @Test func aBigEnoughGapAfterHoursShowsTheTimeInsteadOfOffHours() throws {
        let row = spendRow(usedMinor: 67000, now: tuesdayEvening)
        let spend = try #require(row.spendPace(now: tuesdayEvening))
        #expect(SpendText.paceLine(spend, now: tuesdayEvening, locale: usEnglish).primary == "On pace")
        #expect(SpendText.paceLine(spend, now: tuesdayEvening, locale: usEnglish).secondary.map(plain) == "Back to even Wed 9:28 AM if you pause")
        #expect(SpendText.label(.leftToday, row: row, spend, locale: usEnglish).segments.map(plain) == ["Even Wed 9:28 AM"])
        #expect(SpendText.label(.leftToday, row: row, spend, locale: usEnglish).levels == [.normal])
    }

    @Test func aCatchUpPastTheResetShowsNoTime() throws {
        // At the limit the even share can never catch up before the reset.
        let row = spendRow(usedMinor: 100_000)
        let spend = try #require(row.spendPace(now: Fixtures.paceNow))
        #expect(spend.backToEvenAt == nil)
        let line = SpendText.paceLine(spend, now: Fixtures.paceNow, locale: usEnglish)
        #expect(line.primary == "$354 over pace" && line.secondary == nil)
        let sentence = SpendText.sentence(title: "Monthly spend", spend, now: Fixtures.paceNow, locale: usEnglish)
        #expect(sentence == "Monthly spend: $1,000 of $1,000. $354 over pace.")
        // The row's own critical level at the limit outranks the over-pace warning.
        let label = SpendText.label(.leftToday, row: row, spend, locale: usEnglish)
        #expect(label.segments == ["$0 left"] && label.levels == [.critical])
        #expect(SpendText.alertSentence(spend, now: Fixtures.paceNow, timeZone: centralTime, locale: usEnglish) == "$354 over pace")
    }

    @Test func aRowThatRoundsToTheLimitKeepsDollarsOnTheLabel() throws {
        // $996 of $1,000 reads 100% and "Limit reached", so the label says $0 left, not when it evens out.
        let row = spendRow(usedMinor: 99_600)
        let spend = try #require(row.spendPace(now: Fixtures.paceNow))
        #expect(row.isBlocked && spend.backToEvenAt != nil)
        let label = SpendText.label(.leftToday, row: row, spend, locale: usEnglish)
        #expect(label.segments == ["$0 left"] && label.levels == [.critical])
    }

    @Test func aCatchUpSixDaysOutShowsTheDateAloneOnTheLabel() throws {
        // Early on a calendar month, a big overspend takes most of the month to even out.
        let now = moment(2025, 11, 3, 12)
        let row = spendRow(usedMinor: 50000, settings: .default, now: now)
        let spend = try #require(row.spendPace(now: now))
        let label = SpendText.label(.leftToday, row: row, spend, locale: usEnglish)
        #expect(label.segments.map(plain) == ["Even Nov 15"])
        #expect(SpendText.paceLine(spend, now: now, locale: usEnglish).secondary.map(plain) == "Back to even Nov 15 6:00 PM if you pause")
    }

    @Test func staleNumbersLeaveOutTheTimeOnTheLabelToo() throws {
        let row = spendRow(usedMinor: 68000)
        let spend = try #require(row.spendPace(now: Fixtures.paceNow))
        #expect(SpendText.label(.leftToday, row: row, spend, locale: usEnglish).segments.map(plain) == ["Even Wed 10:55 AM"])
        let stale = SpendText.label(.leftToday, row: row, spend, locale: usEnglish, isStale: true)
        #expect(stale.segments == ["$0 left"])
        #expect(stale.levels == [.normal])
        let sentence = SpendText.sentence(title: "Monthly spend", spend, now: Fixtures.paceNow, locale: usEnglish, isStale: true)
        #expect(sentence == "Monthly spend: $680 of $1,000. On pace, nothing left today.")
    }
}
