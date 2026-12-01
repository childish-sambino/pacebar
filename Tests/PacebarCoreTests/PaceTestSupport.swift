import Foundation

@testable import PacebarCore

let centralTime = TimeZone(identifier: "America/Chicago")!
let utcZone = TimeZone(identifier: "UTC")!
let usEnglish = Locale(identifier: "en_US")

/// A moment given on a clock in `zone`.
func moment(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, in zone: TimeZone = centralTime) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

/// Formatted times use a narrow no-break space before AM and PM on current systems.
func plain(_ text: String) -> String {
    text.replacingOccurrences(of: "\u{202F}", with: " ")
}

/// A spend-only account's row with `usedMinor` cents spent of `limitMinor`, paced by `settings` as of `now`.
func spendRow(
    usedMinor: Int, limitMinor: Int = 100_000, settings: PacingSettings = Fixtures.paceSettings, now: Date = Fixtures.paceNow
) -> UsageRow {
    let response = Fixtures.spendNullReset(usedMinor: usedMinor, percent: Double(usedMinor) / Double(limitMinor) * 100, limitMinor: limitMinor)
    let rows = UsageRows.make(from: response, locale: usEnglish)
    return settings.apply(to: rows, timeZone: centralTime, locale: usEnglish, fetchedAt: now.addingTimeInterval(-60))[0]
}

/// Mon to Fri, whole days.
let workweek = PacingSettings(schedule: WorkSchedule(), monthlyByWorkTime: true)
