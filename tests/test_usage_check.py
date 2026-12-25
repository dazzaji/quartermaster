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

    def test_vague_model_names_hold(self):
        self.claude(week=20, fable=100)
        for name, expected in (("best", "hold"), ("default", "hold"), ("", "hold"), ("claude-fable-5-2", "hold"), ("Fable", "hold"), ("claude-opus-5-6", "ok"),
                               ("opus[1m]", "ok"), ("us.anthropic.claude-sonnet-5-6", "ok"), ("claude-newname-9", "ok")):
            self.assertEqual(self.run_it("--check", "claude", "--model", name or " ")[0], 0 if expected == "ok" else 3, name)
        self.claude(); self.policy(model_limits={"sonnet": 10})
        self.assertEqual(self.check("claude", "--model", "opusplan")[0], "hold")

    def test_missing_program_holds(self):
        (self.d / "bin/codex").unlink()
        (self.d / "bin/claude").unlink()
        for p in ("claude", "codex"):
            if not any(Path(x, p).exists() for x in ("/opt/homebrew/bin", "/usr/local/bin")): self.assertIn("not found", self.check(p, "--model", "opus")[1])

    def test_failed_reading_never_falls_back_to_an_old_one(self):
        self.assertEqual(self.check("claude", "--model", "opus")[0], "ok")
        (self.d / "claude-answer").write_text("")
        self.assertEqual(self.check("claude", "--model", "opus")[0], "hold")

    def test_readings_are_shared_for_a_minute(self):
        for _ in range(3): self.run_it("--check", "claude", "--model", "opus")
        self.assertEqual(self.runs(), 1)
        f = self.data / "reading-claude.json"; r = json.loads(f.read_text()); r["at"] -= 61; f.write_text(json.dumps(r))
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
        self.codex(credits=None); v, why = self.check("codex"); self.assertEqual(v, "hold"); self.assertIn("can't be ruled out", why)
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
        self.extra(age=400); self.assertEqual(ask(), "hold")
        self.extra(account="b"); self.assertEqual(ask(), "hold")
        self.extra(on=None); self.assertEqual(ask(), "hold")
        (self.d / ".claude.json").write_text("{"); self.assertEqual(ask(), "hold")
        (self.d / ".claude.json").unlink(); self.assertEqual(ask(), "hold"); self.assertEqual(self.check("codex")[0], "ok")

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


if __name__ == "__main__": unittest.main()
