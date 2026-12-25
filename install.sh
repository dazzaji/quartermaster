#!/bin/sh
# Builds Usage Widget on this Mac and installs or updates it. Your limits, dates and settings are kept.
#   ./install.sh               build, install, open it, and start it at each login
#   ./install.sh --no-start    build and install only
#   ./install.sh --uninstall   remove the app, the command and the login item, and keep your settings
# It needs no administrator password and downloads nothing.
set -eu
cd "$(dirname "$0")"
MODE=install; START=yes
case "${1:-}" in "") ;; --no-start) START=no ;; --uninstall) MODE=uninstall ;; *) echo "Use: ./install.sh [--no-start | --uninstall]"; exit 2 ;; esac
[ "$(uname -s)" = Darwin ] || { echo "Usage Widget needs a Mac."; exit 1; }

NAME="Usage Widget"; ID=local.usage-widget.UsageWidget
APPS="${USAGE_WIDGET_APPS:-/Applications}"; [ -w "$APPS" ] || APPS="$HOME/Applications"
APP="$APPS/$NAME.app"; COMMAND="$HOME/.local/bin/usage-check"; LOGIN="$HOME/Library/LaunchAgents/local.usage-widget.plist"
DATA="${USAGE_WIDGET_HOME:-$HOME/Library/Application Support/$NAME}"
MARK="# Usage Widget command"

app_id() { /usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$1/Contents/Info.plist" 2>/dev/null || true; }
stop() { # the copy at this path only
  pkill -f "^$1/Contents/MacOS/UsageWidget" 2>/dev/null || return 0
  for i in 1 2 3 4 5 6 7 8 9 10; do pgrep -f "^$1/Contents/MacOS/UsageWidget" >/dev/null || return 0; sleep 0.3; done; }

# Never replace something that isn't ours.
if [ -e "$APP" ] && [ "$(app_id "$APP")" != "$ID" ]; then echo "$APP is a different app. Nothing was changed."; exit 1; fi
if [ -e "$COMMAND" ] && ! grep -q "$MARK" "$COMMAND"; then echo "$COMMAND is a different program. Nothing was changed."; exit 1; fi

if [ "$MODE" = uninstall ]; then
  stop "$APP"; [ ! -e "$LOGIN" ] || launchctl bootout "gui/$(id -u)/local.usage-widget" 2>/dev/null || true
  rm -f "${LOGIN:?}" "${COMMAND:?}"; rm -rf "${APP:?}"
  echo "Usage Widget is removed. Your settings are still in $DATA."
  echo "If an agent's instructions mention usage-check, remove that rule too."; exit 0
fi

[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ] || { echo "Usage Widget needs macOS 15 or later."; exit 1; }
xcrun --find swiftc >/dev/null 2>&1 || { echo "Apple's command line tools are missing. Run: xcode-select --install"; echo "A window opens for the person at this Mac to approve. Then run this again."; exit 1; }

app/build.sh "$PWD/build"
mkdir -p "$APPS" "$DATA/data" "$HOME/.local/bin"

# Remember where claude and codex are, since an app does not see your shell's PATH.
: > "$DATA/data/tool-dirs.txt"; FOUND=""
for t in claude codex; do
  P=$(command -v "$t" || true)
  case "$P" in /*) dirname "$P" >> "$DATA/data/tool-dirs.txt"; FOUND="$FOUND $t" ;; esac
done

# The first version kept everything in ~/UsageWidget. Bring its settings along, once, and point its command here.
OLD="$HOME/UsageWidget"
if [ "$(app_id "$OLD/$NAME.app")" = "$ID" ] && [ -f "$OLD/usage-check" ]; then
  stop "$OLD/$NAME.app"
  for f in usage-policy.json dates.json data/state.json data/codex-credits.json data/claude-stopped; do
    if [ -e "$OLD/$f" ] && [ ! -e "$DATA/$f" ]; then cp "$OLD/$f" "$DATA/$f"; fi; done
  MOVED=yes
else MOVED=no; fi

stop "$APP"; rm -rf "${APP:?}"; ditto "build/$NAME.app" "$APP"
{ echo "#!/bin/sh"; echo "$MARK"
  [ -z "${USAGE_WIDGET_HOME:-}" ] || echo "export USAGE_WIDGET_HOME=\"$DATA\""
  echo "exec \"$APP/Contents/MacOS/UsageWidget\" usage-check \"\$@\""; } > "$COMMAND.new"
chmod +x "$COMMAND.new"; mv -f "$COMMAND.new" "$COMMAND"
if [ "$MOVED" = yes ]; then cp "$COMMAND" "$OLD/usage-check"; chmod +x "$OLD/usage-check"; echo "Your limits and dates from $OLD were brought along. You can put that folder in the Trash once no agent instructions mention it."; fi

"$COMMAND" --init || echo "The first limits file could not be created. Open the app to see why."

echo "Installed $APP"
echo "Installed $COMMAND"
[ -n "$FOUND" ] || echo "Note: neither claude nor codex was found. Install one, sign in, then run this again."
[ "$START" = yes ] || { echo "Not started."; exit 0; }
if [ -n "${USAGE_WIDGET_HOME:-}" ]; then open --env USAGE_WIDGET_HOME="$DATA" "$APP"; else open "$APP"; fi
echo "Started. The window is open, and the widget is on the desktop. It will start at each login; Settings in the app turns that off."
echo "If macOS asks about notifications, choose Allow."
