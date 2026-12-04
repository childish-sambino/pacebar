import Foundation

/// Where a row's usage sits against the clock: how much of its window has passed,
/// and where a straight-line extrapolation of the burn so far lands.
public struct PaceInfo: Equatable, Sendable {
    /// Share of the window that has elapsed, 0...1. The pace notch sits here.
    public var elapsedFraction: Double
    /// Percent at reset if the burn so far continues. Nil while too little of the window has passed.
    public var projectedPercent: Double?
    /// When a straight-line burn reaches 100%, if that happens before the reset.
    public var limitHitAt: Date?
    /// The fill is past the notch by a margin, or the projection reaches the limit.
    public var isAhead: Bool
}

public enum Pace {
    /// Under this share of the window (30 minutes of a session), a burst at the start
    /// would project a limit hit that the rest of the window won't bear out.
    public static let minElapsedFraction = 0.10
    public static let aheadMargin = 0.05
    public static let aheadMinPercent = 50.0
}

extension UsageRow {
    public func pace(now: Date) -> PaceInfo? {
        guard let windowLength, let resetsAt, resetsAt > now else { return nil }
        let timeToReset = resetsAt.timeIntervalSince(now)
        // More time left than the window holds means the clock or the window length is off.
        guard timeToReset <= windowLength + 60 else { return nil }
        let start = resetsAt.addingTimeInterval(-windowLength)

        let fraction: Double
        var projected: Double?
        var hitAt: Date?
        if case .work(let work) = clock, case let total = work.days(from: start, to: resetsAt), total > 0 {
            let elapsed = work.days(from: start, to: max(start, now))
            fraction = elapsed / total
            if fraction >= Pace.minElapsedFraction {
                let rate = percent / elapsed
                let atReset = percent + rate * (total - elapsed)
                projected = atReset
                if percent < 100, rate > 0, atReset >= 100 {
                    hitAt = work.date(after: now, accruingDays: (100 - percent) / rate, notAfter: resetsAt)
                }
            }
        } else {
            let elapsed = max(0, windowLength - timeToReset)
            fraction = elapsed / windowLength
            if fraction >= Pace.minElapsedFraction {
                let rate = percent / elapsed
                let atReset = percent + rate * timeToReset
                projected = atReset
                if percent < 100, rate > 0, atReset >= 100 {
                    hitAt = now.addingTimeInterval((100 - percent) / rate)
                }
            }
        }
        let pastNotch = percent >= Pace.aheadMinPercent && percent / 100 > fraction + Pace.aheadMargin
        var ahead = fraction >= Pace.minElapsedFraction && (hitAt != nil || pastNotch)
        // A dollar-paced row is ahead exactly when spend is past the band.
        if let spend = spendPace(now: now) { ahead = spend.isOver }
        return PaceInfo(elapsedFraction: fraction, projectedPercent: projected, limitHitAt: hitAt, isAhead: ahead)
    }

    public var isBlocked: Bool { roundedPercent >= 100 }

    /// The level the popover draws: the thresholds' level, raised to warning
    /// while the row is ahead of pace. A row past its reset shows no level.
    public func displayLevel(now: Date) -> Level {
        if hasReset(now: now) { return .normal }
        if level >= .warning { return level }
        return pace(now: now)?.isAhead == true ? .warning : level
    }

    /// The projection line under a row, or nil when it isn't worth showing.
    public func projection(now: Date, timeZone: TimeZone, locale: Locale) -> (text: String, isAhead: Bool)? {
        guard !isBlocked, !hasReset(now: now), spendPace(now: now) == nil, let pace = pace(now: now) else { return nil }
        if let hitAt = pace.limitHitAt {
            // "at 9:57 AM" on the same day, "Mon 10:15 AM" on another.
            let when = ResetText.when(hitAt, now: now, timeZone: timeZone, locale: locale, monthScale: false)
            return ("On pace to hit the limit \(when)", true)
        }
        if displayLevel(now: now) == .warning, let projected = pace.projectedPercent {
            return ("On pace for \(Int(projected.rounded()))% by reset", false)
        }
        return nil
    }

    public func accessibilityLabel(now: Date, timeZone: TimeZone, locale: Locale, isStale: Bool) -> String {
        // A dollar-paced row speaks its pace on stale numbers too, without the forecast. A blocked row has nothing left to pace.
        if !isBlocked, let spend = spendPace(now: now) {
            let reset = SpendText.resetLine(resetsAt: spend.resetsAt, now: now, timeZone: timeZone, locale: locale, blocked: false)
            let sentence = SpendText.sentence(title: title, spend, now: now, locale: locale, isStale: isStale)
            return "\(sentence) \(reset).\(isStale ? " Out of date." : "")"
        }
        var parts = [title, "\(roundedPercent) percent"]
        if isBlocked { parts.append("limit reached") }
        if !isStale, displayLevel(now: now) >= .warning, !isBlocked { parts.append(pace(now: now)?.isAhead == true ? "ahead of pace" : "high") }
        if let resetsAt {
            let when = ResetText.when(resetsAt, now: now, timeZone: timeZone, locale: locale, monthScale: isMonthScale)
            parts.append(resetsAt <= now ? "reset, waiting for new numbers" : "resets \(when)")
        }
        if isStale { parts.append("out of date") }
        return parts.joined(separator: ", ")
    }
}

extension UsageRow {
    /// Spend and other month-long windows read as a date, not a weekday and time.
    public var isMonthScale: Bool { isSpend || (windowLength ?? 0) >= 28 * 86400 }
}
