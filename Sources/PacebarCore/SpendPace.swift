import Foundation

public enum SpendStatus: Equatable, Sendable {
    case under, onPace, over
}

/// Dollars spent against an even daily share of the limit. The share accrues over the
/// row's clock: calendar days, or workdays once the user opts in.
public struct SpendPace: Equatable, Sendable {
    /// Spend within this share of the expected amount, or one day's share if that is more, reads as on pace.
    public static let bandShare = 0.15

    public var used: Double
    public var limit: Double
    public var currency: String
    public var totalDays: Double
    public var elapsedDays: Double
    public var clock: PaceClock
    public var timeZone: TimeZone
    public var now: Date
    public var resetsAt: Date

    public var daysLeft: Double { max(0, totalDays - elapsedDays) }
    public var elapsedFraction: Double { totalDays > 0 ? min(max(elapsedDays / totalDays, 0), 1) : 0 }
    public var dailyTarget: Double { limit / totalDays }
    public var expected: Double { dailyTarget * elapsedDays }
    /// Positive when spend is ahead of the even share.
    public var delta: Double { used - expected }
    public var band: Double { max(Self.bandShare * expected, dailyTarget) }

    public var status: SpendStatus {
        delta < -band ? .under : delta > band ? .over : .onPace
    }

    public var isOver: Bool { status == .over }

    /// What can still be spent today and stay on the even share. Nil when no time counts between now
    /// and the end of the day (a weekend or after hours on a work clock).
    public var allowanceToday: Double? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? resetsAt
        let todayEnd = min(midnight, resetsAt)
        let today = clock.days(from: now, to: todayEnd)
        guard today > 0 else { return nil }
        return dailyTarget * (elapsedDays + today) - used
    }

    /// When the even share catches up to what is already spent, if spending stops now.
    public var backToEvenAt: Date? {
        guard delta > 0, used < limit else { return nil }
        return clock.date(after: now, accruingDays: delta / dailyTarget, notAfter: resetsAt)
    }
}

extension UsageRow {
    /// Nil unless this is a dollar-paced spend row with usable amounts and a live window.
    public func spendPace(now: Date) -> SpendPace? {
        guard let spendPacing, let windowLength, let resetsAt, resetsAt > now,
              let used = spendUsed?.majorAmount, let limit = spendLimit?.majorAmount, limit > 0,
              let currency = spendUsed?.currency, spendLimit?.currency == nil || spendLimit?.currency == currency
        else { return nil }
        guard resetsAt.timeIntervalSince(now) <= windowLength + 60 else { return nil }
        let start = resetsAt.addingTimeInterval(-windowLength)
        var paceClock = clock
        // A schedule with no work in the window (every day off, say) would divide by zero.
        if paceClock.isWorkTime, paceClock.days(from: start, to: resetsAt) <= 0 { paceClock = .calendar }
        let total = paceClock.days(from: start, to: resetsAt)
        guard total > 0 else { return nil }
        let elapsed = min(paceClock.days(from: start, to: max(start, now)), total)
        return SpendPace(
            used: used, limit: limit, currency: currency, totalDays: total, elapsedDays: elapsed,
            clock: paceClock, timeZone: spendPacing.timeZone, now: now, resetsAt: resetsAt
        )
    }
}

/// The words for a dollar-paced row. Every function is pure in the pace, `now`, time zone, and locale.
public enum SpendText {
    private static func digits(_ pace: SpendPace) -> Int { pace.limit >= 100 ? 0 : 2 }

    /// Whole dollars on a limit of $100 or more, cents below that.
    public static func money(_ amount: Double, _ pace: SpendPace, locale: Locale) -> String {
        amount.formatted(.currency(code: pace.currency).precision(.fractionLength(digits(pace))).locale(locale))
    }

    /// "$630 of $1,000 · 6.4 workdays left"
    public static func moneyLine(_ pace: SpendPace, locale: Locale) -> String {
        "\(money(pace.used, pace, locale: locale)) of \(money(pace.limit, pace, locale: locale)) · \(daysLeft(pace))"
    }

    static func daysLeft(_ pace: SpendPace) -> String {
        if pace.clock.isWorkTime {
            let left = (pace.daysLeft * 10).rounded() / 10
            if left == 0 { return "no workdays left" }
            let number = left == left.rounded() ? String(Int(left)) : String(format: "%.1f", left)
            return "\(number) workday\(left == 1 ? "" : "s") left"
        }
        let seconds = pace.resetsAt.timeIntervalSince(pace.now)
        if seconds >= 86400 {
            let days = Int(seconds / 86400)
            return "\(days) day\(days == 1 ? "" : "s") left"
        }
        return "\(ResetText.duration(seconds)) left"
    }

    private static func isNothingLeft(_ allowance: Double, _ pace: SpendPace) -> Bool {
        let scale = pow(10, Double(digits(pace)))
        return (allowance * scale).rounded() <= 0
    }

    /// "$37 left today", or "Nothing left today" once the day's share is spent.
    private static func leftToday(_ pace: SpendPace, locale: Locale) -> String? {
        guard let allowance = pace.allowanceToday else { return nil }
        return isNothingLeft(allowance, pace) ? "Nothing left today" : "\(money(allowance, pace, locale: locale)) left today"
    }

    private static func gap(_ pace: SpendPace, locale: Locale) -> String {
        money(abs(pace.delta), pace, locale: locale)
    }

    /// When pausing gets spend back to even, for the places that say so. Nil when the gap rounds to zero, when the
    /// even share catches up only after the reset, and while money is left today: the time is a pause forecast,
    /// so it waits until today's share is spent or no time counts today.
    private static func backToEven(_ pace: SpendPace) -> Date? {
        guard !isNothingLeft(pace.delta, pace), let date = pace.backToEvenAt else { return nil }
        if let allowance = pace.allowanceToday, !isNothingLeft(allowance, pace) { return nil }
        return date
    }

    /// "Thu 2:26 PM", or "at 4:30 PM" on the same day.
    private static func backToEvenWhen(_ pace: SpendPace, now: Date, locale: Locale) -> String? {
        backToEven(pace).map { ResetText.when($0, now: now, timeZone: pace.timeZone, locale: locale, monthScale: false) }
    }

    /// "Even Tue 9:50 AM", "Even 4:30 PM", or "Even Dec 2" once the time is six or more days out.
    private static func evenLabel(_ date: Date, _ pace: SpendPace, locale: Locale) -> String {
        if date.timeIntervalSince(pace.now) >= 6 * 86400 {
            return "Even \(ResetText.day(date, timeZone: pace.timeZone, locale: locale))"
        }
        return "Even \(ResetText.clock(date, now: pace.now, timeZone: pace.timeZone, locale: locale))"
    }

    /// "$246 under", "On pace", or "$114 over".
    private static func paceText(_ pace: SpendPace, locale: Locale) -> String {
        switch pace.status {
        case .under: "\(gap(pace, locale: locale)) under"
        case .onPace: "On pace"
        case .over: "\(gap(pace, locale: locale)) over"
        }
    }

    /// The menu bar label of a lone spend row, with a level for each segment. The row's 80% and 95% level
    /// stays on the percent. Over pace adds a warning to the one segment that carries the pace, unless the
    /// percent is already hot, so a label never holds two pills. Stale numbers keep the text, and the over-pace
    /// warning and the time spend gets back to even wait for fresh ones.
    public static func label(
        _ style: SpendLabelStyle, row: UsageRow, _ pace: SpendPace, locale: Locale, isStale: Bool = false
    ) -> (segments: [String], levels: [Level]) {
        let paceLevel: Level = pace.isOver && !isStale ? .warning : .normal
        let text: String
        switch style {
        case .dollars:
            text = row.labelAmount ?? row.percentText
        case .pace:
            text = paceText(pace, locale: locale)
        case .signed:
            let size = abs(pace.delta)
            text = isNothingLeft(size, pace)
                ? money(0, pace, locale: locale)
                : (pace.delta > 0 ? "+" : "\u{2212}") + money(size, pace, locale: locale)
        case .leftToday:
            // A row that reads 100% says "Limit reached" in the popover, so the label keeps to dollars.
            if !isStale, !row.isBlocked, let even = backToEven(pace) {
                text = evenLabel(even, pace, locale: locale)
            } else {
                text = pace.allowanceToday.map { "\(money(max(0, $0), pace, locale: locale)) left" } ?? "Off hours"
            }
        case .percentAndPace:
            return ([row.percentText, paceText(pace, locale: locale)], [row.level, row.level >= .warning ? .normal : paceLevel])
        }
        return ([text], [max(row.level, paceLevel)])
    }

    /// The popover's pace block: one line that leads with what is left today. When spend is ahead of the even share
    /// and today's share is spent (or no time counts today), a second line says when pausing gets back to even,
    /// a forecast that stale numbers leave out.
    public static func paceLine(
        _ pace: SpendPace, now: Date, locale: Locale, isStale: Bool = false
    ) -> (primary: String, secondary: String?, isOver: Bool) {
        let when = isStale ? nil : backToEvenWhen(pace, now: now, locale: locale).map { "Back to even \($0) if you pause" }
        switch pace.status {
        case .over:
            return ("\(gap(pace, locale: locale)) over pace", when, true)
        case .onPace, .under:
            let state = pace.status == .onPace ? "on pace" : "\(gap(pace, locale: locale)) under pace"
            if let left = leftToday(pace, locale: locale) { return ("\(left) · \(state)", when, false) }
            return (state.prefix(1).uppercased() + state.dropFirst(), when, false)
        }
    }

    /// "Resets Nov 30 at 6:00 PM", the clock style inside a day, or the limit-reached variant.
    public static func resetLine(resetsAt: Date, now: Date, timeZone: TimeZone, locale: Locale, blocked: Bool) -> String {
        if resetsAt <= now {
            return ResetText.caption(resetsAt: resetsAt, now: now, timeZone: timeZone, locale: locale) ?? ""
        }
        let soon = resetsAt.timeIntervalSince(now) < 86400
        if blocked {
            return soon
                ? ResetText.blocked(resetsAt: resetsAt, now: now, timeZone: timeZone, locale: locale)
                : "Limit reached. Resets \(ResetText.monthDay(resetsAt, timeZone: timeZone, locale: locale))"
        }
        if soon { return ResetText.caption(resetsAt: resetsAt, now: now, timeZone: timeZone, locale: locale) ?? "" }
        return "Resets \(ResetText.monthDay(resetsAt, timeZone: timeZone, locale: locale))"
    }

    /// The tooltip and VoiceOver sentence: "Monthly spend: $630 of $1,000. On pace, $37 left today."
    /// Stale numbers leave out when spend gets back to even, which is a forecast.
    public static func sentence(title: String, _ pace: SpendPace, now: Date, locale: Locale, isStale: Bool = false) -> String {
        let amounts = "\(title): \(money(pace.used, pace, locale: locale)) of \(money(pace.limit, pace, locale: locale))."
        let left = leftToday(pace, locale: locale)?.lowercasedFirst
        let back = isStale ? nil : backToEvenWhen(pace, now: now, locale: locale).map { "back to even \($0) if you pause" }
        let state: String
        switch pace.status {
        case .over:
            state = "\(gap(pace, locale: locale)) over pace" + (back.map { ", \($0)." } ?? ".")
        case .onPace:
            state = (["On pace"] + [left, back].compactMap { $0 }).joined(separator: ", ") + "."
        case .under:
            state = "\(gap(pace, locale: locale)) under pace" + (left.map { ", \($0)." } ?? ".")
        }
        return "\(amounts) \(state)"
    }

    /// The notification's pace clause, without a closing period.
    public static func alertSentence(_ pace: SpendPace, now: Date, timeZone: TimeZone, locale: Locale) -> String {
        let left = leftToday(pace, locale: locale)?.lowercasedFirst
        switch pace.status {
        case .over:
            let gap = "\(gap(pace, locale: locale)) over pace"
            guard let back = backToEven(pace) else { return gap }
            return "\(gap). Pause until \(ResetText.clock(back, now: now, timeZone: timeZone, locale: locale)) to get back to even"
        case .onPace:
            return left.map { "On pace, \($0)" } ?? "On pace"
        case .under:
            return "\(gap(pace, locale: locale)) under pace" + (left.map { ", \($0)" } ?? "")
        }
    }
}

extension String {
    fileprivate var lowercasedFirst: String {
        prefix(1).lowercased() + dropFirst()
    }
}
