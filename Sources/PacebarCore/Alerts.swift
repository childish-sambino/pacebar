import Foundation

public struct Alert: Equatable, Sendable {
    public var rowID: String
    public var title: String
    /// 80 or 95 for a threshold alert, `AlertLedger.paceKey` for a pace alert.
    public var threshold: Int
    public var percent: Double
    public var resetsAt: Date?
    public var monthScale: Bool
    /// When a straight-line burn reaches 100%. Set only on a pace alert.
    public var paceHitAt: Date?

    public init(rowID: String, title: String, threshold: Int, percent: Double, resetsAt: Date?, monthScale: Bool, paceHitAt: Date? = nil) {
        self.rowID = rowID
        self.title = title
        self.threshold = threshold
        self.percent = percent
        self.resetsAt = resetsAt
        self.monthScale = monthScale
        self.paceHitAt = paceHitAt
    }

    /// The notification's title and body.
    public func content(now: Date, timeZone: TimeZone, locale: Locale) -> (title: String, body: String?) {
        if let paceHitAt {
            let hit = ResetText.clock(paceHitAt, now: now, timeZone: timeZone, locale: locale)
            var body = "\(title): on pace to hit the limit around \(hit)"
            if let resetsAt {
                body += " (resets \(ResetText.clock(resetsAt, now: now, timeZone: timeZone, locale: locale)))"
            }
            return ("\(title) is ahead of pace", body + ".")
        }
        return (
            "\(title) at \(Int(percent.rounded()))%",
            ResetText.caption(resetsAt: resetsAt, now: now, timeZone: timeZone, locale: locale, monthScale: monthScale)
        )
    }
}

/// Remembers which alerts already fired for each usage period so a restart or
/// a repeat poll never notifies twice.
public struct AlertLedger: Codable, Equatable, Sendable {
    public struct Record: Codable, Equatable, Sendable {
        public var rowID: String
        public var resetsAt: Date?
        public var fired: [Int]
        public var firedAt: Date
    }

    /// The pace alert's entry in `Record.fired`, next to the percent thresholds.
    public static let paceKey = 0
    /// A pace alert fires only when the projected limit hit is closer than this.
    public static let paceLeadTime: TimeInterval = 3600

    public var records: [Record] = []

    public init(records: [Record] = []) {
        self.records = records
    }

    /// Returns at most one alert per row: the highest threshold crossed that hasn't fired yet,
    /// or, when none fires, a pace alert once the projected limit hit is under an hour away.
    /// With `notificationsAllowed` false nothing is returned or recorded, so the alert
    /// can still fire in the same period once permission is granted.
    public mutating func evaluate(_ rows: [UsageRow], now: Date, notificationsAllowed: Bool = true) -> [Alert] {
        guard notificationsAllowed else { return [] }
        records.removeAll { ($0.resetsAt ?? $0.firedAt) < now.addingTimeInterval(-8 * 86400) }
        var alerts: [Alert] = []
        for row in rows where !row.hasReset(now: now) {
            let crossed = Thresholds.alerts.filter { row.roundedPercent >= $0 }
            let paceHitAt = row.pace(now: now)?.limitHitAt.flatMap { $0.timeIntervalSince(now) < Self.paceLeadTime ? $0 : nil }
            if crossed.isEmpty && paceHitAt == nil { continue }
            // resets_at carries the request's microseconds, so it jitters between
            // polls. Windows are at least 5 h apart, so an hour can't merge two periods.
            let index = records.firstIndex { $0.rowID == row.id && Self.samePeriod($0.resetsAt, row.resetsAt) }
            let fired = index.map { records[$0].fired } ?? []

            var alert: Alert?
            var newlyFired = Set(fired)
            if let highest = crossed.filter({ !fired.contains($0) }).max() {
                alert = Alert(rowID: row.id, title: row.title, threshold: highest, percent: row.percent, resetsAt: row.resetsAt, monthScale: row.isSpend)
                newlyFired.formUnion(crossed)
                // The threshold alert already says the row is running hot, so a pace alert
                // for the same condition doesn't follow it a minute later.
                if paceHitAt != nil { newlyFired.insert(Self.paceKey) }
            } else if let paceHitAt, !fired.contains(Self.paceKey) {
                alert = Alert(rowID: row.id, title: row.title, threshold: Self.paceKey, percent: row.percent, resetsAt: row.resetsAt, monthScale: row.isSpend, paceHitAt: paceHitAt)
                newlyFired.insert(Self.paceKey)
            }
            guard let alert else { continue }
            alerts.append(alert)
            let merged = newlyFired.sorted()
            if let index {
                records[index].fired = merged
                records[index].firedAt = now
            } else {
                records.append(Record(rowID: row.id, resetsAt: row.resetsAt, fired: merged, firedAt: now))
            }
        }
        return alerts
    }

    private static func samePeriod(_ a: Date?, _ b: Date?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a?, b?): abs(a.timeIntervalSince(b)) < 3600
        default: false
        }
    }
}
