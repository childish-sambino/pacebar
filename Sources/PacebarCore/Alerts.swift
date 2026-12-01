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
    /// The dollar pace of a dollar-paced spend row. Its words go into the body, and a pace alert
    /// with it is the over-pace alert.
    public var spend: SpendPace?
    /// The local day an over-pace alert fired on, so a re-armed alert on a later day posts as a new notification.
    public var paceDay: String?

    public init(
        rowID: String, title: String, threshold: Int, percent: Double, resetsAt: Date?, monthScale: Bool,
        paceHitAt: Date? = nil, spend: SpendPace? = nil, paceDay: String? = nil
    ) {
        self.rowID = rowID
        self.title = title
        self.threshold = threshold
        self.percent = percent
        self.resetsAt = resetsAt
        self.monthScale = monthScale
        self.paceHitAt = paceHitAt
        self.spend = spend
        self.paceDay = paceDay
    }

    /// The identifier a notification posts under. Posting again under the same one replaces the
    /// earlier notification, so an over-pace alert carries its day.
    public var notificationID: String {
        let base = "\(rowID)-\(threshold)-\(Int(resetsAt?.timeIntervalSince1970 ?? 0))"
        return paceDay.map { "\(base)-\($0)" } ?? base
    }

    /// The notification's title and body.
    public func content(now: Date, timeZone: TimeZone, locale: Locale) -> (title: String, body: String?) {
        if let spend {
            let reset = ResetText.caption(resetsAt: resetsAt, now: now, timeZone: timeZone, locale: locale, monthScale: true).map { " \($0)." } ?? ""
            let sentence = SpendText.alertSentence(spend, now: now, timeZone: timeZone, locale: locale)
            if threshold == AlertLedger.paceKey { return ("\(title) is over pace", "\(sentence).\(reset)") }
            return ("\(title) at \(Int(percent.rounded()))%", "\(sentence).\(reset)")
        }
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
        /// False once an over-pace crossing has been used up; it comes back to nil when spend is
        /// back inside the band. Nil means armed.
        public var paceArmed: Bool? = nil
        /// The local day of the last over-pace alert.
        public var paceDay: String? = nil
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
    /// or, when none fires, a pace alert. A row's pace alert fires once the projected limit hit is
    /// under an hour away. A dollar-paced row's fires when spend goes over the band, then again
    /// only after spend has been back inside the band, and at most once per local day.
    /// With `notificationsAllowed` false nothing is returned or recorded, so the alert
    /// can still fire in the same period once permission is granted.
    public mutating func evaluate(_ rows: [UsageRow], now: Date, notificationsAllowed: Bool = true) -> [Alert] {
        guard notificationsAllowed else { return [] }
        records.removeAll { ($0.resetsAt ?? $0.firedAt) < now.addingTimeInterval(-8 * 86400) }
        var alerts: [Alert] = []
        for row in rows where !row.hasReset(now: now) {
            let crossed = Thresholds.alerts.filter { row.roundedPercent >= $0 }
            let spend = row.spendPace(now: now)
            let paceHitAt = spend != nil ? nil : row.pace(now: now)?.limitHitAt.flatMap { $0.timeIntervalSince(now) < Self.paceLeadTime ? $0 : nil }
            let overPace = spend.map { $0.isOver && $0.elapsedFraction >= Pace.minElapsedFraction } ?? false
            let backInside = spend.map { !$0.isOver } ?? false
            // A spend row that reports no reset still has a month, so its records don't merge across months.
            let period = row.resetsAt ?? (row.isSpend ? Window.nextMonthStart(after: now) : nil)
            // resets_at carries the request's microseconds, so it jitters between
            // polls. Windows are at least 5 h apart, so an hour can't merge two periods.
            // A record written before spend rows were keyed by month has no reset. One fired inside this
            // row's derived month still counts, so an update doesn't send the 80% alert again.
            let legacyMonth = row.resetsAt == nil ? period.flatMap(Self.monthBefore) : nil
            let index = records.firstIndex {
                $0.rowID == row.id && (Self.samePeriod($0.resetsAt, period) || ($0.resetsAt == nil && legacyMonth?.contains($0.firedAt) == true))
            }
            let record = index.map { records[$0] }
            if crossed.isEmpty && paceHitAt == nil && !overPace && !(backInside && record?.paceArmed == false) { continue }
            let fired = record?.fired ?? []
            let armed = record?.paceArmed ?? true
            let today = spend.map { LocalDate(now, calendar: Self.calendar($0.timeZone)).description }

            var alert: Alert?
            var newlyFired = Set(fired)
            var paceArmed = record?.paceArmed
            var paceDay = record?.paceDay
            if let highest = crossed.filter({ !fired.contains($0) }).max() {
                alert = Alert(rowID: row.id, title: row.title, threshold: highest, percent: row.percent, resetsAt: row.resetsAt, monthScale: row.isSpend, spend: spend)
                newlyFired.formUnion(crossed)
                // The threshold alert already says the row is running hot, so a pace alert
                // for the same condition doesn't follow it a minute later.
                if paceHitAt != nil { newlyFired.insert(Self.paceKey) }
                // Over pace now, inside the first tenth or not: the threshold alert carries the news.
                if spend?.isOver == true && armed {
                    paceArmed = false
                    paceDay = today
                }
            } else if overPace && armed, let spend, let today {
                // This crossing is used up whether or not an alert goes out today.
                paceArmed = false
                if record?.paceDay != today {
                    alert = Alert(rowID: row.id, title: row.title, threshold: Self.paceKey, percent: row.percent, resetsAt: row.resetsAt, monthScale: true, spend: spend, paceDay: today)
                    paceDay = today
                }
            } else if backInside && record?.paceArmed == false {
                paceArmed = nil
            } else if let paceHitAt, !fired.contains(Self.paceKey) {
                alert = Alert(rowID: row.id, title: row.title, threshold: Self.paceKey, percent: row.percent, resetsAt: row.resetsAt, monthScale: row.isSpend, paceHitAt: paceHitAt)
                newlyFired.insert(Self.paceKey)
            }
            let merged = newlyFired.sorted()
            guard alert != nil || paceArmed != record?.paceArmed else { continue }
            if let alert { alerts.append(alert) }
            if let index {
                records[index].fired = merged
                records[index].firedAt = now
                records[index].paceArmed = paceArmed
                records[index].paceDay = paceDay
                if records[index].resetsAt == nil { records[index].resetsAt = period }
            } else {
                records.append(Record(rowID: row.id, resetsAt: period, fired: merged, firedAt: now, paceArmed: paceArmed, paceDay: paceDay))
            }
        }
        return alerts
    }

    /// The UTC month that ends at `end`.
    private static func monthBefore(_ end: Date) -> Range<Date>? {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        guard let start = utc.date(byAdding: .month, value: -1, to: end), start < end else { return nil }
        return start..<end
    }

    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private static func samePeriod(_ a: Date?, _ b: Date?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a?, b?): abs(a.timeIntervalSince(b)) < 3600
        default: false
        }
    }
}
