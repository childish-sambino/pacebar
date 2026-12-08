import Foundation

/// What the menu bar label of a spend-only account shows.
public enum SpendLabelStyle: String, Codable, CaseIterable, Sendable {
    /// Dollars spent: "$271".
    case dollars
    /// "$185 under", "On pace", or "$114 over".
    case pace
    /// "−$185", "±$0", or "+$114".
    case signed
    /// What can still be spent today, "$37 left". Once that is spent while ahead of the even share, when it evens out
    /// if spending pauses, "Even Tue 9:50 AM". "Off hours" when no work time is left and spend isn't ahead.
    case leftToday
    /// "54% · $185 under": the percent used, then the pace.
    case percentAndPace
}

/// The user's pacing choices. Everything is off until they opt in, except that a
/// spend-only account gets dollar pacing on calendar time.
public struct PacingSettings: Codable, Equatable, Sendable {
    public var schedule: WorkSchedule
    /// Pace the monthly spend row by workdays instead of calendar time.
    public var monthlyByWorkTime: Bool
    /// Pace weekly limits by workdays instead of calendar time.
    public var weeklyByWorkTime: Bool
    /// What the menu bar label shows on a spend-only account.
    public var spendLabel: SpendLabelStyle

    enum CodingKeys: String, CodingKey { case schedule, monthlyByWorkTime, weeklyByWorkTime, spendLabel }

    public init(
        schedule: WorkSchedule = WorkSchedule(), monthlyByWorkTime: Bool = false, weeklyByWorkTime: Bool = false,
        spendLabel: SpendLabelStyle = .dollars
    ) {
        self.schedule = schedule
        self.monthlyByWorkTime = monthlyByWorkTime
        self.weeklyByWorkTime = weeklyByWorkTime
        self.spendLabel = spendLabel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schedule = c.lenient(WorkSchedule.self, .schedule) ?? WorkSchedule()
        monthlyByWorkTime = c.lenient(Bool.self, .monthlyByWorkTime) ?? false
        weeklyByWorkTime = c.lenient(Bool.self, .weeklyByWorkTime) ?? false
        spendLabel = c.lenient(SpendLabelStyle.self, .spendLabel) ?? .dollars
    }

    public static let `default` = PacingSettings()

    /// Nil or unreadable data gives the defaults.
    public static func decode(_ data: Data?) -> PacingSettings {
        guard let data, let settings = try? JSONDecoder().decode(PacingSettings.self, from: data) else { return .default }
        return settings
    }

    /// Days off that ended before this date can never count again: a monthly period starts no
    /// earlier than the UTC month start, and a weekly window reaches back at most a week.
    public static func daysOffCutoff(now: Date, timeZone: TimeZone) -> LocalDate {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let monthStart = utc.dateInterval(of: .month, for: now)?.start ?? now
        var local = Calendar(identifier: .gregorian)
        local.timeZone = timeZone
        return LocalDate(min(monthStart, now.addingTimeInterval(-8 * 86400)), calendar: local)
    }

    /// Dollar-paces the monthly spend row when the account is spend-only or the user opted in,
    /// and puts the weekly rows on work time when they opted in. Every other row comes back as it was.
    /// `fileDaysOff` are days off from the days-off file, counted alongside the ones in `schedule`.
    public func apply(
        to rows: [UsageRow], timeZone: TimeZone, locale: Locale, fetchedAt: Date, fileDaysOff: [DayOffRange] = []
    ) -> [UsageRow] {
        let spendOnly = !rows.isEmpty && rows.allSatisfy(\.isSpend)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = locale
        let weekdays = schedule.resolvedWeekdays(calendar: calendar)
        let work = WorkClock(schedule: schedule.addingDaysOff(fileDaysOff), weekdays: weekdays, timeZone: timeZone)
        return rows.map { original in
            var row = original
            if row.isSpend {
                guard spendOnly || monthlyByWorkTime else { return row }
                let resetsAt = row.resetsAt ?? Window.nextMonthStart(after: fetchedAt)
                let useWork = monthlyByWorkTime && !weekdays.isEmpty
                row.resetsAt = resetsAt
                row.windowLength = Window.month(endingAt: resetsAt)
                row.clock = useWork ? .work(work) : .calendar
                row.spendPacing = SpendPacing(usesWorkTime: useWork, timeZone: timeZone)
            } else if row.windowLength == Window.week, weeklyByWorkTime, !weekdays.isEmpty {
                row.clock = .work(work)
            }
            return row
        }
    }
}
