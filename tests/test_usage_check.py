"""Runs the real usage-check command with made-up claude and codex programs. QUARTERMASTER_BIN is the program to test."""
import calendar, concurrent.futures, json, os, re, stat, subprocess, tempfile, time, unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
BIN = os.environ["QUARTERMASTER_BIN"]
NOW = datetime.now(timezone.utc).replace(microsecond=0)
iso = lambda **k: (NOW + timedelta(**k)).strftime("%Y-%m-%dT%H:%M:%SZ")

FAKE_CLAUDE = """#!/bin/sh
echo x >> "$HOME/claude-runs"; echo "$@" > "$HOME/claude-args"
[ -z "$ANTHROPIC_API_KEY" ] || exit 9
cat "$HOME/claude-answer"
"""
FAKE_CODEX = """#!/bin/sh
read a; echo '{"id":1,"result":{}}'; read b; read c; cat "$HOME/codex-answer"; sleep 5
"""


class Case(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory(); self.addCleanup(self.dir.cleanup)
        self.d = d = Path(self.dir.name); self.home = d / "settings"; self.data = self.home / "data"; self.file = self.home / "usage-policy.json"
        (d / "bin").mkdir(); self.data.mkdir(parents=True)
        (self.data / "tool-dirs.txt").write_text(str(d / "bin") + "\n")
        for name, text in (("claude", FAKE_CLAUDE), ("codex", FAKE_CODEX)):
            f = d / "bin" / name; f.write_text(text); f.chmod(f.stat().st_mode | stat.S_IXUSR)
        self.policy(); self.claude(); self.codex()

    def policy(self, **more): self.file.write_text(json.dumps({"enabled": True, "claude": 80, "codex": 60, "reserve": 2, **more}))

    def claude(self, week=20, fable=8, day=None, **more):
        """day: which day of the week it is, counted from the reset."""
        r = (NOW + timedelta(days=8 - day, hours=-12)) if day else None
        tail = f" · resets {r.strftime('%b')} {r.day} at {r.hour % 12 or 12}{'am' if r.hour < 12 else 'pm'} (UTC)" if r else ""
        text = f"Current week (all models): {week}% used{tail}\nCurrent week (Fable): {fable}% used\nCurrent session: 5% used"
        (self.d / "claude-answer").write_text(json.dumps({"result": text, "num_turns": 0, "total_cost_usd": 0, **more})); self.extra()

    def extra(self, on=False, age=0, account="a"):
        """What Claude Code keeps in its own settings file about paid extra usage."""
        (self.d / ".claude.json").write_text(json.dumps({"oauthAccount": {"accountUuid": "a"}, "cachedUsageUtilization": {"fetchedAtMs": (time.time() - age) * 1000, "accountUuid": account, "utilization": {"extra_usage": {"is_enabled": on}}}}))

    def codex(self, week=30, credits="100", short=None, day=3):
        limits = {"primary": {"usedPercent": week, "windowDurationMins": 10080, "resetsAt": time.time() + (7.5 - day) * 86400},
                  "secondary": short and {"usedPercent": short, "windowDurationMins": 300}, "credits": credits if isinstance(credits, dict) or credits is None else {"hasCredits": credits != "0", "unlimited": False, "balance": credits}}
        (self.d / "codex-answer").write_text(json.dumps({"id": 2, "result": {"rateLimits": limits}}) + "\n")

    def run_it(self, *args, **env):
        p = subprocess.run([BIN, "usage-check", *args], capture_output=True, text=True, timeout=60,
                           env={"HOME": str(self.d), "PATH": "/usr/bin:/bin", "QUARTERMASTER_HOME": str(self.home), **env})
        return p.returncode, p.stdout

    def check(self, *args, **env):
        code, out = self.run_it("--fresh", "--check", *args, **env); answer = json.loads(out)
        self.assertEqual(code, 0 if answer["verdict"] == "ok" else 3)
        self.answer = answer
        return answer["verdict"], answer["why"]

    def runs(self): return len((self.d / "claude-runs").read_text().split())


class Checks(Case):
    def test_reserve_and_limit(self):
        for week, expected in ((77, "ok"), (78, "hold"), (80, "hold"), (100, "hold")):
            self.claude(week=week)
            self.assertEqual(self.check("claude", "--model", "claude-opus-5-6")[0], expected, week)
        self.codex(week=57); self.assertEqual(self.check("codex")[0], "ok")
        self.codex(week=58); self.assertEqual(self.check("codex")[0], "hold")

    def test_model_limits(self):
        self.claude(week=20, fable=90)
        self.assertEqual(self.check("claude", "--model", "claude-fable-5-2")[0], "hold")
        self.assertEqual(self.check("claude", "--model", "claude-opus-5-6")[0], "ok")
        self.claude(week=30, fable=8); self.policy(model_limits={"opus": 25, "fable": 50})
        self.assertEqual(self.check("claude", "--model", "claude-opus-5-6")[0], "hold")
        self.assertEqual(self.check("claude", "--model", "claude-fable-5-2")[0], "ok")

    def test_policy_off_keeps_provider_limits(self):
        self.policy(enabled=False)
        self.claude(week=95); self.assertEqual(self.check("claude", "--model", "opus")[0], "ok")
        self.claude(week=100); self.assertEqual(self.check("claude", "--model", "opus")[0], "hold")
        self.codex(week=10, short=100); self.assertEqual(self.check("codex")[0], "hold")

    def test_anything_unclear_holds(self):
        for answer in ("", "not json", json.dumps({"result": "Not logged in"}), json.dumps({"result": "Current week (all models): lots"})):
            (self.d / "claude-answer").write_text(answer)
            self.assertEqual(self.check("claude", "--model", "opus")[0], "hold", answer)
        self.claude(num_turns=1); self.assertIn("could not report usage", self.check("claude", "--model", "opus")[1])
        (self.d / "codex-answer").write_text('{"id":2,"error":{"message":"no"}}\n'); self.assertEqual(self.check("codex")[0], "hold")
        self.codex(); self.claude()
        for text in ("", "{}", "[]", '{"enabled":"yes","claude":80,"codex":60}', '{"enabled":true,"claude":800,"codex":60}', '{"enabled":true,"claude":true,"codex":60}'):
            self.file.write_text(text); self.assertEqual(self.check("codex")[0], "hold", text)
        self.file.unlink(); self.assertEqual(self.check("codex")[0], "hold")

    def test_a_charge_happens_at_most_once(self):
        self.claude(total_cost_usd=0.05, num_turns=1)
        for _ in range(4): self.assertEqual(self.check("claude", "--model", "opus")[0], "hold")
        self.assertEqual(self.runs(), 1)
        self.claude(); self.assertEqual(self.check("claude", "--model", "opus")[0], "hold"); self.assertEqual(self.check("codex")[0], "ok")
        self.assertEqual(self.run_it("--resume-claude")[0], 0); self.assertEqual(self.check("claude", "--model", "opus")[0], "ok")

    def test_the_check_names_no_real_model(self):
        self.check("claude", "--model", "opus")
        self.assertIn("--model usage-check-only", (self.d / "claude-args").read_text())

    def test_version_numbers_never_matter(self):
        opus = ("claude-opus-4-6", "claude-opus-5-5", "claude-opus-5-6", "Opus 4.6", "opus", "opus[1m]", "claude-opus-9-9", "claude-sonnet-4-5", "claude-3-5-sonnet-20241022", "us.anthropic.claude-haiku-5-5", "claude-newname-9", "claude-6-1")
        fable = ("claude-fable-5-2", "claude-fable-4", "Fable", "fable 9.1")
        for week, fable_used, a, b in ((20, 100, "ok", "hold"), (79, 8, "hold", "ok"), (20, 8, "ok", "ok")):
            self.claude(week=week, fable=fable_used); self.policy(model_limits={"fable": 90})
            for names, expected in ((opus, a), (fable, b if week < 78 else "hold")):
                for name in names: self.assertEqual(self.check("claude", "--model", name)[0], expected, (name, week, fable_used))

        self.claude(week=20, fable=85); self.assertEqual(self.check("claude", "--model", "claude-fable-9")[0], "ok"); self.assertEqual(self.answer["reading"]["models"]["fable"], 85)
        self.policy(); self.assertEqual(self.check("claude", "--model", "claude-fable-9")[0], "hold")

    def test_a_vague_name_gets_every_models_limit(self):
        for name in ("best", "default", "claude", "inherit", " "):
            self.claude(week=20, fable=8); self.policy(); self.assertEqual(self.check("claude", "--model", name)[0], "ok", name)
            self.claude(week=20, fable=79); v, why = self.check("claude", "--model", name); self.assertEqual(v, "hold"); self.assertIn("doesn't say which Claude model", why)
            self.claude(week=20); self.policy(model_limits={"sonnet": 10}); self.assertEqual(self.check("claude", "--model", name)[0], "hold", name)
        self.assertEqual(self.check("claude", "--model", "opusplan")[0], "hold"); self.assertEqual(self.check("claude", "--model", "claude-opus-4-6")[0], "ok")

    def test_missing_program_holds(self):
        (self.d / "bin/codex").unlink()
        (self.d / "bin/claude").unlink()
        for p in ("claude", "codex"):
            if not any(Path(x, p).exists() for x in ("/opt/homebrew/bin", "/usr/local/bin")): self.assertIn("not found", self.check(p, "--model", "opus")[1])

    def age(self, provider, hours):
        """Makes the saved reading and its history older."""
        f = self.data / f"reading-{provider}.json"; r = json.loads(f.read_text())
        for k in ("at", "asked", "extraAt"):
            if k in r: r[k] -= hours * 3600
        f.write_text(json.dumps(r)); [x.unlink() for x in self.data.glob(f"history-{provider}*.json")]
        if provider == "claude" and hours: self.extra(json.loads((self.d / ".claude.json").read_text())["cachedUsageUtilization"]["utilization"]["extra_usage"]["is_enabled"], age=hours * 3600)

    def credits_age(self, hours):
        f = self.data / "codex-credits.json"; k = json.loads(f.read_text()); k["at"] = str(time.time() - hours * 3600); f.write_text(json.dumps(k))

    def test_a_check_waiting_behind_one_that_cost_something(self):
        self.claude(week=20); self.check("claude", "--model", "opus"); a = json.loads((self.d / "claude-answer").read_text()); a["total_cost_usd"] = 0.05; (self.d / "claude-answer").write_text(json.dumps(a)); f = self.d / "bin/claude"; f.write_text(f.read_text().replace("#!/bin/sh\n", "#!/bin/sh\nsleep 2\n", 1))
        with concurrent.futures.ThreadPoolExecutor() as e:
            x = e.submit(self.run_it, "--check", "claude", "--model", "opus", "--fresh"); time.sleep(0.7); y = e.submit(self.run_it, "--check", "claude", "--model", "opus"); self.assertEqual((x.result()[0], y.result()[0]), (3, 3))

    def test_switching_paid_usage_within_a_minute(self):
        ask = lambda *a: self.run_it("--check", "claude", "--model", "opus", *a)[0]; self.claude(week=20); self.assertEqual(ask(), 0)
        for on in (True, False, True): self.extra(on); self.assertEqual(ask(), 3 if on else 0); (self.d / ".claude.json").unlink(); (self.d / "claude-answer").write_text(""); self.assertEqual(ask("--fresh"), 3 if on else 0)

    def test_another_account_starts_afresh(self):
        ask = lambda: self.run_it("--check", "claude", "--model", "opus", "--fresh")[0]; f = self.d / ".claude.json"
        for first, then in ((91, 20), (20, 91)):
            (self.data / "reading-claude.json").unlink(missing_ok=True); self.claude(week=first); self.assertEqual(ask(), 3 if first == 91 else 0); self.claude(week=then); j = json.loads(f.read_text()); j["oauthAccount"]["accountUuid"] = j["cachedUsageUtilization"]["accountUuid"] = "second"; j["cachedUsageUtilization"]["fetchedAtMs"] -= 90000; f.write_text(json.dumps(j)); self.assertEqual(ask(), 3 if then == 91 else 0)

    def test_files_from_the_first_builds(self):
        # Those kept no date for the report, and only the accepted balance.
        self.claude(week=40); self.check("claude", "--model", "opus"); f = self.data / "reading-claude.json"; r = json.loads(f.read_text())
        for k in ("asked", "extra", "extraAt", "account", "otherAccount"): r.pop(k, None)
        f.write_text(json.dumps(r)); self.extra(age=3600); (self.d / "claude-answer").write_text(""); self.assertEqual(self.check("claude", "--model", "opus")[0], "ok"); self.assertGreater(self.answer["seconds_old"], 3500)
        for last, expected in (("100", "ok"), ("90", "hold")):
            self.codex(week=30, credits=last); self.check("codex"); f = self.data / "codex-credits.json"; f.write_text('{"accepted":"100"}'); os.utime(f, (time.time() - 86400,) * 2); self.codex(week=30, credits=None)
            for _ in range(2): self.assertEqual(self.check("codex")[0], expected, last)

    def test_a_first_build_that_saw_credits_appear(self):
        self.codex(credits="0.00"); self.check("codex"); f = self.data / "reading-codex.json"; r = json.loads(f.read_text()); r["credits"] = "unknown"; f.write_text(json.dumps(r)); (self.data / "codex-credits.json").write_text('{"accepted":"0.00"}')
        self.codex(credits=None); self.assertEqual(self.check("codex")[0], "hold"); self.assertEqual(self.check("codex")[0], "hold")

    def test_a_change_counts_even_if_it_can_not_be_written_down(self):
        self.codex(week=30, credits="100"); self.check("codex"); self.codex(week=34, credits="90"); self.data.chmod(0o500); self.addCleanup(self.data.chmod, 0o700); v = self.check("codex")[0]; self.data.chmod(0o700); self.assertEqual(v, "hold"); self.assertIs(self.answer["credits_changed"], True)

    def test_a_new_account_without_a_report(self):
        self.claude(week=20); self.check("claude", "--model", "opus"); f = self.d / ".claude.json"; self.claude(week=26); f.write_text(json.dumps({"oauthAccount": {"accountUuid": "second"}})); self.assertEqual(self.run_it("--check", "claude", "--model", "opus", "--fresh")[0], 3); self.assertNotIn("extra_usage", json.loads(self.run_it("--check", "claude", "--model", "opus", "--fresh")[1])["reading"])

    def test_figures_with_a_date_replace_figures_without(self):
        f = self.d / ".claude.json"; self.claude(week=91); f.unlink(); self.check("claude", "--model", "opus"); self.claude(week=20); self.extra(age=90); self.assertEqual(self.run_it("--check", "claude", "--model", "opus", "--fresh")[0], 0); self.assertEqual([x["used"] for x in json.loads((self.data / "history-claude.json").read_text())], [20])

    def test_zero_is_zero_however_it_is_written(self):
        self.codex(credits="0.00"); self.assertEqual(self.check("codex")[0], "ok"); self.codex(credits={"hasCredits": False, "unlimited": False, "balance": None})
        for _ in range(2): self.assertEqual(self.check("codex")[0], "ok"); self.assertIs(self.answer["credits_changed"], False)
        self.codex(credits="0.01"); self.assertEqual(self.check("codex")[0], "hold")

    def test_a_plain_reading_notices_credits_too(self):
        self.codex(credits="100"); self.check("codex"); self.codex(credits="90"); self.run_it("--fresh"); self.codex(credits=None); self.assertEqual(self.check("codex")[0], "hold"); self.assertEqual(self.run_it("--accept-credits")[0], 3); self.assertEqual(self.check("codex")[0], "hold")
        self.codex(credits="90"); self.assertEqual(self.run_it("--accept-credits")[0], 0); self.codex(credits=None); self.assertEqual(self.check("codex")[0], "ok")

    def test_runway_ends_with_the_sprint(self):
        self.codex(week=70); self.policy(codex=60, exceptions={"x": {"limits": {"codex": 90}, "approval": "test", "starts_utc": (NOW - timedelta(days=1)).strftime("%Y-%m-%dT%H:%M:%SZ"), "expires_utc": (datetime.now(timezone.utc) + timedelta(minutes=2)).strftime("%Y-%m-%dT%H:%M:%SZ")}})
        self.assertEqual(self.check("codex", "--task", "x")[0], "ok"); self.assertLess((datetime.fromisoformat(self.answer["keep_going_until"].replace("Z", "+00:00")) - datetime.now(timezone.utc)).total_seconds(), 121)

    def test_each_limit_has_its_own_pace(self):
        for fable_was, fable, expected in ((72, 72, "ok"), (69, 75, "hold")):
            self.claude(week=41, fable=fable); self.check("claude", "--model", "fable"); self.age("claude", 1); r = json.loads((self.data / "reading-claude.json").read_text())
            for n, was, now in (("claude", 25, 41), ("claude-fable", fable_was, fable)): (self.data / f"history-{n}.json").write_text(json.dumps([{"at": r["at"] - 3 * 3600, "used": was}, {"at": r["at"], "used": now}]))
            (self.d / "claude-answer").write_text(""); self.assertEqual(self.check("claude", "--model", "fable")[0], expected); self.assertAlmostEqual(self.answer["estimate"]["models"]["fable"], fable + max(2, (fable - fable_was) / 2), delta=0.2)

    def test_a_glitch_does_not_stop_work(self):
        ask = lambda *a: self.check("claude", "--model", "opus", *a); breaks = ("", "not json", json.dumps({"result": "Not logged in"}), json.dumps({"result": "Something else"}))
        for broken in breaks:
            self.claude(week=40); ask(); self.age("claude", 1); (self.d / "claude-answer").write_text(broken)
            v, why = ask(); self.assertEqual(v, "ok", broken); self.assertIn("is about 42%", why); self.assertIn("40% was confirmed 60 minutes ago", why)
            a = self.answer; self.assertEqual((a["estimated"], a["estimate"]["weekly"], a["reading"]["weekly"], a["reading"]["extra_usage"]), (True, 42, 40, False)); self.assertGreater(a["seconds_old"], 3500); self.assertTrue(a["no_new_reading_because"])
        self.claude(week=40); self.assertEqual(ask()[0], "ok"); self.assertNotIn("estimated", self.answer); self.assertLess(self.answer["seconds_old"], 5)
        self.codex(week=30); self.check("codex"); self.age("codex", 1); (self.d / "codex-answer").write_text('{"id":2,"error":{"message":"no"}}\n')
        self.assertEqual(self.check("codex")[0], "ok"); self.assertEqual((self.answer["estimate"]["weekly"], self.answer["credits_changed"]), (32, False))

    def test_old_figures_that_claude_code_repeats(self):
        ask = lambda *a: self.check("claude", "--model", "opus", *a)
        self.claude(week=40); self.extra(age=1800); v, why = ask(); self.assertEqual(v, "ok"); self.assertTrue(self.answer["estimated"]); self.assertIn("is about 41%", why); self.assertIn(self.answer["seconds_old"], range(1795, 1806))
        n = self.runs(); self.run_it("--check", "claude", "--model", "opus"); self.assertEqual(self.runs(), n)   # still asked only once a minute
        self.claude(week=77); self.extra(age=1800); self.assertEqual(ask()[0], "hold"); self.assertNotIn("used up", self.answer["why"]); self.assertIn("estimate", self.answer["why"]); self.assertIs(self.answer["may_finish_current_work"], True)

    def test_an_estimate_runs_out(self):
        ask = lambda *a: self.check("claude", "--model", *a)
        def last(week, hours, fable=8): self.claude(week=week, fable=fable); ask("opus"); self.age("claude", hours); (self.d / "claude-answer").write_text("")
        last(40, 11.9); self.assertEqual(ask("opus")[0], "ok"); last(40, 12.1); v, why = ask("opus"); self.assertEqual(v, "hold"); self.assertIn("no new Claude reading for 12 hours", why)
        last(70, 3); self.assertEqual(ask("opus")[0], "ok"); last(70, 5); self.assertEqual(ask("opus")[0], "hold")   # 2% an hour, and new work stops at 78%
        last(20, 3, fable=75); self.assertEqual(ask("fable")[0], "hold"); self.assertEqual(ask("opus")[0], "ok")
        last(80, 1); self.assertNotIn("estimate", ask("opus")[1]); self.assertEqual(ask("opus")[0], "hold")   # over the limit already when it was read
        self.claude(week=40); self.past("claude", (3, 10)); self.claude(week=40); ask("opus"); r = self.answer; self.assertLess((datetime.fromisoformat(r["keep_going_until"].replace("Z", "+00:00")) - datetime.now(timezone.utc)).total_seconds(), 2.7 * 3600); self.assertGreater((datetime.fromisoformat(r["keep_going_until"].replace("Z", "+00:00")) - datetime.now(timezone.utc)).total_seconds(), 2.3 * 3600)   # 30% in three hours: 15% an hour

    def test_an_ok_says_how_long_it_lasts(self):
        left = lambda: (datetime.fromisoformat(self.answer["keep_going_until"].replace("Z", "+00:00")) - datetime.now(timezone.utc)).total_seconds() / 3600
        self.claude(week=40); self.check("claude", "--model", "opus"); self.assertAlmostEqual(left(), 11.9, delta=0.2)
        self.past("claude"); self.claude(week=74); self.check("claude", "--model", "opus"); self.assertAlmostEqual(left(), 1.9, delta=0.2)
        self.claude(week=78); self.check("claude", "--model", "opus"); self.assertNotIn("keep_going_until", self.answer)

    def test_a_week_that_ended_counts_again_from_zero(self):
        self.codex(week=57, day=7.4); self.check("codex"); self.age("codex", 5); f = self.data / "reading-codex.json"; r = json.loads(f.read_text()); r["week"]["resets"] = time.time() - 978307200 - 3600; f.write_text(json.dumps(r))
        (self.d / "codex-answer").write_text(""); self.assertEqual(self.check("codex")[0], "ok"); self.assertEqual(self.answer["estimate"]["weekly"], 2)

    def test_signs_of_paid_usage_survive_a_failed_reading(self):
        ask = lambda: self.check("claude", "--model", "opus")
        self.claude(week=40); ask(); (self.d / "claude-answer").write_text(""); self.assertEqual(ask()[0], "ok")
        self.extra(True); self.assertIn("paid extra usage is on", ask()[1]); self.extra(account="b"); self.assertIn("can't confirm", ask()[1]); self.extra()
        (self.data / "claude-stopped").touch(); (self.data / "reading-claude.lock").unlink(); self.data.chmod(0o500); self.addCleanup(self.data.chmod, 0o700); self.assertEqual(ask()[0], "hold"); self.data.chmod(0o700)
        self.codex(credits="100"); self.check("codex"); f = self.d / "codex-answer"; a = json.loads(f.read_text()); a["result"]["rateLimits"].update(primary=None, credits={"hasCredits": True, "balance": "90"}); f.write_text(json.dumps(a) + "\n")
        self.assertIn("credit balance changed", self.check("codex")[1]); self.assertIs(self.answer["credits_changed"], True)

        # It stays noticed when the next answers say nothing.
        f.write_text(""); self.assertEqual(self.check("codex")[0], "hold"); self.codex(credits=None); self.assertEqual(self.check("codex")[0], "hold"); self.codex(credits="100"); self.assertEqual(self.check("codex")[0], "ok")

    def test_paid_usage_seen_once_is_not_forgotten(self):
        ask = lambda *a: self.run_it("--check", "claude", "--model", "opus", *a)[0]
        self.claude(week=40); self.check("claude", "--model", "opus"); (self.d / "claude-answer").write_text(""); self.extra(True); self.assertEqual(ask("--fresh"), 3); self.assertEqual(ask(), 3)
        (self.d / ".claude.json").unlink(); self.assertEqual(ask("--fresh"), 3); self.claude(week=40); (self.d / ".claude.json").unlink(); self.assertEqual(ask("--fresh"), 3); self.extra(); self.assertEqual(ask("--fresh"), 0)

    def test_a_check_that_cost_something_stops_the_next_one_too(self):
        self.claude(week=20); self.check("claude", "--model", "opus"); a = json.loads((self.d / "claude-answer").read_text()); a["total_cost_usd"] = 0.05; (self.d / "claude-answer").write_text(json.dumps(a))
        for x in ("--fresh", "--check"): self.assertEqual(self.run_it("--check", "claude", "--model", "opus", *([x] if x == "--fresh" else []))[0], 3)

    def test_the_same_figures_with_no_date_are_not_new(self):
        self.claude(week=77); self.check("claude", "--model", "opus"); self.age("claude", 1); (self.d / ".claude.json").unlink(); self.assertEqual(self.check("claude", "--model", "opus")[0], "hold"); self.assertGreater(self.answer["seconds_old"], 3500)

    def test_runway_ends_with_the_permission_for_paid_usage(self):
        until = lambda: (datetime.fromisoformat(self.answer["keep_going_until"].replace("Z", "+00:00")) - datetime.now(timezone.utc)).total_seconds()
        self.claude(week=20); self.policy(paid_usage_until_utc=(datetime.now(timezone.utc) + timedelta(minutes=30)).strftime("%Y-%m-%dT%H:%M:%SZ")); self.assertEqual(self.check("claude", "--model", "opus")[0], "ok"); self.assertLess(until(), 1801)
        # A missing balance counts for what is left of its twelve hours, and old readings don't renew it.
        self.policy(); self.codex(week=20, credits="5"); self.check("codex"); f = self.data / "codex-credits.json"; self.credits_age(11); self.age("codex", 11); (self.d / "codex-answer").write_text(""); self.assertEqual(self.check("codex")[0], "ok"); self.assertGreater(time.time() - float(json.loads(f.read_text())["at"]), 11 * 3600 - 60)
        self.codex(week=20, credits=None); self.assertEqual(self.check("codex")[0], "ok"); self.assertLess(until(), 3700)

    def test_credits_that_appear_are_a_change(self):
        self.codex(credits="0.00"); self.assertEqual(self.check("codex")[0], "ok"); self.codex(credits={"hasCredits": True, "unlimited": False, "balance": None}); self.assertEqual(self.check("codex")[0], "hold"); self.codex(credits=None); self.assertEqual(self.check("codex")[0], "hold"); (self.data / "codex-credits.json").unlink()
        self.codex(credits="0"); self.assertEqual(self.check("codex")[0], "ok"); self.codex(credits={"hasCredits": True, "unlimited": False, "balance": None}); self.assertEqual(self.check("codex")[0], "hold")

    def test_confirmations_do_not_renew_themselves(self):
        ask = lambda: self.check("claude", "--model", "opus")[0]
        self.claude(week=20); ask(); self.age("claude", 11.99); self.claude(week=20); self.extra(age=11.99 * 3600); self.assertEqual(ask(), "ok"); self.age("claude", 0.11); self.extra(age=12.1 * 3600); self.assertEqual(ask(), "hold")
        # Usage can be read, and paid usage was last seen off thirteen hours ago.
        self.claude(week=20); ask(); f = self.data / "reading-claude.json"; r = json.loads(f.read_text()); r["extraAt"] -= 13 * 3600; f.write_text(json.dumps(r)); (self.d / ".claude.json").unlink(); (self.d / "claude-answer").write_text(""); self.assertEqual(ask(), "hold")

    def test_a_limit_that_has_reset_does_not_stop_work(self):
        self.codex(week=30, short=100); self.check("codex"); self.assertEqual(self.check("codex")[0], "hold"); self.age("codex", 1); f = self.data / "reading-codex.json"; r = json.loads(f.read_text()); r["short"]["resets"] = time.time() - 978307200 - 1800; f.write_text(json.dumps(r))
        (self.d / "codex-answer").write_text(""); self.assertEqual(self.check("codex")[0], "ok"); r["short"]["resets"] += 7200; f.write_text(json.dumps(r)); self.assertEqual(self.check("codex")[0], "hold")

    def test_a_repeated_report_from_last_week(self):
        text = f"Current week (all models): 76% used · resets {(NOW - timedelta(hours=1)).strftime('%b %-d at %-I%p').replace('AM', 'am').replace('PM', 'pm')} (UTC)"   # the hour before last hour began
        (self.d / "claude-answer").write_text(json.dumps({"result": text, "num_turns": 0, "total_cost_usd": 0})); self.extra(age=3 * 3600)
        self.assertEqual(self.check("claude", "--model", "opus")[0], "ok"); self.assertLess(self.answer["estimate"]["weekly"], 5)

    def test_an_estimate_is_shared_between_the_days(self):
        # Day 3 began an hour ago, and the last reading is two hours old. Only half of the added 4% is today's.
        self.codex(week=40, day=3); a = json.loads((self.d / "codex-answer").read_text()); a["result"]["rateLimits"]["primary"]["resetsAt"] = time.time() + 5 * 86400 - 3600; (self.d / "codex-answer").write_text(json.dumps(a) + "\n")
        self.check("codex"); self.age("codex", 2); (self.d / "codex-answer").write_text(""); self.policy(codex=90, budget={"enforce": True, "codex": {"week_ends_utc": (NOW + timedelta(days=5, hours=-1)).strftime("%Y-%m-%dT%H:%M:%SZ"), "days": {"3": 5}}})
        self.assertEqual(self.check("codex")[0], "ok"); self.assertEqual((self.answer["estimate"]["weekly"], self.answer["limit"]), (44, 47))

    def test_a_hold_pressed_during_a_slow_reading_counts(self):
        self.codex(); self.check("codex"); f = self.d / "bin/codex"; new = json.dumps({**json.loads(self.file.read_text()), "hold": True}); f.write_text(f"#!/bin/sh\ncat > '{self.file}' <<'E'\n{new}\nE\nexit 1\n"); self.assertIn("on hold", self.check("codex")[1])

    def test_a_glitch_never_hides_a_real_reason(self):
        ask = lambda **e: self.check("claude", "--model", "opus", **e)
        def broken(**k): self.policy(); self.claude(week=40); self.extra(**k); ask(); self.age("claude", 0.5); (self.d / "claude-answer").write_text("")
        broken(); self.assertEqual(ask()[0], "ok"); self.assertEqual(ask(ANTHROPIC_API_KEY="x")[0], "hold"); self.policy(hold=True); self.assertEqual(ask()[0], "hold"); self.file.write_text("{"); self.assertEqual(ask()[0], "hold")
        broken(on=True); self.assertIn("paid extra usage is on", ask()[1])
        self.claude(week=40); ask(); self.claude(week=40); self.extra(on=True, age=1800); self.assertIn("paid extra usage is on", ask()[1])
        self.claude(week=40); ask(); self.claude(total_cost_usd=0.05, num_turns=1); self.assertIn("used some of your allowance", ask()[1])
        self.codex(); self.check("codex"); self.codex(credits="90"); self.check("codex"); self.codex(credits=None); self.assertEqual(self.check("codex")[0], "hold")   # a change isn't forgotten when the balance goes missing

    def test_readings_are_shared_for_a_minute(self):
        for _ in range(3): self.run_it("--check", "claude", "--model", "opus")
        self.assertEqual(self.runs(), 1)
        f = self.data / "reading-claude.json"; r = json.loads(f.read_text()); r["asked"] -= 61; f.write_text(json.dumps(r))
        self.run_it("--check", "claude", "--model", "opus"); self.assertEqual(self.runs(), 2)

    def test_credit_change_holds_until_accepted(self):
        self.assertEqual(self.check("codex")[0], "ok")
        self.codex(credits="90"); self.assertEqual(self.check("codex")[0], "hold")
        self.assertEqual(self.check("codex")[0], "hold")
        self.assertEqual(self.run_it("--accept-credits")[0], 0); self.assertEqual(self.check("codex")[0], "ok")

    def test_every_codex_answer_says_whether_credits_changed(self):
        ask = lambda: self.check("codex")[0]
        self.assertEqual(ask(), "ok"); self.assertIs(self.answer["credits_changed"], False)
        self.codex(week=59); self.assertEqual(ask(), "hold"); self.assertIs(self.answer["credits_changed"], False); self.assertIs(self.answer["may_finish_current_work"], True)
        self.codex(week=59, credits="90"); self.assertEqual(ask(), "hold"); self.assertIs(self.answer["credits_changed"], True); self.assertIn("credit balance changed", self.answer["why"]); self.assertIs(self.answer["may_finish_current_work"], False)
        self.policy(paid_usage_until_utc=iso(hours=1)); self.codex(credits="90"); self.assertEqual(ask(), "ok"); self.assertIs(self.answer["credits_changed"], True)

    def test_a_credit_balance_that_cannot_be_read_holds(self):
        self.codex(credits=None); self.assertEqual(self.check("codex")[0], "ok"); self.assertNotIn("credits_changed", self.answer)   # this account has never had one
        self.codex(credits={"hasCredits": True, "unlimited": False, "balance": None}); self.assertEqual(self.check("codex")[0], "hold")
        self.codex(credits={"hasCredits": False, "unlimited": False, "balance": None}); self.assertEqual(self.check("codex")[0], "ok"); self.assertIs(self.answer["credits_changed"], False)
        self.codex(credits=None); self.assertEqual(self.check("codex")[0], "ok"); self.assertIs(self.answer["credits_changed"], False)   # seen to be right just now
        self.credits_age(13); v, why = self.check("codex"); self.assertEqual(v, "hold"); self.assertIn("can't be ruled out", why)
        self.codex(credits="5"); self.assertEqual(self.check("codex")[0], "hold"); self.assertIs(self.answer["credits_changed"], True)

    def test_set(self):
        self.policy(task_caps={"a": {"claude": 40}}, note="kept")
        self.assertEqual(self.run_it("--set", "claude=70")[0], 0)
        raw = json.loads(self.file.read_text()); self.assertEqual((raw["claude"], raw["codex"], raw["note"]), (70, 60, "kept"))
        before = self.file.read_text()
        for bad in ("claude=0", "claude=101", "claude=abc", "claude", "grok=5", "claude=nan"):
            self.assertEqual(self.run_it("--set", bad)[0], 3, bad)
        self.assertEqual(self.file.read_text(), before)

    def test_model_is_required(self):
        self.assertEqual(self.run_it("--check", "claude")[0], 2)

    def test_wrong_use(self):
        for a in (["--check", "grok"], ["--nonsense"], ["--check"], ["--policy", "--check", "codex"], ["--setup", "x"], ["--task", "a"]): self.assertEqual(self.run_it(*a)[0], 2, a)
        self.assertEqual(self.run_it("--help")[0], 0)

    def test_many_agents_at_once_ask_once(self):
        with concurrent.futures.ThreadPoolExecutor(8) as x: codes = list(x.map(lambda _: self.run_it("--check", "claude", "--model", "opus")[0], range(8)))
        self.assertEqual((codes, self.runs()), ([0] * 8, 1)); self.assertEqual(len(json.loads((self.data / "checks.json").read_text())), 8)

    def test_a_folder_it_cannot_write_to_holds(self):
        self.data.chmod(0o500); self.addCleanup(self.data.chmod, 0o700)
        self.assertIn("sandbox", self.check("codex")[1])
        self.data.chmod(0o700); self.check("codex"); (self.d / "codex-answer").unlink(); (self.data / "reading-codex.lock").unlink(); self.data.chmod(0o500); self.assertEqual(self.check("codex")[0], "ok"); self.assertNotIn("estimated", self.answer)   # a sandboxed agent can still use the last reading

    def test_hold_switch(self):
        self.policy(hold=True, enabled=False); self.assertIn("on hold", self.check("codex")[1]); self.assertEqual(self.check("claude", "--model", "opus")[0], "hold")

    def test_day_plan(self):
        plan = [15, 30, 45, 60, 75, 85, 95]; self.policy(claude=80, daily={"claude": plan})
        for day, limit in enumerate(plan, 1):
            self.claude(week=limit - 3, day=day); self.assertEqual(self.check("claude", "--model", "opus")[0], "ok", day)
            self.assertEqual((self.answer["limit"], self.answer["day_of_week_plan"]), (limit, day))
        self.claude(week=44, day=3); self.assertEqual(self.check("claude", "--model", "opus")[0], "hold")
        self.claude(week=20, day=None); self.assertEqual(self.check("claude", "--model", "opus")[0], "hold")  # day unknown: the strictest day applies
        self.assertEqual(self.check("codex")[0], "ok"); self.assertEqual(self.answer["limit"], 60)
        self.policy(daily={"codex": plan}); self.codex(week=40, day=3); self.assertEqual(self.check("codex")[0], "ok"); self.codex(week=40, day=2); self.assertEqual(self.check("codex")[0], "hold")
        for bad in ({"claude": [1, 2]}, {"claude": plan[:6] + [101]}, {"claude": [2] + plan[1:]}, {"grok": plan}, [1], {"claude": 5}): self.policy(daily=bad); self.assertEqual(self.check("codex")[0], "hold", bad)

    def test_set_replaces_the_day_plan(self):
        plan = [15, 30, 45, 60, 75, 85, 95]; self.policy(daily={"claude": plan, "codex": plan}); self.run_it("--set", "claude=50")
        raw = json.loads(self.file.read_text()); self.assertEqual((raw["claude"], raw["daily"]), (50, {"codex": plan}))

    def past(self, provider, *readings):
        (self.data / f"history-{provider}.json").write_text(json.dumps([{"at": time.time() - 978307200 - h * 3600, "used": u} for h, u in readings]))

    def test_daily_budget(self):
        # Day 3 is half over. 30% was used before it, so 70% is left for five days: 14% a day, up to 44%.
        before = [(56, 5), (46, 12), (36, 18), (26, 24), (16, 30), (11.9, 30)]; self.policy(budget={"enforce": True})
        for week, expected in ((41, "ok"), (42, "hold"), (44, "hold")):
            self.past("codex", *before); self.codex(week=week); self.assertEqual(self.check("codex")[0], expected, week); self.assertEqual(self.answer["limit"], 44)
        self.assertIn("today’s budget", self.answer["why"]); self.assertFalse(self.answer["may_finish_current_work"])
        self.past("codex", *before); self.policy(budget={"enforce": False}); self.assertEqual(self.check("codex")[0], "ok"); self.assertEqual(self.answer["limit"], 60)
        ends = iso(days=4.5); self.past("codex", *before); self.policy(budget={"enforce": True, "codex": {"week_ends_utc": ends, "days": {"3": 20}}}); self.assertEqual(self.check("codex")[0], "ok"); self.assertEqual(self.answer["limit"], 50)
        self.past("codex", *before); self.policy(budget={"enforce": True, "codex": {"week_ends_utc": iso(days=-2.5), "days": {"3": 20}}}); self.check("codex"); self.assertEqual(self.answer["limit"], 44)  # chosen for last week
        self.past("codex", *before); self.policy(codex=35, budget={"enforce": True}); self.check("codex"); self.assertEqual(self.answer["limit"], 35)  # it can only lower a limit
        self.past("codex", *before); self.policy(budget={"enforce": True}, exceptions={"launch": Tasks.launch}); self.assertEqual(self.check("codex", "--task", "launch")[0], "ok"); self.assertEqual(self.answer["limit"], 90)
        for bad in ([], {"enforce": 1}, {"grok": {}}, {"codex": {"days": {"3": 5}}}, {"codex": {"week_ends_utc": ends, "days": {"8": 5}}}, {"codex": {"week_ends_utc": ends, "days": {"1": 101}}}): self.policy(budget=bad); self.assertEqual(self.check("codex")[0], "hold", bad)

    def test_budget_leaves_a_models_own_weekly_figure_alone(self):
        self.policy(budget={"enforce": True}); self.claude(week=20, fable=69, day=3); self.past("claude", (13, 20), (11, 20))
        self.assertEqual(self.check("claude", "--model", "claude-fable-5-2")[0], "ok")

    def test_readings_are_kept(self):
        for week in (30, 30, 30, 31): self.codex(week=week); self.check("codex")
        self.assertEqual([p["used"] for p in json.loads((self.data / "history-codex.json").read_text())], [30, 30, 31])

    def test_may_finish(self):
        self.codex(week=58); self.check("codex"); self.assertTrue(self.answer["may_finish_current_work"]); self.codex(week=60); self.check("codex"); self.assertFalse(self.answer["may_finish_current_work"])

    def test_policy_names_its_file(self):
        a = json.loads(self.run_it("--policy")[1]); self.assertEqual((a["file"], a["separate_copy"]), (str(self.file), True))

    def test_record_of_checks(self):
        self.check("claude", "--model", "opus"); self.check("codex", "--agent", "Codex"); self.check("claude", "--model", "opus", CLAUDECODE="1")
        self.assertEqual([c.get("agent") for c in json.loads((self.data / "checks.json").read_text())], [None, "Codex", "Claude Code"])

    def test_setup_prompts_match_the_command(self):
        for a in ("claude-code", "codex"):
            code, out = self.run_it("--setup", a); self.assertEqual(code, 0)
            lines = re.findall(r"`(.* --check .*?)`", out); self.assertEqual(len(lines), 2)
            for line in lines:  # run just as printed: a separate copy's prompt must lead to that copy
                p = subprocess.run(["/bin/sh", "-c", line.replace("FULL_MODEL_NAME", "claude-opus-5-6")], capture_output=True, text=True, timeout=60, env={"HOME": str(self.d), "PATH": "/usr/bin:/bin"})
                self.assertEqual((p.returncode, json.loads(p.stdout)["limit"]), (0, 80 if "--check claude" in line else 60), line)

    def test_first_limits_file(self):
        before = self.file.read_text(); self.run_it("--init"); self.assertEqual(self.file.read_text(), before)
        self.file.unlink(); self.assertEqual(self.run_it("--init")[0], 0); self.assertEqual(self.check("codex")[0], "ok"); self.assertEqual(self.answer["limit"], 80)

    def test_secrets_are_not_printed_or_passed(self):
        self.codex(credits="98765"); code, out = self.run_it("--check", "codex"); self.assertIn("credits_changed", out); self.assertNotIn("98765", out)
        self.policy(paid_usage_until_utc=iso(hours=1)); self.assertEqual(self.check("claude", "--model", "opus", ANTHROPIC_API_KEY="must not be passed on")[0], "ok")  # the fake claude fails if it is given an API key

    def test_paid_extra_usage_holds(self):
        ask = lambda **env: self.check("claude", "--model", "opus", **env)
        self.assertEqual(ask()[0], "ok"); self.assertIs(self.answer["reading"]["extra_usage"], False); self.assertIs(self.answer["paid_usage_allowed"], False)
        self.extra(True); v, why = ask(); self.assertEqual(v, "hold"); self.assertIn("paid extra usage is on", why); self.assertIs(self.answer["may_finish_current_work"], False); self.assertIs(self.answer["reading"]["extra_usage"], True)
        self.policy(enabled=False); self.assertEqual(ask()[0], "hold")   # turning limits off doesn't allow paid usage
        self.policy(paid_usage_until_utc=iso(hours=1)); self.assertEqual(ask()[0], "ok"); self.assertIs(self.answer["paid_usage_allowed"], True)
        self.policy(paid_usage_until_utc=iso(hours=-1)); self.assertEqual(ask()[0], "hold")
        self.policy(paid_usage_until_utc="soon"); self.assertEqual(ask()[0], "hold")

    def test_paid_extra_usage_that_cannot_be_told_holds(self):
        def ask(): v, why = self.check("claude", "--model", "opus"); self.assertIn("can't confirm", why); self.assertNotIn("extra_usage", self.answer["reading"]); return v
        self.extra(account="b"); self.assertEqual(ask(), "hold")
        self.extra(on=None); self.assertEqual(ask(), "hold")
        (self.d / ".claude.json").write_text("{"); self.assertEqual(ask(), "hold")
        (self.d / ".claude.json").unlink(); self.assertEqual(ask(), "hold"); self.assertEqual(self.check("codex")[0], "ok")
        # It was off a moment ago: a missing report is a glitch, and another account is not.
        self.extra(); self.assertEqual(self.check("claude", "--model", "opus")[0], "ok"); (self.d / ".claude.json").unlink(); self.assertEqual(self.check("claude", "--model", "opus")[0], "ok"); self.assertIs(self.answer["reading"]["extra_usage"], False)
        f = self.data / "reading-claude.json"; r = json.loads(f.read_text()); r["extraAt"] -= 13 * 3600; f.write_text(json.dumps(r)); self.assertEqual(ask(), "hold")
        self.extra(); self.check("claude", "--model", "opus"); self.extra(account="b"); self.assertEqual(ask(), "hold")

    def test_an_api_key_holds(self):
        for k in ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX"):
            v, why = self.check("claude", "--model", "opus", **{k: "secret-1"}); self.assertEqual(v, "hold"); self.assertIn(k, why); self.assertNotIn("secret-1", why)
        self.assertEqual(self.check("claude", "--model", "opus", ANTHROPIC_API_KEY="", CLAUDE_CODE_USE_BEDROCK="0")[0], "ok")
        self.assertEqual(self.check("codex", CODEX_API_KEY="secret-1")[0], "hold"); self.assertEqual(self.check("codex", ANTHROPIC_API_KEY="secret-1")[0], "ok")

    def test_paid_work_past_the_allowance_takes_two_choices(self):
        ask = lambda: self.check("claude", "--model", "opus")[0]; allow = {"paid_usage_until_utc": iso(hours=1)}
        self.claude(week=100); self.extra(True)
        self.policy(enabled=False); self.assertEqual(ask(), "hold"); self.policy(**allow); self.assertEqual(ask(), "hold")   # your limits still apply
        self.policy(enabled=False, **allow); self.assertEqual(ask(), "ok"); self.extra(False); self.assertEqual(ask(), "hold")
        self.codex(week=100); self.assertEqual(self.check("codex")[0], "ok"); self.codex(week=100, credits="0"); self.assertEqual(self.check("codex")[0], "hold")

    def test_credits_may_move_while_paid_usage_is_allowed(self):
        self.check("codex"); self.codex(credits="90"); self.policy(paid_usage_until_utc=iso(hours=1)); self.assertEqual(self.check("codex")[0], "ok")
        self.policy(); self.assertEqual(self.check("codex")[0], "hold"); self.assertIs(self.answer["may_finish_current_work"], False)


class Tasks(Case):
    def test_a_sprint_for_the_other_provider_is_not_named_as_the_reason(self):
        self.policy(claude=60, reserve=0, exceptions={"x": {"starts_utc": iso(hours=-1), "expires_utc": iso(hours=9), "limits": {"codex": 75}, "approval": "test"}}); self.claude(week=70)
        self.assertEqual(self.check("claude", "--model", "claude-opus-5-6", "--task", "x"), ("hold", "Claude weekly usage is 70%, over the 60% limit. Stop and tell the owner")); self.assertEqual(self.answer["policy"], "general, because the exception for x does not cover claude")
        self.codex(week=70); self.assertEqual(self.check("codex", "--task", "x")[0], "ok"); self.assertTrue(self.answer["policy"].startswith("exception until"))

    def limits(self, task=None, **more):
        self.policy(**{"codex": 50, "task_caps": {"small": {"claude": 40, "codex": 90}}, "exceptions": {"launch": {**self.launch, **more}}})
        code, out = self.run_it("--policy", *(["--task", task] if task else [])); return json.loads(out)["limits"] if code == 0 else None

    launch = {"starts_utc": iso(days=-1), "expires_utc": iso(days=1), "limits": {"codex": 90}, "approval": "Test"}

    def test_scope(self):
        self.assertEqual(self.limits(), {"claude": 80, "codex": 50})
        self.assertEqual(self.limits("small"), {"claude": 40, "codex": 50})  # a cap only tightens
        self.assertEqual(self.limits("launch"), {"claude": 80, "codex": 90})
        self.assertEqual(self.limits("launch", starts_utc=iso(days=-3), expires_utc=iso(seconds=-5)), {"claude": 80, "codex": 50})
        self.assertEqual(self.limits("launch", starts_utc=iso(hours=1)), {"claude": 80, "codex": 50})
        self.codex(week=70); self.limits(); self.assertEqual(self.check("codex", "--task", "launch")[0], "ok"); self.assertEqual(self.check("codex")[0], "hold"); self.assertEqual(self.check("codex", "--task", "typo")[0], "hold")

    def test_refused(self):
        self.assertIsNone(self.limits("typo"))
        for key, value in (("approval", " "), ("starts_utc", "2030-01-07T09:00:00"), ("starts_utc", iso(days=-20)), ("expires_utc", iso(days=-2)), ("limits", {}), ("limits", {"grok": 5}), ("limits", {"codex": 101}), ("limits", {"codex": True})):
            self.assertIsNone(self.limits("launch", **{key: value}), (key, value))

    def test_examples_in_the_guide(self):
        blocks = re.findall(r"^```json\n(.*?)^```", (HERE.parent / "docs/POLICY.md").read_text(), re.S | re.M); raw = json.loads(blocks[0])
        self.file.write_text(json.dumps(raw)); self.assertEqual(self.run_it("--policy", "--task", "nightly-review")[0], 0)
        budget = json.loads("{" + next(b for b in blocks if b.startswith('"budget"')) + "}"); self.file.write_text(json.dumps({"enabled": True, "claude": 80, "codex": 60, **budget})); self.assertEqual(self.run_it("--policy")[0], 0, "the budget example")
        extra = json.loads("{" + next(b for b in blocks if b.startswith('"exceptions"')) + "}"); extra["exceptions"]["launch-sprint"].update(starts_utc=iso(days=-1), expires_utc=iso(days=1))
        self.file.write_text(json.dumps({**raw, **extra})); self.assertEqual(json.loads(self.run_it("--policy", "--task", "launch-sprint")[1])["limits"]["claude"], 75)


class Sprints(Case):
    """Sprint budgets an agent sets when asked, or that are written in the file."""
    def saved(self, name="launch-sprint"): return json.loads(self.file.read_text())["exceptions"][name]
    def add(self, *more, name="Launch Sprint", approved="Dana said yes", **env): return self.run_it("--add-sprint", name, *(["--approved", approved] if approved else []), *more, **env)

    def test_an_agent_can_add_one(self):
        code, out = self.add("--limit", "claude=75", "--limit", "fable=90,codex=70", "--until", "3d", "--about", "The launch app", "--agent", "Codex"); self.assertEqual(code, 0, out)
        s = self.saved(); self.assertEqual((s["limits"], s["model_limits"], s["description"], s["added_by"]), ({"claude": 75, "codex": 70}, {"fable": 90}, "The launch app", "Codex")); self.assertIn("Dana said yes", s["approval"])
        self.assertEqual(json.loads(out)["saved"]["limits"], {"claude": 75, "codex": 70, "fable": 90})
        self.codex(week=65); self.assertEqual(self.check("codex")[0], "hold"); self.assertEqual(self.check("codex", "--task", "launch-sprint")[0], "ok"); self.assertEqual(self.answer["task_description"], "The launch app")

    def test_it_needs_the_owners_words_and_sense(self):
        before = self.file.read_text()
        for bad in ([], ["--limit", "claude=101"], ["--limit", "claude=1"], ["--limit", "claude=lots"], ["--limit", "claude=nan"], ["--limit", "grok=50"], ["--limit", "claude"], ["--limit", "codex=70", "--until", "8d"], ["--limit", "codex=70", "--until", "soon"], ["--limit", "codex=70", "--until", "2001-01-01 09:00"]):
            self.assertEqual(self.add(*bad)[0], 3, bad)
        self.assertEqual(self.add("--limit", "codex=70", approved=None)[0], 3); self.assertEqual(self.add("--limit", "codex=70", approved="  ")[0], 3); self.assertEqual(self.add("--limit", "codex=70", name="!!")[0], 3)
        self.assertEqual(self.run_it("--check", "codex", "--limit", "codex=99")[0], 2); self.assertEqual(self.run_it("--add-sprint", "x", "--rename", "y")[0], 2)
        self.assertEqual(self.file.read_text(), before)
        self.file.write_text("not json"); self.assertEqual(self.add("--limit", "codex=70")[0], 3); self.assertEqual(self.file.read_text(), "not json")

    def test_a_models_own_limit(self):
        self.policy(claude=60, model_limits={"fable": 50}); self.add("--limit", "fable=90"); self.claude(week=40, fable=80)
        self.assertEqual(self.check("claude", "--model", "claude-fable-5-2")[0], "hold")
        self.assertEqual(self.check("claude", "--model", "claude-fable-5-2", "--task", "launch-sprint")[0], "ok"); self.assertTrue(self.answer["policy"].startswith("exception until"))
        self.assertEqual(self.check("claude", "--model", "claude-opus-5-6", "--task", "launch-sprint")[0], "ok"); self.assertIn("does not cover claude", self.answer["policy"])
        self.claude(week=59, fable=80); self.assertEqual(self.check("claude", "--model", "claude-fable-5-2", "--task", "launch-sprint")[0], "hold")  # Fable counts toward all of Claude
        self.claude(week=40, fable=89); self.assertEqual(self.check("claude", "--model", "claude-fable-5-2", "--task", "launch-sprint")[0], "hold")

    def test_a_new_name_keeps_the_old_one(self):
        self.add("--limit", "codex=70"); self.codex(week=65)
        self.assertEqual(self.run_it("--edit-sprint", "launch-sprint", "--rename", "Spring Release", "--approved", "Dana renamed it")[0], 0)
        self.assertEqual(self.saved("spring-release")["also_known_as"], ["launch-sprint"])
        for name in ("spring-release", "Spring Release", "launch-sprint", "Launch Sprint"): self.assertEqual(self.check("codex", "--task", name)[0], "ok", name); self.assertEqual(self.answer["task"], "spring-release")
        self.assertEqual(json.loads((self.data / "checks.json").read_text())[-1]["task"], "spring-release")
        self.assertEqual(self.add("--limit", "codex=80")[0], 3)  # an earlier name can't start to mean something else
        self.assertEqual(self.check("codex", "--task", "spring")[0], "hold")

    def test_a_name_that_could_mean_two_holds(self):
        e = {**Tasks.launch, "also_known_as": ["old"]}; self.policy(exceptions={"a": e, "b": e}); self.codex(week=65)
        self.assertEqual(self.check("codex", "--task", "old")[0], "hold"); self.assertEqual(self.check("codex", "--task", "a")[0], "ok")

    def test_change_and_remove(self):
        self.policy(note="kept"); self.add("--limit", "codex=70,claude=75", "--about", "x")
        self.assertEqual(self.run_it("--edit-sprint", "launch-sprint", "--limit", "codex=usual", "--approved", "ok")[0], 0); self.assertEqual((self.saved()["limits"], self.saved()["description"]), ({"claude": 75}, "x"))
        self.assertEqual(self.run_it("--edit-sprint", "launch-sprint", "--limit", "claude=95")[0], 3); self.assertEqual(self.saved()["limits"], {"claude": 75})
        self.assertEqual(self.run_it("--edit-sprint", "typo", "--limit", "claude=95", "--approved", "ok")[0], 3)
        self.assertEqual(self.run_it("--remove-sprint", "typo")[0], 3); self.assertEqual(self.run_it("--remove-sprint", "launch sprint")[0], 0)
        raw = json.loads(self.file.read_text()); self.assertEqual((raw["exceptions"], raw["note"]), ({}, "kept"))

    def test_the_list_says_which_sprint_is_which(self):
        self.add("--limit", "codex=70", "--about", "The launch app"); a = json.loads(self.run_it("--sprints")[1])
        self.assertEqual([(s["name"], s["description"], s["state"], s["limits"]) for s in a["sprints"]], [("launch-sprint", "The launch app", "active", {"codex": 70})])
        self.assertIn("The launch app", self.run_it("--handoff", "launch-sprint")[1]); self.assertIn("--sprints", self.check("codex", "--task", "typo")[1])

    def test_refused_in_the_file(self):
        for bad in ({"description": 5}, {"also_known_as": "x"}, {"model_limits": {"fable": 101}}, {"model_limits": 5}, {"limits": {}}): self.policy(exceptions={"launch": {**Tasks.launch, **bad}}); self.assertEqual(self.check("codex", "--task", "launch")[0], "hold", bad)

    def test_help_example_works(self):
        text = self.run_it("--help")[1]; example = re.search(r'usage-check (--add-sprint .*?--approved "[^"]*")', text, re.S)[1].replace("\\\n", " ")
        p = subprocess.run(["/bin/sh", "-c", f'"{BIN}" usage-check {example}'], capture_output=True, text=True, env={"HOME": str(self.d), "PATH": "/usr/bin:/bin", "QUARTERMASTER_HOME": str(self.home)}); self.assertEqual(p.returncode, 0, p.stdout + p.stderr); self.assertEqual(self.saved()["model_limits"], {"fable": 90})


class ReadmeScript(unittest.TestCase):
    """The script people copy from the README, exactly as it stands there."""
    def run_it(self, claude, codex, shell="/bin/sh"):
        text = (Path(__file__).resolve().parent.parent / "README.md").read_text()
        script = text.split("## Just check usage, without the app")[1].split("```sh\n")[1].split("```")[0]
        with tempfile.TemporaryDirectory() as d:
            for name, body in {"claude": claude, "codex": codex, "sleep": "exit 0"}.items():
                if body: (Path(d) / name).write_text("#!/bin/sh\n" + body + "\n"); (Path(d) / name).chmod(0o755)
            (Path(d) / "check-usage.sh").write_text(script)
            r = subprocess.run([shell, "check-usage.sh"], cwd=d, env={"PATH": d + ":/usr/bin:/bin", "HOME": d}, capture_output=True, text=True, timeout=20)
        self.assertEqual(r.stderr, ""); return r.stdout.splitlines()

    def test_readings(self):
        at = int(time.time()); limits = {"limitId": "codex", "primary": {"usedPercent": 31, "windowDurationMins": 300, "resetsAt": at + 7200}, "secondary": {"usedPercent": 12.5, "windowDurationMins": 10080, "resetsAt": at + 324000}}
        other = {"x": {"primary": {"usedPercent": 99, "windowDurationMins": 10080, "resetsAt": at}}}
        codex = "cat > asked.txt; grep -q account/rateLimits/read asked.txt || exit 1; echo '" + json.dumps({"id": 2, "result": {"rateLimits": limits, "rateLimitsByLimitId": other}}, separators=(",", ":")) + "'"
        claude = """[ "$*" = "-p /usage --model usage-check-only --setting-sources  --strict-mcp-config --no-session-persistence" ] || exit 1
printf 'You are using your subscription\\n\\nCurrent session: 7%% used\\nCurrent week (all models): 44%% used\\n\\n  95%%  Review sessions\\n'"""
        want = ["Claude Code", "Current session: 7% used", "Current week (all models): 44% used", "Codex", "Current 5-hour session: 31% used, resets in 2 hours", "Current week: 12.5% used, resets in 90 hours"]
        for shell in ("/bin/sh", "/bin/zsh", "/bin/dash"): self.assertEqual(self.run_it(claude, codex, shell), want)
        limits["secondary"] = None; limits["primary"]["windowDurationMins"] = 10080
        only = "cat > /dev/null; echo '" + json.dumps({"id": 2, "result": {"rateLimits": limits}}, separators=(",", ":")) + "'"
        self.assertEqual(self.run_it(claude, only)[-2:], ["Codex", "Current week: 31% used, resets in 2 hours"])

    def test_no_reading(self):
        want = ["Claude Code", "No reading. Is Claude Code installed and signed in? A sandbox can block this too.", "Codex", "No reading. Is Codex installed and signed in? A sandbox can block this too."]
        self.assertEqual(self.run_it(None, None), want)
        self.assertEqual(self.run_it("echo Please log in; exit 1", """cat > /dev/null; echo '{"id":2,"error":{"message":"not signed in"}}'"""), want)


def load_tests(loader, tests, pattern):
    """With PART set to "1/3", for example, only every third test runs."""
    if not os.environ.get("PART"): return tests
    k, n = map(int, os.environ["PART"].split("/")); every = [t for group in tests for t in group]
    return unittest.TestSuite(every[k::n])


if __name__ == "__main__": unittest.main()
