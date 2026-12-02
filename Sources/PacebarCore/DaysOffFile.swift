import Foundation

/// Days off kept in a plain text file that the user, or Claude Code, edits. One entry per line:
/// `2027-11-25`, or an inclusive range `2027-11-25..2027-11-26`, then optional whitespace and a label.
/// Blank lines and lines starting with `#` are ignored.
public enum DaysOffFile {
    public struct Entry: Hashable, Sendable {
        public var range: DayOffRange
        public var label: String?

        public init(range: DayOffRange, label: String? = nil) {
            self.range = range
            self.label = label
        }
    }

    /// A line that couldn't be read, with its 1-based number and its trimmed text.
    public struct LineError: Hashable, Sendable {
        public var line: Int
        public var text: String

        public init(line: Int, text: String) {
            self.line = line
            self.text = text
        }
    }

    /// What was read from the file, and the modification date it was read at.
    public struct Contents: Equatable, Sendable {
        public var entries: [Entry]
        public var errors: [LineError]
        /// Nil when the file doesn't exist.
        public var modified: Date?
        /// The message for a file that exists but couldn't be read.
        public var readError: String?

        public init(entries: [Entry] = [], errors: [LineError] = [], modified: Date? = nil, readError: String? = nil) {
            self.entries = entries
            self.errors = errors
            self.modified = modified
            self.readError = readError
        }

        public static let missing = Contents()

        public var exists: Bool { modified != nil }
        public var ranges: [DayOffRange] { entries.map(\.range) }
    }

    /// Bad lines are skipped and reported; every other line still counts.
    public static func parse(_ text: String) -> (entries: [Entry], errors: [LineError]) {
        let body = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        var entries: [Entry] = []
        var errors: [LineError] = []
        // A CRLF is one Character, so it splits like a plain newline.
        let lines = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        for (index, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if let entry = entry(from: line) {
                entries.append(entry)
            } else {
                errors.append(LineError(line: index + 1, text: line))
            }
        }
        return (entries, errors)
    }

    private static func entry(from line: String) -> Entry? {
        let split = line.firstIndex(where: \.isWhitespace) ?? line.endIndex
        let token = line[..<split]
        let rest = line[split...].trimmingCharacters(in: .whitespaces)
        // "2027-01-01 .. 2027-01-05" or "2027-01-01 to 2027-01-05" would otherwise read as one day with a label.
        guard !looksLikeAnotherDate(rest) else { return nil }
        let label = rest.isEmpty ? nil : rest
        let ends = token.components(separatedBy: "..")
        guard let first = ends.first.flatMap(realDay), ends.count <= 2 else { return nil }
        let last = ends.count == 2 ? realDay(ends[1]) : first
        guard let last, first <= last else { return nil }
        return Entry(range: DayOffRange(first: first, last: last), label: label)
    }

    /// A label that starts with a range separator and a date, or with a date. Such a line is a range written
    /// the wrong way, and a single day with a label that is a date would hide it.
    private static func looksLikeAnotherDate(_ label: String) -> Bool {
        if label.hasPrefix("..") { return true }
        var rest = Substring(label)
        if let first = rest.first, "-\u{2013}\u{2014}".contains(first) {
            rest = rest.dropFirst()
        } else if rest.lowercased().hasPrefix("to"), rest.dropFirst(2).first?.isWhitespace == true {
            rest = rest.dropFirst(2)
        }
        let token = rest.drop(while: \.isWhitespace).prefix(10)
        return token.count == 10 && token.enumerated().allSatisfy { index, character in
            index == 4 || index == 7 ? character == "-" : character.isASCII && character.isNumber
        }
    }

    /// Unlike `LocalDate(string:)`, which only checks the shape, this rejects Feb 30.
    private static func realDay(_ text: String) -> LocalDate? {
        guard let date = LocalDate(string: text), date.year >= 1,
              let start = date.startOfDay(in: TimeZone(identifier: "UTC")!)
        else { return nil }
        // Calendar rolls an impossible day into the next month, so the round trip tells.
        return LocalDate(start, calendar: utcCalendar) == date ? date : nil
    }

    private static var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// `$XDG_CONFIG_HOME/pacebar/days-off.txt` when that variable is an absolute path, else `~/.config/pacebar/days-off.txt`.
    public static func url(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let base: URL
        if let xdg = environment["XDG_CONFIG_HOME"], xdg.hasPrefix("/") {
            base = URL(fileURLWithPath: xdg, isDirectory: true)
        } else {
            base = home.appendingPathComponent(".config", isDirectory: true)
        }
        return base.appendingPathComponent("pacebar", isDirectory: true).appendingPathComponent("days-off.txt")
    }

    /// The path with the home directory shown as `~`.
    public static func displayPath(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let path = url.path
        let prefix = home.path.hasSuffix("/") ? home.path : home.path + "/"
        return path.hasPrefix(prefix) ? "~/" + path.dropFirst(prefix.count) : path
    }

    /// Instructions to paste into Claude: find the holidays and time off, then write them in the file's format.
    public static func claudePrompt(path: String) -> String {
        """
        Find my company holidays and my time off (PTO, vacation, out-of-office days) from today through the \
        next 12 months, and add them to my Pacebar days-off file at \(path). Look in whatever you can reach: \
        my work calendar (all-day holiday and out-of-office events), my email (time-off approvals, holiday \
        schedule announcements), and company docs, wiki, or HR pages. Only add dates you found in a source. \
        If you can't find the company's holiday list or can't confirm a date, ask me instead of guessing.

        Create the file if it's missing, and keep everything already in it. Add one line per day off: \
        YYYY-MM-DD for a single day, or YYYY-MM-DD..YYYY-MM-DD for consecutive days (both ends included), \
        then two spaces and a short label. Put company holidays under a "# Company holidays YYYY" comment \
        and time off under "# PTO". Skip dates the file already covers. If you can't edit files on my Mac, \
        reply with only the lines to add, in one code block, so I can paste them into the file myself.

        When you're done, list the lines you added and where you found each one.
        """
    }

    /// The file's modification date, following a symlink to its target. Nil when there is no such file.
    public static func modificationDate(at url: URL) -> Date? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        return attributes?[.modificationDate] as? Date
    }

    /// A missing file is no entries. An unreadable one is no entries too, with the reason in `readError`.
    public static func load(at url: URL) -> Contents {
        // The date comes first: an edit between the two reads then shows up as a newer date on the next check.
        guard let modified = modificationDate(at: url) else { return .missing }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return Contents(modified: modified, readError: "Couldn't read \(url.lastPathComponent): \(error.localizedDescription)")
        }
        let parsed = parse(String(decoding: data, as: UTF8.self))
        return Contents(entries: parsed.entries, errors: parsed.errors, modified: modified)
    }

    /// Whether `current` is out of date given the file's modification date now (nil when it doesn't exist):
    /// the file appeared, vanished, or was edited, or it exists but the last read failed, so every check retries it.
    public static func needsReload(current: Contents, modifiedNow modified: Date?) -> Bool {
        modified != current.modified || (modified != nil && current.readError != nil)
    }

    /// A script for Terminal that starts Claude Code in `directory` with `prompt` waiting in the input box,
    /// so the user reviews it and presses Enter to send it.
    /// The quoted heredoc passes the prompt through without any shell expansion.
    public static func claudeCodeScript(prompt: String, directory: String) -> String {
        """
        #!/bin/zsh
        cd \(shellQuoted(directory)) || exit 1
        if ! command -v claude >/dev/null 2>&1; then
          echo "Claude Code isn't installed or isn't on your PATH. Install it, then try again."
          exit 1
        fi
        exec claude --prefill "$(cat <<'PACEBAR_PROMPT'
        \(prompt)
        PACEBAR_PROMPT
        )"

        """
    }

    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The comment a file created from Settings starts with. It shows the format and parses as no entries.
    public static let seed = "# One day off per line: 2027-11-25 Thanksgiving, or 2027-12-24..2027-12-31 Winter break\n"

    /// Creates the directory and a file holding `seed` when there is no file yet, and leaves an existing one alone.
    public static func createIfMissing(at url: URL) throws {
        guard !FileManager.default.fileExists(atPath: url.resolvingSymlinksInPath().path) else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(seed.utf8).write(to: url, options: .withoutOverwriting)
    }
}
