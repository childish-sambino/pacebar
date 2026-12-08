# Pacebar

A macOS menu bar app that shows how much of your Claude Code 5-hour, weekly, and monthly spend limits you've used, and whether you're ahead of pace.

| Light | Dark |
|---|---|
| <img src="docs/near-limit-light.png" width="340" alt="Pacebar in light mode with the 5-hour session at 86% and the weekly limit at 71%"> | <img src="docs/near-limit-dark.png" width="340" alt="Pacebar in dark mode with the 5-hour session at 86% and the weekly limit at 71%"> |

## What it shows

The menu bar label reads `42% · 18%`, for the 5-hour limit and the hottest weekly limit: the all-models week or any model-scoped week, whichever is higher. An amber pill sits behind a number at 80% and a red pill at 95%. The pill turns into an outline when the numbers are stale. An account with only a monthly spend limit shows dollars used (`$271`) instead.

The popover has a bar for each limit, including model-scoped weeks such as "Weekly (Sonnet)". Each bar has a pace notch at the share of the window that has passed, and a note on when the current burn would hit the limit. Stale bars keep their notch, which only depends on the clock, but the ahead-of-pace warning and the projection wait for fresh numbers.

On an account whose only limit is a monthly spend, the row shows dollars, the days left, and how the spend sits against an even daily share of the limit: "$37 left today · on pace", "$246 under pace", or "⚠ $114 over pace". Once the day's share is spent (or no work time is left today) and spending is ahead of the even share, a second line says when spending would get back to even if you pause: "Back to even Tue 9:50 AM if you pause". The period comes from the API, or is the UTC month when the API sends no reset time. On pace means within 15% of the expected amount, or one day's share if that is more. The menu bar tooltip and VoiceOver carry the same sentence. Stale numbers keep these lines in gray, worked out from the last spend against the current time, but the over-pace warning and when spending would get back to even wait for fresh numbers. Pro and Max accounts, including ones with usage credits, keep the plain percent bars.

Notifications fire at 80% and 95%. One more fires per window when the current burn would hit the limit within an hour. That one is skipped in the first 10% of a window, and right after an 80% or 95% alert for the same row. A monthly spend row paced in dollars gets an over-pace alert instead when spend goes past the band. It comes back once spend is inside the band again, and fires at most once per day. Its 80% and 95% alerts add whether you're on pace.

Pacebar polls every minute, every 5 minutes on an account whose only limit is monthly spend, or every 10 minutes while Claude Code's status line is supplying the 5-hour and weekly numbers (see below). It polls every minute while an error banner shows, and again when the popover opens if the numbers are more than a minute old. Numbers are stale after 3 minutes without an update, or 15 on a spend-only account: the label dims and the footer reads "As of 6:02 PM". The Refresh button always fetches. If the endpoint answers 429, polling pauses until the later of its `Retry-After` (at most an hour) and a backoff of 2 minutes that doubles for each consecutive 429, up to 15 minutes. The backoff steps down only after a streak of successes. The footer says "Rate-limited · retry 6:12 PM". A failed network poll gets one retry after 10 seconds before a banner shows. A wake from sleep refreshes after 5 seconds. A second copy exits at launch.

## Settings

Open Settings from the gear in the popover or with ⌘,. Spend-only accounts pace by calendar time until you turn on "Pace monthly spend by workdays", and a quiet "Pace by workdays in Settings…" line under the row points there until you've opened Settings once. Each pacing choice shows only when the account has that kind of row, and "Pace weekly limits by workdays" moves the weekly notches the same way.

Work time counts whole days on the weekdays your region treats as working days, with no hours. Check other weekdays in or out, or turn on "Only count work hours" to set a start and end time. A day off counts as zero work time. Days off are an in-app list of local dates, plus any you keep in a file (see below), and a range drops off the in-app list once it is behind every pacing period. Nothing reads your calendar.

On a spend-only account the menu bar label shows dollars spent by default. The "Menu bar" section in Settings, which appears only on that kind of account, can switch it to the pace instead: "$185 under", "On pace", or "$114 over"; the signed gap, such as "−$185" ("+" is over); what is left to spend today ("$37 left", or "Off hours" when no work time is left), which reads "Even Tue 9:50 AM" instead once the day's share is spent and a pause would get spending back to even; or the percent used followed by the pace. Over pace puts an amber pill on the label in every style while the numbers are fresh, and the 80% and 95% pills still show. Stale numbers keep the style you chose, dimmed. The tooltip keeps the full sentence.

### Claude Code status line

Claude Code can hand Pacebar your 5-hour and weekly usage after each reply, so the menu bar stays current without waiting on the usage service, which rate-limits often. The status line settings are at the bottom of Settings. Pro, Max, and Ultra plans send these numbers. API keys and some Team and Enterprise seats don't, and an account whose only limit is monthly spend gets nothing from it, so Settings hides the section there unless it's already installed. Until it's installed, a "Keep usage current in Settings…" line under rate-limited or stale 5-hour and weekly bars points there, until you've opened Settings once. While the link from Claude Code is fresh, the popover footer reads "From Claude Code just now", and rate-limit and network banners are hidden. Sign-in and Keychain problems still show.

Install adds Pacebar as Claude Code's `statusLine` command in `settings.json` (in `$CLAUDE_CONFIG_DIR`, or `~/.claude`), backing the file up to `~/Library/Application Support/io.github.childish-sambino.pacebar/settings-backups/` first (the 10 newest are kept). Only the `statusLine` member changes: key order, indentation, and every other byte stay as they were, and a symlinked file stays a symlink with its target updated. Settings shows the file it will edit, and the Install button's tooltip shows the exact command. A file that isn't strict JSON (comments and trailing commas included) is left alone, and Settings shows the line and column and checks again when you save it.

If you already have a status line, Install keeps it. The command becomes a wrapper that passes Claude Code's input to Pacebar (output discarded) and then to your command, which still prints what it printed before, with its exit code. It runs your command even if Pacebar is gone. Remove puts your original command back, and removing a standalone install deletes the `statusLine` member. Uninstalling Pacebar without Remove leaves a chained status line working and a standalone one blank. If Pacebar moves (a Homebrew upgrade that changes its path, say), Settings offers Update. `CLAUDE_CONFIG_DIR` reaches Pacebar only when it is set for apps with `launchctl setenv CLAUDE_CONFIG_DIR /path`, like `XDG_CONFIG_HOME` below.

To set it up by hand, add this to `settings.json`:

```json
"statusLine": {
  "type": "command",
  "command": "'/opt/homebrew/opt/pacebar/Pacebar.app/Contents/MacOS/Pacebar' --statusline"
}
```

For a source install the path is `~/Applications/Pacebar.app/Contents/MacOS/Pacebar` with the home directory written out. `Pacebar --statusline` reads Claude Code's JSON from stdin and prints `5h 42% · wk 18%`, from the newest reading on file, and nothing when the payload has no usage. It always exits 0. It keeps only the 5-hour and weekly numbers, the gateway spend limit when there is one, and two timestamps in `~/Library/Caches/io.github.childish-sambino.pacebar/statusline.json`, never the payload's paths or session. The time of a reading is the session transcript's modification time, so an idle session that Claude Code redraws doesn't pass old numbers off as new. Model weeks, monthly spend, and the breakdown under the weekly bar still come from the usage service. It works without Keychain access. Pacebar checks the file every 5 seconds.

### Days off from a file

You can also keep company holidays and time off in a plain text file. Pacebar reads `$XDG_CONFIG_HOME/pacebar/days-off.txt` when that variable is set to an absolute path, and `~/.config/pacebar/days-off.txt` otherwise. A missing file is fine, and "Open File" in Settings creates it with a comment that shows the format. `XDG_CONFIG_HOME` only reaches Pacebar when it is set for apps with `launchctl setenv XDG_CONFIG_HOME /path`, because a shell's rc file doesn't affect apps that launchd starts or that open at login. Pacebar adds the file's days to the in-app list and never writes to the file, so you can edit it in any editor. It checks the file's modification date about every 30 seconds, when the popover opens, and when Settings opens, so a change shows up without a restart. Settings lists the file's days as read-only rows, marked with a document icon and with the label after the dates.

One entry per line: a date as `YYYY-MM-DD`, or a range `YYYY-MM-DD..YYYY-MM-DD` that includes both ends, then optionally some whitespace and a label. Blank lines and lines starting with `#` are ignored. A line is skipped, and Settings names the first one, when it has a reversed range, a date that doesn't exist, or a label that starts with another date or with a separator and a date, such as `2027-01-01 to 2027-01-05`.

```
# Company holidays 2027
2027-01-01  New Year's Day
2027-05-31  Memorial Day
2027-07-05  Independence Day (observed)
2027-09-06  Labor Day
2027-11-25..2027-11-26  Thanksgiving
2027-12-24..2027-12-25  Christmas

# PTO
2027-03-15..2027-03-19  Spring break
```

Days off only count once a "Pace … by workdays" switch is on.

To have Claude find your holidays and time off and fill the file in, click Ask Claude Code in Settings. It opens Claude Code in Terminal, in the file's folder, with the prompt below waiting in the input box. Read it over, then press Enter to send it. Claude looks through whatever it can reach (your calendar, email, and company docs) and asks you about anything it can't confirm. Copy Prompt copies the same prompt, with your real path filled in, for any other Claude chat. A chat that can't edit files replies with the lines to paste into the file.

```
Find my company holidays and my time off (PTO, vacation, out-of-office days) from today through the next 12 months, and add them to my Pacebar days-off file at ~/.config/pacebar/days-off.txt. Look in whatever you can reach: my work calendar (all-day holiday and out-of-office events), my email (time-off approvals, holiday schedule announcements), and company docs, wiki, or HR pages. Only add dates you found in a source. If you can't find the company's holiday list or can't confirm a date, ask me instead of guessing.

Create the file if it's missing, and keep everything already in it. Add one line per day off: YYYY-MM-DD for a single day, or YYYY-MM-DD..YYYY-MM-DD for consecutive days (both ends included), then two spaces and a short label. Put company holidays under a "# Company holidays YYYY" comment and time off under "# PTO". Skip dates the file already covers. If you can't edit files on my Mac, reply with only the lines to add, in one code block, so I can paste them into the file myself.

When you're done, list the lines you added and where you found each one.
```

## Requirements

- macOS 14 Sonoma or later.
- Xcode 16 or later (Swift 6). The Command Line Tools alone don't build it.
- Claude Code signed in with a Claude account, not an API key.

## Install with Homebrew

```bash
brew tap childish-sambino/tap
brew trust --formula childish-sambino/tap/pacebar
brew install childish-sambino/tap/pacebar
brew services start pacebar
```

Homebrew refuses to load formulae from a tap you haven't trusted. `brew services` and `brew upgrade` need to load the formula, so trust it once with the second command.

Update:

```bash
brew upgrade childish-sambino/tap/pacebar && brew services restart pacebar
```

Uninstall:

```bash
brew services stop pacebar && brew uninstall pacebar
```

## Install from source

```bash
git clone https://github.com/childish-sambino/pacebar.git && cd pacebar && ./install.sh
```

This builds the app, installs it to `~/Applications/Pacebar.app`, and starts it at login with a LaunchAgent. Update with `git pull && ./install.sh`. Uninstall with `./uninstall.sh`.

Use one method or the other. install.sh refuses while Homebrew has pacebar installed, Homebrew's caveats say to run ./uninstall.sh first, and the app exits if another copy is already running.

## Sign-in and privacy

Pacebar reads Claude Code's sign-in from the login Keychain with `/usr/bin/security find-generic-password -s "Claude Code-credentials" -a "$USER" -w`. It reads only the item stored under your macOS account name, which is the one Claude Code keeps current. The Keychain prompt names `security`. Choose Always Allow. After a Deny, Pacebar stops reading on its own and shows the last numbers. Press Refresh (⌘R) to try again.

It never refreshes the token, and never writes or logs it. It sends the token only to `https://api.anthropic.com/api/oauth/usage`. When the token expires, it shows stale numbers until Claude Code refreshes it.

It stores your pacing settings and a record of the alerts it has sent, in its preferences. Because the app is ad-hoc signed, macOS may ask for notification permission again after an update.

## The endpoint

`GET https://api.anthropic.com/api/oauth/usage` with the header `anthropic-beta: oauth-2025-04-20` is what Claude Code uses. It's undocumented and may change or break without notice. Decoding is lenient, so unknown fields are ignored.

## Logs

```bash
log stream --level info --predicate 'subsystem == "io.github.childish-sambino.pacebar"'
```

Each poll's result (the HTTP status, any `Retry-After`, and when the next check is), polling cadence changes, and the numbers going stale or fresh again are logged at the default level, which macOS keeps, so you can look back at them:

```bash
log show --last 2h --predicate 'subsystem == "io.github.childish-sambino.pacebar"'
```

Stdout and stderr go to `~/Library/Logs/Pacebar.log` for a source install and to `$(brew --prefix)/var/log/pacebar.log` for Homebrew.

## Development

- `swift test` runs the tests.
- `swift run Pacebar --snapshot tmp/snapshots` renders every fixture scenario and the Settings window in light and dark.
- `swift scripts/make-icon.swift` redraws the app icon into `Resources/AppIcon.icns`.
- `PACEBAR_STATUSLINE_SAMPLE=/path/to/payload.json swift test --filter realStatusLineSample` checks the status line parser against a payload captured from Claude Code. Capture one by running Claude Code with a `statusLine` command that copies stdin to a file.
- `./probe.sh` writes a raw usage response, with the token removed, to `tmp/probe/`.

## Releasing

1. Set `CFBundleShortVersionString` in `Info.plist` with `plutil -replace`, bump `CFBundleVersion` by one, commit, and push.
2. Tag the commit and push the tag: `git tag -a vX.Y.Z -m vX.Y.Z && git push origin vX.Y.Z`. Never move a pushed tag.
3. Create the release: `gh release create vX.Y.Z --title vX.Y.Z --notes "..."`.
4. Update the formula as the [tap's README](https://github.com/childish-sambino/homebrew-tap#updating-a-formula) says, checks included.

## License

MIT
