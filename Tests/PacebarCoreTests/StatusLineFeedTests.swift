import Foundation
import Testing

@testable import PacebarCore

private let now = Fixtures.now
private let enUS = Locale(identifier: "en_US")
private let chicago = TimeZone(identifier: "America/Chicago")!
private let payload = Data(Fixtures.statusLineInputJSON.utf8)
private let sessionReset = Date(timeIntervalSince1970: 1_795_895_400)
private let weeklyReset = Date(timeIntervalSince1970: 1_796_209_200)

private func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pacebar-status-line-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func reading(
    five: Double? = nil, week: Double? = nil, fiveReset: Date = sessionReset, weekReset: Date = weeklyReset, observedAt: Date = now.addingTimeInterval(-30)
) -> StatusLineReading {
    StatusLineReading(
        observedAt: observedAt, writtenAt: observedAt,
        rateLimits: StatusLineRateLimits(
            fiveHour: five.map { StatusLineWindow(usedPercentage: $0, resetsAt: fiveReset) },
            sevenDay: week.map { StatusLineWindow(usedPercentage: $0, resetsAt: weekReset) }
        )
    )
}

@Suite struct StatusLineFeedTests {
    // MARK: Parsing

    @Test func aPayloadYieldsTheWindowsAndTheTranscriptTime() throws {
        let transcriptTime = now.addingTimeInterval(-90)
        var asked: [String] = []
        let result = try #require(StatusLineFeed.reading(fromInput: payload, now: now) { path in
            asked.append(path)
            return transcriptTime
        })
        #expect(asked == ["/Users/example/.claude/projects/-Users-example-app/00000000-0000-0000-0000-000000000000.jsonl"])
        #expect(result.rateLimits.fiveHour == StatusLineWindow(usedPercentage: 23.5, resetsAt: sessionReset))
        #expect(result.rateLimits.sevenDay == StatusLineWindow(usedPercentage: 41.2, resetsAt: weeklyReset))
        #expect(result.observedAt == transcriptTime)
        #expect(result.writtenAt == now)
    }

    @Test func theObservationTimeIsNeverInTheFutureAndFallsBackToNow() throws {
        let future = try #require(StatusLineFeed.reading(fromInput: payload, now: now) { _ in now.addingTimeInterval(500) })
        #expect(future.observedAt == now)
        let missing = try #require(StatusLineFeed.reading(fromInput: payload, now: now) { _ in nil })
        #expect(missing.observedAt == now)
    }

    @Test func onlyAbsoluteTranscriptPathsAreLookedUp() {
        #expect(StatusLineFeed.fileModified("transcript.jsonl") == nil)
        #expect(StatusLineFeed.fileModified("/no/such/transcript.jsonl") == nil)
    }

    @Test func inputWithoutWindowsIsRejected() {
        let spendOnly = #"{"transcript_path": "/x.jsonl", "rate_limits": {"spend_limit": {"used_percentage": 12, "resets_at": 1796000000, "period": "monthly"}}}"#
        let noPercent = #"{"rate_limits": {"five_hour": {"resets_at": 1796000000}, "seven_day": {"used_percentage": null, "resets_at": 1796000000}}}"#
        for text in ["{}", #"{"rate_limits": {}}"#, spendOnly, noPercent, "[1, 2]", "x", ""] {
            #expect(StatusLineFeed.reading(fromInput: Data(text.utf8), now: now) { _ in nil } == nil, "\(text)")
        }
    }

    @Test func aWindowAlonePassesAndPercentagesStayInRange() throws {
        let weekOnly = #"{"rate_limits": {"seven_day": {"used_percentage": 140, "resets_at": 1796209200}}}"#
        let result = try #require(StatusLineFeed.reading(fromInput: Data(weekOnly.utf8), now: now) { _ in nil })
        #expect(result.rateLimits.fiveHour == nil)
        #expect(result.rateLimits.sevenDay?.usedPercentage == 100)
        #expect(StatusLineFeed.line(for: result.rateLimits) == "wk 100%")
    }

    @Test func theSpendLimitIsParsedAndKept() throws {
        let text = #"{"rate_limits": {"five_hour": {"used_percentage": 5, "resets_at": 1795895400}, "spend_limit": {"used_percentage": 54.2, "resets_at": 1796000000, "used_usd": 271, "limit_usd": 500, "period": "monthly"}}}"#
        let result = try #require(StatusLineFeed.reading(fromInput: Data(text.utf8), now: now) { _ in nil })
        #expect(result.rateLimits.spendLimit == StatusLineSpendLimit(
            usedPercentage: 54.2, resetsAt: Date(timeIntervalSince1970: 1_796_000_000), usedUSD: 271, limitUSD: 500, period: "monthly"
        ))
        let again = try #require(StatusLineFeed.decode(try JSONEncoder().encode(result)))
        #expect(again == result)
    }

    // MARK: The command

    @Test func runSavesTheReadingAndPrintsTheLine() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("cache/statusline.json")
        let line = StatusLineFeed.run(input: payload, fileURL: url, now: now) { _ in now.addingTimeInterval(-60) }
        #expect(line == "5h 24% · wk 41%")
        let saved = try #require(StatusLineFeed.load(at: url))
        #expect(saved.observedAt == now.addingTimeInterval(-60))
        #expect(saved.rateLimits.fiveHour?.usedPercentage == 23.5)
        // Only the numbers and two times are kept, never the payload's paths or session.
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("example") && !text.contains("session"))
        let keys = try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]).keys.sorted()
        #expect(keys == ["observed_at", "rate_limits", "version", "written_at"])
    }

    @Test func anOlderObservationNeverReplacesANewerOneAndThePrintedLineIsTheNewest() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("statusline.json")
        let newer = #"{"transcript_path": "/newer.jsonl", "rate_limits": {"five_hour": {"used_percentage": 61, "resets_at": 1795895400}, "seven_day": {"used_percentage": 50, "resets_at": 1796209200}}}"#
        #expect(StatusLineFeed.run(input: Data(newer.utf8), fileURL: url, now: now) { _ in now.addingTimeInterval(-10) } == "5h 61% · wk 50%")
        let before = try Data(contentsOf: url)

        // An idle session redraws with its last reply's numbers: the file stays, and so does what gets printed.
        let line = StatusLineFeed.run(input: payload, fileURL: url, now: now.addingTimeInterval(300)) { _ in now.addingTimeInterval(-600) }
        #expect(line == "5h 61% · wk 50%")
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func aNewerObservationReplacesTheFileAndAnIdenticalOneLeavesItAlone() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("statusline.json")
        _ = StatusLineFeed.run(input: payload, fileURL: url, now: now) { _ in now.addingTimeInterval(-600) }
        let first = try #require(StatusLineFeed.load(at: url))
        let advanced = StatusLineFeed.run(input: payload, fileURL: url, now: now.addingTimeInterval(5)) { _ in now.addingTimeInterval(-5) }
        #expect(advanced == "5h 24% · wk 41%")
        let second = try #require(StatusLineFeed.load(at: url))
        #expect(second.observedAt > first.observedAt)

        #expect(!StatusLineFeed.shouldWrite(second, over: second))
        var rewritten = second
        rewritten.writtenAt = now.addingTimeInterval(99)
        #expect(!StatusLineFeed.shouldWrite(rewritten, over: second))
        rewritten.rateLimits.fiveHour?.usedPercentage = 30
        #expect(StatusLineFeed.shouldWrite(rewritten, over: second))
    }

    @Test func garbageInputWritesNothingAndPrintsNothing() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("statusline.json")
        #expect(StatusLineFeed.run(input: Data("x".utf8), fileURL: url, now: now) == "")
        #expect(StatusLineFeed.run(input: Data(), fileURL: url, now: now) == "")
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func anUnwritableFolderStillPrintsTheLine() {
        // A file where the folder should be, so nothing can be created under it.
        let blocker = FileManager.default.temporaryDirectory.appendingPathComponent("pacebar-blocker-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: blocker.path, contents: Data())
        defer { try? FileManager.default.removeItem(at: blocker) }
        let url = blocker.appendingPathComponent("sub/statusline.json")
        #expect(StatusLineFeed.run(input: payload, fileURL: url, now: now) { _ in nil } == "5h 24% · wk 41%")
    }

    @Test func aFileFromANewerFormatReadsAsNothing() throws {
        let saved = StatusLineReading(observedAt: now, writtenAt: now, rateLimits: StatusLineRateLimits(fiveHour: StatusLineWindow(usedPercentage: 5, resetsAt: sessionReset)))
        let data = try JSONEncoder().encode(saved)
        #expect(StatusLineFeed.decode(data) == saved)
        let text = try #require(String(data: data, encoding: .utf8)).replacingOccurrences(of: #""version":1"#, with: #""version":2"#)
        #expect(StatusLineFeed.decode(Data(text.utf8)) == nil)
        for missing in ["observed_at", "written_at", "rate_limits"] {
            var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            object[missing] = nil
            #expect(StatusLineFeed.decode(try JSONSerialization.data(withJSONObject: object)) == nil, "\(missing)")
        }
    }

    // MARK: Merging

    private func apiState(_ response: UsageResponse, fetchedAt: Date = now.addingTimeInterval(-600)) -> UsageViewState {
        UsageViewState.initial.applying(.success(response), at: fetchedAt, locale: enUS)
    }

    @Test func aNewerReadingReplacesTheSessionAndWeekAndLeavesModelWeeksAlone() throws {
        let api = try UsageResponse.decode(Data(Fixtures.scopedWeeklyJSON.utf8))
        let merged = try #require(StatusLineMerge.merged(api: api, apiAt: now.addingTimeInterval(-600), reading: reading(five: 52, week: 60)))
        let limits = try #require(merged.limits)
        #expect(limits.map(\.percent) == [52, 60, 85, 82])
        #expect(limits[0].resetsAt == sessionReset && limits[1].resetsAt == weeklyReset)
        #expect(limits[2] == api.limits?[2] && limits[3] == api.limits?[3])
        #expect(merged.fiveHour?.utilization == 52 && merged.sevenDay?.utilization == 60)
        let rows = UsageRows.make(from: merged)
        #expect(rows.map(\.id) == ["session/session", "weekly/weekly_all", "weekly/weekly_scoped/fable", "weekly/weekly_scoped/sonnet"])
        #expect(rows.map(\.roundedPercent) == [52, 60, 85, 82])
    }

    @Test func aSeverityStaysInItsWindowAndGoesAcrossAReset() throws {
        var api = Fixtures.live()
        api.limits?[0].severity = "warning"
        let same = try #require(StatusLineMerge.merged(api: api, apiAt: now.addingTimeInterval(-600), reading: reading(five: 52)))
        #expect(same.limits?[0].severity == "warning")
        let next = try #require(StatusLineMerge.merged(api: api, apiAt: now.addingTimeInterval(-600), reading: reading(five: 3, fiveReset: sessionReset.addingTimeInterval(5 * 3600))))
        #expect(next.limits?[0].severity == nil)
        #expect(next.limits?[0].percent == 3)
        #expect(UsageRows.make(from: next).first?.level == .normal)
    }

    @Test func theBreakdownFollowsTheWeekAndIsDroppedAcrossAReset() throws {
        let api = Fixtures.live()
        let same = try #require(StatusLineMerge.merged(api: api, apiAt: now.addingTimeInterval(-600), reading: reading(week: 50)))
        let shares = same.sevenDayBreakdown?.rows?.map(\.percentOfLimit)
        #expect(shares == [50, 0, 1, 0])
        #expect(UsageRows.make(from: same).last?.detail == "Claude Code 50%, Cowork 1%")
        let next = try #require(StatusLineMerge.merged(api: api, apiAt: now.addingTimeInterval(-600), reading: reading(week: 2, weekReset: weeklyReset.addingTimeInterval(7 * 86400))))
        #expect(next.sevenDayBreakdown == nil)
        #expect(UsageRows.make(from: next).last?.detail == nil)
        // A reading with no weekly numbers leaves the breakdown as it was.
        let sessionOnly = try #require(StatusLineMerge.merged(api: api, apiAt: now.addingTimeInterval(-600), reading: reading(five: 52)))
        #expect(sessionOnly.sevenDayBreakdown == api.sevenDayBreakdown)
    }

    @Test func aNewerResponseIsKeptAsItIs() {
        let api = Fixtures.live()
        let merged = StatusLineMerge.merge(api: api, apiAt: now, reading: reading(five: 90, week: 90, observedAt: now.addingTimeInterval(-5)))
        #expect(merged.response == api)
        #expect(!merged.replacedEntry)
        // Which one is newer decides the rows, and neither changes what the reading covers.
        #expect(StatusLineMerge.covers(api: api, reading: reading(five: 90)))
    }

    @Test func withNoResponseTheReadingBuildsTheTwoRows() throws {
        let merged = try #require(StatusLineMerge.merged(api: nil, apiAt: nil, reading: reading(five: 52, week: 50)))
        #expect(UsageRows.make(from: merged).map(\.id) == ["session/session", "weekly/weekly_all"])
        #expect(StatusLineMerge.merged(api: nil, apiAt: nil, reading: nil) == nil)
        #expect(StatusLineMerge.merged(api: nil, apiAt: nil, reading: StatusLineReading(observedAt: now, writtenAt: now, rateLimits: StatusLineRateLimits())) == nil)
    }

    @Test func aReadingWithoutTheFiveHourWindowKeepsTheApiSession() throws {
        let merged = try #require(StatusLineMerge.merged(api: Fixtures.live(), apiAt: now.addingTimeInterval(-600), reading: reading(week: 60)))
        #expect(merged.limits?.map(\.percent) == [40, 60])
        #expect(merged.fiveHour?.utilization == 40)
    }

    @Test func aSpendOnlyAccountKeepsItsOneRow() throws {
        let api = try UsageResponse.decode(Data(Fixtures.spendOnlyJSON.utf8))
        let outcome = StatusLineMerge.merge(api: api, apiAt: now.addingTimeInterval(-600), reading: reading(five: 52, week: 50))
        #expect(outcome.response == api)
        #expect(!outcome.replacedEntry)
        #expect(UsageRows.make(from: try #require(outcome.response)).map(\.id) == ["monthly/spend"])
        #expect(!StatusLineMerge.covers(api: api, reading: reading(five: 52, week: 50)))
    }

    @Test func aWindowIsAddedOnlyWhenTheResponseHasNoLimits() throws {
        let windowsOnly = UsageResponse(fiveHour: UsageWindow(utilization: 40, resetsAt: sessionReset))
        let merged = try #require(StatusLineMerge.merged(api: windowsOnly, apiAt: now.addingTimeInterval(-600), reading: reading(five: 52, week: 50)))
        #expect(merged.fiveHour?.utilization == 52)
        #expect(merged.sevenDay?.utilization == 50)
    }

    @Test func anAlertThatFiredFromTheApiDoesNotFireAgainFromTheFeed() {
        var ledger = AlertLedger()
        let fromApi = apiState(Fixtures.live(session: 86))
        let first = ledger.evaluate(fromApi.rows, now: now.addingTimeInterval(-590))
        #expect(first.map(\.threshold) == [80])
        // The reading's reset is a whole second and the API's carries microseconds.
        let fromFeed = fromApi.applyingFeed(reading(five: 87, week: 50, observedAt: now.addingTimeInterval(-60)))
        #expect(fromFeed.rows.first?.roundedPercent == 87)
        #expect(ledger.evaluate(fromFeed.rows, now: now.addingTimeInterval(-60)).isEmpty)
        // The 95% alert is still to come.
        let hot = fromFeed.applyingFeed(reading(five: 96, week: 50, observedAt: now.addingTimeInterval(-30)))
        #expect(ledger.evaluate(hot.rows, now: now.addingTimeInterval(-30)).map(\.threshold) == [95])
    }

    // MARK: State

    @Test func theFeedStateShowsTheNewerNumbersAndCountsAsCurrent() {
        let state = Fixtures.state(.statusLineFeed)
        #expect(state.label(now: now).segments == ["52%", "50%"])
        #expect(state.freshness(now: now) == .fresh)
        #expect(state.dataAt == now.addingTimeInterval(-30))
        #expect(state.updatedText(now: now, timeZone: chicago, locale: enUS) == "From Claude Code just now")
        #expect(state.updatedText(now: now.addingTimeInterval(40), timeZone: chicago, locale: enUS) == "From Claude Code 1 min ago")
    }

    @Test func aFreshFeedHidesRateLimitAndNetworkProblemsButNotSignInOnes() {
        var state = Fixtures.state(.statusLineFeed)
        state.nextCheck = now.addingTimeInterval(360)
        let text = state.updatedText(now: now, timeZone: chicago, locale: enUS)
        #expect(!text.contains("Rate-limited"))
        for problem in [FetchProblem.offline, .network("down"), .rateLimited(retryAfter: nil)] {
            state.problem = problem
            #expect(state.visibleProblem(now: now) == nil)
        }
        for problem in [FetchProblem.signedOut, .tokenExpired, .keychain(36), .http(500), .unreadable] {
            state.problem = problem
            #expect(state.visibleProblem(now: now) == problem)
        }
        // Once the feed has gone quiet the numbers are stale again, and the problem and the retry show.
        state.problem = .offline
        let later = now.addingTimeInterval(240)
        #expect(state.freshness(now: later) == .stale)
        #expect(state.visibleProblem(now: later) == .offline)
        #expect(state.updatedText(now: later, timeZone: chicago, locale: enUS).contains("retry"))
    }

    @Test func aProblemThatStaysOnScreenKeepsTheMinuteCadence() {
        var state = Fixtures.state(.statusLineFeed)
        func cadence(_ problem: FetchProblem?) -> TimeInterval {
            state.problem = problem
            return Polling.cadence(now: now, feedObservedAt: state.pollingFeedObservedAt)
        }
        #expect(cadence(nil) == 600)
        // These clear on their own while the feed is fresh, so the slow cadence holds.
        #expect(cadence(.offline) == 600 && cadence(.network("down")) == 600)
        // These stay on screen and say "retrying every minute", so the poll has to match.
        for problem in [FetchProblem.tokenExpired, .signedOut, .keychain(36), .http(500), .unreadable] {
            #expect(cadence(problem) == 60, "\(problem)")
        }
        // The first poll after a reply refreshed the token is due within the minute.
        state.problem = .tokenExpired
        #expect(Polling.isDue(now: now, lastAttempt: now.addingTimeInterval(-59), feedObservedAt: state.pollingFeedObservedAt))
    }

    @Test func aFeedThatCoversNothingDoesNotMakeSpendRowsLookCurrent() throws {
        let api = try UsageResponse.decode(Data(Fixtures.spendOnlyJSON.utf8))
        let state = apiState(api, fetchedAt: now.addingTimeInterval(-3600)).applyingFeed(reading(five: 52, week: 50))
        #expect(state.rows.map(\.id) == ["monthly/spend"])
        #expect(state.coveringFeed == nil)
        #expect(state.dataAt == now.addingTimeInterval(-3600))
        #expect(state.freshness(now: now) == .stale)
        #expect(!state.feedIsLive(now: now))
    }

    @Test func aStateRebuildsItsRowsWhenOnlyTheFeedExists() throws {
        let state = UsageViewState.initial.applyingFeed(reading(five: 52, week: 50))
        #expect(state.rows.map(\.id) == ["session/session", "weekly/weekly_all"])
        #expect(state.freshness(now: now) == .fresh)
        let repaced = state.repaced(PacingSettings(weeklyByWorkTime: true), timeZone: chicago)
        #expect(repaced.rows.count == 2)
        // The same or an older reading changes nothing.
        #expect(state.applyingFeed(reading(five: 52, week: 50)) == state)
        #expect(state.applyingFeed(reading(five: 10, week: 10, observedAt: now.addingTimeInterval(-300))) == state)
    }

    @Test func theSlowCadenceNeedsAFreshReadingAndKeepsTheTicks() {
        #expect(Polling.cadence(now: now, feedObservedAt: nil) == 60)
        #expect(Polling.cadence(now: now, feedObservedAt: now.addingTimeInterval(-179)) == 600)
        #expect(Polling.cadence(now: now, feedObservedAt: now.addingTimeInterval(-181)) == 60)
        #expect(Polling.isDue(now: now, lastAttempt: nil, feedObservedAt: nil))
        #expect(Polling.isDue(now: now, lastAttempt: now.addingTimeInterval(-59), feedObservedAt: nil))
        #expect(!Polling.isDue(now: now, lastAttempt: now.addingTimeInterval(-50), feedObservedAt: nil))
        #expect(!Polling.isDue(now: now, lastAttempt: now.addingTimeInterval(-300), feedObservedAt: now))
        #expect(Polling.isDue(now: now, lastAttempt: now.addingTimeInterval(-599), feedObservedAt: now))
    }

    // MARK: A real payload

    /// Run with `PACEBAR_STATUSLINE_SAMPLE` set to a payload captured from Claude Code's status line.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PACEBAR_STATUSLINE_SAMPLE"] != nil))
    func realStatusLineSample() throws {
        let path = try #require(ProcessInfo.processInfo.environment["PACEBAR_STATUSLINE_SAMPLE"])
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let captured = try #require(try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)
        let result = try #require(StatusLineFeed.reading(fromInput: data, now: Date()))
        #expect(result.rateLimits.hasWindows)
        for window in [result.rateLimits.fiveHour, result.rateLimits.sevenDay].compactMap({ $0 }) {
            #expect((0...100).contains(try #require(window.usedPercentage)))
            #expect(try #require(window.resetsAt) > captured)
        }
        #expect(!StatusLineFeed.line(for: result.rateLimits).isEmpty)
    }
}
