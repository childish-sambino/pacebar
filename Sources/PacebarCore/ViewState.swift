import Foundation

public enum Polling {
    public static let interval: TimeInterval = 60
    public static let staleAfter: TimeInterval = 180
    /// How often the usage service is polled on an account whose only limit is monthly spend. Nothing else supplies
    /// its numbers and a month's spend moves slowly, so fewer requests run into the service's rate limit.
    public static let spendOnlyInterval: TimeInterval = 300
    /// How long a spend-only account's numbers stay fresh: three of its polls, so two misses in a row don't dim the label.
    public static let spendOnlyStaleAfter: TimeInterval = 900
    /// Pause after a wake from sleep before polling, so the network can come back.
    public static let wakeDelay: TimeInterval = 5
    /// One quick retry after a network failure, before waiting out the full interval.
    public static let networkRetry: TimeInterval = 10
    /// How often the usage service is polled while Claude Code's status line supplies the session and weekly numbers.
    public static let feedInterval: TimeInterval = 600
    /// How often the app looks at the status line feed's file.
    public static let feedCheckInterval: TimeInterval = 5

    /// When the poll loop next asks for usage: one cadence after the last attempt, or when the backoff ends if that
    /// is later. Nil before the first attempt, which goes out at once. The loop sleeps toward this time and the log
    /// and the footer report it, so each is when the request actually goes out, whichever trigger made the last attempt.
    public static func nextPoll(lastAttempt: Date?, cadence: TimeInterval, backoffUntil: Date?) -> Date? {
        guard let lastAttempt else { return nil }
        let due = lastAttempt.addingTimeInterval(cadence)
        return max(due, backoffUntil ?? due)
    }

    /// How long the poll loop sleeps before it asks again. The loop wakes at least every
    /// `interval` and re-reads the next poll time, so a backoff cleared in the meantime
    /// (say by an explicit refresh) or an attempt made outside the loop is noticed within a minute.
    /// When the next poll falls inside this tick, the loop lands on it.
    public static func sleepInterval(now: Date, nextCheck: Date?) -> TimeInterval {
        guard let wait = nextCheck?.timeIntervalSince(now), wait > 0, wait < interval else { return interval }
        return max(1, wait)
    }

    /// A reading from the status line is fresh for as long as numbers fetched at that moment would be.
    public static func feedIsFresh(observedAt: Date?, now: Date) -> Bool {
        observedAt.map { now.timeIntervalSince($0) <= staleAfter } ?? false
    }

    /// The spacing between usage requests: slow while a fresh reading covers the rows, every 5 minutes on a
    /// spend-only account, otherwise the usual minute.
    public static func cadence(now: Date, feedObservedAt: Date?, spendOnly: Bool = false) -> TimeInterval {
        if feedIsFresh(observedAt: feedObservedAt, now: now) { return feedInterval }
        return spendOnly ? spendOnlyInterval : interval
    }

    /// Whether the poll loop's tick should ask for usage. The loop wakes every tick, so a cadence change takes
    /// effect within a minute, and the second of slack keeps a tick that lands just early from waiting a whole one.
    public static func isDue(now: Date, lastAttempt: Date?, feedObservedAt: Date?, spendOnly: Bool = false) -> Bool {
        guard let lastAttempt else { return true }
        return now.timeIntervalSince(lastAttempt) >= cadence(now: now, feedObservedAt: feedObservedAt, spendOnly: spendOnly) - 1
    }
}

public enum FetchProblem: Error, Equatable, Sendable {
    case signedOut, tokenExpired, keychain(Int32), offline, network(String), http(Int), rateLimited(retryAfter: TimeInterval?), unreadable

    /// Failures of the connection itself, which get one quick retry before a banner shows.
    public var isNetwork: Bool {
        switch self {
        case .offline, .network: true
        default: false
        }
    }

    /// Problems that a fresh status line feed makes moot: the feed still supplies numbers, and these clear
    /// on their own. Sign-in and Keychain problems stay visible, because they never do.
    public var hidesWhileFeedIsFresh: Bool {
        switch self {
        case .rateLimited: true
        default: isNetwork
        }
    }

    public var message: String {
        switch self {
        case .signedOut: "No Claude Code sign-in on this Mac. Run claude and log in."
        case .tokenExpired: "Claude Code's sign-in has expired. Open Claude Code to refresh it."
        case .keychain(let code): "Couldn't read Claude Code's sign-in from Keychain (security exit \(code)). If you denied a Keychain prompt, allow it and press Refresh. Otherwise open Claude Code to sign in again, then press Refresh."
        case .offline: "This Mac is offline. Retrying every minute."
        case .network: "Can't reach Anthropic. Retrying every minute."
        case .http(let code): "Anthropic's usage service returned an error (HTTP \(code)). Retrying every minute."
        // Shown in the footer, not as a banner.
        case .rateLimited: "The usage service is rate-limiting requests."
        case .unreadable: "The usage response couldn't be read. Retrying every minute."
        }
    }
}

public enum FetchResult: Sendable {
    case success(UsageResponse)
    case failure(FetchProblem)

    public static func from(status: Int, data: Data, retryAfter: String? = nil, now: Date = Date()) -> FetchResult {
        switch status {
        case 200:
            if let response = try? UsageResponse.decode(data) { return .success(response) }
            return .failure(.unreadable)
        case 401: return .failure(.tokenExpired)
        case 429: return .failure(.rateLimited(retryAfter: RetryAfter.parse(retryAfter, now: now)))
        default: return .failure(.http(status))
        }
    }
}

public enum Credentials {
    private struct Stored: Decodable {
        var claudeAiOauth: OAuth?

        struct OAuth: Decodable {
            var accessToken: String?
            var expiresAt: Double?

            enum CodingKeys: String, CodingKey { case accessToken, expiresAt }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                accessToken = c.lenient(String.self, .accessToken)
                expiresAt = c.lenient(Double.self, .expiresAt)
            }
        }

        enum CodingKeys: String, CodingKey { case claudeAiOauth }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            claudeAiOauth = c.lenient(OAuth.self, .claudeAiOauth)
        }
    }

    /// Pulls the access token out of Claude Code's Keychain JSON. `expiresAt` is
    /// epoch milliseconds. The token is only ever returned, never described or logged.
    public static func token(from keychainJSON: Data, now: Date) -> Result<String, FetchProblem> {
        guard let oauth = (try? JSONDecoder().decode(Stored.self, from: keychainJSON))?.claudeAiOauth,
              let token = oauth.accessToken, !token.isEmpty
        else { return .failure(.signedOut) }
        if let expiresAt = oauth.expiresAt, Date(timeIntervalSince1970: expiresAt / 1000) <= now {
            return .failure(.tokenExpired)
        }
        return .success(token)
    }
}

public enum Freshness: Equatable, Sendable {
    case loading, fresh, stale, failed
}

public struct LabelModel: Equatable, Sendable {
    public var segments: [String]
    /// The level of each segment, so the tint can sit behind only the hot number.
    public var levels: [Level]
    /// The highest level in `levels`.
    public var level: Level
    public var dimmed: Bool
    public var accessibilityText: String
    /// The tooltip over the menu bar item.
    public var help: String
    /// An SF Symbol drawn in place of the text while the first poll is loading.
    public var symbolName: String?

    public init(
        segments: [String], levels: [Level]? = nil, level: Level, dimmed: Bool, accessibilityText: String,
        help: String = "5-hour · weekly", symbolName: String? = nil
    ) {
        self.segments = segments
        self.levels = levels ?? segments.map { _ in .normal }
        self.level = level
        self.dimmed = dimmed
        self.accessibilityText = accessibilityText
        self.help = help
        self.symbolName = symbolName
    }
}

public struct UsageViewState: Equatable, Sendable {
    public var rows: [UsageRow]
    public var fetchedAt: Date?
    public var problem: FetchProblem?
    public var isFetching: Bool
    /// When automatic polling resumes after a 429. Not an error, so it has no banner.
    public var nextCheck: Date?
    public var pacing: PacingSettings = .default
    /// Days off read from the days-off file. They count toward pacing but never join `pacing.schedule`, which is what gets saved.
    public var fileDaysOff: [DayOffRange] = []
    public var paceTimeZone: TimeZone = .current
    /// The last good response, kept so a settings change can rebuild the rows.
    public var response: UsageResponse?
    /// The newest reading Claude Code's status line saved, laid over `response` where it is newer.
    public var feed: StatusLineReading?
    public var locale: Locale = .current

    public init(rows: [UsageRow] = [], fetchedAt: Date? = nil, problem: FetchProblem? = nil, isFetching: Bool = false, nextCheck: Date? = nil) {
        self.rows = rows
        self.fetchedAt = fetchedAt
        self.problem = problem
        self.isFetching = isFetching
        self.nextCheck = nextCheck
    }

    public static let initial = UsageViewState()

    public func applying(_ result: FetchResult, at now: Date, locale: Locale = .current, nextCheck: Date? = nil) -> UsageViewState {
        var next = self
        next.isFetching = false
        next.nextCheck = nextCheck
        switch result {
        case .success(let response):
            next.response = response
            next.locale = locale
            next.fetchedAt = now
            next.rows = next.builtRows(fallback: now)
            next.problem = nil
        case .failure(.rateLimited):
            // The service answered, so there's nothing to fix; the footer says when polling resumes.
            next.problem = nil
        case .failure(let problem):
            next.problem = problem
        }
        return next
    }

    /// The same state under other pacing settings. Rows are rebuilt from the last response, so turning an option off restores them exactly.
    /// `fileDaysOff` replaces the days off from the file when given, and otherwise the current ones stay.
    public func repaced(_ pacing: PacingSettings, timeZone: TimeZone, fileDaysOff: [DayOffRange]? = nil) -> UsageViewState {
        var next = self
        next.pacing = pacing
        next.paceTimeZone = timeZone
        if let fileDaysOff { next.fileDaysOff = fileDaysOff }
        if response != nil || feed != nil { next.rows = next.builtRows(fallback: Date()) }
        return next
    }

    /// The rows for the last response with the feed laid over it, paced by the current settings.
    private func builtRows(fallback: Date) -> [UsageRow] {
        guard let merged = StatusLineMerge.merged(api: response, apiAt: fetchedAt, reading: feed) else { return [] }
        return pacing.apply(
            to: UsageRows.make(from: merged, locale: locale), timeZone: paceTimeZone, locale: locale, fetchedAt: dataAt ?? fallback,
            fileDaysOff: fileDaysOff
        )
    }

    /// The same state with a newer reading from the status line. An older or identical one changes nothing.
    public func applyingFeed(_ reading: StatusLineReading) -> UsageViewState {
        if reading == feed { return self }
        if let feed, reading.observedAt < feed.observedAt { return self }
        var next = self
        next.feed = reading
        next.rows = next.builtRows(fallback: Date())
        return next
    }

    /// The feed, when it has numbers for rows the response has (or the response is missing). A feed that covers
    /// nothing, such as a 5-hour window on an account whose only limit is monthly spend, says nothing about
    /// how current the rows are.
    public var coveringFeed: StatusLineReading? {
        StatusLineMerge.covers(api: response, reading: feed) ? feed : nil
    }

    /// When the numbers on screen were last current: the later of the last poll and the covering feed's reading.
    public var dataAt: Date? {
        [fetchedAt, coveringFeed?.observedAt].compactMap { $0 }.max()
    }

    /// The reading time that slows the usage polling, or nil for the usual cadence. A problem the fresh feed doesn't
    /// hide (sign-in, Keychain, HTTP errors) stays on screen and says it is retrying every minute, so it keeps the minute cadence.
    public var pollingFeedObservedAt: Date? {
        if let problem, !problem.hidesWhileFeedIsFresh { return nil }
        return coveringFeed?.observedAt
    }

    /// Whether the usage service is polled at the spend-only pace. A problem on screen keeps the minute cadence, as in
    /// `pollingFeedObservedAt`: most banners say they retry every minute, and a refreshed sign-in is picked up within one.
    /// A 429 records no problem, so the slow pace holds through a backoff.
    public var pollsAsSpendOnly: Bool { isSpendOnly && problem == nil }

    /// When the footer says polling resumes after a 429: the backoff's next check, or on a spend-only account the next
    /// 5-minute poll when that comes later, since its cadence outlasts the backoff's first two steps. A 429 clears any
    /// problem, so the spend-only cadence is the one that follows it. The poll loop lands on this time, so it is when
    /// the request goes out.
    public func retryAt(lastAttempt: Date, backoffUntil: Date) -> Date {
        guard isSpendOnly else { return backoffUntil }
        return Polling.nextPoll(lastAttempt: lastAttempt, cadence: Polling.spendOnlyInterval, backoffUntil: backoffUntil) ?? backoffUntil
    }

    /// Whether a covering reading is fresh. The usage service is then polled slowly, and its transient failures
    /// don't matter.
    public func feedIsLive(now: Date) -> Bool {
        Polling.feedIsFresh(observedAt: coveringFeed?.observedAt, now: now)
    }

    /// The problem to show as a banner. A fresh feed hides the ones that clear on their own.
    public func visibleProblem(now: Date) -> FetchProblem? {
        guard let problem else { return nil }
        return feedIsLive(now: now) && problem.hidesWhileFeedIsFresh ? nil : problem
    }

    /// An account whose only limit is a monthly spend cap.
    public var isSpendOnly: Bool { !rows.isEmpty && rows.allSatisfy(\.isSpend) }
    public var hasSpendRow: Bool { rows.contains(where: \.isSpend) }
    public var hasWeeklyRow: Bool { rows.contains { $0.windowLength == Window.week } }

    /// How old the numbers can get before they are stale: 15 minutes on a spend-only account, which is polled every 5,
    /// and 3 on every other.
    public var staleAfter: TimeInterval { isSpendOnly ? Polling.spendOnlyStaleAfter : Polling.staleAfter }

    /// Stale means the numbers are older than `staleAfter`. A recorded
    /// problem alone doesn't make them stale: one failed poll shouldn't gray out a warning.
    public func freshness(now: Date) -> Freshness {
        if rows.isEmpty && dataAt == nil { return problem == nil ? .loading : .failed }
        if let dataAt, now.timeIntervalSince(dataAt) > staleAfter { return .stale }
        return .fresh
    }

    /// The week the label shows: the all-models week or any model-scoped week, whichever reads
    /// highest, with a tie going to the all-models week. A week past its reset only counts
    /// when no other week does, so a stale number never outranks a live one.
    private func hottestWeek(now: Date) -> UsageRow? {
        let weeks = rows.filter { $0.role == .weekly || $0.isScopedWeek }
        let live = weeks.filter { !$0.hasReset(now: now) }
        let best = live.max { a, b in
            a.roundedPercent != b.roundedPercent ? a.roundedPercent < b.roundedPercent : a.role != .weekly && b.role == .weekly
        }
        return best ?? weeks.first { $0.role == .weekly } ?? weeks.first
    }

    public func label(now: Date) -> LabelModel {
        let freshness = freshness(now: now)
        let session = rows.first { $0.role == .session }
        let weekly = hottestWeek(now: now)
        var labelRows = [session, weekly].compactMap { $0 }
        if labelRows.isEmpty, let first = rows.first { labelRows = [first] }

        var segments: [String]
        var levels: [Level]
        if rows.isEmpty && dataAt == nil {
            segments = freshness == .loading ? ["…"] : ["–"]
            levels = [.normal]
        } else if labelRows.isEmpty {
            segments = ["–"]
            levels = [.normal]
        } else {
            // A lone spend row reads as dollars: the percent alone says nothing about the amount.
            segments = labelRows.map { row in
                if row.hasReset(now: now) { return "–" }
                return labelRows.count == 1 ? (row.labelAmount ?? row.percentText) : row.percentText
            }
            // A row past its reset no longer counts. The level comes from the last known rows
            // even when they're stale, so a missed poll never hides a warning.
            levels = labelRows.map { $0.hasReset(now: now) ? .normal : $0.level }
            // A lone spend row with a pace takes its text from the chosen style, on stale numbers too, where the label
            // is dimmed. Over pace warns in every style, but only on fresh numbers, as in the popover.
            if labelRows.count == 1, let row = labelRows.first,
               row.isSpend, !row.hasReset(now: now), let spend = row.spendPace(now: now) {
                (segments, levels) = SpendText.label(pacing.spendLabel, row: row, spend, locale: locale, isStale: freshness == .stale)
            }
        }

        let spoken: String
        switch freshness {
        case .loading: spoken = rateLimitedNoDataText(now: now) != nil ? "rate-limited, no data yet" : "loading"
        case .failed: spoken = "unavailable"
        default:
            let parts = labelRows.map { $0.hasReset(now: now) ? "\($0.title) waiting for new numbers" : "\($0.title) \($0.roundedPercent) percent" }
            spoken = (parts.isEmpty ? ["no limits reported"] : parts).joined(separator: ", ") + (freshness == .stale ? ", out of date" : "")
        }
        var help = "5-hour · weekly"
        var accessibilityText = "Claude usage: \(spoken)"
        if let only = labelRows.first, labelRows.count == 1, only.isSpend {
            help = "Monthly spend"
            if !only.hasReset(now: now), let spend = only.spendPace(now: now) {
                // Stale numbers keep the sentence, without the forecast, and say they are out of date.
                let stale = freshness == .stale
                let sentence = SpendText.sentence(title: only.title, spend, now: now, locale: locale, isStale: stale) + (stale ? " Out of date." : "")
                help = sentence
                accessibilityText = "Claude usage: \(sentence)"
            }
        }
        return LabelModel(
            segments: segments, levels: levels, level: levels.max() ?? .normal, dimmed: freshness != .fresh,
            accessibilityText: accessibilityText, help: help,
            symbolName: freshness == .loading ? "gauge.with.dots.needle.33percent" : nil
        )
    }

    /// The popover body when the very first poll was rate-limited: no data yet, and a retry pending.
    public func rateLimitedNoDataText(now: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String? {
        guard rows.isEmpty, dataAt == nil, problem == nil, !isFetching, let nextCheck, nextCheck > now else { return nil }
        return "Rate-limited. Retrying at \(ResetText.clock(nextCheck, now: now, timeZone: timeZone, locale: locale))."
    }

    public func updatedText(now: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        // With no data yet the body already says "Loading usage…".
        if isFetching { return dataAt == nil && rows.isEmpty ? "" : "Checking…" }
        // A 429 on the slow poll means nothing while the feed keeps the numbers current.
        let live = feedIsLive(now: now)
        let next = live ? nil : nextCheck.flatMap { $0 > now ? ResetText.clock($0, now: now, timeZone: timeZone, locale: locale) : nil }
        // With no data the popover body already says when the retry is.
        guard let dataAt else { return next != nil ? "" : "Not updated yet" }
        if freshness(now: now) == .stale {
            let asOf = "As of \(ResetText.clock(dataAt, now: now, timeZone: timeZone, locale: locale))"
            return next.map { "\(asOf) · retry \($0)" } ?? asOf
        }
        if let next { return "Rate-limited · retry \(next)" }
        let age = now.timeIntervalSince(dataAt)
        let ago = age < 60 ? "just now" : "\(Int(age / 60)) min ago"
        // The footer says where the numbers came from when Claude Code's reply is the newest of them.
        if let feed = coveringFeed, feed.observedAt >= (fetchedAt ?? .distantPast) { return "From Claude Code \(ago)" }
        return "Updated \(ago)"
    }

    /// Whether the numbers are rate-limited or stale on an account with 5-hour or weekly rows, which is when
    /// Claude Code's status line would help.
    public func suggestsStatusLine(now: Date) -> Bool {
        guard !feedIsLive(now: now) else { return false }
        guard rows.contains(where: { $0.role == .session || $0.role == .weekly }) else { return false }
        return freshness(now: now) == .stale || nextCheck.map { $0 > now } == true
    }
}

public enum ResetText {
    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private static func style(_ timeZone: TimeZone, _ locale: Locale) -> Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar(timeZone), timeZone: timeZone)
    }

    private static func time(_ date: Date, _ timeZone: TimeZone, _ locale: Locale) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar(timeZone), timeZone: timeZone))
    }

    /// A clock reading: the time alone on the same day, a weekday and time within
    /// six days, otherwise a date and time.
    public static func clock(_ date: Date, now: Date, timeZone: TimeZone, locale: Locale) -> String {
        let t = time(date, timeZone, locale)
        if calendar(timeZone).isDate(date, inSameDayAs: now) { return t }
        if abs(date.timeIntervalSince(now)) < 6 * 86400 {
            return "\(date.formatted(style(timeZone, locale).weekday(.abbreviated))) \(t)"
        }
        return "\(date.formatted(style(timeZone, locale).month(.abbreviated).day())) \(t)"
    }

    /// The reset moment as it follows the word "Resets": "at 1:50 PM", "Wed 5:00 AM", or
    /// "Dec 1" for a month-scale reset (with a time only when it isn't local midnight).
    public static func when(_ date: Date, now: Date, timeZone: TimeZone, locale: Locale, monthScale: Bool) -> String {
        let calendar = calendar(timeZone)
        if monthScale {
            let day = date.formatted(style(timeZone, locale).month(.abbreviated).day())
            return calendar.startOfDay(for: date) == date ? day : "\(day), \(time(date, timeZone, locale))"
        }
        let text = clock(date, now: now, timeZone: timeZone, locale: locale)
        return calendar.isDate(date, inSameDayAs: now) ? "at \(text)" : text
    }

    /// "Dec 2", the date alone.
    public static func day(_ date: Date, timeZone: TimeZone, locale: Locale) -> String {
        date.formatted(style(timeZone, locale).month(.abbreviated).day())
    }

    /// A month-scale reset with its time: "Nov 30 at 6:00 PM", or "Dec 1" at local midnight.
    public static func monthDay(_ date: Date, timeZone: TimeZone, locale: Locale) -> String {
        let day = date.formatted(style(timeZone, locale).month(.abbreviated).day())
        return calendar(timeZone).startOfDay(for: date) == date ? day : "\(day) at \(time(date, timeZone, locale))"
    }

    public static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 3600 { return "\(max(1, Int((seconds / 60).rounded(.up)))) min" }
        if seconds < 86400 {
            let minutes = Int(seconds / 60)
            let (h, m) = (minutes / 60, minutes % 60)
            return m == 0 ? "\(h) h" : "\(h) h \(m) min"
        }
        let hours = Int(seconds / 3600)
        let (d, h) = (hours / 24, hours % 24)
        return h == 0 ? "\(d) d" : "\(d) d \(h) h"
    }

    /// "Resets at 1:50 PM, in 4 h 48 min". Month-scale resets read "Resets Dec 1".
    public static func caption(resetsAt: Date?, now: Date, timeZone: TimeZone, locale: Locale, monthScale: Bool = false) -> String? {
        guard let resetsAt else { return nil }
        if resetsAt <= now {
            return "Reset at \(time(resetsAt, timeZone, locale)). Waiting for new numbers."
        }
        let when = when(resetsAt, now: now, timeZone: timeZone, locale: locale, monthScale: monthScale)
        if monthScale { return "Resets \(when)" }
        return "Resets \(when), in \(duration(resetsAt.timeIntervalSince(now)))"
    }

    /// The line that replaces the reset line when a row is at 100%.
    public static func blocked(resetsAt: Date?, now: Date, timeZone: TimeZone, locale: Locale, monthScale: Bool = false) -> String {
        guard let resetsAt, resetsAt > now else { return "Limit reached." }
        return "Limit reached. Resets \(when(resetsAt, now: now, timeZone: timeZone, locale: locale, monthScale: monthScale))"
    }
}
