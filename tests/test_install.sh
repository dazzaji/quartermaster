#!/bin/sh
# Installs, updates and removes the app in a temporary home folder. Nothing is started, and your own copy is not touched.
set -u
cd "$(dirname "$0")/.."; R=$PWD; T=$(mktemp -d); BAD=0; export HOME="$T/home dir" QUARTERMASTER_APPS="$T/Apps"; mkdir -p "$HOME" "$QUARTERMASTER_APPS"; unset QUARTERMASTER_HOME
S="$HOME/Library/Application Support/Quartermaster"; C="$HOME/.local/bin/usage-check"; A="$QUARTERMASTER_APPS/Quartermaster.app"; ID=local.quartermaster.Quartermaster
t() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected $2, got $3"; BAD=1; fi; }
has() { if [ -e "$1" ]; then echo yes; else echo no; fi; }
fake() { mkdir -p "$1/Contents"; /usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string $2" "$1/Contents/Info.plist" >/dev/null; }

./install.sh --no-start > "$T/1.txt" 2>&1; t "installs" 0 $?; tail -5 "$T/1.txt"
codesign --verify --strict "$A"; t "is signed" 0 $?
t "starts with 80% limits" 80 "$("$C" --policy | sed -n 's/.*"claude" : \([0-9]*\),*/\1/p' | head -1)"
"$C" --set claude=52 >/dev/null; ./install.sh --no-start > "$T/2.txt" 2>&1; t "updates" 0 $?; t "an update keeps limits" 52 "$("$C" --policy | sed -n 's/.*"claude" : \([0-9]*\),*/\1/p' | head -1)"
t "no login item without a start" no "$(has "$HOME/Library/LaunchAgents/local.quartermaster.plist")"
./install.sh --uninstall > "$T/3.txt" 2>&1; t "uninstalls" "0 no no" "$? $(has "$A") $(has "$C")"; t "keeps the settings" yes "$(has "$S/usage-policy.json")"
fake "$A" com.example.other; ./install.sh --no-start >/dev/null 2>&1; t "refuses a different app" "1 com.example.other" "$? $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$A/Contents/Info.plist")"
./install.sh --uninstall >/dev/null 2>&1; t "won't uninstall a different app" "1 yes" "$? $(has "$A")"
mv "$A" "$T/other.app"; mkdir -p "$(dirname "$C")"; echo mine > "$C"; ./install.sh --no-start >/dev/null 2>&1; t "refuses a different command" "1 mine" "$? $(cat "$C")"
[ $BAD = 0 ] && echo "ALL PASSED"; exit $BAD
