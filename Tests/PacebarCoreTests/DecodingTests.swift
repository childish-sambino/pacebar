import Foundation
import Testing

@testable import PacebarCore

private let enUS = Locale(identifier: "en_US")

private func rows(_ json: String) throws -> [UsageRow] {
    UsageRows.make(from: try UsageResponse.decode(Data(json.utf8)), locale: enUS)
}

@Suite struct DecodingTests {
    @Test func liveProBody() throws {
        let response = try UsageResponse.decode(Data(Fixtures.liveProJSON.utf8))
        #expect(response.fiveHour?.utilization == 40)
        let rows = UsageRows.make(from: response, locale: enUS)
        #expect(rows.map(\.id) == ["session/session", "weekly/weekly_all"])
        #expect(rows.map(\.title) == ["5-hour session", "Weekly"])
        #expect(rows.map(\.percent) == [40, 49])
        // Pins the 6-digit microseconds in resets_at.
        #expect(abs(try #require(rows[0].resetsAt).timeIntervalSince1970 - 1_795_895_400.807) < 0.01)
        #expect(abs(try #require(rows[1].resetsAt).timeIntervalSince1970 - 1_796_209_200.807) < 0.01)
        #expect(rows[1].detail == "Claude Code 48%, Cowork 1%")
        #expect(rows[0].detail == nil)
        #expect(rows.map(\.level) == [.normal, .normal])
    }

    @Test(arguments: [
        "\"2026-11-28T19:50:00.807167+00:00\"",
        "\"2026-11-28T19:50:00Z\"",
        "\"2026-11-28T19:50:00+00:00\"",
        "1795895400",
        "1795895400000",
        "\"1795895400\"",
    ])
    func timestampForms(literal: String) throws {
        let parsed = try rows(#"{"five_hour":{"utilization":10,"resets_at":\#(literal)}}"#)
        let resetsAt = try #require(parsed.first?.resetsAt)
        #expect(abs(resetsAt.timeIntervalSince1970 - 1_795_895_400) < 1)
    }

    @Test func fallbackWithMissingWindows() throws {
        let json = #"{"five_hour":{"utilization":12.5,"resets_at":"2026-11-28T19:50:00Z"},"seven_day":null,"seven_day_opus":{"utilization":3,"resets_at":null}}"#
        let response = try UsageResponse.decode(Data(json.utf8))
        let parsed = UsageRows.make(from: response, locale: enUS)
        #expect(parsed.map(\.id) == ["session/session", "weekly/weekly_opus"])
        let state = UsageViewState.initial.applying(.success(response), at: Fixtures.now, locale: enUS)
        #expect(state.label(now: Fixtures.now).segments == ["13%"])
        #expect(try rows("{}").isEmpty)
    }

    @Test func malformedLimitsEntriesAreDropped() throws {
        let caseA = #"{"five_hour": 7, "limits": ["oops", {"kind":"session","group":"session","percent":"high"}, {"kind":"weekly_all","group":"weekly","percent":91,"resets_at":"2026-12-02T11:00:00Z"}]}"#
        let a = try rows(caseA)
        #expect(a.map(\.id) == ["weekly/weekly_all"])
        #expect(a.first?.percent == 91)
        #expect(a.first?.level == .warning)

        let caseB = #"{"five_hour":{"utilization":20},"limits":"nope"}"#
        #expect(try rows(caseB).map(\.id) == ["session/session"])
    }

    struct LevelCase: Sendable {
        var percent: Double
        var severity: String?
        var expected: Level
    }

    @Test(arguments: [
        LevelCase(percent: 50, severity: "normal", expected: .normal),
        LevelCase(percent: 50, severity: "elevated", expected: .warning),
        LevelCase(percent: 79.4, severity: nil, expected: .normal),
        // The level follows the rounded percent the label shows.
        LevelCase(percent: 79.5, severity: nil, expected: .warning),
        LevelCase(percent: 94.6, severity: nil, expected: .critical),
        LevelCase(percent: 80, severity: nil, expected: .warning),
        LevelCase(percent: 95, severity: nil, expected: .critical),
        LevelCase(percent: 104, severity: "normal", expected: .critical),
    ])
    func levels(_ c: LevelCase) {
        #expect(Level.of(percent: c.percent, severity: c.severity) == c.expected)
    }

    @Test func overLimitKeepsItsPercent() throws {
        let parsed = try rows(#"{"limits":[{"kind":"session","group":"session","percent":104,"severity":"normal"}]}"#)
        #expect(parsed.first?.percent == 104)
        #expect(parsed.first?.percentText == "104%")
    }

    @Test func spendOnly() throws {
        let parsed = try rows(Fixtures.spendOnlyJSON)
        #expect(parsed.map(\.id) == ["monthly/spend"])
        #expect(parsed.first?.title == "Monthly spend")
        #expect(parsed.first?.percent == 54)
        #expect(parsed.first?.detail == "$271.40 of $500.00")

        let response = try UsageResponse.decode(Data(Fixtures.spendOnlyJSON.utf8))
        let state = UsageViewState.initial.applying(.success(response), at: Fixtures.now, locale: enUS)
        // A spend-only account shows dollars in the menu bar; the percent still drives the level.
        #expect(state.label(now: Fixtures.now).segments == ["$271"])

        var withoutLimits = response
        withoutLimits.limits = nil
        let fallback = UsageRows.make(from: withoutLimits, locale: enUS)
        #expect(fallback.map(\.id) == ["monthly/spend"])
        #expect(fallback.first?.percent == 54)
        #expect(fallback.first?.detail == "$271.40 of $500.00")
    }
}
