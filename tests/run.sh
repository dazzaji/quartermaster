#!/bin/sh
# Runs every test on a separate copy, with made-up numbers and no alerts. Pictures are saved in the folder it prints.
set -u
cd "$(dirname "$0")"; T=$(mktemp -d); BAD=0; export TEST_DATES="$PWD/test-dates.json"
echo "Working in $T"
python3 test_usage_check.py > "$T/checker.txt" 2>&1; echo "exit $?" >> "$T/checker.txt"
swiftc -D UITEST -swift-version 5 -o "$T/widget" ../widget/Core.swift ../widget/Reminders.swift SelfTest.swift UITest.swift ../widget/main.swift || exit 1
one() { # name, seconds allowed, arguments. Each has its own folder, with dates a few days from now.
  N=$1; S=$2; shift 2; H="$T/$N"; mkdir -p "$H/shots" "$H/data/empty"
  python3 - "$TEST_DATES" "$H/dates.json" <<'P'
import datetime, json, sys
rows = json.load(open(sys.argv[1])); day = datetime.datetime.now().astimezone().replace(microsecond=0)
for r, (n, h, m) in zip(rows, ((3, 23, 59), (12, 16, 0), (17, 23, 59), (75, 23, 59))):
    r["due"] = (day + datetime.timedelta(days=n)).replace(hour=h, minute=m, second=0).isoformat()
json.dump(rows, open(sys.argv[2], "w"))
P
  USAGE_WIDGET_HOME="$H" SHOTS="$H/shots" perl -e 'alarm shift; exec @ARGV' "$S" "$T/widget" "$@" > "$T/$N.txt" 2>&1; echo "exit $?" >> "$T/$N.txt"; }
for P in read alerts asleep; do one "$P" 90 --selftest "$P" & done
for P in clicks states reminders; do one "$P" 60 "$P" & done
wait
for N in checker read alerts asleep clicks states reminders; do
  if [ "$(tail -1 "$T/$N.txt")" = "exit 0" ]; then echo "passed  $N"; else echo "FAILED  $N"; BAD=1; grep -vE "^ok" "$T/$N.txt" | tail -25; fi
done
exit $BAD
