#!/bin/sh
# Runs every test on separate copies, with made-up numbers and no alerts. Pictures are saved in the folder it prints.
set -u
cd "$(dirname "$0")"; T=$(mktemp -d); BAD=0; export TEST_DATES="$PWD/test-dates.json"
echo "Working in $T"; cp ../app/icon.icns "$T/"
./test_install.sh > "$T/install.txt" 2>&1 & INSTALL=$!
swiftc -D UITEST -swift-version 5 -o "$T/widget" ../app/Core.swift ../app/Policy.swift ../app/Budget.swift ../app/Reminders.swift ../app/Window.swift ../app/MenuBar.swift ../app/Sprints.swift SelfTest.swift UITest.swift ../app/main.swift || exit 1
one() { # name, seconds allowed, arguments. Each has its own folder, with dates a few days from now.
  N=$1; S=$2; shift 2; H="$T/$N"; mkdir -p "$H/shots" "$H/data/empty"
  python3 - "$TEST_DATES" "$H/dates.json" <<'P'
import datetime, json, sys
rows = json.load(open(sys.argv[1])); day = datetime.datetime.now().astimezone().replace(microsecond=0)
for r, (n, h, m) in zip(rows, ((3, 23, 59), (12, 16, 0), (17, 23, 59), (75, 23, 59))):
    r["due"] = (day + datetime.timedelta(days=n)).replace(hour=h, minute=m, second=0).isoformat()
json.dump(rows, open(sys.argv[2], "w"))
P
  HOME="$H" QUARTERMASTER_HOME="$H" SHOTS="$H/shots" perl -e 'alarm shift; exec @ARGV' "$S" "$T/widget" "$@" > "$T/$N.txt" 2>&1; echo "exit $?" >> "$T/$N.txt"; }
for K in 0 1 2; do (PART="$K/3" QUARTERMASTER_BIN="$T/widget" python3 test_usage_check.py > "$T/checker$K.txt" 2>&1; echo "exit $?" >> "$T/checker$K.txt") & done   # a third of the tests each
for P in read alerts asleep budget; do one "$P" 90 --selftest "$P" & done
for P in clicks states reminders window; do one "$P" 90 "$P" --background & done
wait "$INSTALL"; echo "exit $?" >> "$T/install.txt"; wait
for N in install checker0 checker1 checker2 read alerts asleep budget clicks states reminders window; do
  if [ "$(tail -1 "$T/$N.txt")" = "exit 0" ]; then echo "passed  $N"; grep "^SKIPPED" "$T/$N.txt"; else echo "FAILED  $N"; BAD=1; grep -vE "^ok" "$T/$N.txt" | tail -25; fi
done
exit $BAD
