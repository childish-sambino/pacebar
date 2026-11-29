import Foundation

public enum RetryAfter {
    /// Parses a `Retry-After` header: delta-seconds, or an HTTP-date (relative to `now`).
    /// A date in the past gives 0. Anything else is nil.
    public static func parse(_ value: String?, now: Date) -> TimeInterval? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        // "inf" and "nan" parse as Doubles, so a bare `Double(value)` would let them through.
        if let seconds = Double(value) { return seconds.isFinite && seconds >= 0 ? seconds : nil }
        // IMF-fixdate, then the two obsolete HTTP-date forms.
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz", "EEE MMM d HH:mm:ss yyyy"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "GMT")
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return max(0, date.timeIntervalSince(now)) }
        }
        return nil
    }
}

/// How long automatic polling stays quiet after the usage endpoint answers 429: the
/// later of its `Retry-After` (at most an hour) and an exponential backoff (2 minutes,
/// doubling per consecutive 429, capped at 15).
///
/// A success doesn't clear the backoff, because an endpoint that allows one request every
/// two minutes would answer the next 60-second poll with another 429. Instead the count
/// holds, and every check keeps waiting one backoff step. The count drops by one only
/// after 5 successes in a row at that level (30 for the last level, about an hour at its
/// 2-minute step, since letting go of it brings the 60-second cadence back). A 429 raises
/// the count and restarts the streak.
public struct RateLimitBackoff: Equatable, Sendable {
    public static let base: TimeInterval = 120
    public static let cap: TimeInterval = 900
    public static let maxRetryAfter: TimeInterval = 3600
    public static let successesToStepDown = 5
    public static let successesToLeaveLastLevel = 30

    public private(set) var consecutive = 0
    /// Successes in a row since the last 429 or step down.
    public private(set) var successStreak = 0
    /// Automatic fetches wait until this time.
    public private(set) var nextCheck: Date?
    /// The last answer was a 429, as opposed to a success while the backoff is still held.
    public private(set) var isLimited = false

    public init() {}

    private var step: TimeInterval {
        min(Self.cap, Self.base * pow(2, Double(max(consecutive, 1) - 1)))
    }

    public mutating func recordRateLimit(retryAfter: TimeInterval?, now: Date) {
        consecutive += 1
        successStreak = 0
        isLimited = true
        // A hint that is infinite, NaN, or negative is ignored, and a huge one is capped.
        let hint = retryAfter.flatMap { $0.isFinite && $0 >= 0 ? min($0, Self.maxRetryAfter) : nil } ?? 0
        nextCheck = now.addingTimeInterval(max(step, hint))
    }

    /// Any success counts toward the streak, including one from an explicit refresh.
    public mutating func recordSuccess(now: Date) {
        isLimited = false
        guard consecutive > 0 else {
            nextCheck = nil
            return
        }
        successStreak += 1
        if successStreak >= (consecutive > 1 ? Self.successesToStepDown : Self.successesToLeaveLastLevel) {
            consecutive -= 1
            successStreak = 0
        }
        nextCheck = consecutive > 0 ? now.addingTimeInterval(step) : nil
    }

    public func isBackingOff(now: Date) -> Bool {
        nextCheck.map { now < $0 } ?? false
    }

    /// Automatic triggers (the poll loop, a wake, the network retry, the popover opening)
    /// wait out a backoff. An explicit refresh always goes through.
    public func allows(_ trigger: ReadTrigger, now: Date) -> Bool {
        trigger == .explicit || !isBackingOff(now: now)
    }
}
