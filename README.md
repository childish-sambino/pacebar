# Pacebar

A macOS menu bar app that shows how much of your Claude Code 5-hour, weekly, and monthly spend limits you've used, and whether you're ahead of pace.

| Light | Dark |
|---|---|
| <img src="docs/near-limit-light.png" width="340" alt="Pacebar in light mode with the 5-hour session at 86% and the weekly limit at 71%"> | <img src="docs/near-limit-dark.png" width="340" alt="Pacebar in dark mode with the 5-hour session at 86% and the weekly limit at 71%"> |

## What it shows

The menu bar label reads `42% · 18%`, for the 5-hour limit and the hottest weekly limit: the all-models week or any model-scoped week, whichever is higher. An amber pill sits behind a number at 80% and a red pill at 95%. The pill turns into an outline when the numbers are stale. An account with only a monthly spend limit shows dollars used (`$271`) instead.

The popover has a bar for each limit, including model-scoped weeks such as "Weekly (Sonnet)". Each bar has a pace notch at the share of the window that has passed, and a note on when the current burn would hit the limit.

On an account whose only limit is a monthly spend, the row shows dollars, the days left, and how the spend sits against an even daily share of the limit: "$37 left today · on pace", "$246 under pace", or "⚠ $114 over pace" with when spending would get back on pace if you pause. The period comes from the API, or is the UTC month when the API sends no reset time. On pace means within 15% of the expected amount, or one day's share if that is more. The menu bar tooltip and VoiceOver carry the same sentence. Pro and Max accounts, including ones with usage credits, keep the plain percent bars.

Notifications fire at 80% and 95%. One more fires per window when the current burn would hit the limit within an hour. That one is skipped in the first 10% of a window, and right after an 80% or 95% alert for the same row. A monthly spend row paced in dollars gets an over-pace alert instead when spend goes past the band. It comes back once spend is inside the band again, and fires at most once per day. Its 80% and 95% alerts add whether you're on pace.

Pacebar polls every minute, and again when the popover opens if the numbers are more than a minute old. The Refresh button always fetches. If the endpoint answers 429, polling pauses until the later of its `Retry-After` (at most an hour) and a backoff of 2 minutes that doubles for each consecutive 429, up to 15 minutes. The backoff steps down only after a streak of successes. The footer says "Rate-limited · retry 6:12 PM". A failed network poll gets one retry after 10 seconds before a banner shows. A wake from sleep refreshes after 5 seconds. A second copy exits at launch.

## Settings

Open Settings from the gear in the popover or with ⌘,. Spend-only accounts pace by calendar time until you turn on "Pace monthly spend by workdays", and a quiet "Pace by workdays in Settings…" line under the row points there until you've opened Settings once. Each pacing choice shows only when the account has that kind of row, and "Pace weekly limits by workdays" moves the weekly notches the same way.

Work time counts whole days on the weekdays your region treats as working days, with no hours. Check other weekdays in or out, or turn on "Only count work hours" to set a start and end time. A day off counts as zero work time. Days off are an in-app list of local dates, and a range drops off the list once it is behind every pacing period. Nothing reads your calendar.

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

Pacebar reads Claude Code's sign-in from the login Keychain with `/usr/bin/security find-generic-password -s "Claude Code-credentials" -w`, so the Keychain prompt names `security`. Choose Always Allow. After a Deny, Pacebar stops reading on its own and shows the last numbers. Press Refresh (⌘R) to try again.

It never refreshes the token, and never writes or logs it. It sends the token only to `https://api.anthropic.com/api/oauth/usage`. When the token expires, it shows stale numbers until Claude Code refreshes it.

It stores your pacing settings and a record of the alerts it has sent, in its preferences. Because the app is ad-hoc signed, macOS may ask for notification permission again after an update.

## The endpoint

`GET https://api.anthropic.com/api/oauth/usage` with the header `anthropic-beta: oauth-2025-04-20` is what Claude Code uses. It's undocumented and may change or break without notice. Decoding is lenient, so unknown fields are ignored.

## Logs

```bash
log stream --level info --predicate 'subsystem == "io.github.childish-sambino.pacebar"'
```

Stdout and stderr go to `~/Library/Logs/Pacebar.log` for a source install and to `$(brew --prefix)/var/log/pacebar.log` for Homebrew.

## Development

- `swift test` runs the tests.
- `swift run Pacebar --snapshot tmp/snapshots` renders every fixture scenario and the Settings window in light and dark.
- `swift scripts/make-icon.swift` redraws the app icon into `Resources/AppIcon.icns`.
- `./probe.sh` writes a raw usage response, with the token removed, to `tmp/probe/`.

## Releasing

1. Set `CFBundleShortVersionString` in `Info.plist` with `plutil -replace`, bump `CFBundleVersion` by one, commit, and push.
2. Tag the commit and push the tag: `git tag -a vX.Y.Z -m vX.Y.Z && git push origin vX.Y.Z`. Never move a pushed tag.
3. Create the release: `gh release create vX.Y.Z --title vX.Y.Z --notes "..."`.
4. Update the formula as the [tap's README](https://github.com/childish-sambino/homebrew-tap#updating-a-formula) says, checks included.

## License

MIT
