import Foundation
import Testing

@testable import PacebarCore

private let enUS = Locale(identifier: "en_US")

private func scopedRows(_ json: String) throws -> [UsageRow] {
    UsageRows.make(from: try UsageResponse.decode(Data(json.utf8)), locale: enUS)
}

struct ScopeCase: CustomStringConvertible, Sendable {
    let scope: String
    let title: String
    let id: String
    var description: String { scope }
}

@Suite struct ScopedWeeklyTests {
    @Test func eachModelGetsItsOwnTitledRow() throws {
        let rows = try scopedRows(Fixtures.scopedWeeklyJSON)
        #expect(rows.map(\.id) == ["session/session", "weekly/weekly_all", "weekly/weekly_scoped/fable", "weekly/weekly_scoped/sonnet"])
        #expect(rows.map(\.title) == ["5-hour session", "Weekly", "Weekly (Fable)", "Weekly (Sonnet)"])
        #expect(rows.map(\.percent) == [40, 49, 85, 82])
        #expect(rows[2].windowLength == TimeInterval(7 * 86400))
    }

    @Test func eachModelAlertsOnItsOwn() throws {
        var ledger = AlertLedger()
        var rows = try scopedRows(Fixtures.scopedWeeklyJSON)
        let first = ledger.evaluate(rows, now: Fixtures.now)
        #expect(first.map(\.rowID) == ["weekly/weekly_scoped/fable", "weekly/weekly_scoped/sonnet"])
        #expect(first.map(\.threshold) == [80, 80])
        let text = first[0].content(now: Fixtures.now, timeZone: TimeZone(identifier: "America/Chicago")!, locale: enUS)
        #expect(text.title == "Weekly (Fable) at 85%")
        #expect(ledger.evaluate(rows, now: Fixtures.now.addingTimeInterval(120)).isEmpty)
        rows[3].percent = 96
        let later = ledger.evaluate(rows, now: Fixtures.now.addingTimeInterval(240))
        #expect(later.map(\.rowID) == ["weekly/weekly_scoped/sonnet"])
        #expect(later.map(\.threshold) == [95])
    }

    @Test(arguments: [
        ScopeCase(scope: "null", title: "Weekly scoped", id: "weekly/weekly_scoped"),
        ScopeCase(scope: "\"oops\"", title: "Weekly scoped", id: "weekly/weekly_scoped"),
        ScopeCase(scope: #"{"model":null}"#, title: "Weekly scoped", id: "weekly/weekly_scoped"),
        ScopeCase(scope: #"{"model":{"display_name":7}}"#, title: "Weekly scoped", id: "weekly/weekly_scoped"),
        ScopeCase(scope: #"{"model":{"display_name":"  "}}"#, title: "Weekly scoped", id: "weekly/weekly_scoped"),
        ScopeCase(scope: #"{"model":{"display_name":"Fable","id":"m-1"}}"#, title: "Weekly (Fable)", id: "weekly/weekly_scoped/fable"),
    ])
    func scopeDecodesLeniently(testCase: ScopeCase) throws {
        let json = #"{"limits":[{"kind":"weekly_all","group":"weekly","percent":49,"resets_at":"2026-12-02T11:00:00Z"},{"kind":"weekly_scoped","group":"weekly","percent":30,"resets_at":"2026-12-02T11:00:00Z","scope":\#(testCase.scope)}]}"#
        let rows = try scopedRows(json)
        #expect(rows[1].title == testCase.title)
        #expect(rows[1].id == testCase.id)
    }

    @Test func repeatedIDsGetAnOccurrenceCount() throws {
        func ids(_ scopes: [String]) throws -> [String] {
            let entries = scopes.map { #"{"kind":"weekly_scoped","group":"weekly","percent":10,"scope":\#($0)}"# }
            return try scopedRows(#"{"limits":[\#(entries.joined(separator: ","))]}"#).map(\.id)
        }
        #expect(try ids(["null", "null"]) == ["weekly/weekly_scoped", "weekly/weekly_scoped/2"])
        #expect(try ids(["null", "null", "null"]) == ["weekly/weekly_scoped", "weekly/weekly_scoped/2", "weekly/weekly_scoped/3"])
        // A model named like a suffix never collides with an assigned id.
        #expect(try ids(["null", "null", #"{"model":{"display_name":"1"}}"#]) == ["weekly/weekly_scoped", "weekly/weekly_scoped/2", "weekly/weekly_scoped/1"])
        let clash = try ids(["null", "null", #"{"model":{"display_name":"2"}}"#])
        #expect(Set(clash).count == 3)
    }

    @Test func aModelTitleSurvivesAGenericSibling() throws {
        let json = #"{"limits":[{"kind":"weekly_all","group":"weekly","percent":49},{"kind":"weekly_scoped","group":"weekly","percent":85,"scope":{"model":{"display_name":"Fable"}}},{"kind":"weekly_scoped","group":"weekly","percent":30,"scope":null}]}"#
        #expect(try scopedRows(json).map(\.title) == ["Weekly all", "Weekly (Fable)", "Weekly scoped"])
    }

    @Test func idsStayStableAcrossCaseSpacingAndOrder() throws {
        var ledger = AlertLedger()
        func response(_ first: (String, Int), _ second: (String, Int)) -> String {
            func entry(_ model: (String, Int)) -> String {
                #"{"kind":"weekly_scoped","group":"weekly","percent":\#(model.1),"resets_at":"2026-12-02T11:00:00Z","scope":{"model":{"display_name":"\#(model.0)"}}}"#
            }
            return #"{"limits":[\#(entry(first)),\#(entry(second))]}"#
        }
        let first = ledger.evaluate(try scopedRows(response(("Fable", 85), ("Sonnet", 82))), now: Fixtures.now)
        #expect(first.count == 2)
        let again = ledger.evaluate(try scopedRows(response((" sonnet ", 82), ("FABLE", 85))), now: Fixtures.now.addingTimeInterval(120))
        #expect(again.isEmpty)
    }

    @Test func theLabelShowsTheHottestWeek() throws {
        let label = Fixtures.state(.scopedWeekly).label(now: Fixtures.now)
        #expect(label.segments == ["40%", "85%"])
        #expect(label.levels == [.normal, .warning])
        #expect(label.level == .warning)
        #expect(label.accessibilityText == "Claude usage: 5-hour session 40 percent, Weekly (Fable) 85 percent")
    }

    @Test func theLabelKeepsWeeklyAllWhenItIsHotterOrTied() throws {
        func label(weeklyAll: Double, scoped: Double) throws -> LabelModel {
            let json = #"{"limits":[{"kind":"session","group":"session","percent":40,"resets_at":"2026-11-28T19:50:00Z"},{"kind":"weekly_all","group":"weekly","percent":\#(weeklyAll),"resets_at":"2026-12-02T11:00:00Z"},{"kind":"weekly_scoped","group":"weekly","percent":\#(scoped),"resets_at":"2026-12-02T11:00:00Z","scope":{"model":{"display_name":"Fable"}}}]}"#
            let state = UsageViewState.initial.applying(.success(try UsageResponse.decode(Data(json.utf8))), at: Fixtures.now, locale: enUS)
            return state.label(now: Fixtures.now)
        }
        let hotter = try label(weeklyAll: 90, scoped: 60)
        #expect(hotter.segments == ["40%", "90%"])
        #expect(hotter.accessibilityText.contains("Weekly 90 percent"))
        // 84.6 and 85.2 both show as 85%, and the tie goes to weekly_all.
        let tied = try label(weeklyAll: 84.6, scoped: 85.2)
        #expect(tied.segments == ["40%", "85%"])
        #expect(tied.accessibilityText.contains("Weekly 85 percent"))
        #expect(!tied.accessibilityText.contains("Fable"))
    }
}
