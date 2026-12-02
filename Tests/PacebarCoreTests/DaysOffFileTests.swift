import Foundation
import Testing

@testable import PacebarCore

private func day(_ year: Int, _ month: Int, _ dayOfMonth: Int) -> LocalDate {
    LocalDate(year: year, month: month, day: dayOfMonth)
}

private func range(_ first: LocalDate, _ last: LocalDate? = nil) -> DayOffRange {
    DayOffRange(first: first, last: last ?? first)
}

@Suite struct DaysOffFileTests {
    @Test func aSingleDayAndARangeParseWithAndWithoutLabels() {
        let parsed = DaysOffFile.parse("""
            2027-07-05
            2027-11-25..2027-11-26  Thanksgiving
            2027-12-24 Christmas Eve, early close
            """)
        #expect(parsed.errors.isEmpty)
        #expect(parsed.entries == [
            DaysOffFile.Entry(range: range(day(2027, 7, 5))),
            DaysOffFile.Entry(range: range(day(2027, 11, 25), day(2027, 11, 26)), label: "Thanksgiving"),
            DaysOffFile.Entry(range: range(day(2027, 12, 24)), label: "Christmas Eve, early close"),
        ])
    }

    @Test func commentsAndBlankLinesAreIgnoredAndLineNumbersCountThem() {
        let parsed = DaysOffFile.parse("# Company holidays 2027\n\n   \n2027-01-01  New Year's Day\n  # indented comment\nnope\n")
        #expect(parsed.entries.map(\.range) == [range(day(2027, 1, 1))])
        #expect(parsed.errors == [DaysOffFile.LineError(line: 6, text: "nope")])
    }

    @Test func crlfWhitespaceAndABOMAreTolerated() {
        let parsed = DaysOffFile.parse("\u{FEFF}2027-05-31\tMemorial Day\r\n  2027-07-05..2027-07-06  \r\n\r\n2027-09-06")
        #expect(parsed.errors.isEmpty)
        #expect(parsed.entries == [
            DaysOffFile.Entry(range: range(day(2027, 5, 31)), label: "Memorial Day"),
            DaysOffFile.Entry(range: range(day(2027, 7, 5), day(2027, 7, 6))),
            DaysOffFile.Entry(range: range(day(2027, 9, 6))),
        ])
    }

    @Test func badLinesAreSkippedWithTheirNumberAndTextWhileTheRestStillParses() {
        let parsed = DaysOffFile.parse("""
            2027-03-10..2027-03-08
            2027-13-01
            2027-02-30
            2027-01-01x
            2027-01-01..2027-01-05x
            2027-01-01 .. 2027-01-05
            2027-1-5
            2027-04-01..2027-04-02
            """)
        #expect(parsed.entries.map(\.range) == [range(day(2027, 4, 1), day(2027, 4, 2))])
        #expect(parsed.errors.map(\.line) == [1, 2, 3, 4, 5, 6, 7])
        #expect(parsed.errors[1].text == "2027-13-01")
    }

    @Test func aRangeWrittenWithASeparatorOrASecondDateIsAnErrorNotALabel() {
        let parsed = DaysOffFile.parse("""
            2027-01-01 - 2027-01-05
            2027-01-01 \u{2013} 2027-01-05
            2027-01-01 \u{2014} 2027-01-05
            2027-01-01 to 2027-01-05
            2027-01-01 TO 2027-01-05
            2027-01-01 -2027-01-05
            2027-01-01 2027-01-05
            2027-01-01 2027-01-05 Winter break
            2027-06-01 - Office closed
            2027-06-02  tomorrow's list: 2027-06-03
            2027-06-04  Total shutdown
            """)
        #expect(parsed.errors.map(\.line) == [1, 2, 3, 4, 5, 6, 7, 8])
        #expect(parsed.entries == [
            DaysOffFile.Entry(range: range(day(2027, 6, 1)), label: "- Office closed"),
            DaysOffFile.Entry(range: range(day(2027, 6, 2)), label: "tomorrow's list: 2027-06-03"),
            DaysOffFile.Entry(range: range(day(2027, 6, 4)), label: "Total shutdown"),
        ])
    }

    @Test func leapDayIsOnlyRealInALeapYear() {
        let parsed = DaysOffFile.parse("2028-02-29\n2027-02-29")
        #expect(parsed.entries.map(\.range) == [range(day(2028, 2, 29))])
        #expect(parsed.errors.map(\.line) == [2])
    }

    @Test func theFileLivesUnderXDGConfigHomeWhenItIsAbsoluteElseUnderTheHomeConfigDirectory() {
        let home = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        #expect(DaysOffFile.url(environment: [:], home: home).path == "/Users/someone/.config/pacebar/days-off.txt")
        #expect(DaysOffFile.url(environment: ["XDG_CONFIG_HOME": "/opt/cfg"], home: home).path == "/opt/cfg/pacebar/days-off.txt")
        #expect(DaysOffFile.url(environment: ["XDG_CONFIG_HOME": "cfg"], home: home).path == "/Users/someone/.config/pacebar/days-off.txt")
        #expect(DaysOffFile.url(environment: ["XDG_CONFIG_HOME": ""], home: home).path == "/Users/someone/.config/pacebar/days-off.txt")
        #expect(DaysOffFile.displayPath(DaysOffFile.url(environment: [:], home: home), home: home) == "~/.config/pacebar/days-off.txt")
        #expect(DaysOffFile.displayPath(DaysOffFile.url(environment: ["XDG_CONFIG_HOME": "/opt/cfg"], home: home), home: home) == "/opt/cfg/pacebar/days-off.txt")
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pacebar-days-off-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func setModified(_ seconds: TimeInterval, _ url: URL) throws {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: url.path)
    }

    @Test func anEditShowsAsANewModificationDateAndReloadsTheNewEntries() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("days-off.txt")
        #expect(DaysOffFile.load(at: url) == .missing)

        try "2027-01-01  New Year's Day\noops\n".write(to: url, atomically: true, encoding: .utf8)
        try setModified(1_700_000_000, url)
        let first = DaysOffFile.load(at: url)
        #expect(first.exists)
        #expect(first.entries.map(\.range) == [range(day(2027, 1, 1))])
        #expect(first.errors.map(\.line) == [2])
        #expect(!DaysOffFile.needsReload(current: first, modifiedNow: DaysOffFile.modificationDate(at: url)))

        try "2027-07-05  Independence Day\n2027-12-24..2027-12-31\n".write(to: url, atomically: true, encoding: .utf8)
        try setModified(1_700_000_100, url)
        #expect(DaysOffFile.needsReload(current: first, modifiedNow: DaysOffFile.modificationDate(at: url)))
        let second = DaysOffFile.load(at: url)
        #expect(second.entries.map(\.range) == [range(day(2027, 7, 5)), range(day(2027, 12, 24), day(2027, 12, 31))])
        #expect(second.errors.isEmpty)
        #expect(second.modified != first.modified)
    }

    @Test func aSymlinkedFileTracksItsTarget() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("target.txt")
        let link = directory.appendingPathComponent("days-off.txt")
        try "2027-01-01\n".write(to: target, atomically: true, encoding: .utf8)
        try setModified(1_700_000_000, target)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        let before = DaysOffFile.load(at: link)
        #expect(before.entries.count == 1)
        try "2027-01-01\n2027-02-01\n".write(to: target, atomically: true, encoding: .utf8)
        try setModified(1_700_000_500, target)
        #expect(DaysOffFile.modificationDate(at: link) == DaysOffFile.modificationDate(at: target))
        #expect(DaysOffFile.needsReload(current: before, modifiedNow: DaysOffFile.modificationDate(at: link)))
        #expect(DaysOffFile.load(at: link).entries.count == 2)
    }

    @Test func theFileIsReloadedWhenItAppearsVanishesChangesOrCouldNotBeRead() throws {
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_000_100)
        let missing = DaysOffFile.Contents.missing
        let present = DaysOffFile.Contents(entries: [DaysOffFile.Entry(range: range(day(2027, 1, 1)))], modified: t1)
        let unreadable = DaysOffFile.Contents(modified: t1, readError: "Couldn't read days-off.txt: denied")

        #expect(!DaysOffFile.needsReload(current: missing, modifiedNow: nil))
        #expect(DaysOffFile.needsReload(current: missing, modifiedNow: t1))
        #expect(DaysOffFile.needsReload(current: present, modifiedNow: nil))
        #expect(!DaysOffFile.needsReload(current: present, modifiedNow: t1))
        #expect(DaysOffFile.needsReload(current: present, modifiedNow: t2))
        // An unreadable file is retried on every check, edited or not, until it reads.
        #expect(DaysOffFile.needsReload(current: unreadable, modifiedNow: t1))
        // A failed create leaves a message on a missing file, and nothing to retry.
        #expect(!DaysOffFile.needsReload(current: DaysOffFile.Contents(readError: "Couldn't create days-off.txt"), modifiedNow: nil))
    }

    @Test func aFileThatCannotBeReadRecordsWhy() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // A directory has a modification date but can't be read as a file.
        let loaded = DaysOffFile.load(at: directory)
        #expect(loaded.exists)
        #expect(loaded.entries.isEmpty)
        #expect(loaded.readError?.hasPrefix("Couldn't read \(directory.lastPathComponent): ") == true)
    }

    @Test func theSeedIsACommentThatParsesCleanlyAndIsOnlyWrittenWhenTheFileIsMissing() throws {
        let parsed = DaysOffFile.parse(DaysOffFile.seed)
        #expect(parsed.entries.isEmpty)
        #expect(parsed.errors.isEmpty)
        #expect(DaysOffFile.seed.hasPrefix("# ") && DaysOffFile.seed.hasSuffix("\n"))

        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("pacebar", isDirectory: true).appendingPathComponent("days-off.txt")
        try DaysOffFile.createIfMissing(at: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == DaysOffFile.seed)
        let created = DaysOffFile.load(at: url)
        #expect(created.exists && created.entries.isEmpty && created.errors.isEmpty && created.readError == nil)

        try "2027-01-01\n".write(to: url, atomically: true, encoding: .utf8)
        try DaysOffFile.createIfMissing(at: url)
        #expect(try String(contentsOf: url, encoding: .utf8) == "2027-01-01\n")
    }

    @Test func theClaudeCodeScriptPrefillsClaudeInTheFolderWithThePromptUnchanged() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pacebar-script-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("it's a folder $HOME", isDirectory: true)
        let bin = root.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // A stand-in claude that records where it ran and the arguments it was given.
        let fake = bin.appendingPathComponent("claude")
        try Data("#!/bin/zsh\npwd > \"$OUT.pwd\"\nprintf '%s' \"$1\" > \"$OUT.flag\"\nprintf '%s' \"$2\" > \"$OUT.arg\"\n".utf8).write(to: fake)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let prompt = DaysOffFile.claudePrompt(path: "~/.config/pacebar/days-off.txt") + "\n$(touch /tmp/nope) `x` \\ \"q\" 'a'"
        let script = root.appendingPathComponent("ask.command")
        try Data(DaysOffFile.claudeCodeScript(prompt: prompt, directory: folder.path).utf8).write(to: script)
        let out = root.appendingPathComponent("out")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [script.path]
        process.environment = ["PATH": "\(bin.path):/usr/bin:/bin", "OUT": out.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        let ran = try String(contentsOf: out.appendingPathExtension("pwd"), encoding: .utf8)
        #expect(ran.trimmingCharacters(in: .newlines) == folder.resolvingSymlinksInPath().path || ran.trimmingCharacters(in: .newlines) == folder.path)
        #expect(try String(contentsOf: out.appendingPathExtension("flag"), encoding: .utf8) == "--prefill")
        #expect(try String(contentsOf: out.appendingPathExtension("arg"), encoding: .utf8) == prompt)
    }

    @Test func theReadmeCarriesThePromptWordForWord() throws {
        let readme = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("README.md")
        let text = try String(contentsOf: readme, encoding: .utf8)
        #expect(text.contains(DaysOffFile.claudePrompt(path: "~/.config/pacebar/days-off.txt")))
    }

    @Test func theClaudePromptNamesThePathAndDescribesAFormatThatParses() throws {
        let prompt = DaysOffFile.claudePrompt(path: "~/.config/pacebar/days-off.txt")
        #expect(prompt.contains("file at ~/.config/pacebar/days-off.txt."))
        #expect(prompt.contains("If you can't edit files on my Mac, reply with only the lines to add, in one code block, so I can paste them into the file myself."))
        #expect(prompt.contains("Only add dates you found in a source."))
        #expect(prompt.hasSuffix("where you found each one."))
        #expect(prompt.contains("\"# Company holidays YYYY\"") && prompt.contains("\"# PTO\""))
        // A file the way the prompt says to write it: headers, one line per day off, a range for consecutive days, two-space labels.
        let written = """
            # Company holidays 2027
            2027-01-01  New Year's Day
            2027-11-25..2027-11-26  Thanksgiving

            # PTO
            2027-03-15..2027-03-19  Spring break
            2027-06-04  Day off
            """
        let parsed = DaysOffFile.parse(written)
        #expect(parsed.errors.isEmpty)
        #expect(parsed.entries == [
            DaysOffFile.Entry(range: range(day(2027, 1, 1)), label: "New Year's Day"),
            DaysOffFile.Entry(range: range(day(2027, 11, 25), day(2027, 11, 26)), label: "Thanksgiving"),
            DaysOffFile.Entry(range: range(day(2027, 3, 15), day(2027, 3, 19)), label: "Spring break"),
            DaysOffFile.Entry(range: range(day(2027, 6, 4)), label: "Day off"),
        ])
    }
}

@Suite struct DaysOffMergeTests {
    private let monday = moment(2025, 11, 3)
    private let nextMonday = moment(2025, 11, 10)
    private let wednesday = range(day(2025, 11, 5))

    @Test func mergingAddsFileRangesAndDropsIdenticalOnes() {
        let thanksgiving = range(day(2025, 11, 27), day(2025, 11, 28))
        let schedule = WorkSchedule(daysOff: [thanksgiving, wednesday])
        let merged = schedule.addingDaysOff([wednesday, range(day(2025, 12, 25)), range(day(2025, 12, 25)), thanksgiving])
        #expect(merged.daysOff == [thanksgiving, wednesday, range(day(2025, 12, 25))])
        #expect(schedule.daysOff == [thanksgiving, wednesday])
    }

    @Test func aDayOffOnlyInTheFileTakesAWorkdayOutOfTheTotal() throws {
        let response = Fixtures.spendNullReset(usedMinor: 50000, percent: 50)
        let rows = UsageRows.make(from: response, locale: usEnglish)
        func workdays(_ fileDaysOff: [DayOffRange]) throws -> Double {
            let applied = workweek.apply(to: rows, timeZone: centralTime, locale: usEnglish, fetchedAt: Fixtures.paceNow, fileDaysOff: fileDaysOff)
            return try #require(applied.first).clock.days(from: monday, to: nextMonday)
        }
        #expect(try workdays([]) == 5)
        #expect(try workdays([wednesday]) == 4)
        // The same day in both places counts once.
        var inApp = workweek
        inApp.schedule.daysOff = [wednesday]
        let both = inApp.apply(to: rows, timeZone: centralTime, locale: usEnglish, fetchedAt: Fixtures.paceNow, fileDaysOff: [wednesday])
        #expect(try #require(both.first).clock.days(from: monday, to: nextMonday) == 4)
    }

    @Test func aPollKeepsTheFileDaysOffItWasPacedWith() throws {
        let response = Fixtures.spendNullReset(usedMinor: 50000, percent: 50)
        // The file is read at launch, before the first poll, and the poll builds the rows afterward.
        let state = UsageViewState.initial
            .repaced(workweek, timeZone: centralTime, fileDaysOff: [wednesday])
            .applying(.success(response), at: Fixtures.paceNow.addingTimeInterval(-60), locale: usEnglish)
        let clock = try #require(state.rows.first).clock
        #expect(clock.days(from: monday, to: nextMonday) == 4)
    }

    @Test func aFileDayOffCanDecideWhetherSpendIsOverPace() throws {
        // Two weeks of the month off in the file leave far fewer workdays than the $500 spent would need to be on pace.
        let weeksOff = range(day(2025, 11, 3), day(2025, 11, 14))
        let rows = UsageRows.make(from: Fixtures.spendNullReset(usedMinor: 50000, percent: 50), locale: usEnglish)
        func alerts(_ fileDaysOff: [DayOffRange]) -> [Alert] {
            let paced = workweek.apply(to: rows, timeZone: centralTime, locale: usEnglish, fetchedAt: Fixtures.paceNow.addingTimeInterval(-60), fileDaysOff: fileDaysOff)
            var ledger = AlertLedger()
            return ledger.evaluate(paced, now: Fixtures.paceNow)
        }
        #expect(alerts([]).isEmpty)
        let fired = alerts([weeksOff])
        #expect(fired.count == 1)
        #expect(fired.first?.notificationID.contains("monthly/spend") == true)
    }

    @Test func prunedSavedDaysOffLeaveTheFileEntriesInPlace() throws {
        let old = range(day(2025, 9, 1))
        var settings = workweek
        settings.schedule.daysOff = [old, range(day(2025, 12, 24))]
        let response = Fixtures.spendNullReset(usedMinor: 50000, percent: 50)
        let state = UsageViewState.initial
            .applying(.success(response), at: Fixtures.paceNow, locale: usEnglish)
            .repaced(settings, timeZone: centralTime, fileDaysOff: [old, wednesday])

        let cutoff = PacingSettings.daysOffCutoff(now: Fixtures.paceNow, timeZone: centralTime)
        var pruned = settings
        pruned.schedule = settings.schedule.pruningDaysOff(endedBefore: cutoff)
        #expect(pruned.schedule.daysOff == [range(day(2025, 12, 24))])

        // Pruning goes through repaced without a file list, as a settings change does.
        let after = state.repaced(pruned, timeZone: centralTime)
        #expect(after.fileDaysOff == [old, wednesday])
        #expect(after.pacing.schedule.daysOff == [range(day(2025, 12, 24))])
        let clock = try #require(after.rows.first).clock
        #expect(clock.days(from: monday, to: nextMonday) == 4)
        let september = clock.days(from: moment(2025, 9, 1), to: moment(2025, 9, 2))
        #expect(september == 0)
    }
}
