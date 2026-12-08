import AppKit
import PacebarCore
import SwiftUI

private let snapshotTimeZone = Fixtures.timeZone
private let snapshotLocale = Locale(identifier: "en_US")
/// Gregorian with a Sunday-first week in the snapshot zone, whatever the machine's region says.
private let snapshotCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = snapshotTimeZone
    calendar.locale = snapshotLocale
    calendar.firstWeekday = 1
    return calendar
}()

struct SnapshotScene: View {
    let scenario: Fixtures.Scenario
    let scheme: ColorScheme

    var body: some View {
        let state = Fixtures.state(scenario, locale: snapshotLocale)
        VStack(alignment: .trailing, spacing: 6) {
            HStack {
                Spacer()
                RenderedLabel(model: state.label(now: scenario.now), scheme: scheme)
                    .padding(.trailing, 10)
            }
            .frame(height: 24)
            .background(Palette.menuBar(scheme))

            PopoverView(
                state: state, now: scenario.now, timeZone: snapshotTimeZone, locale: snapshotLocale,
                liveControls: false, backdrop: Palette.popover(scheme), showsWorkdayHint: true, showsStatusLineHint: true,
                onRefresh: {}, onSettings: {}, onQuit: {}
            )
            .background(Palette.popover(scheme))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.1), lineWidth: 1))
            .padding(.trailing, 8)
            .padding(.bottom, 12)
        }
        .frame(width: 340)
        .background(Palette.desktop(scheme))
        .environment(\.colorScheme, scheme)
    }
}

/// The label exactly as the live app draws it: the NSImage from `LabelImage.render`, shown
/// at its own point size. A template image takes the menu bar's text color, which
/// white-on-dark and black-on-light stands in for.
struct RenderedLabel: View {
    let model: LabelModel
    let scheme: ColorScheme

    var body: some View {
        let image = LabelImage.render(model, scheme: scheme)
        Image(nsImage: image)
            .renderingMode(image.isTemplate ? .template : .original)
            .foregroundStyle(scheme == .dark ? Color.white : Color.black)
    }
}

/// Every label over a busy gradient, standing in for a translucent menu bar over a wallpaper.
struct LabelSheet: View {
    let scheme: ColorScheme

    private var gradient: LinearGradient {
        scheme == .dark
            ? LinearGradient(colors: [Color(red: 0.05, green: 0.1, blue: 0.3), Color(red: 0.55, green: 0.15, blue: 0.35), Color(red: 0.95, green: 0.55, blue: 0.2)], startPoint: .leading, endPoint: .trailing)
            : LinearGradient(colors: [Color(red: 0.75, green: 0.9, blue: 1), Color(red: 1, green: 0.85, blue: 0.55), Color(red: 0.95, green: 0.45, blue: 0.4)], startPoint: .leading, endPoint: .trailing)
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Fixtures.Scenario.allCases, id: \.self) { scenario in
                HStack {
                    Text(scenario.rawValue).font(.caption).foregroundStyle(scheme == .dark ? Color.white : Color.black)
                    Spacer()
                    RenderedLabel(
                        model: Fixtures.state(scenario, locale: snapshotLocale).label(now: scenario.now),
                        scheme: scheme
                    )
                }
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(gradient)
            }
        }
        .frame(width: 300)
        .environment(\.colorScheme, scheme)
    }
}

/// The label of a spend-only account in every style, in each pace state and stale, over a menu bar strip.
struct SpendLabelSheet: View {
    let scheme: ColorScheme

    private static let columns: [(title: String, scenario: Fixtures.Scenario)] = [
        ("under", .spendUnderPace), ("on pace", .spendOnPace), ("over", .spendOverPace), ("weekend", .spendWeekend),
        ("spent today", .spendSpentToday), ("off hours, ahead", .spendOffHoursAhead), ("stale", .spendStale),
    ]
    private static let names: [SpendLabelStyle: String] = [
        .dollars: "dollars", .pace: "pace", .signed: "signed", .leftToday: "leftToday", .percentAndPace: "percentAndPace",
    ]
    private static let nameWidth: CGFloat = 110
    private static let cellWidth: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text("").frame(width: Self.nameWidth, alignment: .leading)
                ForEach(Self.columns, id: \.title) { column in
                    Text(column.title).frame(width: Self.cellWidth, alignment: .leading)
                }
            }
            .font(.caption).foregroundStyle(Palette.quiet).frame(height: 20)
            ForEach(SpendLabelStyle.allCases, id: \.self) { style in
                HStack(spacing: 0) {
                    Text(Self.names[style] ?? style.rawValue).font(.caption)
                        .foregroundStyle(scheme == .dark ? Color.white : Color.black)
                        .frame(width: Self.nameWidth, alignment: .leading)
                    ForEach(Self.columns, id: \.title) { column in
                        let state = Fixtures.state(column.scenario, locale: snapshotLocale, spendLabel: style)
                        HStack(spacing: 0) {
                            RenderedLabel(model: state.label(now: column.scenario.now), scheme: scheme)
                            Spacer(minLength: 0)
                        }
                        .frame(width: Self.cellWidth)
                    }
                }
                .frame(height: 24)
                .background(Palette.menuBar(scheme))
            }
        }
        .padding(10)
        .background(Palette.desktop(scheme))
        .environment(\.colorScheme, scheme)
    }
}

/// A Settings form with its own state, so a snapshot can start from any settings.
struct SettingsSample: View {
    @State var settings: PacingSettings
    let hasSpendRow: Bool
    let hasWeeklyRow: Bool
    var isSpendOnly = false
    var file = DaysOffFile.Contents.missing
    /// The status line section's input. A spend-only account has no section unless the status line is installed.
    var statusLine: StatusLinePresentation.Input?

    var body: some View {
        // The paths are fixed so a snapshot never shows the machine's home directory.
        PacingForm(
            settings: $settings, hasSpendRow: hasSpendRow, hasWeeklyRow: hasWeeklyRow, isSpendOnly: isSpendOnly, today: Fixtures.paceNow,
            calendar: snapshotCalendar, locale: snapshotLocale, file: file, filePath: "~/.config/pacebar/days-off.txt",
            statusLine: statusLine.map { StatusLineSectionModel(presentation: StatusLinePresentation.make($0), onAction: { _ in }) }
        )
    }

    /// A status line section input at the fixed snapshot time, for a settings file in the usual place.
    static func statusLineInput(
        _ install: StatusLineSetup.Install, hooksDisabled: Bool = false, lastReplyAgo: TimeInterval? = nil, linked: Bool = false,
        error: String? = nil, offersCopy: Bool = false
    ) -> StatusLinePresentation.Input {
        let executable = "/Applications/Pacebar.app/Contents/MacOS/Pacebar"
        return StatusLinePresentation.Input(
            setup: StatusLineSetup(install: install, hooksDisabled: hooksDisabled),
            lastReply: lastReplyAgo.map { Fixtures.paceNow.addingTimeInterval(-$0) }, now: Fixtures.paceNow,
            timeZone: snapshotTimeZone, locale: snapshotLocale,
            settingsPath: linked ? "~/dotfiles/claude/settings.json" : "~/.claude/settings.json", linkedFrom: linked ? "~/.claude" : nil,
            appPath: "/Applications/Pacebar.app", command: StatusLineCommand.make(executable: executable, chaining: nil),
            hasSpend: false, hasModelWeeks: false, error: error, errorOffersCopy: offersCopy
        )
    }
}

/// A form image on the desktop color, with a note that the window is drawn inactive.
struct SettingsSheet: View {
    let form: NSImage
    let scheme: ColorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(nsImage: form)
            Text("Rendered as an inactive window: switches that are on draw near-gray.")
                .font(.caption).foregroundStyle(Palette.quiet)
        }
        .padding(16)
        .background(Palette.desktop(scheme))
        .environment(\.colorScheme, scheme)
    }
}

@MainActor
enum Snapshot {
    /// ImageRenderer draws a Form blank, so a Settings form is drawn by an AppKit hosting view in an
    /// offscreen window with the appearance forced.
    static func formImage<V: View>(_ view: V, scheme: ColorScheme) -> NSImage {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let image = NSImage(size: size)
        if let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) {
            rep.size = size
            host.cacheDisplay(in: host.bounds, to: rep)
            image.addRepresentation(rep)
        }
        return image
    }

    static func write(to dir: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            FileHandle.standardError.write(Data("couldn't create \(dir.path): \(error.localizedDescription)\n".utf8))
            return false
        }
        var ok = true
        func save<V: View>(_ view: V, as name: String) {
            let url = dir.appendingPathComponent(name)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let cgImage = renderer.cgImage,
                  let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]),
                  (try? png.write(to: url)) != nil
            else {
                FileHandle.standardError.write(Data("failed to write \(url.path)\n".utf8))
                ok = false
                return
            }
            print(url.path)
        }
        for scenario in Fixtures.Scenario.allCases {
            for (scheme, name) in [(ColorScheme.light, "light"), (ColorScheme.dark, "dark")] {
                save(SnapshotScene(scenario: scenario, scheme: scheme), as: "\(scenario.rawValue)-\(name).png")
            }
        }
        for (scheme, name) in [(ColorScheme.light, "light"), (ColorScheme.dark, "dark")] {
            save(LabelSheet(scheme: scheme), as: "labels-on-wallpaper-\(name).png")
            save(SpendLabelSheet(scheme: scheme), as: "spend-labels-\(name).png")
        }
        // A Pro account has only weekly limits to pace; a spend-only seat has only the monthly row.
        var proSettings = PacingSettings.default
        proSettings.weeklyByWorkTime = true
        let other = SettingsSample.statusLineInput(.notInstalled(otherCommand: "~/.claude/statusline.sh"))
        let installed = StatusLineSetup.Install.installed(chained: true)
        let samples: [(String, SettingsSample)] = [
            ("settings-pro", SettingsSample(settings: proSettings, hasSpendRow: false, hasWeeklyRow: true, statusLine: other)),
            ("settings-spend-only-defaults", SettingsSample(settings: .default, hasSpendRow: true, hasWeeklyRow: false, isSpendOnly: true)),
            ("settings-spend-only-opted-in", SettingsSample(settings: Fixtures.sampleSettings, hasSpendRow: true, hasWeeklyRow: false, isSpendOnly: true)),
            ("settings-days-off-file", SettingsSample(settings: Fixtures.sampleSettings, hasSpendRow: true, hasWeeklyRow: false, isSpendOnly: true, file: Fixtures.sampleDaysOffFile)),
            ("settings-status-line-receiving", SettingsSample(settings: proSettings, hasSpendRow: false, hasWeeklyRow: true, statusLine: SettingsSample.statusLineInput(installed, lastReplyAgo: 40))),
            ("settings-status-line-moved", SettingsSample(settings: proSettings, hasSpendRow: false, hasWeeklyRow: true, statusLine: SettingsSample.statusLineInput(.moved, lastReplyAgo: 3600))),
            ("settings-status-line-invalid", SettingsSample(settings: proSettings, hasSpendRow: false, hasWeeklyRow: true, statusLine: SettingsSample.statusLineInput(.invalidSettings(location: "line 12, column 3")))),
            ("settings-status-line-linked", SettingsSample(
                settings: proSettings, hasSpendRow: false, hasWeeklyRow: true,
                statusLine: SettingsSample.statusLineInput(.notInstalled(otherCommand: nil), linked: true)
            )),
            ("settings-status-line-failed", SettingsSample(
                settings: proSettings, hasSpendRow: false, hasWeeklyRow: true,
                statusLine: SettingsSample.statusLineInput(
                    .notInstalled(otherCommand: nil), error: StatusLineInstall.Failure.unsafeEdit.message(path: "~/.claude/settings.json"), offersCopy: true
                )
            )),
        ]
        for (scheme, name) in [(ColorScheme.light, "light"), (ColorScheme.dark, "dark")] {
            for (file, sample) in samples {
                save(SettingsSheet(form: formImage(sample, scheme: scheme), scheme: scheme), as: "\(file)-\(name).png")
            }
        }
        return ok
    }
}
