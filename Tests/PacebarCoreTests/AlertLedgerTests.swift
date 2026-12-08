import Foundation
import Testing

@testable import PacebarCore

private let T = Fixtures.now.addingTimeInterval(3 * 3600)

private func session(_ percent: Double, resetsAt: Date? = T) -> UsageRow {
    UsageRow(id: "session/session", title: "5-hour session", role: .session, percent: percent, resetsAt: resetsAt)
}

private func weekly(_ percent: Double) -> UsageRow {
    UsageRow(id: "weekly/weekly_all", title: "Weekly", role: .weekly, percent: percent, resetsAt: T.addingTimeInterval(3 * 86400))
}

/// A session row with a 5-hour window, so pace applies.
private func paced(_ percent: Double, left: TimeInterval, reset: Date? = nil) -> UsageRow {
    UsageRow(
        id: "session/session", title: "5-hour session", role: .session, percent: percent,
        resetsAt: reset ?? Fixtures.now.addingTimeInterval(left), windowLength: 5 * 3600
    )
}

@Suite struct AlertLedgerTests {
    @Test func firesOncePerThresholdPerPeriod() throws {
        var ledger = AlertLedger()
        let now = Fixtures.now
        #expect(ledger.evaluate([session(82)], now: now).map(\.threshold) == [80])
        // resets_at jitters by microseconds between polls.
        #expect(ledger.evaluate([session(83, resetsAt: T.addingTimeInterval(0.8))], now: now.addingTimeInterval(120)).isEmpty)
        var restored = try JSONDecoder().decode(AlertLedger.self, from: JSONEncoder().encode(ledger))
        #expect(restored.evaluate([session(84)], now: now.addingTimeInterval(240)).isEmpty)
    }

    @Test func aJumpPastBothThresholdsFiresOnlyTheHigherOne() {
        var ledger = AlertLedger()
        let now = Fixtures.now
        #expect(ledger.evaluate([session(70)], now: now).isEmpty)
        #expect(ledger.evaluate([session(97)], now: now.addingTimeInterval(120)).map(\.threshold) == [95])
        #expect(ledger.evaluate([session(99)], now: now.addingTimeInterval(240)).isEmpty)
    }

    @Test func aNewPeriodFiresAgain() {
        var ledger = AlertLedger()
        #expect(ledger.evaluate([session(85)], now: Fixtures.now).map(\.threshold) == [80])
        #expect(ledger.evaluate([session(85, resetsAt: T.addingTimeInterval(5 * 3600))], now: T.addingTimeInterval(60)).map(\.threshold) == [80])
    }

    @Test func rowsAreIndependent() {
        var ledger = AlertLedger()
        let alerts = ledger.evaluate([session(85), weekly(96)], now: Fixtures.now)
        #expect(alerts.map(\.rowID) == ["session/session", "weekly/weekly_all"])
        #expect(alerts.map(\.threshold) == [80, 95])
    }

    @Test func noAlertFromARowPastItsReset() {
        var ledger = AlertLedger()
        let now = Fixtures.now
        #expect(ledger.evaluate([session(96, resetsAt: now.addingTimeInterval(-60))], now: now).isEmpty)
    }

    @Test func nothingIsRecordedWhileNotificationsAreNotAllowed() {
        var ledger = AlertLedger()
        let now = Fixtures.now
        #expect(ledger.evaluate([session(85)], now: now, notificationsAllowed: false).isEmpty)
        #expect(ledger.records.isEmpty)
        // Permission arrives later in the same period, so the alert still fires.
        #expect(ledger.evaluate([session(85)], now: now.addingTimeInterval(120)).map(\.threshold) == [80])
    }

    @Test func thresholdsUseTheRoundedPercent() {
        var ledger = AlertLedger()
        #expect(ledger.evaluate([session(79.5)], now: Fixtures.now).map(\.threshold) == [80])
    }

    // 62% after 1.5 of 5 hours reaches 100% in about 55 minutes; 59.5% takes about 61.
    @Test func paceAlertFiresInsideSixtyMinutesOnly() {
        var ledger = AlertLedger()
        #expect(ledger.evaluate([paced(59.5, left: 3.5 * 3600)], now: Fixtures.now).isEmpty)
        let alerts = ledger.evaluate([paced(62, left: 3.5 * 3600)], now: Fixtures.now.addingTimeInterval(60))
        #expect(alerts.map(\.threshold) == [AlertLedger.paceKey])
        #expect(alerts.first?.paceHitAt != nil)
    }

    @Test func paceAlertFiresOncePerPeriodAndAgainInTheNext() {
        var ledger = AlertLedger()
        let now = Fixtures.now
        #expect(ledger.evaluate([paced(62, left: 3.5 * 3600)], now: now).count == 1)
        // The next poll: resets_at jitters, the burn continues.
        let later = now.addingTimeInterval(120)
        #expect(ledger.evaluate([paced(64, left: 3.5 * 3600 - 120, reset: now.addingTimeInterval(3.5 * 3600 + 0.8))], now: later).isEmpty)
        // A new 5-hour window with the same burn.
        let nextStart = now.addingTimeInterval(5 * 3600 + 600)
        let next = UsageRow(
            id: "session/session", title: "5-hour session", role: .session, percent: 62,
            resetsAt: nextStart.addingTimeInterval(3.5 * 3600), windowLength: 5 * 3600
        )
        #expect(ledger.evaluate([next], now: nextStart).map(\.threshold) == [AlertLedger.paceKey])
    }

    @Test func aThresholdAlertSuppressesThePaceAlertForTheSameRow() {
        var ledger = AlertLedger()
        let now = Fixtures.now
        // 82% after 1.5 hours is both past 80% and on pace to hit the limit within the hour.
        let hot = paced(82, left: 3.5 * 3600)
        #expect(ledger.evaluate([hot], now: now).map(\.threshold) == [80])
        // The pace alert doesn't follow a minute later.
        #expect(ledger.evaluate([hot], now: now.addingTimeInterval(60)).isEmpty)
    }

    @Test func paceAlertRespectsNotificationPermission() {
        var ledger = AlertLedger()
        #expect(ledger.evaluate([paced(62, left: 3.5 * 3600)], now: Fixtures.now, notificationsAllowed: false).isEmpty)
        #expect(ledger.records.isEmpty)
        #expect(ledger.evaluate([paced(62, left: 3.5 * 3600)], now: Fixtures.now.addingTimeInterval(60)).count == 1)
    }

    @Test func paceNotificationTextNamesTheHitAndTheReset() throws {
        var ledger = AlertLedger()
        let alert = try #require(ledger.evaluate([paced(62, left: 3.5 * 3600)], now: Fixtures.now).first)
        let text = alert.content(now: Fixtures.now, timeZone: TimeZone(identifier: "America/Chicago")!, locale: Locale(identifier: "en_US"))
        #expect(text.title == "5-hour session is ahead of pace")
        #expect(text.body?.hasPrefix("5-hour session: on pace to hit the limit around ") == true)
        #expect(text.body?.contains("(resets ") == true)
        #expect(text.body?.hasSuffix(").") == true)
    }

    // MARK: Dollar-paced spend rows

    /// The Nov 2025 schedule (Mon-Fri, 9-5, Thanksgiving off) on a $1,000 limit, with the percent following the dollars.
    private func spend(_ dollars: Double, now: Date) -> UsageRow {
        spendRow(usedMinor: Int(dollars * 100), now: now)
    }

    private func text(_ alert: Alert, now: Date) -> (title: String, body: String) {
        let content = alert.content(now: now, timeZone: centralTime, locale: usEnglish)
        return (content.title, plain(content.body ?? ""))
    }

    @Test func anOverPaceAlertReArmsWhenSpendIsBackInsideTheBandAndFiresOncePerDay() throws {
        var ledger = AlertLedger()
        func poll(_ now: Date, _ dollars: Double) -> [Alert] {
            ledger.evaluate([spend(dollars, now: now)], now: now)
        }
        let first = poll(moment(2025, 11, 10, 10), 345)
        #expect(first.map(\.threshold) == [AlertLedger.paceKey])
        // Back inside the band: re-armed.
        #expect(poll(moment(2025, 11, 10, 15), 345).isEmpty)
        // Over again the same day: the crossing is used up without a second alert.
        #expect(poll(moment(2025, 11, 10, 16), 385).isEmpty)
        // Next day, still over and not armed.
        #expect(poll(moment(2025, 11, 11, 10), 400).isEmpty)
        #expect(poll(moment(2025, 11, 11, 15), 400).isEmpty)
        let second = poll(moment(2025, 11, 11, 16), 440)
        #expect(second.map(\.threshold) == [AlertLedger.paceKey])
        #expect(try #require(second.first).notificationID != (try #require(first.first)).notificationID)
    }

    @Test func theOverPaceAlertSaysHowToGetBack() throws {
        var ledger = AlertLedger()
        let alert = try #require(ledger.evaluate([spend(760, now: Fixtures.paceNow)], now: Fixtures.paceNow).first)
        let words = text(alert, now: Fixtures.paceNow)
        #expect(words.title == "Monthly spend is over pace")
        #expect(words.body == "$114 over pace. Pause until Thu 2:26 PM to get back to even. Resets Nov 30, 6:00 PM.")
    }

    @Test func aThresholdAlertCarriesTheOverPaceNewsAndNothingFollowsIt() throws {
        var ledger = AlertLedger()
        let now = Fixtures.paceNow
        let alert = try #require(ledger.evaluate([spend(810, now: now)], now: now).first)
        #expect(alert.threshold == 80)
        #expect(text(alert, now: now).title == "Monthly spend at 81%")
        #expect(text(alert, now: now).body == "$164 over pace. Pause until Fri 1:38 PM to get back to even. Resets Nov 30, 6:00 PM.")
        #expect(ledger.evaluate([spend(810, now: now.addingTimeInterval(60))], now: now.addingTimeInterval(60)).isEmpty)
    }

    @Test func aThresholdAlertOnPaceNamesTheState() throws {
        var ledger = AlertLedger()
        // Fri Nov 21, 3 PM: 14.75 of 18 workdays are done and $800 is 80% of the limit.
        let now = moment(2025, 11, 21, 15)
        let alert = try #require(ledger.evaluate([spend(800, now: now)], now: now).first)
        #expect(alert.threshold == 80)
        #expect(text(alert, now: now).body == "On pace, $33 left today. Resets Nov 30, 6:00 PM.")
    }

    @Test func noOverPaceAlertInTheFirstTenthOfThePeriod() {
        var ledger = AlertLedger()
        // Mon Nov 3, 10 AM is 0.125 of 18 workdays in, and $250 is far over the band.
        let now = moment(2025, 11, 3, 10)
        #expect(ledger.evaluate([spend(250, now: now)], now: now).isEmpty)
        #expect(ledger.records.isEmpty)
    }

    @Test func aSpendRowWithNoResetStillAlertsOncePerMonth() {
        var ledger = AlertLedger()
        func proSpend(_ percent: Double) -> UsageRow {
            UsageRow(id: "monthly/spend", title: "Monthly spend", role: .other, percent: percent, isSpend: true)
        }
        #expect(ledger.evaluate([proSpend(82)], now: Date(timeIntervalSince1970: 1_762_776_000)).map(\.threshold) == [80])  // Nov 10, 2025
        // Nine days later, past the 8-day record pruning, the same month doesn't alert again.
        #expect(ledger.evaluate([proSpend(83)], now: Date(timeIntervalSince1970: 1_763_553_600)).isEmpty)  // Nov 19, 2025
        #expect(ledger.evaluate([proSpend(85)], now: Date(timeIntervalSince1970: 1_764_763_200)).map(\.threshold) == [80])  // Dec 3, 2025
    }

    @Test func spendAlertsWaitForNotificationPermission() {
        var ledger = AlertLedger()
        #expect(ledger.evaluate([spend(760, now: Fixtures.paceNow)], now: Fixtures.paceNow, notificationsAllowed: false).isEmpty)
        #expect(ledger.records.isEmpty)
    }

    @Test func aLedgerSavedBeforeSpendPacingStillDecodes() throws {
        let json = #"{"records":[{"rowID":"monthly/spend","fired":[80],"firedAt":784000000}]}"#
        let ledger = try JSONDecoder().decode(AlertLedger.self, from: Data(json.utf8))
        #expect(ledger.records.first?.paceArmed == nil)
        #expect(ledger.records.first?.paceDay == nil)
    }

    @Test func aRecordFromBeforeMonthlyKeysStillSilencesThatMonth() {
        let fired = Date(timeIntervalSince1970: 1_762_776_000)  // Nov 10, 2025 12:00 UTC
        var ledger = AlertLedger(records: [AlertLedger.Record(rowID: "monthly/spend", resetsAt: nil, fired: [80], firedAt: fired)])
        let row = UsageRow(id: "monthly/spend", title: "Monthly spend", role: .other, percent: 84, isSpend: true)
        #expect(ledger.evaluate([row], now: fired.addingTimeInterval(2 * 86400)).isEmpty)
        #expect(ledger.records.count == 1)
    }

    @Test func aThresholdAlertInTheFirstTenthAlsoUsesUpTheOverPaceCrossing() {
        var ledger = AlertLedger()
        // Mon Nov 3, 10 AM: $800 is 80% of the limit and far over pace, with under 1% of the period gone.
        let early = moment(2025, 11, 3, 10)
        #expect(ledger.evaluate([spend(800, now: early)], now: early).map(\.threshold) == [80])
        // Wed Nov 5, 10 AM is past the first tenth (2.125 of 18 workdays) and still over pace, but the crossing was already reported.
        let later = moment(2025, 11, 5, 10)
        #expect(ledger.evaluate([spend(800, now: later)], now: later).isEmpty)
    }
}
