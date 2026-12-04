import AppKit
import PacebarCore
import SwiftUI

// ImageRenderer draws ProgressView and .borderless buttons as placeholder boxes, so
// the snapshot path uses only text, shapes, SF Symbols, and .plain or .bordered
// buttons. The live app swaps in a ProgressView where `liveControls` is true.

/// Every color the UI uses, so a redesign edits one place. All are semantic system
/// colors, so they follow light and dark mode and the user's accent color.
enum Palette {
    /// Percents, titles, reset lines, and the bar fill while on pace.
    static let ink = Color(nsColor: .labelColor)
    /// Captions, footer status, and stale numbers.
    static let quiet = Color(nsColor: .secondaryLabelColor)
    /// The bar track.
    static let track = Color(nsColor: .quaternaryLabelColor)
    /// The pace notch. The only accent on screen.
    static let pace = Color(nsColor: .controlAccentColor)
    /// The dot that says Claude Code's status line is sending usage.
    static let receiving = Color(nsColor: .systemGreen)
    /// Fills, symbols, and the pill. Never text.
    static let warning = Color(nsColor: .systemOrange)
    static let critical = Color(nsColor: .systemRed)

    // The pill carries its own text color, so it must hold contrast on any menu bar.
    // systemRed is too light for white text, so the critical pill uses a darker mix of it.
    static let warningPillText = Color.black
    static let criticalPill = Color(nsColor: NSColor.systemRed.blended(withFraction: 0.25, of: .black) ?? .systemRed)
    static let criticalPillText = Color.white

    // Snapshot-only backgrounds that approximate the system materials.
    static func menuBar(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(white: 0.11) : Color(white: 0.91) }
    static func popover(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(white: 0.17) : Color(white: 0.965) }
    static func desktop(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(white: 0.06) : Color(white: 0.79) }

    static func color(for level: Level) -> Color {
        switch level {
        case .normal: ink
        case .warning: warning
        case .critical: critical
        }
    }
}

struct LevelSymbol: View {
    let level: Level

    var body: some View {
        switch level {
        case .normal: EmptyView()
        case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.warning)
        case .critical: Image(systemName: "xmark.octagon.fill").foregroundStyle(Palette.critical)
        }
    }
}

struct MenuBarLabelView: View {
    let model: LabelModel
    /// Color of the segments that aren't hot. A template image ignores it.
    let baseColor: Color

    static let nsFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .medium)
    static let pillPadding: CGFloat = 5

    var body: some View {
        HStack(spacing: 0) {
            ForEach(model.segments.indices, id: \.self) { index in
                if index > 0 { Text(" · ").fixedSize().foregroundStyle(baseColor).opacity(plainOpacity) }
                segment(model.segments[index], level: model.levels.indices.contains(index) ? model.levels[index] : .normal)
            }
        }
        .font(Font(Self.nsFont))
    }

    /// Stale numbers dim only the plain text. A hot pill keeps its contrast: it turns into
    /// an outline in the level color instead of fading, so the warning stays readable.
    private var plainOpacity: Double { model.dimmed ? 0.6 : 1 }

    @ViewBuilder
    private func segment(_ text: String, level: Level) -> some View {
        switch level {
        case .normal:
            Text(text).fixedSize().foregroundStyle(baseColor).opacity(plainOpacity)
        case .warning where model.dimmed:
            outlined(text, color: Palette.warning)
        case .critical where model.dimmed:
            outlined(text, color: Palette.critical)
        case .warning:
            Text(text).fixedSize().foregroundStyle(Palette.warningPillText)
                .padding(.horizontal, Self.pillPadding).padding(.vertical, 1)
                .background(Capsule().fill(Palette.warning))
        case .critical:
            Text(text).fixedSize().foregroundStyle(Palette.criticalPillText)
                .padding(.horizontal, Self.pillPadding).padding(.vertical, 1)
                .background(Capsule().fill(Palette.criticalPill))
        }
    }

    private func outlined(_ text: String, color: Color) -> some View {
        Text(text).fixedSize().foregroundStyle(baseColor)
            .padding(.horizontal, Self.pillPadding).padding(.vertical, 1)
            .background(Capsule().strokeBorder(color, lineWidth: 1.5))
    }
}

enum LabelImage {
    /// With nothing hot the image is a template, so macOS recolors it for any menu bar.
    /// With a hot segment the image carries its own colors, and the plain segments use the
    /// text color for the current appearance.
    @MainActor
    static func render(_ model: LabelModel, scheme: ColorScheme) -> NSImage {
        if let symbolName = model.symbolName {
            let configuration = NSImage.SymbolConfiguration(pointSize: MenuBarLabelView.nsFont.pointSize, weight: .medium)
            let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
            image?.isTemplate = true
            return image ?? NSImage()
        }
        let template = model.level == .normal
        let base: Color = template ? .black : (scheme == .dark ? .white : .black)
        let renderer = ImageRenderer(content: MenuBarLabelView(model: model, baseColor: base))
        renderer.scale = 2
        guard let image = renderer.nsImage else { return NSImage() }
        image.isTemplate = template
        return image
    }
}

struct PopoverView: View {
    let state: UsageViewState
    let now: Date
    let timeZone: TimeZone
    let locale: Locale
    /// The live app shows a ProgressView while fetching. Snapshots keep static icons.
    var liveControls = true
    /// What the popover is drawn on. The pace notch leaves a gap of this color around itself.
    var backdrop = Color(nsColor: .windowBackgroundColor)
    /// Offer the switch to workday pacing under a calendar-paced spend row, until Settings has been opened.
    var showsWorkdayHint = false
    /// Offer Claude Code's status line in Settings, while it isn't installed and the numbers are rate-limited or stale.
    var showsStatusLineHint = false
    let onRefresh: () -> Void
    let onSettings: () -> Void
    let onQuit: () -> Void

    private var isStale: Bool { state.freshness(now: now) == .stale }

    /// A link-styled button that opens Settings.
    @ViewBuilder
    private func settingsLink(_ title: String) -> some View {
        if liveControls {
            Button(title, action: onSettings)
                .buttonStyle(.link).font(.callout)
        } else {
            // ImageRenderer can't draw the link style, so snapshots get its look: accent-colored text.
            Button(action: onSettings) {
                Text(title).font(.callout).foregroundStyle(Palette.pace)
            }
            .buttonStyle(.plain)
        }
    }

    private var workdayHint: some View { settingsLink("Pace by workdays in Settings\u{2026}") }

    private func showsHint(for row: UsageRow) -> Bool {
        state.isSpendOnly && showsWorkdayHint && row.spendPacing?.usesWorkTime == false && row.spendPace(now: now) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let problem = state.visibleProblem(now: now) { banner(problem) }
            VStack(alignment: .leading, spacing: 8) {
                content
                if showsStatusLineHint, state.suggestsStatusLine(now: now) {
                    settingsLink("Keep usage current in Settings\u{2026}")
                }
            }
            Divider()
            footer
        }
        .padding(12)
        .frame(width: 280)
    }

    private func banner(_ problem: FetchProblem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Palette.warning)
            Text(problem.message).font(.callout).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.warning.opacity(0.14)))
    }

    @ViewBuilder
    private var content: some View {
        if !state.rows.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(state.rows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        RowView(row: row, now: now, timeZone: timeZone, locale: locale, isStale: isStale, backdrop: backdrop)
                        // Outside the row's combined accessibility element, so VoiceOver can reach the button.
                        if showsHint(for: row) { workdayHint }
                    }
                }
            }
        } else if state.dataAt != nil {
            Text("No usage limits reported for this account.").font(.callout).foregroundStyle(Palette.quiet)
        } else if let waiting = state.rateLimitedNoDataText(now: now, timeZone: timeZone, locale: locale) {
            Text(waiting).font(.callout).foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        } else if state.problem == nil {
            HStack(spacing: 8) {
                if liveControls { ProgressView().controlSize(.small) }
                Text("Loading usage…").font(.callout).foregroundStyle(Palette.quiet)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text(state.updatedText(now: now, timeZone: timeZone, locale: locale))
                .font(.caption).foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Spacer(minLength: 0)
            refreshButton
            settingsButton
            Button(action: onQuit) {
                Text("Quit").font(.caption).foregroundStyle(Palette.quiet).fixedSize()
                    .padding(.horizontal, 4).padding(.vertical, 3)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q")
            .accessibilityLabel("Quit Pacebar")
        }
    }

    @ViewBuilder
    private var settingsButton: some View {
        if liveControls {
            Button(action: onSettings) {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Settings (⌘,)")
            .keyboardShortcut(",")
            .accessibilityLabel("Settings")
        } else {
            Button(action: onSettings) {
                Image(systemName: "gearshape").modifier(FooterButtonLook())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
    }

    @ViewBuilder
    private var refreshButton: some View {
        if liveControls {
            Button(action: onRefresh) {
                if state.isFetching {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Refresh (⌘R)")
            .keyboardShortcut("r")
            .disabled(state.isFetching)
            .accessibilityLabel("Refresh")
        } else {
            // ImageRenderer can't draw the system bordered style, so snapshots get a drawn face.
            Button(action: onRefresh) {
                Image(systemName: "arrow.clockwise").modifier(FooterButtonLook())
            }
            .buttonStyle(.plain)
            .disabled(state.isFetching)
            .accessibilityLabel("Refresh")
        }
    }
}

/// A drawn button face for snapshots, standing in for the bordered style.
struct FooterButtonLook: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.caption)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6).fill(Palette.track))
    }
}

/// A bar with an optional pace notch at the share of the window that has elapsed.
struct BarView: View {
    let fraction: Double
    let color: Color
    var fillOpacity = 1.0
    var notch: Double?
    var gapColor = Color(nsColor: .windowBackgroundColor)

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track).frame(height: 6)
                Capsule().fill(color).opacity(fillOpacity)
                    .frame(width: geo.size.width * min(max(fraction, 0), 1), height: 6)
                if let notch {
                    // A gap in the backdrop color keeps the notch visible when the accent
                    // color matches the fill (graphite, orange, or red).
                    ZStack {
                        // The gap is the bar's height, so it only cuts the bar and never shows against the popover material.
                        // At the very start the notch sits on the bar's end cap, where a gap would only bite the bar's first pixels.
                        if geo.size.width * notch >= 3 { Rectangle().fill(gapColor).frame(width: 6, height: 6) }
                        Rectangle().fill(Palette.pace).frame(width: 2, height: 12)
                    }
                    .offset(x: min(max(geo.size.width * notch - 3, 0), geo.size.width - 6))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}

struct RowView: View {
    let row: UsageRow
    let now: Date
    let timeZone: TimeZone
    let locale: Locale
    let isStale: Bool
    let backdrop: Color

    var body: some View {
        let reset = row.hasReset(now: now)
        // Stale numbers carry no pace tint: the clock has moved on from what they measured.
        let level = isStale ? (reset ? .normal : row.level) : row.displayLevel(now: now)
        // The notch is a clock reading, so it stays on stale numbers; the tint and projection need fresh ones.
        let notch = reset ? nil : row.pace(now: now)?.elapsedFraction
        let quietPercent = isStale || reset
        let spend = row.spendPace(now: now)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.title).font(.body).foregroundStyle(Palette.ink)
                Spacer()
                if !reset && !row.isBlocked { LevelSymbol(level: level).font(.callout) }
                Text(row.percentText)
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(quietPercent ? Palette.quiet : Palette.ink)
            }
            BarView(
                fraction: row.percent / 100,
                color: reset ? Palette.quiet : Palette.color(for: level),
                fillOpacity: isStale ? 0.4 : 1,
                notch: notch,
                gapColor: backdrop
            )
            if let spend, !reset {
                spendLines(spend, level: level)
            } else {
                lines(reset: reset)
            }
            if !isStale, let projection = row.projection(now: now, timeZone: timeZone, locale: locale) {
                HStack(alignment: .top, spacing: 6) {
                    if projection.isAhead { LevelSymbol(level: level).font(.callout) }
                    Text(projection.text).foregroundStyle(projection.isAhead ? Palette.ink : Palette.quiet)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout.monospacedDigit())
            }
            if !row.isSpend, let detail = row.detail {
                Text(detail).font(.caption).foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.accessibilityLabel(now: now, timeZone: timeZone, locale: locale, isStale: isStale))
    }

    /// The lines of a dollar-paced row: the money, what is left today against the pace, and the reset.
    @ViewBuilder
    private func spendLines(_ spend: SpendPace, level: Level) -> some View {
        Text(SpendText.moneyLine(spend, locale: locale)).font(.callout.monospacedDigit()).foregroundStyle(isStale ? Palette.quiet : Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
        if row.isBlocked {
            HStack(alignment: .top, spacing: 6) {
                LevelSymbol(level: .critical)
                Text(SpendText.resetLine(resetsAt: spend.resetsAt, now: now, timeZone: timeZone, locale: locale, blocked: true))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.body.weight(.semibold).monospacedDigit())
            .foregroundStyle(Palette.ink)
        } else {
            // Stale numbers keep the pace line, quiet like the stale percent. The over-pace symbol and the forecast wait for fresh ones.
            let line = SpendText.paceLine(spend, now: now, locale: locale, isStale: isStale)
            HStack(alignment: .top, spacing: 6) {
                if line.isOver && !isStale { LevelSymbol(level: level) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.primary)
                    if let secondary = line.secondary { Text(secondary) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .font(.callout.monospacedDigit())
            .foregroundStyle(isStale ? Palette.quiet : Palette.ink)
            Text(SpendText.resetLine(resetsAt: spend.resetsAt, now: now, timeZone: timeZone, locale: locale, blocked: false))
                .font(.callout.monospacedDigit()).foregroundStyle(Palette.quiet)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func lines(reset: Bool) -> some View {
        let caption = ResetText.caption(resetsAt: row.resetsAt, now: now, timeZone: timeZone, locale: locale, monthScale: row.isMonthScale)
        if row.isBlocked && !reset {
            HStack(alignment: .top, spacing: 6) {
                LevelSymbol(level: .critical)
                Text(ResetText.blocked(resetsAt: row.resetsAt, now: now, timeZone: timeZone, locale: locale, monthScale: row.isMonthScale))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.body.weight(.semibold).monospacedDigit())
            .foregroundStyle(Palette.ink)
        } else if row.isSpend {
            if let detail = row.detail {
                Text(detail).font(.callout.monospacedDigit()).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let caption {
                Text(caption).font(.callout.monospacedDigit()).foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if let caption {
            Text(caption).font(.callout.monospacedDigit()).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct MenuContent: View {
    let store: UsageStore
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            PopoverView(
                state: store.state, now: context.date, timeZone: .current, locale: .current,
                showsWorkdayHint: !store.settingsSeen, showsStatusLineHint: store.suggestsStatusLine,
                onRefresh: { Task { await store.refresh(.explicit) } },
                onSettings: {
                    dismiss()
                    NSApp.activate()
                    openSettings()
                },
                onQuit: { NSApp.terminate(nil) }
            )
        }
        .onAppear {
            store.checkDaysOffFile()
            store.refreshIfOlder(than: 60)
        }
    }
}

/// The menu bar item. Its image depends on the appearance, so it re-renders when that changes.
struct MenuBarLabel: View {
    let store: UsageStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let model = store.state.label(now: store.clock)
        Image(nsImage: LabelImage.render(model, scheme: scheme))
            .accessibilityLabel(model.accessibilityText)
            .task(id: model.help) { StatusItemTooltip.set(model.help) }
    }
}

/// MenuBarExtra ignores `.help` on its label, so the tooltip goes on the status item's
/// button directly. This app has a single status item.
@MainActor
enum StatusItemTooltip {
    static func set(_ text: String) {
        for window in NSApp.windows where window.className.contains("NSStatusBarWindow") {
            if let button = statusButton(in: window.contentView) {
                button.toolTip = text
                return
            }
        }
    }

    private static func statusButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let button = view as? NSStatusBarButton { return button }
        for subview in view.subviews {
            if let button = statusButton(in: subview) { return button }
        }
        return nil
    }
}
