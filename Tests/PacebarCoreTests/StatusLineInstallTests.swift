import Foundation
import Testing

@testable import PacebarCore

private let exe = "/opt/homebrew/opt/pacebar/Pacebar.app/Contents/MacOS/Pacebar"
private let ours = StatusLineCommand.make(executable: exe, chaining: nil)
private let now = Fixtures.now
private let enUS = Locale(identifier: "en_US")

/// A settings file as a person keeps one: two-space indent, nesting, and values that would trip a naive scanner.
private let realistic = """
{
  "env": {
    "EDITOR": "vim"
  },
  "permissions": {
    "allow": ["Bash(ls:*)", "Read(//tmp/**)"],
    "deny": []
  },
  "note": "braces { } and a quote \\" and // slashes",
  "caf\u{00E9} e\u{0301}": [1, 2.5e3, null, true],
  "model": "opus"
}

"""

private func edit(_ text: String?, _ action: StatusLineInstall.Action = .install, executable: String = exe) throws -> String? {
    switch StatusLineInstall.edited(text, action: action, executable: executable) {
    case .success(let value): return value
    case .failure(let failure): throw failure
    }
}

private func indented(_ command: String, by indent: String = "  ") -> String {
    "{\n\(indent)\(indent)\"type\": \"command\",\n\(indent)\(indent)\"command\": \(SettingsJSON.literal(command))\n\(indent)}"
}

@Suite struct StatusLineInstallTests {
    // MARK: Inserting

    @Test func insertingChangesOnlyTheEndOfARealisticFile() throws {
        let result = try #require(try edit(realistic))
        let expected = realistic.replacingOccurrences(
            of: "  \"model\": \"opus\"\n}\n",
            with: "  \"model\": \"opus\",\n  \"statusLine\": \(indented(ours))\n}\n"
        )
        #expect(result == expected)
        #expect(result.hasPrefix(realistic.components(separatedBy: "\"model\"")[0]))
    }

    @Test func insertingIntoSmallAndMissingFiles() throws {
        let block = indented(ours)
        #expect(try edit("{}") == "{\n  \"statusLine\": \(block)\n}")
        #expect(try edit(nil) == "{\n  \"statusLine\": \(block)\n}\n")
        #expect(try edit("") == "{\n  \"statusLine\": \(block)\n}\n")
        #expect(try edit("  \n") == "{\n  \"statusLine\": \(block)\n}\n")
        let compact = "{\"type\":\"command\",\"command\":\(SettingsJSON.literal(ours))}"
        #expect(try edit("{\"a\":1}") == "{\"a\":1,\"statusLine\":\(compact)}")
        #expect(try edit("{\"a\" : 1}") == "{\"a\" : 1,\"statusLine\" : {\"type\" : \"command\",\"command\" : \(SettingsJSON.literal(ours))}}")
    }

    @Test func insertingKeepsTabsCrlfAndABom() throws {
        let tabbed = try #require(try edit("{\n\t\"a\": 1\n}\n"))
        #expect(tabbed == "{\n\t\"a\": 1,\n\t\"statusLine\": \(indented(ours, by: "\t"))\n}\n")
        let crlf = try #require(try edit("{\r\n  \"a\": 1\r\n}\r\n"))
        #expect(crlf.hasPrefix("{\r\n  \"a\": 1,\r\n  \"statusLine\": {\r\n    \"type\""))
        #expect(!crlf.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
        let bom = try #require(try edit("\u{FEFF}{\n  \"a\": 1\n}\n"))
        #expect(bom.hasPrefix("\u{FEFF}{\n  \"a\": 1,\n  \"statusLine\""))
    }

    @Test func aMemberAfterTheStatusLineIsLeftAlone() throws {
        let original = "{\n  \"statusLine\": {\"type\": \"command\", \"command\": \"x\"},\n  \"model\": \"opus\"\n}\n"
        let result = try #require(try edit(original))
        #expect(result.hasSuffix(",\n  \"model\": \"opus\"\n}\n"))
    }

    // MARK: Chaining and updating

    @Test func chainingKeepsTheStatusLinesOtherKeysAndRunsTheOldCommand() throws {
        let original = """
        {
          "statusLine": {"type": "command", "command": "~/.claude/statusline.sh", "padding": 2},
          "model": "opus"
        }

        """
        let chained = StatusLineCommand.make(executable: exe, chaining: "~/.claude/statusline.sh")
        #expect(chained == "i=$(cat); printf '%s\\n' \"$i\" | '\(exe)' --statusline >/dev/null 2>&1; printf '%s\\n' \"$i\" | sh -c '~/.claude/statusline.sh'")
        let result = try #require(try edit(original))
        #expect(result == original.replacingOccurrences(of: "\"~/.claude/statusline.sh\"", with: SettingsJSON.literal(chained)))
        let parsed = try #require(StatusLineCommand.parse(chained))
        #expect(parsed.executable == exe && parsed.previous == "~/.claude/statusline.sh")
    }

    @Test func updatingFromAnotherExecutableKeepsThePreviousCommand() throws {
        let old = "/Users/example/Applications/Pacebar.app/Contents/MacOS/Pacebar"
        let chained = StatusLineCommand.make(executable: old, chaining: "echo 'hi' | cat")
        let original = "{\n  \"statusLine\": {\n    \"type\": \"command\",\n    \"command\": \(SettingsJSON.literal(chained)),\n    \"refreshInterval\": 5\n  }\n}\n"
        let result = try #require(try edit(original))
        let expected = StatusLineCommand.make(executable: exe, chaining: "echo 'hi' | cat")
        #expect(result == original.replacingOccurrences(of: SettingsJSON.literal(chained), with: SettingsJSON.literal(expected)))
        // A standalone install that moved is updated the same way.
        let alone = "{\n  \"statusLine\": {\"type\": \"command\", \"command\": \(SettingsJSON.literal(StatusLineCommand.make(executable: old, chaining: nil)))}\n}\n"
        #expect(try edit(alone)?.contains(SettingsJSON.literal(ours)) == true)
    }

    @Test func installingOverTheCurrentInstallChangesNothing() throws {
        let installed = try #require(try edit(realistic))
        #expect(try edit(installed) == nil)
        let chained = try #require(try edit("{\n  \"statusLine\": {\"type\": \"command\", \"command\": \"echo hi\"}\n}\n"))
        #expect(try edit(chained) == nil)
    }

    @Test func aStatusLineThatIsNotACommandObjectIsReplaced() throws {
        let text = try #require(try edit("{\n  \"statusLine\": \"echo hi\",\n  \"a\": 1\n}\n"))
        #expect(text == "{\n  \"statusLine\": \(indented(ours)),\n  \"a\": 1\n}\n")
        let noCommand = try #require(try edit("{\n  \"statusLine\": {\"type\": \"command\"}\n}\n"))
        #expect(noCommand == "{\n  \"statusLine\": \(indented(ours))\n}\n")
    }

    @Test func aStringCommandIsChainedWhateverItsTypeSaysAndTheTypeBecomesCommand() throws {
        let chained = StatusLineCommand.make(executable: exe, chaining: "echo hi")
        let literal = SettingsJSON.literal(chained)
        // No type at all: the member is added after the others.
        let missing = try #require(try edit("{\n  \"statusLine\": {\n    \"command\": \"echo hi\",\n    \"padding\": 2\n  }\n}\n"))
        #expect(missing == "{\n  \"statusLine\": {\n    \"command\": \(literal),\n    \"padding\": 2,\n    \"type\": \"command\"\n  }\n}\n")
        #expect(inspect("{\"statusLine\": {\"command\": \"echo hi\"}}") == StatusLineSetup(install: .notInstalled(otherCommand: "echo hi")))
        #expect(try edit("{\"statusLine\": {\"command\": \"echo hi\"}}") == "{\"statusLine\": {\"command\": \(literal),\"type\": \"command\"}}")
        // A wrong type is replaced in place.
        let wrong = try #require(try edit("{\n  \"statusLine\": {\"type\": \"text\", \"command\": \"echo hi\"}\n}\n"))
        #expect(wrong == "{\n  \"statusLine\": {\"type\": \"command\", \"command\": \(literal)}\n}\n")
        // A command Pacebar wrote keeps its chained command through a wrong type.
        let broken = try #require(try edit("{\n  \"statusLine\": {\"type\": \"text\", \"command\": \(literal)}\n}\n"))
        #expect(broken == "{\n  \"statusLine\": {\"type\": \"command\", \"command\": \(literal)}\n}\n")
        // Once the type is right, installing again changes nothing.
        #expect(try edit(broken) == nil)
    }

    // MARK: Removing

    @Test func removingAfterInstallingGivesBackTheOriginalBytes() throws {
        let files = [
            realistic,
            "{}",
            "{\"a\":1}",
            "{\n\t\"a\": 1\n}\n",
            "{\r\n  \"a\": 1\r\n}\r\n",
            "{\n  \"a\" : 1,\n  \"b\" : {\"c\": [1, 2]}\n}",
            "{\n  \"statusLine\": {\"type\": \"command\", \"command\": \"~/.claude/statusline.sh\", \"padding\": 2},\n  \"model\": \"opus\"\n}\n",
        ]
        for original in files {
            let installed = try #require(try edit(original), "\(original)")
            #expect(try edit(installed, .remove) == original, "\(original)")
        }
    }

    @Test func removingLeavesAStatusLineThatIsNotPacebars() throws {
        #expect(try edit(realistic, .remove) == nil)
        #expect(try edit("{\n  \"statusLine\": {\"type\": \"command\", \"command\": \"echo hi\"}\n}\n", .remove) == nil)
        #expect(try edit(nil, .remove) == nil)
        // The command was moved but is still Pacebar's, so Remove still finds it.
        let elsewhere = StatusLineCommand.make(executable: "/Users/example/Applications/Pacebar.app/Contents/MacOS/Pacebar", chaining: nil)
        let text = "{\n  \"a\": 1,\n  \"statusLine\": {\"type\": \"command\", \"command\": \(SettingsJSON.literal(elsewhere))}\n}\n"
        #expect(try edit(text, .remove) == "{\n  \"a\": 1\n}\n")
    }

    // MARK: Commands

    @Test(arguments: [
        "echo hi", "it's", "say \"hi\"", "cost $5 and `date`", "a\\b\\n", "line one\nline two\n", "emoji \u{1F680} caf\u{00E9}", "''", "'a'\\''b'",
        "~/.claude/statusline.sh --flag 'two words'",
    ])
    func aChainedCommandRoundTrips(previous: String) throws {
        let command = StatusLineCommand.make(executable: exe, chaining: previous)
        let parsed = try #require(StatusLineCommand.parse(command))
        #expect(parsed.executable == exe)
        #expect(parsed.previous == previous)
        // Through a settings file's JSON string too.
        let text = try #require(try edit("{\n  \"statusLine\": {\"type\": \"command\", \"command\": \(SettingsJSON.literal(previous))}\n}\n"))
        #expect(try edit(text, .remove) == "{\n  \"statusLine\": {\"type\": \"command\", \"command\": \(SettingsJSON.literal(previous))}\n}\n")
    }

    @Test func anExecutablePathWithAQuoteOrSpaceRoundTrips() throws {
        let path = "/Users/example/Dev Tools/it's here/Pacebar.app/Contents/MacOS/Pacebar"
        for previous in [nil, "echo hi"] {
            let parsed = try #require(StatusLineCommand.parse(StatusLineCommand.make(executable: path, chaining: previous)))
            #expect(parsed.executable == path && parsed.previous == previous)
        }
    }

    @Test func parseAcceptsTheHandWrittenFormAndRejectsOtherCommands() throws {
        let plain = try #require(StatusLineCommand.parse("  \(exe) --statusline\n"))
        #expect(plain.executable == exe && plain.previous == nil)
        #expect(StatusLineCommand.parse("\(ours)  ")?.executable == exe)
        for other in [
            "", "echo hi", "~/.claude/statusline.sh", "'/opt/tool/Other' --statusline", "/opt/tool/Other --statusline", "Pacebar --statusline",
            "\(exe) --other", "'\(exe)' --statusline | cat", "\(exe) --statusline extra", "/opt/with space/Pacebar --statusline",
            "i=$(cat); printf '%s\\n' \"$i\" | '\(exe)' --statusline >/dev/null 2>&1; printf '%s\\n' \"$i\" | sh -c 'echo hi' && true",
        ] {
            #expect(StatusLineCommand.parse(other) == nil, "\(other)")
        }
    }

    @Test func theChainedCommandRunsThePreviousCommandAndKeepsItsExitCode() throws {
        let command = StatusLineCommand.make(executable: "/no/such/Pacebar", chaining: "read line; echo \"got: $line\"; exit 3")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        input.fileHandleForWriting.write(Data("{\"x\":1}".utf8))
        try input.fileHandleForWriting.close()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        // The missing Pacebar fails quietly, and the old command still gets a full line.
        #expect(text == "got: {\"x\":1}\n")
        #expect(process.terminationStatus == 3)
    }

    // MARK: Invalid files

    @Test func commentsTrailingCommasAndNonObjectsAreInvalid() {
        let invalid = [
            "{\n  // comment\n  \"a\": 1\n}\n", "{\"a\": 1,}", "{\"a\": [1, 2,]}", "{\"a\": {\"b\": 1,}}", "[1]", "\"text\"", "{\"a\": 1} x", "{\"a\": }",
            "{'a': 1}", "{\"a\": 1 \"b\": 2}", "{\"a\": \"line\nbreak\"}", "{\"a\": 01}", "{\"a\": tru}", "{\"a\": \"\\q\"}", "{",
        ]
        for text in invalid {
            #expect(StatusLineInstall.edited(text, action: .install, executable: exe) == .failure(.invalidJSON), "\(text)")
            #expect(StatusLineInstall.edited(text, action: .remove, executable: exe) == .failure(.invalidJSON), "\(text)")
        }
    }

    @Test func aProblemIsLocatedByLineAndColumn() {
        let text = "{\n  \"a\": 1,\n  \"b\": [1, 2,],\n  \"c\": 3\n}\n"
        #expect(SettingsJSON.validate(Array(text.utf8))?.location == "line 3, column 14")
        let bom = "\u{FEFF}{\n  \"caf\u{00E9}\": 1,\n}\n"
        #expect(SettingsJSON.validate(Array(bom.utf8))?.location == "line 3, column 1")
        #expect(SettingsJSON.validate(Array("[1]".utf8))?.location == "line 1, column 1")
        #expect(SettingsJSON.validate(Array("".utf8))?.location == nil)
        #expect(SettingsJSON.validate(Array(realistic.utf8)) == nil)
    }

    // MARK: Inspecting

    private func inspect(_ text: String?, executable: String = exe) -> StatusLineSetup {
        StatusLineInstall.inspect(text.map { Data($0.utf8) }, executable: executable)
    }

    @Test func inspectReadsEveryState() throws {
        #expect(inspect(nil) == .missing)
        #expect(inspect("{}") == .missing)
        #expect(inspect("{\"statusLine\": {\"type\": \"command\"}}") == .missing)
        #expect(inspect("{\"statusLine\": {\"type\": \"command\", \"command\": \"echo hi\"}}")
            == StatusLineSetup(install: .notInstalled(otherCommand: "echo hi")))
        let alone = "{\"statusLine\": {\"type\": \"command\", \"command\": \(SettingsJSON.literal(ours))}}"
        #expect(inspect(alone) == StatusLineSetup(install: .installed(chained: false)))
        let chained = StatusLineCommand.make(executable: exe, chaining: "echo hi")
        #expect(inspect("{\"statusLine\": {\"type\": \"command\", \"command\": \(SettingsJSON.literal(chained))}}")
            == StatusLineSetup(install: .installed(chained: true)))
        // The hand-written README form counts as installed.
        #expect(inspect("{\"statusLine\": {\"type\": \"command\", \"command\": \"\(exe) --statusline\"}}")
            == StatusLineSetup(install: .installed(chained: false)))
        #expect(inspect(alone, executable: "/Applications/Pacebar.app/Contents/MacOS/Pacebar") == StatusLineSetup(install: .moved))
        #expect(inspect("{\"statusLine\": {\"type\": \"text\", \"command\": \(SettingsJSON.literal(ours))}}") == StatusLineSetup(install: .moved))
        #expect(inspect("{\"disableAllHooks\": true, \"statusLine\": {\"type\": \"command\", \"command\": \(SettingsJSON.literal(ours))}}")
            == StatusLineSetup(install: .installed(chained: false), hooksDisabled: true))
        #expect(inspect("{\"disableAllHooks\": \"yes\"}") == .missing)
        #expect(inspect("{\n  \"a\": 1,\n}") == StatusLineSetup(install: .invalidSettings(location: "line 3, column 1")))
        // An empty or whitespace-only file has nothing wrong with it.
        #expect(inspect("") == .missing)
        #expect(inspect(" \n\t\r\n") == .missing)
        #expect(inspect("[]") == StatusLineSetup(install: .invalidSettings(location: "line 1, column 1")))
    }

    @Test func commandToInstallChainsOnlyAForeignCommand() {
        func command(_ text: String?) -> String { StatusLineInstall.commandToInstall(settings: text.map { Data($0.utf8) }, executable: exe) }
        #expect(command(nil) == ours)
        #expect(command("{}") == ours)
        #expect(command("{\"statusLine\": {\"command\": \"echo hi\"}}") == StatusLineCommand.make(executable: exe, chaining: "echo hi"))
        let moved = StatusLineCommand.make(executable: "/Applications/Pacebar.app/Contents/MacOS/Pacebar", chaining: "echo hi")
        #expect(command("{\"statusLine\": {\"command\": \(SettingsJSON.literal(moved))}}") == StatusLineCommand.make(executable: exe, chaining: "echo hi"))
        #expect(command("[") == ours)
    }

    // MARK: Paths

    @Test func theCopiedEntryIsValidJsonThatSetsTheCommandExactly() throws {
        for previous in [nil, "echo \"hi\" | cat\n", "printf '%s\\n' $x"] {
            let command = StatusLineCommand.make(executable: exe, chaining: previous)
            let entry = StatusLineInstall.settingsEntry(command: command)
            let object = try #require(JSONSerialization.jsonObject(with: Data("{\(entry)}".utf8)) as? [String: Any])
            let statusLine = try #require(object["statusLine"] as? [String: Any])
            #expect(statusLine["type"] as? String == "command")
            #expect(statusLine["command"] as? String == command)
        }
    }

    @Test func theConfigFolderFollowsClaudeConfigDir() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        #expect(ClaudeSettings.url(environment: [:], home: home).path == "/Users/someone/.claude/settings.json")
        #expect(ClaudeSettings.url(environment: ["CLAUDE_CONFIG_DIR": "/opt/claude"], home: home).path == "/opt/claude/settings.json")
        #expect(ClaudeSettings.url(environment: ["CLAUDE_CONFIG_DIR": "claude"], home: home).path == "/Users/someone/.claude/settings.json")
        #expect(ClaudeSettings.url(environment: ["CLAUDE_CONFIG_DIR": ""], home: home).path == "/Users/someone/.claude/settings.json")
    }

    @Test func aCellarPathMapsToTheStableOptPathOnlyWhenItExists() {
        let cellar = URL(fileURLWithPath: "/opt/homebrew/Cellar/pacebar/0.4.0/Pacebar.app/Contents/MacOS/Pacebar")
        #expect(StatusLineInstall.executablePath(for: cellar) { $0 == exe } == exe)
        #expect(StatusLineInstall.executablePath(for: cellar) { _ in false } == cellar.path)
        let installed = URL(fileURLWithPath: "/Users/example/Applications/Pacebar.app/Contents/MacOS/Pacebar")
        #expect(StatusLineInstall.executablePath(for: installed) { _ in true } == installed.path)
    }

    // MARK: Writing

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pacebar-install-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The folder is under /var, a symlink to /private/var, and the tests compare resolved paths.
        return directory.resolvingSymlinksInPath()
    }

    @Test func aSymlinkedSettingsFileStaysALinkAndItsTargetIsUpdated() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let dotfiles = directory.appendingPathComponent("dotfiles", isDirectory: true)
        try FileManager.default.createDirectory(at: dotfiles, withIntermediateDirectories: true)
        let target = dotfiles.appendingPathComponent("settings.json")
        try Data(realistic.utf8).write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        let link = directory.appendingPathComponent("settings.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let backups = directory.appendingPathComponent("backups", isDirectory: true)

        let result = StatusLineInstall.perform(.install, settingsURL: link, backupsFolder: backups, executable: exe, now: now)
        #expect(result == .success(true))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == target.path)
        let written = try String(contentsOf: target, encoding: .utf8)
        #expect(written == (try #require(try edit(realistic))))
        #expect(try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int == 0o600)

        let saved = try FileManager.default.contentsOfDirectory(atPath: backups.path)
        #expect(saved == ["settings-20261128-150200.json"])
        #expect(try String(contentsOf: backups.appendingPathComponent(saved[0]), encoding: .utf8) == realistic)

        // Installing again changes nothing and makes no second backup. Removing restores the original bytes.
        #expect(StatusLineInstall.perform(.install, settingsURL: link, backupsFolder: backups, executable: exe, now: now) == .success(false))
        #expect(StatusLineInstall.perform(.remove, settingsURL: link, backupsFolder: backups, executable: exe, now: now.addingTimeInterval(1)) == .success(true))
        #expect(try String(contentsOf: target, encoding: .utf8) == realistic)
        #expect(try FileManager.default.contentsOfDirectory(atPath: backups.path).count == 2)
    }

    @Test func aMissingSettingsFileIsCreatedWithoutABackup() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("config/settings.json")
        let backups = directory.appendingPathComponent("backups", isDirectory: true)
        #expect(StatusLineInstall.perform(.install, settingsURL: url, backupsFolder: backups, executable: exe, now: now) == .success(true))
        #expect(try String(contentsOf: url, encoding: .utf8) == (try #require(try edit(nil))))
        #expect(!FileManager.default.fileExists(atPath: backups.path))
        #expect(StatusLineInstall.inspect(try Data(contentsOf: url), executable: exe) == StatusLineSetup(install: .installed(chained: false)))
        // Removing a standalone install leaves a file with no status line.
        #expect(StatusLineInstall.perform(.remove, settingsURL: url, backupsFolder: backups, executable: exe, now: now) == .success(true))
        #expect(StatusLineInstall.inspect(try Data(contentsOf: url), executable: exe) == .missing)
    }

    @Test func anInvalidFileIsNeitherEditedNorBackedUp() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("settings.json")
        let broken = "{\n  \"a\": 1,\n}\n"
        try Data(broken.utf8).write(to: url)
        let backups = directory.appendingPathComponent("backups", isDirectory: true)
        #expect(StatusLineInstall.perform(.install, settingsURL: url, backupsFolder: backups, executable: exe, now: now) == .failure(.invalidJSON))
        #expect(try String(contentsOf: url, encoding: .utf8) == broken)
        #expect(!FileManager.default.fileExists(atPath: backups.path))
        // Bytes that aren't UTF-8 are left alone too.
        try Data([0x7B, 0xFF, 0x7D]).write(to: url)
        #expect(StatusLineInstall.perform(.install, settingsURL: url, backupsFolder: backups, executable: exe, now: now) == .failure(.invalidJSON))
        #expect(try Data(contentsOf: url) == Data([0x7B, 0xFF, 0x7D]))
    }

    @Test func onlyTheTenNewestBackupsAreKeptAndAClashGetsANumber() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("settings.json")
        let backups = directory.appendingPathComponent("backups", isDirectory: true)
        try Data("{}".utf8).write(to: url)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try Data().write(to: backups.appendingPathComponent("notes.txt"))
        // Alternating install and remove changes the file each time, all in the same second for the first few.
        for step in 0..<14 {
            let action: StatusLineInstall.Action = step % 2 == 0 ? .install : .remove
            let time = now.addingTimeInterval(step < 4 ? 0 : TimeInterval(step))
            #expect(StatusLineInstall.perform(action, settingsURL: url, backupsFolder: backups, executable: exe, now: time) == .success(true))
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: backups.path).sorted()
        #expect(names.contains("notes.txt"))
        #expect(names.filter { $0.hasPrefix("settings-") }.count == 10)
        // The oldest of the clashing four are gone, and the newest are still there.
        #expect(!names.contains("settings-20261128-150200.json"))
        #expect(names.contains("settings-20261128-150213.json"))
    }

    // MARK: Wording

    @Test func theFailureMessagesNameTheFileAndTheNextStep() {
        #expect(StatusLineInstall.Failure.invalidJSON.message(path: "~/s.json") == "~/s.json isn't valid JSON, so Pacebar left it alone.")
        #expect(StatusLineInstall.Failure.changedDuringEdit.message(path: "~/s.json") == "~/s.json changed while Pacebar was editing it. Try again.")
        #expect(StatusLineInstall.Failure.unsafeEdit.message(path: "~/s.json")
            == "Pacebar couldn't edit ~/s.json safely, so it left it alone. Copy the entry and add it to the file yourself.")
        #expect(StatusLineInstall.Failure.io("disk full").message(path: "~/s.json") == "Couldn't update ~/s.json: disk full")
    }
}
