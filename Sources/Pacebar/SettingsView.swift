import PacebarCore
import SwiftUI

/// The Settings window: what counts as work time, and which limits are paced by it.
struct SettingsView: View {
    @Bindable var store: UsageStore

    var body: some View {
        let state = store.state
        // With no rows yet (before the first poll) both choices show.
        PacingForm(
            settings: $store.pacing,
            hasSpendRow: state.rows.isEmpty || state.hasSpendRow,
            hasWeeklyRow: state.rows.isEmpty || state.hasWeeklyRow
        )
        .onAppear { store.settingsAppeared(now: Date()) }
    }
}

struct PacingForm: View {
    @Binding var settings: PacingSettings
    let hasSpendRow: Bool
    let hasWeeklyRow: Bool
    /// Seeds the days-off pickers.
    var today = Date()
    var calendar: Calendar
    var locale: Locale

    @State private var from: Date
    @State private var to: Date
    @State private var toFollowsFrom = true

    init(
        settings: Binding<PacingSettings>, hasSpendRow: Bool, hasWeeklyRow: Bool, today: Date = Date(),
        calendar: Calendar = .current, locale: Locale = .current
    ) {
        _settings = settings
        self.hasSpendRow = hasSpendRow
        self.hasWeeklyRow = hasWeeklyRow
        self.today = today
        self.calendar = calendar
        self.locale = locale
        let day = calendar.startOfDay(for: today)
        _from = State(initialValue: day)
        _to = State(initialValue: day)
    }

    /// Work time only counts once a pacing choice the account offers is on.
    private var pacingIsOn: Bool {
        (hasSpendRow && settings.monthlyByWorkTime) || (hasWeeklyRow && settings.weeklyByWorkTime)
    }

    /// The window fits the form until the days-off list gets long, then holds this height and scrolls.
    static let fitsDaysOff = 5
    static let scrollingHeight: CGFloat = 700

    var body: some View {
        let form = Form {
            if hasSpendRow || hasWeeklyRow { pacingSection }
            workTimeSection.disabled(!pacingIsOn)
            daysOffSection.disabled(!pacingIsOn)
        }
        .formStyle(.grouped)
        .environment(\.calendar, calendar)
        .environment(\.locale, locale)
        if settings.schedule.daysOff.count <= Self.fitsDaysOff {
            form.frame(width: 460).fixedSize(horizontal: false, vertical: true)
        } else {
            form.frame(width: 460, height: Self.scrollingHeight)
        }
    }

    // MARK: Pacing

    private var pacingSection: some View {
        Section {
            if hasSpendRow { Toggle("Pace monthly spend by workdays", isOn: $settings.monthlyByWorkTime) }
            if hasWeeklyRow { Toggle("Pace weekly limits by workdays", isOn: $settings.weeklyByWorkTime) }
        } header: {
            Text("Pacing")
        } footer: {
            Text(pacingIsOn
                ? "Only the workdays, hours, and days off below count toward your pace."
                : "Every day counts toward your pace. Turn \(hasSpendRow && hasWeeklyRow ? "one" : "this") on to count only the workdays, hours, and days off below.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
        }
    }

    // MARK: Work time

    private var workdays: Set<Int> { settings.schedule.resolvedWeekdays(calendar: calendar) }

    /// Weekday numbers in the order the user's calendar starts the week.
    private var weekdayOrder: [Int] {
        (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
    }

    private func isWorkday(_ weekday: Int) -> Binding<Bool> {
        Binding(
            get: { workdays.contains(weekday) },
            set: { on in
                var days = workdays
                if on { days.insert(weekday) } else { days.remove(weekday) }
                settings.schedule.weekdays = days
            }
        )
    }

    private var workTimeSection: some View {
        Section {
            HStack(spacing: 10) {
                ForEach(weekdayOrder, id: \.self) { weekday in
                    Toggle(calendar.shortWeekdaySymbols[weekday - 1], isOn: isWorkday(weekday))
                        .toggleStyle(.checkbox)
                        .accessibilityLabel(calendar.weekdaySymbols[weekday - 1])
                }
            }
            Toggle("Only count work hours", isOn: $settings.schedule.usesHours)
            if settings.schedule.usesHours {
                LabeledContent("Hours") {
                    HStack(spacing: 6) {
                        DatePicker("Start", selection: startTime, in: bounds(0, settings.schedule.endMinute - 1), displayedComponents: .hourAndMinute)
                        Text("to")
                        DatePicker("End", selection: endTime, in: bounds(settings.schedule.startMinute + 1, 1440), displayedComponents: .hourAndMinute)
                    }
                    .labelsHidden()
                }
            }
        } header: {
            Text("Work time")
        } footer: {
            if workdays.isEmpty {
                Text("Pick at least one workday. Pacing uses calendar time until you do.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
            }
        }
    }

    /// The pickers show a time of day, which they hold as a moment on a fixed day.
    private var dayStart: Date { calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0)) }

    private func minuteDate(_ minute: Int) -> Date {
        calendar.date(byAdding: .minute, value: minute, to: dayStart) ?? dayStart
    }

    /// Hand-edited minutes could cross, and a reversed range traps.
    private func bounds(_ low: Int, _ high: Int) -> ClosedRange<Date> {
        minuteDate(min(low, high))...minuteDate(max(low, high))
    }

    private func minute(_ date: Date) -> Int {
        calendar.dateComponents([.minute], from: dayStart, to: date).minute ?? 0
    }

    private var startTime: Binding<Date> {
        Binding(get: { minuteDate(settings.schedule.startMinute) }, set: { settings.schedule.startMinute = minute($0) })
    }

    private var endTime: Binding<Date> {
        Binding(get: { minuteDate(settings.schedule.endMinute) }, set: { settings.schedule.endMinute = minute($0) })
    }

    // MARK: Days off

    private var sortedDaysOff: [DayOffRange] {
        settings.schedule.daysOff.sorted { ($0.first, $0.last) < ($1.first, $1.last) }
    }

    private func dates(_ range: DayOffRange) -> String {
        let formatter = DateIntervalFormatter()
        formatter.dateTemplate = "yMMMEd"
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        let start = range.first.startOfDay(in: calendar.timeZone) ?? today
        let end = range.last.startOfDay(in: calendar.timeZone) ?? start
        return formatter.string(from: start, to: end)
    }

    private var daysOffSection: some View {
        Section {
            if settings.schedule.daysOff.isEmpty {
                Text("No days off yet. Add holidays and time off so they don't count as work time.")
                    .foregroundStyle(.secondary)
            }
            ForEach(sortedDaysOff, id: \.self) { range in
                HStack {
                    Text(dates(range))
                    Spacer()
                    Button(role: .destructive) {
                        settings.schedule.daysOff.removeAll { $0 == range }
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove \(dates(range))")
                }
            }
            LabeledContent("Add days off") {
                HStack(spacing: 6) {
                    DayButton(label: "From", date: $from, calendar: calendar, locale: locale)
                        .onChange(of: from) { _, new in
                            if toFollowsFrom || to < new { to = new }
                        }
                    Text("to")
                    DayButton(
                        label: "To", date: Binding(get: { max(to, from) }, set: { to = $0; toFollowsFrom = false }),
                        earliest: from, calendar: calendar, locale: locale
                    )
                    Button("Add", action: addRange).disabled(settings.schedule.daysOff.contains(pickedRange))
                }
            }
        } header: {
            Text("Days off")
        }
    }

    private var pickedRange: DayOffRange {
        DayOffRange(first: LocalDate(from, calendar: calendar), last: LocalDate(max(to, from), calendar: calendar))
    }

    private func addRange() {
        let range = pickedRange
        if !settings.schedule.daysOff.contains(range) { settings.schedule.daysOff.append(range) }
        to = from
        toFollowsFrom = true
    }
}

/// A date button that opens a calendar and closes it once a day is picked. The compact
/// DatePicker's calendar stays open until a click outside it, and that click is used up
/// closing it, so the Add button next to it took two clicks.
struct DayButton: View {
    let label: String
    @Binding var date: Date
    var earliest: Date?
    let calendar: Calendar
    let locale: Locale
    @State private var open = false

    private func formatted(_ style: Date.FormatStyle.DateStyle) -> String {
        date.formatted(Date.FormatStyle(date: style, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
    }

    var body: some View {
        Button { open.toggle() } label: {
            Text(formatted(.abbreviated)).monospacedDigit()
        }
        .accessibilityLabel("\(label), \(formatted(.long))")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            Group {
                if let earliest {
                    DatePicker(label, selection: $date, in: earliest..., displayedComponents: .date)
                } else {
                    DatePicker(label, selection: $date, displayedComponents: .date)
                }
            }
            .datePickerStyle(.graphical)
            .labelsHidden()
            .environment(\.calendar, calendar)
            .environment(\.locale, locale)
            .padding(8)
            .onChange(of: date) { open = false }
        }
    }
}
