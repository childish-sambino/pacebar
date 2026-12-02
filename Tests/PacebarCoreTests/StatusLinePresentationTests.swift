import Foundation
import Testing

@testable import PacebarCore

private let now = Fixtures.now
private let enUS = Locale(identifier: "en_US")
private let chicago = TimeZone(identifier: "America/Chicago")!
private let command = "'/Applications/Pacebar.app/Contents/MacOS/Pacebar' --statusline"

private func make(
    _ install: StatusLineSetup.Install, hooksDisabled: Bool = false, lastReplyAgo: TimeInterval? = nil, linkedFrom: String? = nil,
    hasSpend: Bool = false, hasModelWeeks: Bool = false, error: String? = nil, offersCopy: Bool = false,
    settingsModifiedAgo: TimeInterval? = nil
) -> StatusLinePresentation {
    StatusLinePresentation.make(StatusLinePresentation.Input(
        setup: StatusLineSetup(install: install, hooksDisabled: hooksDisabled), lastReply: lastReplyAgo.map { now.addingTimeInterval(-$0) },
        now: now, timeZone: chicago, locale: enUS, settingsPath: "~/.claude/settings.json", linkedFrom: linkedFrom,
        appPath: "/Applications/Pacebar.app", command: command, hasSpend: hasSpend, hasModelWeeks: hasModelWeeks, error: error,
        settingsModified: settingsModifiedAgo.map { now.addingTimeInterval(-$0) }, errorOffersCopy: offersCopy
    ))
}

/// The clock text may carry a narrow no-break space before AM or PM, depending on the OS.
private func plain(_ text: String?) -> String? { text?.replacingOccurrences(of: "\u{202F}", with: " ") }

@Suite struct StatusLinePresentationTests {
    @Test func theInstalledStatesReadAtAGlance() {
        let receiving = make(.installed(chained: false), lastReplyAgo: 40, hasModelWeeks: true)
        #expect(receiving.indicator == .receiving && receiving.title == "Receiving usage" && plain(receiving.subtitle) == "Last reply 9:01 AM")
        #expect(receiving.footer == ["Model weeks still update every 10 minutes."])
        #expect(make(.installed(chained: true), lastReplyAgo: 40, hasSpend: true, hasModelWeeks: true).footer == ["Spend and model weeks still update every 10 minutes."])
        #expect(make(.installed(chained: true), lastReplyAgo: 40).footer.isEmpty)

        let quiet = make(.installed(chained: false), lastReplyAgo: 3600)
        #expect(quiet.indicator == .idle && quiet.title == "Installed" && plain(quiet.subtitle) == "Last reply 8:02 AM" && quiet.footer.isEmpty)
        let waiting = make(.installed(chained: false))
        #expect(waiting.subtitle == "Waiting for a reply in Claude Code\u{2026}" && waiting.indicator == .idle)

        let hooks = make(.installed(chained: false), hooksDisabled: true)
        #expect(hooks.indicator == .warning && hooks.subtitle == "Claude Code's disableAllHooks setting is on")
        // A fresh reading means the status line is running, whatever the setting says.
        #expect(make(.installed(chained: false), hooksDisabled: true, lastReplyAgo: 40).indicator == .receiving)
        #expect(make(.installed(chained: false), lastReplyAgo: 40).actions == [.remove])
    }

    @Test func aFreshReadingShowsReceivingEvenWhenTheCommandIsNotRecognized() {
        let state = make(.notInstalled(otherCommand: "echo hi"), lastReplyAgo: 30)
        #expect(state.indicator == .receiving && state.actions.isEmpty)
        #expect(state.footer == ["Claude Code is already sending usage to Pacebar."])
        #expect(make(.notInstalled(otherCommand: "echo hi"), lastReplyAgo: 400).title == "Not installed")
        // A reading that came after the settings file was last changed.
        #expect(make(.notInstalled(otherCommand: nil), lastReplyAgo: 30, settingsModifiedAgo: 3600).indicator == .receiving)
    }

    @Test func aFreshReadingFromBeforeRemoveDoesNotCountAsReceiving() {
        // Remove rewrote settings.json 5 s ago, and the last reply was 30 s ago: nothing is sending usage any more.
        let state = make(.notInstalled(otherCommand: nil), lastReplyAgo: 30, settingsModifiedAgo: 5)
        #expect(state.title == "Not installed" && state.indicator == .none && state.actions == [.install])
    }

    @Test func movedPutsUpdateLastAndInvalidShowsWhereTheProblemIs() {
        let moved = make(.moved)
        #expect(moved.actions == [.remove, .update] && moved.title == "Pacebar moved" && moved.installHelp == "Sets statusLine to \(command)")
        let invalid = make(.invalidSettings(location: "line 12, column 3"))
        #expect(invalid.subtitle == "Problem around line 12, column 3" && invalid.actions == [.openSettings])
        #expect(make(.invalidSettings(location: nil)).subtitle == nil)
    }

    @Test func notInstalledOffersCopyForALinkedFileAndNamesTheExactCommand() {
        let plain = make(.notInstalled(otherCommand: nil))
        #expect(plain.actions == [.install] && plain.installHelp == "Sets statusLine to \(command)")
        #expect(plain.location == "Backs up and edits ~/.claude/settings.json")
        let linked = make(.notInstalled(otherCommand: "~/.claude/statusline.sh"), linkedFrom: "~/.claude")
        #expect(linked.actions == [.copyCommand, .install])
        #expect(linked.installHelp == "Runs Pacebar, then your command: ~/.claude/statusline.sh")
        #expect(linked.location == "Backs up and edits ~/.claude/settings.json (linked from ~/.claude)")
    }

    @Test func aFailureReplacesTheFooterAndOffersTheCommandWhenItCanNotEdit() {
        let failed = make(.notInstalled(otherCommand: nil), error: "x", offersCopy: true)
        #expect(failed.failure == "x" && failed.footer.isEmpty && failed.location == nil)
        #expect(failed.actions == [.copyCommand, .install])
        #expect(make(.notInstalled(otherCommand: nil), linkedFrom: "~/.claude", error: "x", offersCopy: true).actions == [.copyCommand, .install])
        #expect(make(.notInstalled(otherCommand: nil), error: "x").actions == [.install])
    }

    @Test func thePopoverLinkNeedsRateLimitedOrStaleSessionOrWeeklyRows() {
        #expect(!Fixtures.state(.normal).suggestsStatusLine(now: Fixtures.now))
        #expect(Fixtures.state(.rateLimited).suggestsStatusLine(now: Fixtures.now))
        #expect(Fixtures.state(.stale).suggestsStatusLine(now: Fixtures.now))
        #expect(!Fixtures.state(.rateLimitedNoData).suggestsStatusLine(now: Fixtures.now))
        #expect(!Fixtures.state(.spendOnly).suggestsStatusLine(now: Fixtures.now.addingTimeInterval(3600)))
        #expect(!Fixtures.state(.statusLineFeed).suggestsStatusLine(now: Fixtures.now))
        // A fresh feed that covers the rows makes the link moot even while the usage service is rate-limiting.
        var feed = Fixtures.state(.statusLineFeed)
        feed.nextCheck = Fixtures.now.addingTimeInterval(360)
        #expect(!feed.suggestsStatusLine(now: Fixtures.now))
        #expect(feed.suggestsStatusLine(now: Fixtures.now.addingTimeInterval(240)))
    }
}
