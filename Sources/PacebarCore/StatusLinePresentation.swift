import Foundation

/// What the Settings "Claude Code status line" section says and offers, decided apart from the view so the
/// wording and the states can be tested.
public struct StatusLinePresentation: Equatable, Sendable {
    public enum Indicator: Equatable, Sendable {
        /// Usage is arriving: a green dot.
        case receiving
        /// Installed and quiet: a gray dot.
        case idle
        /// Something needs attention: the warning triangle.
        case warning
        /// Not installed: no mark.
        case none
    }

    public enum Action: Equatable, Sendable {
        case install, update, remove, openSettings, copyCommand
    }

    public var indicator: Indicator
    public var title: String
    public var subtitle: String?
    /// In display order, with the primary action last.
    public var actions: [Action]
    /// The footer's paragraphs. With `location` they run to three lines at most.
    public var footer: [String]
    /// The file Install edits, as a last footer line. A long path wraps to a second line.
    public var location: String?
    /// A failed edit, which takes the footer's place.
    public var failure: String?
    /// The Install or Update button's tooltip: the exact command it writes.
    public var installHelp: String?

    public struct Input: Sendable {
        public var setup: StatusLineSetup
        /// The newest reading's observation time, which is when the last reply came.
        public var lastReply: Date?
        public var now: Date
        public var timeZone: TimeZone
        public var locale: Locale
        /// The settings file Install edits, with `~` for the home directory. A symlink shows its target.
        public var settingsPath: String
        /// The folder the settings file is linked from, when it is a link.
        public var linkedFrom: String?
        /// The Pacebar copy the status line should run, shown as an app or as the executable.
        public var appPath: String
        /// The command Install writes. Copy Command copies it inside a `"statusLine"` entry.
        public var command: String
        /// Whether the account has monthly spend or model-scoped weeks, which the status line doesn't carry. The
        /// Receiving footer says they still come from the usage service.
        public var hasSpend: Bool
        public var hasModelWeeks: Bool
        public var error: String?
        /// The settings file's modification date, nil when there is no file.
        public var settingsModified: Date?
        /// The failed edit left the user a command to add by hand.
        public var errorOffersCopy: Bool

        public init(
            setup: StatusLineSetup, lastReply: Date?, now: Date, timeZone: TimeZone = .current, locale: Locale = .current,
            settingsPath: String, linkedFrom: String? = nil, appPath: String, command: String, hasSpend: Bool = false,
            hasModelWeeks: Bool = false, error: String? = nil, settingsModified: Date? = nil, errorOffersCopy: Bool = false
        ) {
            self.setup = setup
            self.lastReply = lastReply
            self.now = now
            self.timeZone = timeZone
            self.locale = locale
            self.settingsPath = settingsPath
            self.linkedFrom = linkedFrom
            self.appPath = appPath
            self.command = command
            self.hasSpend = hasSpend
            self.hasModelWeeks = hasModelWeeks
            self.error = error
            self.settingsModified = settingsModified
            self.errorOffersCopy = errorOffersCopy
        }
    }

    private static func uncoveredFooter(spend: Bool, modelWeeks: Bool) -> [String] {
        switch (spend, modelWeeks) {
        case (true, true): ["Spend and model weeks still update every 10 minutes."]
        case (true, false): ["Spend still updates every 10 minutes."]
        case (false, true): ["Model weeks still update every 10 minutes."]
        case (false, false): []
        }
    }

    public static func make(_ input: Input) -> StatusLinePresentation {
        let fresh = Polling.feedIsFresh(observedAt: input.lastReply, now: input.now)
        let lastReply = input.lastReply.map {
            "Last reply \(ResetText.clock($0, now: input.now, timeZone: input.timeZone, locale: input.locale))"
        }
        var result: StatusLinePresentation
        switch input.setup.install {
        case .invalidSettings(let location):
            result = StatusLinePresentation(
                indicator: .warning, title: "settings.json isn't valid JSON", subtitle: location.map { "Problem around \($0)" },
                actions: [.openSettings], footer: ["Claude Code can't read it either. Pacebar checks again when you save it."]
            )
        case .moved:
            result = StatusLinePresentation(
                indicator: .warning, title: "Pacebar moved", subtitle: "The status line runs the old copy",
                actions: [.remove, .update], footer: ["Update points it at \(input.appPath)."],
                installHelp: "Sets statusLine to \(input.command)"
            )
        case .installed:
            if fresh {
                result = StatusLinePresentation(
                    indicator: .receiving, title: "Receiving usage", subtitle: lastReply, actions: [.remove],
                    footer: Self.uncoveredFooter(spend: input.hasSpend, modelWeeks: input.hasModelWeeks)
                )
            } else if input.setup.hooksDisabled {
                result = StatusLinePresentation(
                    indicator: .warning, title: "Installed", subtitle: "Claude Code's disableAllHooks setting is on",
                    actions: [.remove], footer: ["Claude Code runs no status line while it's on."]
                )
            } else if let lastReply {
                result = StatusLinePresentation(indicator: .idle, title: "Installed", subtitle: lastReply, actions: [.remove], footer: [])
            } else {
                result = StatusLinePresentation(
                    indicator: .idle, title: "Installed", subtitle: "Waiting for a reply in Claude Code\u{2026}", actions: [.remove],
                    footer: ["Usage arrives with your next reply in any session. API keys and some Team and Enterprise seats don't send it."]
                )
            }
        case .notInstalled(let other):
            // A reading older than the settings file doesn't count: right after Remove, the last reading is still fresh.
            let newerThanSettings = input.lastReply.map { reply in input.settingsModified.map { reply > $0 } ?? true } ?? false
            if fresh && newerThanSettings {
                // Claude Code is running Pacebar's command from somewhere Settings can't see, such as a hand-written setup.
                result = StatusLinePresentation(
                    indicator: .receiving, title: "Receiving usage", subtitle: lastReply, actions: [],
                    footer: ["Claude Code is already sending usage to Pacebar."]
                )
            } else {
                let linked = input.linkedFrom != nil
                let intro = other == nil
                    ? "Keeps usage current with a \u{201C}5h 42% \u{00B7} wk 18%\u{201D} status line."
                    : "Keeps usage current. Your own status line stays as it is."
                let edits = "Backs up and edits \(input.settingsPath)" + (input.linkedFrom.map { " (linked from \($0))" } ?? "")
                result = StatusLinePresentation(
                    indicator: .none, title: "Not installed", subtitle: nil, actions: linked ? [.copyCommand, .install] : [.install],
                    footer: [intro], location: edits,
                    installHelp: other.map { "Runs Pacebar, then your command: \($0)" } ?? "Sets statusLine to \(input.command)"
                )
            }
        }
        if let error = input.error {
            result.failure = error
            result.footer = []
            result.location = nil
            if input.errorOffersCopy, !result.actions.contains(.copyCommand) { result.actions.insert(.copyCommand, at: 0) }
        }
        return result
    }
}
