#!/bin/bash
# Removes the copy of Pacebar that install.sh put in ~/Applications, along with its
# LaunchAgent and log. A Homebrew install is removed with brew instead.

set -euo pipefail

LABEL="io.github.childish-sambino.pacebar"
APP="$HOME/Applications/Pacebar.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/Pacebar.log"
DOMAIN="gui/$(id -u)"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

source_present=false
if [ -e "$PLIST" ] || [ -e "$APP" ] || launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
    source_present=true
fi
# Homebrew may not be on PATH in a minimal shell.
BREW="$(command -v brew || true)"
if [ -z "$BREW" ]; then
    for candidate in /opt/homebrew/bin/brew /usr/local/bin/brew; do
        if [ -x "$candidate" ]; then
            BREW="$candidate"
            break
        fi
    done
fi

brew_present=false
if [ -n "$BREW" ] && "$BREW" list --formula --versions pacebar >/dev/null 2>&1; then
    brew_present=true
fi

if ! $source_present; then
    if $brew_present; then
        echo "Pacebar was installed with Homebrew. Remove it with brew services stop pacebar && brew uninstall pacebar." >&2
        exit 1
    fi
    echo "No ./install.sh copy of Pacebar found."
    exit 0
fi

if launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; then
    # The wait loop below is the real check that the job is gone.
    launchctl bootout "$DOMAIN/$LABEL" || true
fi
tries=0
while launchctl print "$DOMAIN/$LABEL" >/dev/null 2>&1; do
    tries=$((tries + 1))
    if [ "$tries" -ge 30 ]; then
        echo "Pacebar agent is still loaded after 15 s; giving up." >&2
        exit 1
    fi
    sleep 0.5
done

# Matches only this copy's path, so a Homebrew-run copy keeps running.
pkill -f "$APP/Contents/MacOS/Pacebar" || true

if [ -e "$APP" ]; then
    "$LSREGISTER" -u "$APP" || true
fi
rm -f "$PLIST" "$LOG"
rm -rf "$APP"

echo "Removed Pacebar. Its settings stay in ~/Library/Preferences/io.github.childish-sambino.pacebar.plist (defaults delete io.github.childish-sambino.pacebar removes them)."
if $brew_present; then
    echo "Homebrew has pacebar installed too: start it with brew services restart pacebar, or remove it with brew services stop pacebar && brew uninstall pacebar."
fi
