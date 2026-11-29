#!/bin/bash
# Builds Pacebar from this checkout, installs it to ~/Applications/Pacebar.app, and
# runs it at login through a LaunchAgent. Rerunning rebuilds and restarts, so it is
# safe. It refuses to run while Homebrew has pacebar installed.

set -euo pipefail

PKG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LABEL="io.github.childish-sambino.pacebar"
APP="$HOME/Applications/Pacebar.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/Pacebar.log"
DOMAIN="gui/$(id -u)"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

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

if [ -n "$BREW" ] && "$BREW" list --formula --versions pacebar >/dev/null 2>&1; then
    echo "Pacebar is installed with Homebrew. Update it with brew upgrade childish-sambino/tap/pacebar, or remove it first with brew services stop pacebar && brew uninstall pacebar." >&2
    exit 1
fi

if [[ "$(xcode-select -p 2>/dev/null || true)" == *CommandLineTools ]] || ! xcrun -f swift >/dev/null 2>&1; then
    echo "Install Xcode 16 or later (the Command Line Tools alone don't build Pacebar). If Xcode is installed, select it with sudo xcode-select -s /Applications/Xcode.app." >&2
    exit 1
fi

cd "$PKG_DIR"
swift build -c release --product Pacebar
BIN="$(swift build -c release --show-bin-path)/Pacebar"

# Stage the bundle and sign it before touching the installed copy. Ad-hoc signing
# seals Info.plist into the signature.
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT
mkdir -p "$STAGE_DIR/Pacebar.app/Contents/MacOS" "$STAGE_DIR/Pacebar.app/Contents/Resources"
cp "$BIN" "$STAGE_DIR/Pacebar.app/Contents/MacOS/Pacebar"
cp "$PKG_DIR/Info.plist" "$STAGE_DIR/Pacebar.app/Contents/Info.plist"
cp "$PKG_DIR/Resources/AppIcon.icns" "$STAGE_DIR/Pacebar.app/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$STAGE_DIR/Pacebar.app"

# Stop the running copy. bootout returns before the process exits, and bootstrap
# fails until it has, so wait for the job to disappear.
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

# A copy started by hand (not through launchd) would survive bootout and keep the old binary.
# The pattern is this install's path, so a Homebrew-run copy is left alone.
pkill -f "$APP/Contents/MacOS/Pacebar" || true

mkdir -p "$HOME/Applications"
rm -rf "$APP"
mv "$STAGE_DIR/Pacebar.app" "$APP"
"$LSREGISTER" -f "$APP"

mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cat >"$PLIST" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$LABEL</string>
    <key>ProgramArguments</key>
    <array>
        <string>$APP/Contents/MacOS/Pacebar</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
    <key>ProcessType</key>
    <string>Interactive</string>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
    <key>StandardOutPath</key>
    <string>$LOG</string>
    <key>StandardErrorPath</key>
    <string>$LOG</string>
</dict>
</plist>
PLIST_EOF
plutil -lint "$PLIST"

launchctl enable "$DOMAIN/$LABEL"
launchctl bootstrap "$DOMAIN" "$PLIST"
echo "Pacebar installed at ~/Applications/Pacebar.app and running (launchd label $LABEL)."
