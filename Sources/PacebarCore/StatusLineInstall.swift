import Foundation

public enum ClaudeSettings {
    /// `<config dir>/settings.json`, where the config dir is `$CLAUDE_CONFIG_DIR` when that is an absolute path
    /// and `~/.claude` otherwise.
    public static func url(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let base: URL
        if let dir = environment["CLAUDE_CONFIG_DIR"], dir.hasPrefix("/") {
            base = URL(fileURLWithPath: dir, isDirectory: true)
        } else {
            base = home.appendingPathComponent(".claude", isDirectory: true)
        }
        return base.appendingPathComponent("settings.json")
    }
}

/// The command string Pacebar puts in `statusLine.command`, and how to read one back.
public enum StatusLineCommand {
    static func quoted(_ text: String) -> String { DaysOffFile.shellQuoted(text) }

    /// `'<exe>' --statusline`. When the user already has a status line, Pacebar's command becomes a wrapper that
    /// feeds the same input to Pacebar (output discarded) and then to the old command, whose output and exit code
    /// pass through. The old command still runs if Pacebar is gone. `$(cat)` strips the trailing newline, and the
    /// `\n` in each `printf` puts it back, so a script that reads a line still gets one.
    public static func make(executable: String, chaining previous: String?) -> String {
        let standalone = quoted(executable) + " --statusline"
        guard let previous else { return standalone }
        return "i=$(cat); printf '%s\\n' \"$i\" | " + standalone + " >/dev/null 2>&1; printf '%s\\n' \"$i\" | sh -c " + quoted(previous)
    }

    private static let chainHead = "i=$(cat); printf '%s\\n' \"$i\" | "
    private static let chainMiddle = " >/dev/null 2>&1; printf '%s\\n' \"$i\" | sh -c "
    private static let flag = " --statusline"

    /// The executable and chained command of a command Pacebar wrote, or of a hand-written one: the same
    /// text with an unquoted path that has no spaces. Nil for anything else, and for an executable whose name
    /// isn't `Pacebar`.
    public static func parse(_ command: String) -> (executable: String, previous: String?)? {
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix(chainHead) {
            let rest = Substring(text.dropFirst(chainHead.count))
            guard let (executable, afterExecutable) = unquote(rest), afterExecutable.hasPrefix(flag + chainMiddle) else { return nil }
            let tail = Substring(afterExecutable.dropFirst((flag + chainMiddle).count))
            guard let (previous, leftover) = unquote(tail), leftover.isEmpty, isPacebar(executable) else { return nil }
            return (executable, previous)
        }
        if text.hasPrefix("'") {
            guard let (executable, rest) = unquote(Substring(text)), rest == flag, isPacebar(executable) else { return nil }
            return (executable, nil)
        }
        // The form without quotes, as a user might type it.
        guard text.hasSuffix(flag) else { return nil }
        let executable = String(text.dropLast(flag.count))
        guard executable.hasPrefix("/"), !executable.contains(where: \.isWhitespace), isPacebar(executable) else { return nil }
        return (executable, nil)
    }

    private static func isPacebar(_ executable: String) -> Bool {
        executable.hasPrefix("/") && URL(fileURLWithPath: executable).lastPathComponent == "Pacebar"
    }

    /// Reads one shell-quoted word, which is `'chunk'` repeated with `\'` between the chunks: the inverse of
    /// `quoted`. Returns the word and what follows it.
    private static func unquote(_ text: Substring) -> (String, Substring)? {
        var rest = text
        var word = ""
        while rest.first == "'" {
            rest = rest.dropFirst()
            guard let end = rest.firstIndex(of: "'") else { return nil }
            word += rest[..<end]
            rest = rest[rest.index(after: end)...]
            if rest.hasPrefix("\\'") {
                word += "'"
                rest = rest.dropFirst(2)
            } else {
                break
            }
        }
        return word.isEmpty && rest.count == text.count ? nil : (word, rest)
    }
}

/// What Settings knows about the user's `statusLine`.
public struct StatusLineSetup: Equatable, Sendable {
    public enum Install: Equatable, Sendable {
        /// `otherCommand` is the user's own status line command, which Install keeps by chaining to it.
        case notInstalled(otherCommand: String?)
        case installed(chained: Bool)
        /// Pacebar's command points at a copy of Pacebar that isn't the one running.
        case moved
        /// settings.json isn't strict JSON; `location` says where, like "line 12, column 3".
        case invalidSettings(location: String?)
    }

    public var install: Install
    /// Claude Code's `disableAllHooks` setting is on, so it runs no status line.
    public var hooksDisabled: Bool

    public init(install: Install, hooksDisabled: Bool = false) {
        self.install = install
        self.hooksDisabled = hooksDisabled
    }

    public static let missing = StatusLineSetup(install: .notInstalled(otherCommand: nil))
}

public enum StatusLineInstall {
    public enum Action: Equatable, Sendable {
        case install, remove
    }

    public enum Failure: Error, Equatable, Sendable {
        case invalidJSON, changedDuringEdit, unsafeEdit, io(String)

        public func message(path: String) -> String {
            switch self {
            case .invalidJSON: "\(path) isn't valid JSON, so Pacebar left it alone."
            case .changedDuringEdit: "\(path) changed while Pacebar was editing it. Try again."
            case .unsafeEdit: "Pacebar couldn't edit \(path) safely, so it left it alone. Copy the entry and add it to the file yourself."
            case .io(let reason): "Couldn't update \(path): \(reason)"
            }
        }
    }

    // MARK: Which Pacebar

    /// The path Claude Code should run. A Homebrew Cellar path changes with every upgrade, so it maps to the
    /// stable `opt` path when that exists. The `./install.sh` copy in `~/Applications` is already stable.
    public static func executablePath(
        for url: URL, fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String {
        let path = url.resolvingSymlinksInPath().path
        let parts = path.components(separatedBy: "/Cellar/pacebar/")
        if parts.count == 2, let slash = parts[1].firstIndex(of: "/") {
            let opt = parts[0] + "/opt/pacebar" + parts[1][slash...]
            if fileExists(opt) { return opt }
        }
        return path
    }

    // MARK: Reading

    /// What settings.json says about the status line. A missing file is not installed.
    public static func inspect(_ data: Data?, executable: String) -> StatusLineSetup {
        guard let data else { return .missing }
        let bytes = [UInt8](data)
        // An empty file, or one with only whitespace, has no status line and nothing wrong. Install fills it in.
        if bytes.allSatisfy({ [0x20, 0x09, 0x0A, 0x0D].contains($0) }) { return .missing }
        if let invalid = SettingsJSON.validate(bytes) {
            return StatusLineSetup(install: .invalidSettings(location: invalid.location))
        }
        guard let settings = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return StatusLineSetup(install: .invalidSettings(location: nil))
        }
        let hooksDisabled = settings["disableAllHooks"] as? Bool == true
        let statusLine = settings["statusLine"] as? [String: Any]
        guard let command = statusLine?["command"] as? String else {
            return StatusLineSetup(install: .notInstalled(otherCommand: nil), hooksDisabled: hooksDisabled)
        }
        guard let parsed = StatusLineCommand.parse(command) else {
            return StatusLineSetup(install: .notInstalled(otherCommand: command), hooksDisabled: hooksDisabled)
        }
        let current = parsed.executable == executable && statusLine?["type"] as? String == "command"
        return StatusLineSetup(install: current ? .installed(chained: parsed.previous != nil) : .moved, hooksDisabled: hooksDisabled)
    }

    /// The command Install or Update would write: Pacebar's alone, or chained to the status line already there.
    public static func commandToInstall(settings data: Data?, executable: String) -> String {
        let settings = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        guard let current = (settings?["statusLine"] as? [String: Any])?["command"] as? String else {
            return StatusLineCommand.make(executable: executable, chaining: nil)
        }
        if let parsed = StatusLineCommand.parse(current) { return StatusLineCommand.make(executable: executable, chaining: parsed.previous) }
        return StatusLineCommand.make(executable: executable, chaining: current)
    }

    // MARK: Editing

    /// The settings text with Pacebar's status line installed or removed, changing only that member. Nil means
    /// nothing needs to change. A missing or blank file is created with just the status line.
    public static func edited(_ text: String?, action: Action, executable: String) -> Result<String?, Failure> {
        let standard = SettingsJSON.Style.standard
        guard let text, !text.allSatisfy(\.isWhitespace) else {
            guard action == .install else { return .success(nil) }
            let fresh = SettingsJSON.commandObject(StatusLineCommand.make(executable: executable, chaining: nil), style: standard)
            return .success("{\n  \"statusLine\": \(fresh)\n}\n")
        }
        let bytes = Array(text.utf8)
        guard SettingsJSON.validate(bytes) == nil, let root = SettingsJSON.root(bytes),
              let old = (try? JSONSerialization.jsonObject(with: Data(bytes))) as? [String: Any]
        else { return .failure(.invalidJSON) }
        let members = SettingsJSON.members(bytes, objectAt: root)
        let style = SettingsJSON.style(bytes, root: root, members: members)
        let index = members.lastIndex { $0.key == "statusLine" }

        let result: String
        var intent: Intent
        var keepsOtherKeys = false
        var requiresCommandType = false
        switch action {
        case .install:
            guard let index else {
                let command = StatusLineCommand.make(executable: executable, chaining: nil)
                result = SettingsJSON.inserting(
                    bytes, root: root, members: members, key: "statusLine", value: SettingsJSON.commandObject(command, style: style), style: style
                )
                intent = .command(command)
                break
            }
            let statusLine = old["statusLine"] as? [String: Any]
            let current = statusLine?["command"] as? String
            let parsed = current.flatMap(StatusLineCommand.parse)
            let command = StatusLineCommand.make(executable: executable, chaining: parsed != nil ? parsed?.previous : current)
            intent = .command(command)
            if let current, let valueIndex = commandMember(bytes, of: members[index]) {
                // A string command is chained onto whatever its `type` says, and `type` becomes "command".
                let typeIsCommand = statusLine?["type"] as? String == "command"
                if current == command && typeIsCommand { return .success(nil) }
                let replaced = SettingsJSON.replacing(bytes, valueIndex.valueStart, valueIndex.valueEnd, with: SettingsJSON.literal(command))
                result = typeIsCommand ? replaced : settingTypeToCommand(replaced)
                keepsOtherKeys = true
                requiresCommandType = true
            } else {
                // Not a command object: the whole value is replaced, keeping a chained command Pacebar wrote.
                let keep = parsed?.previous
                let fresh = StatusLineCommand.make(executable: executable, chaining: keep)
                intent = .command(fresh)
                result = SettingsJSON.replacing(
                    bytes, members[index].valueStart, members[index].valueEnd, with: SettingsJSON.commandObject(fresh, style: style)
                )
            }
        case .remove:
            guard let index, let current = (old["statusLine"] as? [String: Any])?["command"] as? String,
                  let parsed = StatusLineCommand.parse(current)
            else { return .success(nil) }
            if let previous = parsed.previous, let member = commandMember(bytes, of: members[index]) {
                result = SettingsJSON.replacing(bytes, member.valueStart, member.valueEnd, with: SettingsJSON.literal(previous))
                intent = .command(previous)
                keepsOtherKeys = true
            } else if parsed.previous != nil {
                return .failure(.unsafeEdit)
            } else {
                result = SettingsJSON.removing(bytes, root: root, members: members, at: index)
                intent = .absent
            }
        }
        return isSafe(old: old, new: result, intent: intent, keepsOtherKeys: keepsOtherKeys, requiresCommandType: requiresCommandType) ? .success(result) : .failure(.unsafeEdit)
    }

    /// Sets the `type` of the `statusLine` object in `text` to "command", replacing its value or adding the member.
    /// `text` is the edited text, in which the statusLine member is known to be an object.
    private static func settingTypeToCommand(_ text: String) -> String {
        let bytes = Array(text.utf8)
        guard let root = SettingsJSON.root(bytes),
              let member = SettingsJSON.members(bytes, objectAt: root).last(where: { $0.key == "statusLine" }),
              bytes[member.valueStart] == UInt8(ascii: "{")
        else { return text }
        let nested = SettingsJSON.members(bytes, objectAt: member.valueStart)
        if let type = nested.last(where: { $0.key == "type" }) {
            return SettingsJSON.replacing(bytes, type.valueStart, type.valueEnd, with: SettingsJSON.literal("command"))
        }
        let style = SettingsJSON.style(bytes, root: member.valueStart, members: nested)
        return SettingsJSON.inserting(
            bytes, root: member.valueStart, members: nested, key: "type", value: SettingsJSON.literal("command"), style: style
        )
    }

    /// The `"statusLine": {...}` member for a settings.json, as valid JSON text to paste in by hand.
    public static func settingsEntry(command: String) -> String {
        "\"statusLine\": " + SettingsJSON.commandObject(command, style: .standard)
    }

    private enum Intent {
        /// `statusLine.command` is this string.
        case command(String)
        case absent
    }

    private static func commandMember(_ bytes: [UInt8], of statusLine: SettingsJSON.Member) -> SettingsJSON.Member? {
        guard bytes[statusLine.valueStart] == UInt8(ascii: "{") else { return nil }
        return SettingsJSON.members(bytes, objectAt: statusLine.valueStart).last { $0.key == "command" }
    }

    /// Parses both texts and checks that only the intended change happened: every other top-level key is equal, a
    /// command replaced in place left the object's other keys equal, and the status line holds the intended command.
    private static func isSafe(old: [String: Any], new text: String, intent: Intent, keepsOtherKeys: Bool, requiresCommandType: Bool) -> Bool {
        let data = Data(text.utf8)
        guard SettingsJSON.validate([UInt8](data)) == nil, let new = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return false }
        var oldRest = old
        var newRest = new
        oldRest["statusLine"] = nil
        newRest["statusLine"] = nil
        guard NSDictionary(dictionary: oldRest).isEqual(to: newRest) else { return false }
        let statusLine = new["statusLine"] as? [String: Any]
        switch intent {
        case .absent:
            return new["statusLine"] == nil
        case .command(let command):
            guard statusLine?["command"] as? String == command else { return false }
            if keepsOtherKeys, var before = old["statusLine"] as? [String: Any], var after = statusLine {
                for key in ["command", "type"] { before[key] = nil; after[key] = nil }
                if requiresCommandType, statusLine?["type"] as? String != "command" { return false }
                return NSDictionary(dictionary: before).isEqual(to: after)
            }
            return statusLine?["type"] as? String == "command"
        }
    }

    // MARK: Writing

    /// Installs or removes the status line in the settings file, writing through a symlink to its target so a
    /// settings file kept in a dotfiles repo stays a symlink. The old bytes are backed up first. Returns whether
    /// anything was written.
    public static func perform(
        _ action: Action, settingsURL: URL, backupsFolder: URL, executable: String, now: Date
    ) -> Result<Bool, Failure> {
        let target = settingsURL.resolvingSymlinksInPath()
        let manager = FileManager.default
        let existed = manager.fileExists(atPath: target.path)
        func read() -> Result<Data?, Failure> {
            guard existed else { return .success(nil) }
            do { return .success(try Data(contentsOf: target)) } catch { return .failure(.io(error.localizedDescription)) }
        }

        // The edit is redone once when the file changes under it, and a second change is an error.
        for _ in 0..<2 {
            let first: Data?
            switch read() {
            case .success(let data): first = data
            case .failure(let failure): return .failure(failure)
            }
            var text: String?
            if let first {
                let decoded = String(decoding: first, as: UTF8.self)
                guard Data(decoded.utf8) == first else { return .failure(.invalidJSON) }
                text = decoded
            }
            let edited: String?
            switch Self.edited(text, action: action, executable: executable) {
            case .success(let value): edited = value
            case .failure(let failure): return .failure(failure)
            }
            guard let edited else { return .success(false) }
            if let first {
                do { try backUp(first, to: backupsFolder, now: now) } catch { return .failure(.io("couldn't back up the file (\(error.localizedDescription))")) }
            }
            guard case .success(let second) = read() else { return .failure(.io("couldn't read the file again")) }
            if second != first { continue }
            do {
                let permissions = existed ? (try? manager.attributesOfItem(atPath: target.path))?[.posixPermissions] : nil
                try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(edited.utf8).write(to: target, options: .atomic)
                if let permissions { try? manager.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path) }
            } catch {
                return .failure(.io(error.localizedDescription))
            }
            return .success(true)
        }
        return .failure(.changedDuringEdit)
    }

    static let backupsKept = 10

    private static func backUp(_ data: Data, to folder: URL, now: Date) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = backupStamp(now)
        var url = folder.appendingPathComponent("settings-\(stamp).json")
        var attempt = 1
        while manager.fileExists(atPath: url.path) {
            attempt += 1
            url = folder.appendingPathComponent("settings-\(stamp)-\(attempt).json")
        }
        try data.write(to: url, options: .withoutOverwriting)
        // Newest first by stamp, then by clash number, since "-2" sorts before ".json" as a plain name.
        let backups = ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap { name -> (name: String, key: String)? in
            guard let key = backupKey(name) else { return nil }
            return (name, key)
        }
        for old in backups.sorted(by: { $0.key > $1.key }).dropFirst(backupsKept) {
            try? manager.removeItem(at: folder.appendingPathComponent(old.name))
        }
    }

    private static func backupStamp(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d%02d%02d-%02d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    /// A sort key for `settings-<stamp>[-<n>].json`, or nil for any other file.
    private static func backupKey(_ name: String) -> String? {
        guard name.hasPrefix("settings-"), name.hasSuffix(".json") else { return nil }
        let middle = name.dropFirst("settings-".count).dropLast(".json".count)
        let parts = middle.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts[0].count == 8, parts[1].count == 6, parts.count <= 3 else { return nil }
        let number = parts.count == 3 ? Int(parts[2]) : 1
        guard let number else { return nil }
        return "\(parts[0])-\(parts[1])-\(String(format: "%06d", number))"
    }
}
