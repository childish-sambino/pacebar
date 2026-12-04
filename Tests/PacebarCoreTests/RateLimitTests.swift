import Foundation
import Testing

@testable import PacebarCore

private let now = Fixtures.now
private let enUS = Locale(identifier: "en_US")
private let chicago = TimeZone(identifier: "America/Chicago")!

@Suite struct RateLimitTests {
    @Test func consecutiveRateLimitsDoubleUpToTheCap() {
        var backoff = RateLimitBackoff()
        var waits: [TimeInterval] = []
        for _ in 0..<6 {
            backoff.recordRateLimit(retryAfter: nil, now: now)
            waits.append(try! #require(backoff.nextCheck).timeIntervalSince(now))
        }
        #expect(waits == [120, 240, 480, 900, 900, 900])
    }

    @Test func retryAfterWinsWhenItIsLonger() throws {
        var backoff = RateLimitBackoff()
        backoff.recordRateLimit(retryAfter: 600, now: now)
        #expect(try #require(backoff.nextCheck).timeIntervalSince(now) == 600)
        // The second 429's backoff (240 s) is longer than a 60 s Retry-After.
        backoff.recordRateLimit(retryAfter: 60, now: now)
        #expect(try #require(backoff.nextCheck).timeIntervalSince(now) == 240)
    }

    @Test func successesHoldTheSpacingThenStepDownOneLevel() {
        var backoff = RateLimitBackoff()
        for _ in 0..<4 { backoff.recordRateLimit(retryAfter: nil, now: now) }
        #expect(backoff.consecutive == 4)

        // Four successes change nothing: the count and the 900 s spacing hold.
        for _ in 0..<4 {
            backoff.recordSuccess(now: now)
            #expect(backoff.consecutive == 4)
            #expect(backoff.nextCheck == now.addingTimeInterval(900))
            #expect(!backoff.isLimited)
        }
        // The fifth steps down one level, to the 480 s spacing.
        backoff.recordSuccess(now: now)
        #expect(backoff.consecutive == 3)
        #expect(backoff.nextCheck == now.addingTimeInterval(480))
        #expect(!backoff.allows(.automatic, now: now.addingTimeInterval(479)))
        #expect(backoff.allows(.explicit, now: now.addingTimeInterval(1)))

        // A 429 raises the count and restarts the streak.
        for _ in 0..<4 { backoff.recordSuccess(now: now) }
        backoff.recordRateLimit(retryAfter: nil, now: now)
        #expect(backoff.consecutive == 4)
        for _ in 0..<4 { backoff.recordSuccess(now: now) }
        #expect(backoff.consecutive == 4)
    }

    @Test func theLastLevelHoldsForThirtySuccesses() {
        var backoff = RateLimitBackoff()
        backoff.recordRateLimit(retryAfter: nil, now: now)
        for _ in 0..<29 { backoff.recordSuccess(now: now) }
        #expect(backoff.consecutive == 1)
        #expect(backoff.nextCheck == now.addingTimeInterval(120))
        backoff.recordSuccess(now: now)
        #expect(backoff.consecutive == 0)
        #expect(backoff.nextCheck == nil)
        #expect(backoff.allows(.automatic, now: now))
    }

    /// An endpoint that accepts one request per 120 s, polled at `Polling.sleepInterval` steps toward the
    /// backoff's next check, asking the backoff gate each time.
    @Test func anEndpointLimitedToOneRequestPerTwoMinutesStopsReturning429() {
        var backoff = RateLimitBackoff()
        var lastAccepted: Date?
        var clock = now
        var limitedAfterTenMinutes = 0
        var requests = 0
        while clock < now.addingTimeInterval(2 * 3600) {
            if backoff.allows(.automatic, now: clock) {
                requests += 1
                if let lastAccepted, clock.timeIntervalSince(lastAccepted) < 120 {
                    backoff.recordRateLimit(retryAfter: nil, now: clock)
                    if clock >= now.addingTimeInterval(600) { limitedAfterTenMinutes += 1 }
                } else {
                    lastAccepted = clock
                    backoff.recordSuccess(now: clock)
                }
            }
            clock = clock.addingTimeInterval(Polling.sleepInterval(now: clock, nextCheck: backoff.nextCheck))
        }
        #expect(limitedAfterTenMinutes <= 3)
        // It kept polling the whole time, at about the endpoint's rate.
        #expect(requests >= 50)
    }

    /// Claude Code replies every 20 s for half an hour and then goes quiet. The poll loop ticks every 60 s and
    /// asks the cadence whether a request is due.
    @Test func theUsageServiceIsPolledEveryTenMinutesWhileRepliesKeepComing() {
        var lastAttempt: Date?
        var clock = now
        var requests: [Int] = []
        while clock < now.addingTimeInterval(2400) {
            let elapsed = clock.timeIntervalSince(now)
            // The newest reply so far: one every 20 s, none after 1800 s.
            let observedAt = now.addingTimeInterval(min(elapsed, 1800) - min(elapsed, 1800).truncatingRemainder(dividingBy: 20))
            if Polling.isDue(now: clock, lastAttempt: lastAttempt, feedObservedAt: observedAt) {
                lastAttempt = clock
                requests.append(Int(elapsed))
            }
            clock = clock.addingTimeInterval(Polling.sleepInterval(now: clock, nextCheck: nil))
        }
        // The last reply at 1800 s stays fresh through 1980 s, so the minute cadence returns at the tick after.
        #expect(requests == [0, 600, 1200, 1800] + Array(stride(from: 2040, to: 2400, by: 60)))
    }

    @Test func theLoopSleepsOneTickAtMostAndLandsOnTheNextCheck() {
        #expect(Polling.sleepInterval(now: now, nextCheck: nil) == 60)
        #expect(Polling.sleepInterval(now: now, nextCheck: now.addingTimeInterval(30)) == 30)
        #expect(Polling.sleepInterval(now: now, nextCheck: now.addingTimeInterval(3600)) == 60)
        #expect(Polling.sleepInterval(now: now, nextCheck: now.addingTimeInterval(-10)) == 60)
        #expect(Polling.sleepInterval(now: now, nextCheck: now.addingTimeInterval(0.2)) == 1)
    }

    @Test func retryAfterIsCappedAtAnHour() throws {
        var backoff = RateLimitBackoff()
        backoff.recordRateLimit(retryAfter: 86_400, now: now)
        #expect(try #require(backoff.nextCheck).timeIntervalSince(now) == 3600)
    }

    @Test(arguments: [Double.infinity, -.infinity, .nan, -30])
    func unusableRetryAfterFallsBackToTheBackoff(hint: Double) throws {
        var backoff = RateLimitBackoff()
        backoff.recordRateLimit(retryAfter: hint, now: now)
        #expect(try #require(backoff.nextCheck).timeIntervalSince(now) == 120)
    }

    @Test func automaticTriggersWaitOutABackoffButRefreshDoesNot() {
        var backoff = RateLimitBackoff()
        #expect(backoff.allows(.automatic, now: now))
        backoff.recordRateLimit(retryAfter: nil, now: now)
        #expect(!backoff.allows(.automatic, now: now.addingTimeInterval(119)))
        #expect(backoff.allows(.explicit, now: now.addingTimeInterval(1)))
        #expect(backoff.allows(.automatic, now: now.addingTimeInterval(120)))
        // A refresh that is rate-limited again lengthens the wait.
        backoff.recordRateLimit(retryAfter: nil, now: now.addingTimeInterval(10))
        #expect(!backoff.allows(.automatic, now: now.addingTimeInterval(120)))
        #expect(backoff.allows(.automatic, now: now.addingTimeInterval(10 + 240)))
    }

    @Test func retryAfterParsesSecondsAndHTTPDates() {
        #expect(RetryAfter.parse("120", now: now) == 120)
        #expect(RetryAfter.parse(" 7 ", now: now) == 7)
        // 15:10:00 GMT is eight minutes after the fixture's 15:02:00Z.
        #expect(RetryAfter.parse("Sat, 28 Nov 2026 15:10:00 GMT", now: now) == 480)
        #expect(RetryAfter.parse("Sat, 28 Nov 2026 14:00:00 GMT", now: now) == 0)
        #expect(RetryAfter.parse("soon", now: now) == nil)
        #expect(RetryAfter.parse("inf", now: now) == nil)
        #expect(RetryAfter.parse("-5", now: now) == nil)
        #expect(RetryAfter.parse("nan", now: now) == nil)
        #expect(RetryAfter.parse(nil, now: now) == nil)
    }

    @Test func a429IsARateLimitNotAnHTTPError() {
        let withHeader = FetchResult.from(status: 429, data: Data(), retryAfter: "90", now: now)
        guard case .failure(.rateLimited(let after)) = withHeader else { Issue.record("expected rateLimited"); return }
        #expect(after == 90)
        guard case .failure(.http(503)) = FetchResult.from(status: 503, data: Data()) else { Issue.record("expected http"); return }
        #expect(FetchProblem.http(503).message == "Anthropic's usage service returned an error (HTTP 503). Retrying every minute.")
    }

    @Test func aRateLimitKeepsTheDataAndShowsNoBanner() {
        let state = Fixtures.state(.rateLimited)
        #expect(state.problem == nil)
        #expect(!state.rows.isEmpty)
        let text = state.updatedText(now: now, timeZone: chicago, locale: enUS)
        #expect(text.hasPrefix("Rate-limited · retry "))
    }

    @Test func staleDataDuringABackoffStillNamesTheRetry() {
        var state = Fixtures.state(.rateLimited)
        state.fetchedAt = now.addingTimeInterval(-600)
        let text = state.updatedText(now: now, timeZone: chicago, locale: enUS)
        #expect(text.hasPrefix("As of "))
        #expect(text.contains(" · retry "))
        // Once the time has passed the footer drops it.
        state.nextCheck = now.addingTimeInterval(-1)
        #expect(!state.updatedText(now: now, timeZone: chicago, locale: enUS).contains("retry"))
    }

    @Test func theRateLimitedFootersStayShort() {
        let state = Fixtures.state(.staleRateLimited)
        let at = Fixtures.Scenario.staleRateLimited.now
        #expect(plain(state.updatedText(now: at, timeZone: chicago, locale: enUS)) == "As of 10:57 AM · retry 11:08 AM")
        #expect(plain(Fixtures.state(.rateLimited).updatedText(now: now, timeZone: chicago, locale: enUS)) == "Rate-limited · retry 9:08 AM")
    }

    @Test func aRateLimitedFirstPollSaysSoInsteadOfLoading() {
        let state = Fixtures.state(.rateLimitedNoData)
        let text = state.rateLimitedNoDataText(now: now, timeZone: chicago, locale: enUS)
        // ICU puts a narrow no-break space before AM, so match the parts.
        #expect(text?.hasPrefix("Rate-limited. Retrying at 9:08") == true)
        #expect(text?.hasSuffix("AM.") == true)
        #expect(state.updatedText(now: now, timeZone: chicago, locale: enUS) == "")
        let label = state.label(now: now)
        #expect(label.symbolName != nil)
        #expect(label.accessibilityText == "Claude usage: rate-limited, no data yet")
        // Plain loading and a finished backoff keep the loading message.
        #expect(Fixtures.state(.loading).rateLimitedNoDataText(now: now) == nil)
        #expect(state.rateLimitedNoDataText(now: now.addingTimeInterval(400)) == nil)
    }

    @Test func aSuccessClearsTheNextCheck() {
        let limited = Fixtures.state(.rateLimited)
        let recovered = limited.applying(.success(Fixtures.live()), at: now.addingTimeInterval(400), locale: enUS)
        #expect(recovered.nextCheck == nil)
    }

    /// A spend-only seat polled the way the loop polls. The first request goes out at once, before the account type is
    /// known, and then one every 5 minutes. The first two 429s fit inside that spacing, the third backoff step is longer
    /// and takes over, and the footer's retry is always when the next request goes out.
    @Test func aSpendOnlySeatIsPolledEveryFiveMinutesUntilTheBackoffIsLonger() throws {
        let response = try UsageResponse.decode(Data(Fixtures.spendOnlyJSON.utf8))
        var state = UsageViewState.initial
        var backoff = RateLimitBackoff()
        var lastAttempt: Date?
        var clock = now
        var requests: [TimeInterval] = []
        var retries: [TimeInterval] = []
        while clock < now.addingTimeInterval(2400) {
            if Polling.isDue(now: clock, lastAttempt: lastAttempt, feedObservedAt: state.pollingFeedObservedAt, spendOnly: state.pollsAsSpendOnly),
               backoff.allows(.automatic, now: clock) {
                lastAttempt = clock
                requests.append(clock.timeIntervalSince(now))
                // The second, third, and fourth requests are rate-limited.
                if (2...4).contains(requests.count) {
                    backoff.recordRateLimit(retryAfter: nil, now: clock)
                    let retryAt = state.retryAt(lastAttempt: clock, backoffUntil: try #require(backoff.nextCheck))
                    retries.append(retryAt.timeIntervalSince(now))
                    state = state.applying(.failure(.rateLimited(retryAfter: nil)), at: clock, locale: enUS, nextCheck: retryAt)
                } else {
                    backoff.recordSuccess(now: clock)
                    state = state.applying(.success(response), at: clock, locale: enUS)
                }
            }
            let cadence = Polling.cadence(now: clock, feedObservedAt: state.pollingFeedObservedAt, spendOnly: state.pollsAsSpendOnly)
            let nextPoll = Polling.nextPoll(lastAttempt: lastAttempt, cadence: cadence, backoffUntil: backoff.nextCheck)
            clock = clock.addingTimeInterval(Polling.sleepInterval(now: clock, nextCheck: nextPoll))
        }
        #expect(requests == [0, 300, 600, 900, 1380, 1860, 2340])
        #expect(retries == [600, 900, 1380])
    }

    /// A refresh outside the loop (the Refresh button, a wake, the popover opening) shifts the loop's rhythm off its own
    /// 60 s grid, and a Retry-After of 150 s is off the grid too. The loop re-reads when the next poll is each tick and
    /// lands on it, so the request goes out when the footer says it will.
    @Test func aSpendOnlySeatPollsWhenTheFooterSaysAfterARefreshAndAnOffGridRetryAfter() throws {
        let response = try UsageResponse.decode(Data(Fixtures.spendOnlyJSON.utf8))
        var state = UsageViewState.initial
        var backoff = RateLimitBackoff()
        var lastAttempt: Date?
        var clock = now
        var outsideRefreshPending = true
        var requests: [TimeInterval] = []
        var retries: [TimeInterval] = []
        func request(at time: Date, retryAfter: TimeInterval? = nil) throws {
            lastAttempt = time
            requests.append(time.timeIntervalSince(now))
            if let retryAfter {
                backoff.recordRateLimit(retryAfter: retryAfter, now: time)
                let retryAt = state.retryAt(lastAttempt: time, backoffUntil: try #require(backoff.nextCheck))
                retries.append(retryAt.timeIntervalSince(now))
                state = state.applying(.failure(.rateLimited(retryAfter: retryAfter)), at: time, locale: enUS, nextCheck: retryAt)
            } else {
                backoff.recordSuccess(now: time)
                state = state.applying(.success(response), at: time, locale: enUS)
            }
        }
        while clock < now.addingTimeInterval(1500) {
            // A refresh at 100 s lands between two ticks.
            if outsideRefreshPending, clock >= now.addingTimeInterval(100) {
                outsideRefreshPending = false
                try request(at: now.addingTimeInterval(100))
            }
            if Polling.isDue(now: clock, lastAttempt: lastAttempt, feedObservedAt: state.pollingFeedObservedAt, spendOnly: state.pollsAsSpendOnly),
               backoff.allows(.automatic, now: clock) {
                // The request after the refresh is rate-limited with a Retry-After that is not on the 60 s grid.
                try request(at: clock, retryAfter: requests.count == 2 ? 150 : nil)
            }
            let cadence = Polling.cadence(now: clock, feedObservedAt: state.pollingFeedObservedAt, spendOnly: state.pollsAsSpendOnly)
            let nextPoll = Polling.nextPoll(lastAttempt: lastAttempt, cadence: cadence, backoffUntil: backoff.nextCheck)
            clock = clock.addingTimeInterval(Polling.sleepInterval(now: clock, nextCheck: nextPoll))
        }
        // The first request at 0 s, the refresh at 100 s, the next 5 minutes after it, then the 429 whose footer says 700 s
        // (the Retry-After ends at 550 s, before the 5 minutes do) and the request that follows lands there.
        #expect(requests == [0, 100, 400, 700, 1000, 1300])
        #expect(retries == [700])
    }

    @Test func aSpendOnlySeatPollsEveryMinuteWhileABannerShows() {
        var state = Fixtures.state(.spendOnly)
        func cadence() -> TimeInterval {
            Polling.cadence(now: now, feedObservedAt: state.pollingFeedObservedAt, spendOnly: state.pollsAsSpendOnly)
        }
        #expect(cadence() == 300)
        // The banners say they retry every minute, and a refreshed sign-in is picked up within one.
        for problem in [FetchProblem.offline, .http(500), .tokenExpired] {
            state.problem = problem
            #expect(cadence() == 60, "\(problem)")
        }
        // A 429 shows no banner, so the 5 minutes come back and the backoff spaces the retries.
        state = state.applying(.failure(.rateLimited(retryAfter: nil)), at: now, locale: enUS)
        #expect(cadence() == 300)
        // An account with limits besides monthly spend keeps the minute.
        #expect(!Fixtures.state(.proWithSpend).pollsAsSpendOnly)
    }
}
