#!/bin/sh
# Installs or updates the widget and the usage checker. Your own policy, dates and settings are kept.
#   ./install.sh                 install to ~/UsageWidget, start it now and at every login
#   ./install.sh --no-start      build and copy only
#   USAGE_WIDGET_HOME=/some/folder ./install.sh
set -eu
cd "$(dirname "$0")"
HERE=$(pwd); DEST="${USAGE_WIDGET_HOME:-$HOME/UsageWidget}"; LABEL=local.usage-widget; START=yes
case "${1:-}" in "") ;; --no-start) START=no ;; *) echo "Use: ./install.sh [--no-start]"; exit 2 ;; esac
case "$DEST" in /*) ;; *) echo "USAGE_WIDGET_HOME must be a full path."; exit 2 ;; esac
case "$DEST" in *[\&\<\>\"]*) echo "The folder name can't contain & < > or quotes."; exit 2 ;; esac
[ "$(uname -s)" = Darwin ] || { echo "The widget needs a Mac."; exit 1; }
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || { echo "The widget needs macOS 15 or later."; exit 1; }
xcrun --find swiftc >/dev/null 2>&1 || { echo "Install Apple's command line tools first: xcode-select --install"; exit 1; }
[ "$DEST" != "$HERE" ] || { echo "Choose a folder other than this one."; exit 1; }

# Never write over a different app or an unrelated folder.
ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" widget/Info.plist)
if [ -d "$DEST/Usage Widget.app" ]; then
  OLD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$DEST/Usage Widget.app/Contents/Info.plist" 2>/dev/null || true)
  [ "$OLD" = "$ID" ] || { echo "$DEST already holds a different Usage Widget ($OLD). Nothing was changed. Set USAGE_WIDGET_HOME to another folder."; exit 1; }
elif [ -d "$DEST" ] && [ -n "$(ls -A "$DEST")" ]; then
  echo "$DEST already exists and holds something else. Nothing was changed. Set USAGE_WIDGET_HOME to another folder."; exit 1
fi

mkdir -p "$DEST/data"
# Remember where claude and codex are, since a login item does not see your shell's PATH.
: > "$DEST/data/tool-dirs.txt"; FOUND=""
for t in claude codex; do
  P=$(command -v "$t" || true)
  case "$P" in /*) dirname "$P" >> "$DEST/data/tool-dirs.txt"; FOUND="$FOUND $t" ;; esac
done
[ -n "$FOUND" ] || echo "Note: neither claude nor codex was found. Install one, sign in, then run this again."

widget/build.sh "$DEST"
cp usage-check Uninstall.command docs/POLICY.md docs/AGENT-INSTRUCTIONS.md "$DEST/"; chmod +x "$DEST/usage-check" "$DEST/Uninstall.command"
[ -e "$DEST/usage-policy.json" ] || cp usage-policy.example.json "$DEST/usage-policy.json"
[ -e "$DEST/dates.json" ] || cp dates.example.json "$DEST/dates.json"

if [ "$START" = no ]; then echo "Installed in $DEST. Not started."; exit 0; fi
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"; mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$LABEL</string>
<key>ProgramArguments</key><array><string>/usr/bin/open</string><string>-g</string><string>$DEST/Usage Widget.app</string></array>
<key>RunAtLoad</key><true/>
<key>LimitLoadToSessionType</key><string>Aqua</string>
</dict></plist>
P
plutil -lint -s "$PLIST"
pkill -f "$DEST/Usage Widget.app/Contents/MacOS/UsageWidget" 2>/dev/null && sleep 1 || true
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Installed in $DEST and started. Look on your desktop, and choose Allow when macOS asks about notifications."
echo "Set your limits in $DEST/usage-policy.json, or run: $DEST/usage-check --set claude=80"
