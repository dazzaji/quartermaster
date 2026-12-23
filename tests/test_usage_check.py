import importlib.machinery, importlib.util, json, os, stat, sys, tempfile, unittest
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
loader = importlib.machinery.SourceFileLoader("usage_check", str(HERE.parent / "usage-check"))
sys.dont_write_bytecode = True
u = importlib.util.module_from_spec(importlib.util.spec_from_loader("usage_check", loader))
loader.exec_module(u)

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
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        d = Path(self.dir.name)
        self.saved = {k: os.environ.get(k) for k in ("HOME", "PATH", "ANTHROPIC_API_KEY")}
        self.addCleanup(lambda: [os.environ.pop(k, None) if v is None else os.environ.__setitem__(k, v) for k, v in self.saved.items()])
        os.environ.update(HOME=str(d), PATH="/usr/bin:/bin", ANTHROPIC_API_KEY="must not be passed on")
        u.ROOT, u.POLICY, u.DATA = d, d / "usage-policy.json", d / "data"
        self.d = d
        (d / "bin").mkdir(); (d / "data").mkdir()
        (d / "data/tool-dirs.txt").write_text(str(d / "bin") + "\n")
        for name, text in (("claude", FAKE_CLAUDE), ("codex", FAKE_CODEX)):
            f = d / "bin" / name
            f.write_text(text); f.chmod(f.stat().st_mode | stat.S_IXUSR)
        self.policy(); self.claude(); self.codex()

    def policy(self, **more):
        u.POLICY.write_text(json.dumps({"enabled": True, "claude": 80, "codex": 60, "reserve": 2, **more}))

    def claude(self, week=20, fable=8, **more):
        text = f"Current week (all models): {week}% used · resets Dec 28 at 12am\nCurrent week (Fable): {fable}% used\nCurrent session: 5% used"
        (self.d / "claude-answer").write_text(json.dumps({"result": text, "num_turns": 0, "total_cost_usd": 0, **more}))

    def codex(self, week=30, credits="100", short=None):
        limits = {"primary": {"usedPercent": week, "windowDurationMins": 10080, "resetsAt": 1798300000},
                  "secondary": short and {"usedPercent": short, "windowDurationMins": 300}, "credits": {"balance": credits}}
        (self.d / "codex-answer").write_text(json.dumps({"id": 2, "result": {"rateLimits": limits}}) + "\n")

    def run_it(self, *args):
        import contextlib, io
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
            code = u.main(list(args))
        return code, out.getvalue()

    def check(self, *args):
        code, out = self.run_it("--fresh", "--check", *args)
        answer = json.loads(out)
        self.assertEqual(code, 0 if answer["verdict"] == "ok" else 3)
        return answer["verdict"], answer["why"]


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
            u.POLICY.write_text(text); self.assertEqual(self.check("codex")[0], "hold", text)
        u.POLICY.unlink(); self.assertEqual(self.check("codex")[0], "hold")

    def test_a_charge_happens_at_most_once(self):
        runs = lambda: len((self.d / "claude-runs").read_text().split())
        self.claude(total_cost_usd=0.05, num_turns=1)
        for _ in range(4): self.assertEqual(self.check("claude", "--model", "opus")[0], "hold")
        self.assertEqual(runs(), 1)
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
        real, u.tool_dirs = u.tool_dirs, lambda: [str(self.d / "bin")]
        self.addCleanup(setattr, u, "tool_dirs", real)
        self.assertIn("not found", self.check("codex")[1])

    def test_failed_reading_never_falls_back_to_an_old_one(self):
        self.assertEqual(self.check("claude", "--model", "opus")[0], "ok")
        (self.d / "claude-answer").write_text("")
        self.assertEqual(self.check("claude", "--model", "opus")[0], "hold")

    def test_readings_are_shared_for_a_minute(self):
        runs = lambda: len((self.d / "claude-runs").read_text().split())
        for _ in range(3): self.run_it("--check", "claude", "--model", "opus")
        self.assertEqual(runs(), 1)
        f = u.DATA / "reading-claude.json"; r = json.loads(f.read_text()); r["at"] -= 61; f.write_text(json.dumps(r))
        self.run_it("--check", "claude", "--model", "opus"); self.assertEqual(runs(), 2)

    def test_credit_change_holds_until_accepted(self):
        self.assertEqual(self.check("codex")[0], "ok")
        self.codex(credits="90"); self.assertEqual(self.check("codex")[0], "hold")
        self.assertEqual(self.check("codex")[0], "hold")
        self.assertEqual(self.run_it("--accept-credits")[0], 0); self.assertEqual(self.check("codex")[0], "ok")

    def test_set(self):
        self.policy(task_caps={"a": {"claude": 40}}, note="kept")
        self.assertEqual(self.run_it("--set", "claude=70")[0], 0)
        raw = json.loads(u.POLICY.read_text()); self.assertEqual((raw["claude"], raw["codex"], raw["note"]), (70, 60, "kept"))
        before = u.POLICY.read_text()
        for bad in ("claude=0", "claude=101", "claude=abc", "claude", "grok=5", "claude=nan"):
            self.assertEqual(self.run_it("--set", bad)[0], 3, bad)
        self.assertEqual(u.POLICY.read_text(), before)

    def test_model_is_required(self):
        with self.assertRaises(SystemExit): self.run_it("--check", "claude")

    def test_secrets_are_not_printed_or_passed(self):
        code, out = self.run_it("--check", "codex"); self.assertNotIn("credits", out)
        self.assertEqual(self.check("claude", "--model", "opus")[0], "ok")  # the fake claude fails if it is given an API key


class Tasks(unittest.TestCase):
    def setUp(self):
        self.now = datetime(2030, 1, 8, 12, tzinfo=timezone.utc)
        self.raw = {"enabled": True, "claude": 80, "codex": 50, "task_caps": {"small": {"claude": 40, "codex": 90}}, "exceptions": {"launch": {
            "starts_utc": "2030-01-07T09:00:00Z", "expires_utc": "2030-01-09T09:00:00Z", "limits": {"codex": 90}, "approval": "Test"}}}

    def limits(self, task=None, **k): return u.effective(self.raw, task, k.get("now", self.now))["limits"]

    def test_scope(self):
        self.assertEqual(self.limits(), {"claude": 80, "codex": 50})
        self.assertEqual(self.limits("small"), {"claude": 40, "codex": 50})  # a cap only tightens
        self.assertEqual(self.limits("launch"), {"claude": 80, "codex": 90})
        for day in (6, 9, 20): self.assertEqual(self.limits("launch", now=self.now.replace(day=day)), {"claude": 80, "codex": 50})

    def test_refused(self):
        with self.assertRaises(u.Problem): self.limits("typo")
        for key, value in (("approval", " "), ("starts_utc", "2030-01-07T09:00:00"), ("starts_utc", "2029-12-01T09:00:00Z"), ("expires_utc", "2030-01-07T08:00:00Z"), ("limits", {}), ("limits", {"grok": 5}), ("limits", {"codex": 101})):
            raw = json.loads(json.dumps(self.raw)); raw["exceptions"]["launch"][key] = value
            with self.assertRaises(u.Problem, msg=(key, value)): u.effective(raw, "launch", self.now)

    def test_examples_in_the_guide(self):
        import re
        text = (HERE.parent / "docs/POLICY.md").read_text(); blocks = re.findall(r"```json\n(.*?)```", text, re.S)
        raw = json.loads(blocks[0]); u.effective(raw, "nightly-review")
        raw.update(json.loads("{" + blocks[1] + "}")); self.assertEqual(u.effective(raw, "launch-week", self.now)["limits"]["codex"], 90)
        u.effective(json.loads((HERE.parent / "usage-policy.example.json").read_text()))

    def test_examples_in_the_readme(self):
        import re
        whole, sprint, cap = re.findall(r"^```json\n(.*?)^```", (HERE.parent / "README.md").read_text(), re.S | re.M)
        raw = json.loads(whole); general = u.effective(raw)
        self.assertEqual((general["new_work_stops_at"]["claude"], general["limits"]["claude"]), (43, 45))
        raw.update(json.loads("{" + sprint + "}")); raw.update(json.loads("{" + cap + "}"))
        self.assertEqual(u.effective(raw, "launch-sprint", self.now)["limits"], {"claude": 75, "codex": 60})
        self.assertEqual(u.effective(raw, None, self.now)["limits"]["claude"], 45)
        self.assertEqual(u.effective(raw, "launch-sprint", self.now.replace(day=10))["limits"]["claude"], 45)
        self.assertEqual(u.effective(raw, "nightly-review", self.now)["limits"]["claude"], 30)


if __name__ == "__main__": unittest.main()
