import AppKit
import PacebarCore
import SwiftUI

/// The Settings window: what counts as work time, and which limits are paced by it.
struct SettingsView: View {
    @Bindable var store: UsageStore

    var body: some View {
        let state = store.state
        // With no rows yet (before the first poll) every choice shows.
        PacingForm(
            settings: $store.pacing,
            hasSpendRow: state.rows.isEmpty || state.hasSpendRow,
            hasWeeklyRow: state.rows.isEmpty || state.hasWeeklyRow,
            isSpendOnly: state.rows.isEmpty || state.isSpendOnly,
            file: store.daysOffFile,
            filePath: DaysOffFile.displayPath(store.daysOffURL),
            onOpenFile: { store.openDaysOffFile() },
            onAskClaude: { store.askClaudeCode() },
            onCopyPrompt: { prompt in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(prompt, forType: .string)
            },
            statusLine: statusLineModel(state)
        )
        .onAppear { store.settingsAppeared(now: Date()) }
    }

    /// The status line section. An account whose only limit is monthly spend gets nothing from it, so the
    /// section shows there only when the status line is already installed and Remove is the point.
    private func statusLineModel(_ state: UsageViewState) -> StatusLineSectionModel? {
        let setup = store.statusLineSetup
        let installed: Bool = switch setup.install {
        case .installed, .moved: true
        default: false
        }
        if state.isSpendOnly && !installed { return nil }
        let target = store.claudeSettingsTarget
        let linked = target.path != store.claudeSettingsURL.path
        let feedCovers = state.coveringFeed != nil
        let presentation = StatusLinePresentation.make(StatusLinePresentation.Input(
            setup: setup, lastReply: state.feed?.observedAt, now: store.clock,
            settingsPath: DaysOffFile.displayPath(target),
            linkedFrom: linked ? DaysOffFile.displayPath(store.claudeSettingsURL.deletingLastPathComponent()) : nil,
            appPath: Self.appPath(store.statusLineExecutable), command: store.statusLineCommand,
            hasSpend: feedCovers && state.hasSpendRow, hasModelWeeks: feedCovers && state.rows.contains(where: \.isScopedWeek),
            error: store.statusLineError, settingsModified: store.claudeSettingsModified, errorOffersCopy: store.statusLineErrorOffersCopy
        ))
        return StatusLineSectionModel(presentation: presentation) { action in
            switch action {
            case .install, .update: store.installStatusLine()
            case .remove: store.removeStatusLine()
            case .openSettings: store.openClaudeSettings()
            case .copyCommand:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(StatusLineInstall.settingsEntry(command: store.statusLineCommand), forType: .string)
            }
        }
    }

    /// The app bundle holding the executable, or the executable itself when it isn't in one.
    static func appPath(_ executable: String) -> String {
        let path = executable.range(of: ".app/").map { String(executable[..<$0.upperBound].dropLast()) } ?? executable
        return DaysOffFile.displayPath(URL(fileURLWithPath: path))
    }
}

/// The height of the form laid out in full.
private struct NaturalHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct PacingForm: View {
    @Binding var settings: PacingSettings
    let hasSpendRow: Bool
    let hasWeeklyRow: Bool
    /// The menu bar label only has a choice of style on a spend-only account.
    let isSpendOnly: Bool
    /// Seeds the days-off pickers.
    var today = Date()
    var calendar: Calendar
    var locale: Locale
    /// Days off read from the days-off file, shown read-only beside the saved ones.
    let file: DaysOffFile.Contents
    /// The file's path with the home directory shown as `~`.
    let filePath: String
    let onOpenFile: () -> Void
    let onAskClaude: () -> Void
    /// Receives the prompt to put on the pasteboard.
    let onCopyPrompt: (String) -> Void
    /// The Claude Code status line section, which is last. Nil hides it.
    let statusLine: StatusLineSectionModel?

    @State private var from: Date
    @State private var to: Date
    @State private var toFollowsFrom = true
    /// When the prompt was copied; a note shows under the buttons until the task below clears it.
    @State private var copiedAt: Date?

    init(
        settings: Binding<PacingSettings>, hasSpendRow: Bool, hasWeeklyRow: Bool, isSpendOnly: Bool = false, today: Date = Date(),
        calendar: Calendar = .current, locale: Locale = .current,
        file: DaysOffFile.Contents = .missing, filePath: String = "~/.config/pacebar/days-off.txt",
        onOpenFile: @escaping () -> Void = {}, onAskClaude: @escaping () -> Void = {}, onCopyPrompt: @escaping (String) -> Void = { _ in },
        statusLine: StatusLineSectionModel? = nil
    ) {
        _settings = settings
        self.hasSpendRow = hasSpendRow
        self.hasWeeklyRow = hasWeeklyRow
        self.isSpendOnly = isSpendOnly
        self.today = today
        self.file = file
        self.filePath = filePath
        self.onOpenFile = onOpenFile
        self.onAskClaude = onAskClaude
        self.onCopyPrompt = onCopyPrompt
        self.statusLine = statusLine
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

    /// The window fits the form, and holds this height and scrolls once the content is taller. A hidden copy of
    /// the form at its natural height measures the content, so the window never keeps blank space.
    static let scrollingHeight: CGFloat = 800

    /// The natural height of the form, once measured.
    @State private var naturalHeight: CGFloat?

    private var form: some View {
        Form {
            if isSpendOnly { menuBarSection }
            if hasSpendRow || hasWeeklyRow { pacingSection }
            workTimeSection.disabled(!pacingIsOn)
            daysOffSection
            if let statusLine { StatusLineSection(model: statusLine) }
        }
        .formStyle(.grouped)
        .environment(\.calendar, calendar)
        .environment(\.locale, locale)
        .frame(width: 460)
    }

    var body: some View {
        Group {
            if let naturalHeight, naturalHeight > Self.scrollingHeight {
                form.frame(height: Self.scrollingHeight)
            } else {
                form.fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(alignment: .top) {
            form.fixedSize(horizontal: false, vertical: true).hidden()
                .background(GeometryReader { proxy in Color.clear.preference(key: NaturalHeightKey.self, value: proxy.size.height) })
        }
        .onPreferenceChange(NaturalHeightKey.self) { naturalHeight = $0 }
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

    // MARK: Menu bar

    private static func exampleText(_ style: SpendLabelStyle) -> String {
        switch style {
        case .dollars: "Dollars spent ($271)"
        case .pace: "Pace ($185 under)"
        case .signed: "Signed pace (\u{2212}$185, + is over)"
        case .leftToday: "Left today ($37 left, then Even Tue 9:50 AM)"
        case .percentAndPace: "Percent and pace (54% \u{00B7} $185 under)"
        }
    }

    private var menuBarSection: some View {
        Section {
            Picker("Show", selection: $settings.spendLabel) {
                ForEach(SpendLabelStyle.allCases, id: \.self) { Text(Self.exampleText($0)).tag($0) }
            }
            .pickerStyle(.menu)
        } header: {
            Text("Menu bar")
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

    /// One line of the days-off list: a saved range, which can be removed, or an entry from the file, which can't.
    private struct DaysOffRow: Identifiable {
        let id: String
        let range: DayOffRange
        let label: String?
        let isFromFile: Bool
    }

    /// Saved and file days off together, in date order. File entries that ended before every pacing period are left out,
    /// as saved ones are pruned.
    private var daysOffRows: [DaysOffRow] {
        let cutoff = PacingSettings.daysOffCutoff(now: today, timeZone: calendar.timeZone)
        let saved = settings.schedule.daysOff.map {
            DaysOffRow(id: "saved-\($0.first)..\($0.last)", range: $0, label: nil, isFromFile: false)
        }
        let fromFile = file.entries.enumerated().filter { $0.element.range.last >= cutoff }.map {
            DaysOffRow(id: "file-\($0.offset)", range: $0.element.range, label: $0.element.label, isFromFile: true)
        }
        return (saved + fromFile).sorted { ($0.range.first, $0.range.last, $0.id) < ($1.range.first, $1.range.last, $1.id) }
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
        let rows = daysOffRows
        return Section {
            Group {
                if rows.isEmpty {
                    Text("No days off yet.").foregroundStyle(.secondary)
                }
                ForEach(rows) { row in
                    HStack {
                        Text(dates(row.range))
                        if let label = row.label {
                            Text(label).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                        }
                        Spacer()
                        if row.isFromFile {
                            Image(systemName: "doc.text").foregroundStyle(.secondary)
                                .help("From days-off.txt. Edit the file to change it.")
                                .accessibilityLabel("From days-off.txt")
                        } else {
                            Button(role: .destructive) {
                                settings.schedule.daysOff.removeAll { $0 == row.range }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove \(dates(row.range))")
                        }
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
                        Button("Add", action: addRange).disabled(isListed)
                    }
                }
            }
            .disabled(!pacingIsOn)
        } header: {
            Text("Days off")
        } footer: {
            daysOffFooter
        }
    }

    private func footerText(_ text: Text) -> some View {
        text.font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading)
    }

    /// What is wrong with the file: it couldn't be read, or the first bad line and how many more there are.
    private var fileWarning: String? {
        if let readError = file.readError { return readError }
        guard let first = file.errors.first else { return nil }
        let more = file.errors.count - 1
        let others = more == 0 ? "" : more == 1 ? ", and 1 more line" : ", and \(more) more lines"
        return "Skipped line \(first.line): \u{201C}\(first.text)\u{201D} isn't a date or date range\(others)."
    }

    private var daysOffFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            if daysOffRows.contains(where: \.isFromFile) {
                footerText(Text("Days off marked \(Image(systemName: "doc.text")) come from days-off.txt. Edit the file to change them."))
            } else {
                footerText(Text("Claude can look up your company holidays and time off and add them to days-off.txt."))
            }
            if let fileWarning {
                Label {
                    footerText(Text(fileWarning))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
                }
                .lineLimit(3).truncationMode(.tail)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Open File", action: onOpenFile)
                Button("Copy Prompt") {
                    onCopyPrompt(DaysOffFile.claudePrompt(path: filePath))
                    copiedAt = Date()
                }
                .help("Copies instructions for Claude to find your holidays and time off and add them to days-off.txt")
                Button("Ask Claude Code", action: onAskClaude)
                    .help("Opens Claude Code in Terminal to find your holidays and time off and add them to days-off.txt")
            }
            if copiedAt != nil {
                footerText(Text("Copied. Paste it into Claude, and it will look up your holidays and time off."))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
        .task(id: copiedAt) {
            guard copiedAt != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { copiedAt = nil }
        }
    }

    /// The picked range is already in the saved list or the file.
    private var isListed: Bool {
        settings.schedule.daysOff.contains(pickedRange) || file.entries.contains { $0.range == pickedRange }
    }

    private var pickedRange: DayOffRange {
        DayOffRange(first: LocalDate(from, calendar: calendar), last: LocalDate(max(to, from), calendar: calendar))
    }

    private func addRange() {
        let range = pickedRange
        if !isListed { settings.schedule.daysOff.append(range) }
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
