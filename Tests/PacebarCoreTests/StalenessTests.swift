import Foundation
import Testing

@testable import PacebarCore

private let enUS = Locale(identifier: "en_US")
private let now = Fixtures.now

private func liveState(at date: Date) -> UsageViewState {
    UsageViewState.initial.applying(.success(Fixtures.live()), at: date, locale: enUS)
}

@Suite struct StalenessTests {
    @Test func aFailureWithinTheStaleWindowKeepsTheWarning() {
        let critical = UsageViewState.initial.applying(.success(Fixtures.live(session: 104, weekly: 97)), at: now, locale: enUS)
        let failed = critical.applying(.failure(.network("offline")), at: now.addingTimeInterval(60), locale: enUS)
        #expect(failed.rows == critical.rows)
        #expect(failed.problem == .network("offline"))
        let checkAt = now.addingTimeInterval(Polling.staleAfter - 1)
        #expect(failed.freshness(now: checkAt) == .fresh)
        let label = failed.label(now: checkAt)
        #expect(label.level == .critical)
        #expect(label.levels == [.critical, .critical])
        #expect(!label.dimmed)

        let recovered = failed.applying(.success(Fixtures.live()), at: now.addingTimeInterval(120), locale: enUS)
        #expect(recovered.problem == nil)
        #expect(recovered.rows != failed.rows)
    }

    @Test func staleDataKeepsItsLevelButIsDimmed() {
        let critical = UsageViewState.initial.applying(.success(Fixtures.live(session: 104, weekly: 97)), at: now, locale: enUS)
        let checkAt = now.addingTimeInterval(Polling.staleAfter + 1)
        #expect(critical.freshness(now: checkAt) == .stale)
        let label = critical.label(now: checkAt)
        #expect(label.level == .critical)
        #expect(label.dimmed)
        #expect(label.accessibilityText.hasSuffix("out of date"))
    }

    @Test func loadingShowsOneMessage() {
        let loading = Fixtures.state(.loading)
        #expect(loading.updatedText(now: now, timeZone: .gmt, locale: enUS) == "")
        #expect(loading.label(now: now).symbolName != nil)
        // With data on screen a refresh still reports itself.
        var refreshing = Fixtures.state(.normal)
        refreshing.isFetching = true
        #expect(refreshing.updatedText(now: now, timeZone: .gmt, locale: enUS) == "Checking…")
        #expect(refreshing.label(now: now).symbolName == nil)
    }

    @Test func networkProblemsDropTheSystemDescription() {
        #expect(FetchProblem.offline.message == "This Mac is offline. Retrying every minute.")
        let other = FetchProblem.network("The operation couldn't be completed. (NSURLErrorDomain error -1001.)")
        #expect(other.message == "Can't reach Anthropic. Retrying every minute.")
        #expect(FetchProblem.offline.isNetwork && other.isNetwork)
        #expect(!FetchProblem.http(500).isNetwork)
    }

    @Test func aHotSegmentIsMarkedAlone() {
        let state = Fixtures.state(.nearLimit)
        let label = state.label(now: now)
        #expect(label.segments == ["86%", "71%"])
        #expect(label.levels == [.warning, .normal])
    }

    @Test func aFailureWithNoDataIsNotDimmedAsStale() {
        let failed = UsageViewState.initial.applying(.failure(.signedOut), at: now, locale: enUS)
        #expect(failed.freshness(now: now) == .failed)
    }

    @Test func updatedTextReportsTheTimeWhenStale() {
        let state = Fixtures.state(.staleCritical)
        let text = state.updatedText(now: now, timeZone: TimeZone(identifier: "America/Chicago")!, locale: enUS)
        #expect(text.hasPrefix("As of "))
        var fetching = state
        fetching.isFetching = true
        #expect(fetching.updatedText(now: now, timeZone: .gmt, locale: enUS) == "Checking…")
    }

    @Test func ageAloneMakesDataStale() {
        let state = liveState(at: now)
        #expect(state.freshness(now: now.addingTimeInterval(Polling.staleAfter - 1)) == .fresh)
        #expect(state.freshness(now: now.addingTimeInterval(Polling.staleAfter + 1)) == .stale)
    }

    @Test func aRowPastItsResetShowsADashAndNoLevel() {
        let sessionReset = now.addingTimeInterval(3600)
        let rows = [
            UsageRow(id: "session/session", title: "5-hour session", role: .session, percent: 96, resetsAt: sessionReset),
            UsageRow(id: "weekly/weekly_all", title: "Weekly", role: .weekly, percent: 49, resetsAt: sessionReset.addingTimeInterval(86400)),
        ]
        let state = UsageViewState(rows: rows, fetchedAt: sessionReset.addingTimeInterval(-60))
        let label = state.label(now: sessionReset.addingTimeInterval(30))
        #expect(label.segments == ["–", "49%"])
        #expect(label.level == .normal)
    }

    struct Expected: Sendable {
        var segments: [String]
        var level: Level
        var dimmed: Bool
    }

    static let expectations: [Fixtures.Scenario: Expected] = [
        .normal: Expected(segments: ["40%", "49%"], level: .normal, dimmed: false),
        .nearLimit: Expected(segments: ["86%", "71%"], level: .warning, dimmed: false),
        .overLimit: Expected(segments: ["104%", "97%"], level: .critical, dimmed: false),
        .aheadOfPaceWeekly: Expected(segments: ["30%", "70%"], level: .normal, dimmed: false),
        .rateLimited: Expected(segments: ["40%", "49%"], level: .normal, dimmed: false),
        .rateLimitedNoData: Expected(segments: ["…"], level: .normal, dimmed: true),
        .aheadOfPace: Expected(segments: ["62%", "49%"], level: .normal, dimmed: false),
        .stale: Expected(segments: ["40%", "49%"], level: .normal, dimmed: true),
        .staleCritical: Expected(segments: ["104%", "97%"], level: .critical, dimmed: true),
        .spendOnly: Expected(segments: ["$271"], level: .normal, dimmed: false),
        .scopedWeekly: Expected(segments: ["40%", "85%"], level: .warning, dimmed: false),
        .loading: Expected(segments: ["…"], level: .normal, dimmed: true),
        .proWithSpend: Expected(segments: ["40%", "49%"], level: .normal, dimmed: false),
        .spendOnPace: Expected(segments: ["$630"], level: .normal, dimmed: false),
        .spendUnderPace: Expected(segments: ["$400"], level: .normal, dimmed: false),
        .spendOverPace: Expected(segments: ["$760"], level: .warning, dimmed: false),
        .spendEarlyInMonth: Expected(segments: ["$200"], level: .warning, dimmed: false),
        .spendWeekend: Expected(segments: ["$780"], level: .normal, dimmed: false),
        .spendSpentToday: Expected(segments: ["$680"], level: .normal, dimmed: false),
        .spendOffHoursAhead: Expected(segments: ["$290"], level: .normal, dimmed: false),
        .spendStale: Expected(segments: ["$760"], level: .normal, dimmed: true),
        .staleRateLimited: Expected(segments: ["40%", "49%"], level: .normal, dimmed: true),
        .statusLineFeed: Expected(segments: ["52%", "50%"], level: .normal, dimmed: false),
    ]

    @Test(arguments: Fixtures.Scenario.allCases)
    func scenarioLabels(scenario: Fixtures.Scenario) throws {
        let expected = try #require(Self.expectations[scenario])
        let label = Fixtures.state(scenario).label(now: scenario.now)
        #expect(label.segments == expected.segments)
        #expect(label.level == expected.level)
        #expect(label.dimmed == expected.dimmed)
    }

    @Test func spendOnlyNumbersStayFreshForFifteenMinutes() {
        // Both scenarios were fetched a minute before `now`.
        let fetchedAt = now.addingTimeInterval(-60)
        let spendOnly = Fixtures.state(.spendOnly)
        #expect(spendOnly.freshness(now: fetchedAt.addingTimeInterval(15 * 60)) == .fresh)
        #expect(spendOnly.freshness(now: fetchedAt.addingTimeInterval(15 * 60 + 1)) == .stale)
        // A spend row beside 5-hour and weekly limits keeps the three minutes.
        #expect(Fixtures.state(.proWithSpend).freshness(now: fetchedAt.addingTimeInterval(3 * 60 + 1)) == .stale)
    }

    @Test func credentialsUseMilliseconds() {
        func json(expiresAtMs: Double?) -> Data {
            let expiry = expiresAtMs.map { ",\"expiresAt\":\(Int64($0))" } ?? ""
            return Data("{\"claudeAiOauth\":{\"accessToken\":\"test-token\"\(expiry)}}".utf8)
        }
        let ok = Credentials.token(from: json(expiresAtMs: (now.timeIntervalSince1970 + 3600) * 1000), now: now)
        #expect(ok == .success("test-token"))
        let expired = Credentials.token(from: json(expiresAtMs: now.timeIntervalSince1970 * 1000 - 1), now: now)
        #expect(expired == .failure(.tokenExpired))
        #expect(Credentials.token(from: Data("{}".utf8), now: now) == .failure(.signedOut))
        #expect(Credentials.token(from: Data(#"{"claudeAiOauth":{}}"#.utf8), now: now) == .failure(.signedOut))
    }

    @Test func statusMapping() {
        func problem(_ result: FetchResult) -> FetchProblem? {
            if case .failure(let p) = result { return p }
            return nil
        }
        #expect(problem(.from(status: 401, data: Data())) == .tokenExpired)
        #expect(problem(.from(status: 500, data: Data())) == .http(500))
        #expect(problem(.from(status: 200, data: Data("<html>".utf8))) == .unreadable)
        if case .success = FetchResult.from(status: 200, data: Data(Fixtures.liveProJSON.utf8)) {} else {
            Issue.record("live body should decode")
        }
    }
}
