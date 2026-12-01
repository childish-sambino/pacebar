import Foundation

/// A calendar day with no time zone: what a day-off range stores, so a range set in one zone
/// still names the same days after a move.
public struct LocalDate: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Parses "yyyy-MM-dd".
    public init?(string: String) {
        let parts = string.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        self.init(year: year, month: month, day: day)
    }

    /// The date on a clock in `calendar`'s zone. The fields are always Gregorian, whatever calendar the user reads.
    public init(_ date: Date, calendar: Calendar) {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    public init(from decoder: Decoder) throws {
        let string = try decoder.singleValueContainer().decode(String.self)
        guard let value = LocalDate(string: string) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Expected yyyy-MM-dd"))
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    public static func < (lhs: LocalDate, rhs: LocalDate) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    /// Midnight at the start of this day in `timeZone`.
    public func startOfDay(in timeZone: TimeZone) -> Date? {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        return gregorian.date(from: DateComponents(year: year, month: month, day: day))
    }
}

/// An inclusive run of days off.
public struct DayOffRange: Hashable, Codable, Sendable {
    public var first: LocalDate
    public var last: LocalDate

    enum CodingKeys: String, CodingKey { case first, last }

    /// Reversed ends are swapped.
    public init(first: LocalDate, last: LocalDate) {
        self.first = min(first, last)
        self.last = max(first, last)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(first: try c.decode(LocalDate.self, forKey: .first), last: try c.decode(LocalDate.self, forKey: .last))
    }

    public func contains(_ day: LocalDate) -> Bool {
        first <= day && day <= last
    }
}

/// Which days and hours count as work time.
public struct WorkSchedule: Equatable, Codable, Sendable {
    /// Gregorian weekday numbers, 1 for Sunday. Nil means the locale's working days.
    public var weekdays: Set<Int>?
    public var usesHours: Bool
    /// Minutes after local midnight.
    public var startMinute: Int
    public var endMinute: Int
    public var daysOff: [DayOffRange]

    enum CodingKeys: String, CodingKey { case weekdays, usesHours, startMinute, endMinute, daysOff }

    public init(weekdays: Set<Int>? = nil, usesHours: Bool = false, startMinute: Int = 540, endMinute: Int = 1020, daysOff: [DayOffRange] = []) {
        self.weekdays = weekdays
        self.usesHours = usesHours
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.daysOff = daysOff
    }

    /// Lenient like the response decoders: a missing or wrong-typed key takes its default, and one bad day-off entry is dropped.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = WorkSchedule()
        weekdays = c.lenient([Int].self, .weekdays).map { Set($0.filter { (1...7).contains($0) }) }
        usesHours = c.lenient(Bool.self, .usesHours) ?? defaults.usesHours
        startMinute = c.lenient(Int.self, .startMinute) ?? defaults.startMinute
        endMinute = c.lenient(Int.self, .endMinute) ?? defaults.endMinute
        daysOff = c.lossyArray(DayOffRange.self, .daysOff) ?? []
    }

    public var hasValidHours: Bool {
        0 <= startMinute && startMinute < endMinute && endMinute <= 1440
    }

    /// `weekdays`, or every day of the week that `calendar`'s locale doesn't call a weekend.
    public func resolvedWeekdays(calendar: Calendar) -> Set<Int> {
        if let weekdays { return weekdays }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        // 2026-11-29 is a Sunday.
        guard let sunday = gregorian.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 12)) else { return [] }
        var days = Set<Int>()
        for offset in 0..<7 {
            guard let noon = gregorian.date(byAdding: .day, value: offset, to: sunday) else { continue }
            if !calendar.isDateInWeekend(noon) { days.insert(offset + 1) }
        }
        return days
    }

    /// This schedule with `extra` days off added, skipping ranges it already has.
    public func addingDaysOff(_ extra: [DayOffRange]) -> WorkSchedule {
        var next = self
        for range in extra where !next.daysOff.contains(range) { next.daysOff.append(range) }
        return next
    }

    public func pruningDaysOff(endedBefore cutoff: LocalDate) -> WorkSchedule {
        var next = self
        next.daysOff.removeAll { $0.last < cutoff }
        return next
    }
}

/// Counts work time in workdays: each local work window is 1, whether that is a whole day or
/// the start-to-end hours, and a partial overlap counts its share of that window's real length.
public struct WorkClock: Equatable, Sendable {
    public var schedule: WorkSchedule
    public var weekdays: Set<Int>
    public var timeZone: TimeZone

    public init(schedule: WorkSchedule, weekdays: Set<Int>, timeZone: TimeZone) {
        self.schedule = schedule
        self.weekdays = weekdays
        self.timeZone = timeZone
    }

    /// Searches stop after this many days, so a schedule with no work in it can't loop.
    private static let maxDays = 400

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// The work window of the local day that starts at `dayStart`, or nil on a day off or a weekend.
    private func window(forDayStarting dayStart: Date, calendar: Calendar) -> (start: Date, end: Date)? {
        guard weekdays.contains(calendar.component(.weekday, from: dayStart)),
              let following = calendar.date(byAdding: .day, value: 1, to: dayStart)
        else { return nil }
        let nextDay = calendar.startOfDay(for: following)
        let day = LocalDate(dayStart, calendar: calendar)
        guard !schedule.daysOff.contains(where: { $0.contains(day) }) else { return nil }
        guard schedule.usesHours, schedule.hasValidHours else { return (dayStart, nextDay) }
        func moment(_ minute: Int) -> Date? {
            minute >= 1440 ? nextDay : calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: dayStart)
        }
        guard let start = moment(schedule.startMinute), let end = moment(schedule.endMinute), end > start else { return (dayStart, nextDay) }
        return (start, end)
    }

    /// Workdays between two moments.
    public func days(from start: Date, to end: Date) -> Double {
        guard end > start else { return 0 }
        let calendar = calendar
        var total = 0.0
        var day = calendar.startOfDay(for: start)
        for _ in 0..<Self.maxDays {
            guard day < end else { break }
            if let window = window(forDayStarting: day, calendar: calendar) {
                let overlap = min(window.end, end).timeIntervalSince(max(window.start, start))
                if overlap > 0 { total += overlap / window.end.timeIntervalSince(window.start) }
            }
            // Some zones skip midnight on a DST day, so each day's start is looked up again, not carried over.
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        return total
    }

    /// The moment `amount` workdays after `start`, or nil when it falls after `limit`.
    public func date(after start: Date, accruingDays amount: Double, notAfter limit: Date) -> Date? {
        guard amount > 0 else { return start }
        let calendar = calendar
        var remaining = amount
        var day = calendar.startOfDay(for: start)
        for _ in 0..<Self.maxDays {
            guard day < limit else { return nil }
            if let window = window(forDayStarting: day, calendar: calendar) {
                let duration = window.end.timeIntervalSince(window.start)
                let from = max(window.start, start)
                if from < window.end {
                    let available = window.end.timeIntervalSince(from) / duration
                    if remaining <= available {
                        let moment = from.addingTimeInterval(remaining * duration)
                        return moment <= limit ? moment : nil
                    }
                    remaining -= available
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = calendar.startOfDay(for: next)
        }
        return nil
    }
}

/// How a row measures the time that has passed.
public enum PaceClock: Equatable, Sendable {
    case calendar
    case work(WorkClock)

    public var isWorkTime: Bool {
        if case .work = self { true } else { false }
    }

    public func days(from start: Date, to end: Date) -> Double {
        switch self {
        case .calendar: max(0, end.timeIntervalSince(start)) / 86400
        case .work(let clock): clock.days(from: start, to: end)
        }
    }

    public func date(after start: Date, accruingDays amount: Double, notAfter limit: Date) -> Date? {
        switch self {
        case .calendar:
            let moment = start.addingTimeInterval(max(0, amount) * 86400)
            return moment <= limit ? moment : nil
        case .work(let clock):
            return clock.date(after: start, accruingDays: amount, notAfter: limit)
        }
    }
}
