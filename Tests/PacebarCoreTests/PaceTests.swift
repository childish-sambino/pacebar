import Foundation
import Testing

@testable import PacebarCore

private let enUS = Locale(identifier: "en_US")
private let chicago = TimeZone(identifier: "America/Chicago")!
private let now = Fixtures.now

private func session(_ percent: Double, left: TimeInterval) -> UsageRow {
    UsageRow(id: "session/session", title: "5-hour session", role: .session, percent: percent, resetsAt: now.addingTimeInterval(left), windowLength: 5 * 3600)
}

private func weekly(_ percent: Double, left: TimeInterval) -> UsageRow {
    UsageRow(id: "weekly/weekly_all", title: "Weekly", role: .weekly, percent: percent, resetsAt: now.addingTimeInterval(left), windowLength: 7 * 86400)
}

@Suite struct PaceTests {
    @Test func notchSitsAtTheElapsedShareOfTheWindow() throws {
        let s = try #require(session(40, left: 2 * 3600).pace(now: now))
        #expect(abs(s.elapsedFraction - 0.6) < 1e-9)
        let w = try #require(weekly(40, left: 3.5 * 86400).pace(now: now))
        #expect(abs(w.elapsedFraction - 0.5) < 1e-9)
    }

    @Test func projectionNamesWhenTheLimitIsHit() throws {
        // 62% after 1.5 of 5 hours: 100% arrives 55 minutes from now.
        let row = session(62, left: 3.5 * 3600)
        let pace = try #require(row.pace(now: now))
        #expect(abs(try #require(pace.projectedPercent) - 62 / 0.3) < 1e-6)
        let hitAt = try #require(pace.limitHitAt)
        #expect(abs(hitAt.timeIntervalSince(now) - 38.0 / 62.0 * 5400) < 1)
        let projection = try #require(row.projection(now: now, timeZone: chicago, locale: enUS))
        #expect(projection.isAhead)
        #expect(projection.text.hasPrefix("On pace to hit the limit "))
    }

    @Test func noProjectionUnderTenPercentOfTheWindow() throws {
        // 25 minutes of 5 hours is 8.3%; 35 minutes is 11.7%.
        let early = session(30, left: 5 * 3600 - 25 * 60)
        let pace = try #require(early.pace(now: now))
        #expect(pace.projectedPercent == nil)
        #expect(pace.limitHitAt == nil)
        #expect(early.projection(now: now, timeZone: chicago, locale: enUS) == nil)
        #expect(session(30, left: 5 * 3600 - 35 * 60).pace(now: now)?.projectedPercent != nil)
    }

    @Test func anEarlyBurstIsNotAheadOfPace() {
        // 70% twelve minutes into a session would sit far past the notch, but the window is too young to judge.
        let burst = session(70, left: 5 * 3600 - 12 * 60)
        #expect(burst.pace(now: now)?.isAhead == false)
        #expect(burst.displayLevel(now: now) == .normal)
        #expect(burst.projection(now: now, timeZone: chicago, locale: enUS) == nil)
    }

    @Test func aheadOfPaceIsAWarningUnderEightyPercent() {
        let row = session(62, left: 3.5 * 3600)
        #expect(row.level == .normal)
        #expect(row.displayLevel(now: now) == .warning)
        // The same percent on pace stays calm.
        let calm = session(62, left: 1.5 * 3600)
        #expect(calm.displayLevel(now: now) == .normal)
        #expect(calm.projection(now: now, timeZone: chicago, locale: enUS) == nil)
    }

    @Test func aWarningRowThatMissesTheLimitShowsItsProjectedPercent() throws {
        // 86% with 2 of 5 hours left projects to 143%, so use a nearly finished window instead.
        let row = session(85, left: 0.2 * 3600)
        let projection = try #require(row.projection(now: now, timeZone: chicago, locale: enUS))
        #expect(!projection.isAhead)
        #expect(projection.text == "On pace for 89% by reset")
    }

    @Test func aBlockedRowHasNoProjection() {
        let row = session(104, left: 3600)
        #expect(row.isBlocked)
        #expect(row.projection(now: now, timeZone: chicago, locale: enUS) == nil)
    }

    @Test func monthlySpendWindowIsTheMonthBeforeTheReset() throws {
        let rows = try UsageRows.make(from: UsageResponse.decode(Data(Fixtures.spendOnlyJSON.utf8)), locale: enUS)
        #expect(rows.first?.windowLength == TimeInterval(30 * 86400))
        #expect(rows.first?.isMonthScale == true)
    }

    @Test func monthScaleResetsReadAsADate() throws {
        let row = try #require(UsageRows.make(from: UsageResponse.decode(Data(Fixtures.spendOnlyJSON.utf8)), locale: enUS).first)
        let caption = ResetText.caption(resetsAt: row.resetsAt, now: now, timeZone: chicago, locale: enUS, monthScale: true)
        #expect(caption == "Resets Dec 1")
    }

    @Test func resetLineLeadsWithTheTime() {
        let caption = ResetText.caption(resetsAt: now.addingTimeInterval(4 * 3600 + 48 * 60 + 0.8), now: now, timeZone: chicago, locale: enUS)
        #expect(caption?.hasPrefix("Resets at ") == true)
        #expect(caption?.hasSuffix(", in 4 h 48 min") == true)
    }

    @Test func blockedLineReplacesTheResetLine() {
        let text = ResetText.blocked(resetsAt: now.addingTimeInterval(3600), now: now, timeZone: chicago, locale: enUS)
        #expect(text.hasPrefix("Limit reached. Resets at "))
    }
}
