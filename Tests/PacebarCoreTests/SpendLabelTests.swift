import Foundation
import Testing

@testable import PacebarCore

/// A spend-only seat with a $1,000 limit, drawn at `scenario.now` under the work schedule the dollar-paced scenarios use.
private func label(
    _ style: SpendLabelStyle, _ scenario: Fixtures.Scenario, usedMinor: Int? = nil, at now: Date? = nil
) -> LabelModel {
    var state = Fixtures.state(scenario, spendLabel: style)
    if let usedMinor {
        let response = Fixtures.spendNullReset(usedMinor: usedMinor, percent: Double(usedMinor) / 1000)
        state = state.applying(.success(response), at: scenario.now.addingTimeInterval(-60), locale: usEnglish)
    }
    return state.label(now: now ?? scenario.now)
}

typealias SpendLabelCase = (style: SpendLabelStyle, scenario: Fixtures.Scenario, segments: [String], levels: [Level])

@Suite struct SpendLabelTests {
    // Under: $400 spent, $246 below the even share. On pace: $630, $16 below. Over: $760, $114 above.
    // Weekend: $780 on Saturday noon, $53 below, with no work time left today.
    // Spent today: $680 on Tuesday at 2 PM, $34 ahead of the even share and $13 past today's share.
    // Off hours ahead: $290 on Saturday noon, $12 ahead with no work time left.
    // Stale: the over-pace numbers, 20 minutes old.
    static let cases: [SpendLabelCase] = [
        (.dollars, .spendUnderPace, ["$400"], [.normal]),
        (.dollars, .spendOnPace, ["$630"], [.normal]),
        (.dollars, .spendOverPace, ["$760"], [.warning]),
        (.dollars, .spendWeekend, ["$780"], [.normal]),
        (.pace, .spendUnderPace, ["$246 under"], [.normal]),
        (.pace, .spendOnPace, ["On pace"], [.normal]),
        (.pace, .spendOverPace, ["$114 over"], [.warning]),
        (.pace, .spendWeekend, ["On pace"], [.normal]),
        (.signed, .spendUnderPace, ["\u{2212}$246"], [.normal]),
        (.signed, .spendOnPace, ["\u{2212}$16"], [.normal]),
        (.signed, .spendOverPace, ["+$114"], [.warning]),
        (.signed, .spendWeekend, ["\u{2212}$53"], [.normal]),
        (.leftToday, .spendUnderPace, ["$267 left"], [.normal]),
        (.leftToday, .spendOnPace, ["$37 left"], [.normal]),
        (.leftToday, .spendOverPace, ["Even Thu 2:26 PM"], [.warning]),
        (.leftToday, .spendWeekend, ["Off hours"], [.normal]),
        (.leftToday, .spendSpentToday, ["Even Wed 10:55 AM"], [.normal]),
        (.leftToday, .spendOffHoursAhead, ["Even Mon 10:45 AM"], [.normal]),
        (.percentAndPace, .spendUnderPace, ["40%", "$246 under"], [.normal, .normal]),
        (.percentAndPace, .spendOnPace, ["63%", "On pace"], [.normal, .normal]),
        (.percentAndPace, .spendOverPace, ["76%", "$114 over"], [.normal, .warning]),
        (.percentAndPace, .spendWeekend, ["78%", "On pace"], [.normal, .normal]),
        (.dollars, .spendSpentToday, ["$680"], [.normal]),
        (.pace, .spendSpentToday, ["On pace"], [.normal]),
        (.dollars, .spendStale, ["$760"], [.normal]),
        (.pace, .spendStale, ["$114 over"], [.normal]),
        (.signed, .spendStale, ["+$114"], [.normal]),
        (.leftToday, .spendStale, ["$0 left"], [.normal]),
        (.percentAndPace, .spendStale, ["76%", "$114 over"], [.normal, .normal]),
    ]

    @Test(arguments: cases) func eachStyleReadsAndTintsPerPaceState(_ c: SpendLabelCase) {
        let model = label(c.style, c.scenario)
        #expect(model.segments.map(plain) == c.segments, "\(c.style) \(c.scenario)")
        #expect(model.levels == c.levels, "\(c.style) \(c.scenario)")
        #expect(model.level == c.levels.max())
        #expect(model.dimmed == (c.scenario == .spendStale), "\(c.style) \(c.scenario)")
    }

    @Test func aSignedGapShowsZeroOnlyWhenItRoundsToZero() {
        func signed(used: Double) -> String {
            let pace = SpendPace(
                used: used, limit: 1000, currency: "USD", totalDays: 10, elapsedDays: 2, clock: .calendar, timeZone: centralTime,
                now: Fixtures.paceNow, resetsAt: Fixtures.paceNow.addingTimeInterval(8 * 86400)
            )
            let row = UsageRow(id: "monthly/spend", title: "Monthly spend", role: .other, percent: used / 10, isSpend: true, labelAmount: "$0")
            return SpendText.label(.signed, row: row, pace, locale: usEnglish).segments[0]
        }
        #expect(signed(used: 200) == "$0")
        #expect(signed(used: 200.4) == "$0")
        #expect(signed(used: 223) == "+$23")
        #expect(signed(used: 188) == "\u{2212}$12")
    }

    @Test func aHotPercentKeepsItsPillAndTheOverPaceWarningNeverDoublesIt() {
        // 85% and 96% are over the band at this point in the month, so the threshold level wins in every style.
        for style in SpendLabelStyle.allCases where style != .percentAndPace {
            #expect(label(style, .spendOverPace, usedMinor: 85000).levels == [.warning], "\(style)")
            #expect(label(style, .spendOverPace, usedMinor: 96000).levels == [.critical], "\(style)")
        }
        let warm = label(.percentAndPace, .spendOverPace, usedMinor: 85000)
        #expect(warm.segments.first == "85%")
        #expect(warm.segments.last?.hasSuffix("over") == true)
        #expect(warm.levels == [.warning, .normal])
        #expect(label(.percentAndPace, .spendOverPace, usedMinor: 96000).levels == [.critical, .normal])
    }

    @Test func withoutAPaceEveryStyleFallsBackToDollars() {
        var noLimit = Fixtures.spendNullReset(usedMinor: 40000, percent: 40)
        noLimit.spend?.limit = nil
        for style in SpendLabelStyle.allCases {
            var state = Fixtures.state(.spendUnderPace, spendLabel: style)
            state = state.applying(.success(noLimit), at: Fixtures.paceNow.addingTimeInterval(-60), locale: usEnglish)
            #expect(state.label(now: Fixtures.paceNow).segments == ["$400"], "\(style) with no limit")
            #expect(Fixtures.state(.loading, spendLabel: style).label(now: Fixtures.now).segments == ["…"], "\(style) loading")
        }
    }

    @Test func aLimitUnderOneHundredDollarsReadsInCents() {
        let response = Fixtures.spendNullReset(usedMinor: 1000, percent: 20, limitMinor: 5000)
        let state = Fixtures.state(.spendUnderPace, spendLabel: .pace)
            .applying(.success(response), at: Fixtures.paceNow.addingTimeInterval(-60), locale: usEnglish)
        let text = state.label(now: Fixtures.paceNow).segments[0]
        #expect(text.contains(".") && text.hasSuffix("under"), "\(text)")
    }

    @Test func theTooltipAndSpokenTextStayTheFullSentenceInEveryStyle() {
        let plain = label(.dollars, .spendOverPace)
        #expect(plain.help.contains("over pace"))
        for style in SpendLabelStyle.allCases {
            let model = label(style, .spendOverPace)
            #expect(model.help == plain.help)
            #expect(model.accessibilityText == plain.accessibilityText)
        }
        // Stale numbers keep the sentence in every style, without when pausing gets back to even.
        for style in SpendLabelStyle.allCases {
            let stale = label(style, .spendStale)
            #expect(stale.help == "Monthly spend: $760 of $1,000. $114 over pace. Out of date.", "\(style)")
            #expect(stale.accessibilityText == "Claude usage: \(stale.help)", "\(style)")
        }
    }

    @Test func proLabelsDoNotChangeWithTheChoice() {
        for scenario in [Fixtures.Scenario.normal, .nearLimit, .proWithSpend, .scopedWeekly, .stale] {
            let base = Fixtures.state(scenario).label(now: scenario.now)
            for style in SpendLabelStyle.allCases {
                #expect(Fixtures.state(scenario, spendLabel: style).label(now: scenario.now) == base, "\(scenario) \(style)")
            }
        }
    }

    @Test func theChoiceDecodesLeniently() throws {
        func decode(_ json: String) -> PacingSettings { PacingSettings.decode(Data(json.utf8)) }
        #expect(decode("{}").spendLabel == .dollars)
        #expect(decode(#"{"spendLabel": "somethingNew"}"#).spendLabel == .dollars)
        #expect(decode(#"{"spendLabel": 4}"#).spendLabel == .dollars)
        #expect(decode(#"{"spendLabel": "signed"}"#).spendLabel == .signed)
        var settings = PacingSettings.default
        settings.spendLabel = .percentAndPace
        #expect(PacingSettings.decode(try JSONEncoder().encode(settings)).spendLabel == .percentAndPace)
    }
}
