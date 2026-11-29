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
}
