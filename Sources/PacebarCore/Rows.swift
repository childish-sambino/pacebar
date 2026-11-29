import Foundation

public enum Thresholds {
    public static let warning = 80.0
    public static let critical = 95.0
    public static let alerts = [80, 95]
}

public enum Level: Int, Comparable, Sendable {
    case normal, warning, critical

    public static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Our thresholds set the base level, applied to the same rounded percent the
    /// label shows, so 79.5 reads "80%" with the warning tint. Any server severity
    /// other than "normal" raises it to at least warning, so a server signal is never hidden.
    public static func of(percent: Double, severity: String?) -> Level {
        let shown = percent.rounded()
        let base: Level = shown >= Thresholds.critical ? .critical : shown >= Thresholds.warning ? .warning : .normal
        if let severity, severity.lowercased() != "normal" { return max(base, .warning) }
        return base
    }
}

public enum RowRole: Sendable {
    case session, weekly, other
}

public struct UsageRow: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var role: RowRole
    public var percent: Double
    public var resetsAt: Date?
    public var level: Level
    public var detail: String?
    /// Length of the usage window ending at `resetsAt`, when known. Pace needs it.
    public var windowLength: TimeInterval?
    public var isSpend: Bool
    /// Whole dollars used, like "$271", for the menu bar label of a spend-only account.
    public var labelAmount: String?

    public init(
        id: String, title: String, role: RowRole, percent: Double, resetsAt: Date? = nil, level: Level? = nil,
        detail: String? = nil, windowLength: TimeInterval? = nil, isSpend: Bool = false, labelAmount: String? = nil
    ) {
        self.id = id
        self.title = title
        self.role = role
        self.percent = percent
        self.resetsAt = resetsAt
        self.level = level ?? Level.of(percent: percent, severity: nil)
        self.detail = detail
        self.windowLength = windowLength
        self.isSpend = isSpend
        self.labelAmount = labelAmount
    }

    public func hasReset(now: Date) -> Bool {
        resetsAt.map { $0 <= now } ?? false
    }

    public var roundedPercent: Int { Int(percent.rounded()) }

    public var percentText: String { "\(roundedPercent)%" }
}

/// Usage window lengths. The monthly spend window is the calendar month (UTC)
/// that holds the day before its reset.
enum Window {
    static let session: TimeInterval = 5 * 3600
    static let week: TimeInterval = 7 * 86400

    static func month(endingAt resetsAt: Date?) -> TimeInterval? {
        guard let resetsAt else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let previousDay = calendar.date(byAdding: .day, value: -1, to: resetsAt),
              let days = calendar.range(of: .day, in: .month, for: previousDay)?.count
        else { return nil }
        return TimeInterval(days) * 86400
    }
}

public enum UsageRows {
    public static func make(from response: UsageResponse, locale: Locale = .current) -> [UsageRow] {
        let fromLimits = rowsFromLimits(response, locale: locale)
        return fromLimits.isEmpty ? rowsFromWindows(response, locale: locale) : fromLimits
    }

    private static let knownTitles = [
        "session": "5-hour session",
        "weekly_all": "Weekly",
        "spend": "Monthly spend",
        "weekly_opus": "Weekly Opus",
        "weekly_sonnet": "Weekly Sonnet",
    ]

    private static func rowsFromLimits(_ r: UsageResponse, locale: Locale) -> [UsageRow] {
        // Keep the entry's index so a row with no kind still gets a stable id.
        let entries = (r.limits ?? []).enumerated().filter { $0.element.percent != nil }
        let base = entries.map { _, limit -> (title: String, generic: Bool) in
            if let kind = limit.kind, let known = knownTitles[kind] { return (known, false) }
            return (humanize(limit.group ?? limit.kind ?? "Limit"), true)
        }
        // Two rows in one group would read the same when either one has a generic title.
        var titles = base.map(\.title)
        for i in entries.indices {
            let group = entries[i].element.group
            let sameGroup = entries.indices.filter { entries[$0].element.group == group }
            if sameGroup.count > 1, sameGroup.contains(where: { base[$0].generic }), let kind = entries[i].element.kind {
                titles[i] = humanize(kind)
            }
        }
        return entries.enumerated().map { position, entry in
            let (index, limit) = entry
            let percent = limit.percent ?? 0
            let role: RowRole = limit.kind == "session" || limit.group == "session" ? .session : limit.kind == "weekly_all" ? .weekly : .other
            let isSpend = limit.group == "monthly" || limit.kind == "spend"
            let weeklyKind = limit.group == "weekly" || limit.kind?.hasPrefix("weekly") == true
            return UsageRow(
                id: "\(limit.group ?? "limit")/\(limit.kind ?? "\(index)")",
                title: titles[position],
                role: role,
                percent: percent,
                resetsAt: limit.resetsAt,
                level: Level.of(percent: percent, severity: limit.severity),
                detail: detail(role: role, isSpend: isSpend, response: r, locale: locale),
                windowLength: role == .session ? Window.session : weeklyKind ? Window.week : isSpend ? Window.month(endingAt: limit.resetsAt) : nil,
                isSpend: isSpend,
                labelAmount: isSpend ? wholeDollars(r.spend?.used, locale: locale) : nil
            )
        }
    }

    private static func rowsFromWindows(_ r: UsageResponse, locale: Locale) -> [UsageRow] {
        let windows: [(UsageWindow?, String, String, RowRole, TimeInterval)] = [
            (r.fiveHour, "session/session", "5-hour session", .session, Window.session),
            (r.sevenDay, "weekly/weekly_all", "Weekly", .weekly, Window.week),
            (r.sevenDayOpus, "weekly/weekly_opus", "Weekly Opus", .other, Window.week),
            (r.sevenDaySonnet, "weekly/weekly_sonnet", "Weekly Sonnet", .other, Window.week),
        ]
        var rows: [UsageRow] = windows.compactMap { window, id, title, role, length in
            guard let percent = window?.utilization else { return nil }
            return UsageRow(
                id: id, title: title, role: role, percent: percent, resetsAt: window?.resetsAt,
                level: Level.of(percent: percent, severity: nil),
                detail: detail(role: role, isSpend: false, response: r, locale: locale),
                windowLength: length
            )
        }
        if let spend = r.spend, spend.enabled == true, let percent = spend.percent {
            rows.append(UsageRow(
                id: "monthly/spend", title: "Monthly spend", role: .other, percent: percent, resetsAt: spend.resetsAt,
                level: Level.of(percent: percent, severity: spend.severity),
                detail: detail(role: .other, isSpend: true, response: r, locale: locale),
                windowLength: Window.month(endingAt: spend.resetsAt), isSpend: true,
                labelAmount: wholeDollars(spend.used, locale: locale)
            ))
        }
        return rows
    }

    private static func detail(role: RowRole, isSpend: Bool, response r: UsageResponse, locale: Locale) -> String? {
        if isSpend {
            guard let used = r.spend?.used.flatMap({ format($0, locale: locale) }),
                  let limit = r.spend?.limit.flatMap({ format($0, locale: locale) })
            else { return nil }
            return "\(used) of \(limit)"
        }
        guard role == .weekly else { return nil }
        let parts = (r.sevenDayBreakdown?.rows ?? [])
            .compactMap { row -> (String, Double)? in
                guard let name = row.displayName, let share = row.percentOfLimit, share >= 1 else { return nil }
                return (name, share)
            }
            .sorted { $0.1 > $1.1 }
            .map { "\($0.0) \(Int($0.1))%" }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    static func wholeDollars(_ money: Money?, locale: Locale) -> String? {
        guard let money, let minor = money.amountMinor, let currency = money.currency else { return nil }
        var amount = Decimal(minor)
        for _ in 0..<(money.exponent ?? 2) { amount /= 10 }
        return amount.formatted(.currency(code: currency).precision(.fractionLength(0)).locale(locale))
    }

    static func format(_ money: Money, locale: Locale) -> String? {
        guard let minor = money.amountMinor, let currency = money.currency else { return nil }
        var amount = Decimal(minor)
        for _ in 0..<(money.exponent ?? 2) { amount /= 10 }
        return amount.formatted(.currency(code: currency).locale(locale))
    }

    static func humanize(_ s: String) -> String {
        let spaced = s.replacingOccurrences(of: "_", with: " ")
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }
}
