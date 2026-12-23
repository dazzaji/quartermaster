# Usage Widget

See how much of your weekly Claude and Codex allowance is left, on your Mac desktop, and set your own limits that your coding agents check before they start work.

![The strip](docs/images/strip.png)

![The detailed view](docs/images/open.png)

## Why

A weekly allowance is easy to burn in two days, especially with several agents running at once. This is one easy way to stay within your subscription and spread it across the week:

- **See it.** What is left is always on your desktop.
- **Set a ceiling.** You choose how much of the week may be used so far.
- **Have agents stop there.** They check the ceiling before starting work, and pause and tell you when they reach it.

It has two parts that share one folder:

- **The widget** shows what is **left**, live. Click the strip for details, reset times and reminders.
- **The checker**, `usage-check`, compares what is **used** with a policy you write, and answers `ok` or `hold`. Agents run it before new work.

## Install

You need macOS 15 or later, Apple's command line tools (`xcode-select --install`), and [Claude Code](https://code.claude.com), Codex or both, signed in with your subscription.

```sh
git clone https://github.com/dazzaji/usage-widget.git
cd usage-widget
./install.sh
```

This builds the widget on your Mac, puts it in `~/UsageWidget`, and starts it now and at each login. Choose **Allow** when macOS asks about notifications. Run `./install.sh` again after an update. Your policy, dates and settings are kept.

If you have only one of the two programs, only that one is shown.

## Use the widget

- **Click** the strip to open it, and the arrow at the top right to close it. **Drag** it anywhere.
- **Reminders…** chooses when to be warned before something expires. Free Codex resets appear by themselves. Use **Add an Item…** for anything else, such as a bonus credit.
- **•••** has Check Now, Send a Test Alert, Open Widget Folder and Quit.
- You also get an alert at 20% left and when a limit is reached.
- If alerts never appear, a Focus mode may be hiding them. Allow Usage Widget in System Settings > Focus.

A dash or "can't read" means there is no current reading. The widget never shows an old number as current.

## Set your limits

Your policy is one small file, `~/UsageWidget/usage-policy.json`. It uses the percentage **used**, so a ceiling of 80 leaves 20% untouched. It starts at 80 for both providers.

```json
{
  "enabled": true,
  "claude": 45,
  "codex": 60,
  "reserve": 2,
  "model_limits": {},
  "task_caps": {},
  "exceptions": {}
}
```

With this policy, new Claude work stops at 43% used. The 2 points in `reserve` are kept back to finish what is under way, and everything stops at 45%.

```sh
~/UsageWidget/usage-check                                          # what is used now
~/UsageWidget/usage-check --check claude --model claude-opus-5-6   # may new work start?
~/UsageWidget/usage-check --set claude=60                          # move the ceiling
```

### Spread it across the week

Start with a low ceiling and raise it a little each day. For example, counting from the day your allowance resets:

| Day | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|
| Even pace | 15 | 30 | 45 | 60 | 75 | 85 | 95 |
| Big day on day 2, then ration | 15 | 60 | 60 | 65 | 75 | 85 | 95 |

On a big day, raise the ceiling much higher. Then hold it there, or raise it slowly, until the week catches up. You move the ceiling yourself with `--set`. Nothing raises it for you, and a weekly reset does not lower it, so set it again when a new week starts.

### Give a sprint its own limit

Suppose the general ceiling is 45, but this week's launch sprint may go further. Rather than raising the ceiling for everyone, approve an exception for that one task:

```json
"exceptions": {
  "launch-sprint": {
    "starts_utc": "2030-01-07T09:00:00Z",
    "expires_utc": "2030-01-09T09:00:00Z",
    "limits": {"claude": 75},
    "approval": "Approved by me on Jan 7 for the launch sprint only"
  }
}
```

Agents on the sprint add its name:

```sh
~/UsageWidget/usage-check --check claude --model claude-opus-5-6 --task launch-sprint
```

They may work until the account reaches 75%. All other work still stops at 45%. The exception ends by itself at the time you set, seven days at most. The 75% is a total for the whole account, not an extra 75%.

To hold a task to **less** than everyone else, use a cap instead:

```json
"task_caps": {
  "nightly-review": {"claude": 30}
}
```

[POLICY.md](docs/POLICY.md) covers every setting, including limits for one model.

### Have your agents follow it

Paste this into your `CLAUDE.md` or `AGENTS.md`. The [full version](docs/AGENT-INSTRUCTIONS.md) covers more cases.

```markdown
Before starting substantial work or launching agents, run
`~/UsageWidget/usage-check --check claude --model ACTUAL_MODEL` (or `--check codex`).
Add `--task launch-sprint` only for work I assigned to that sprint.
On "hold", start nothing new, finish or save what is under way, and tell me why.
If the check fails, pause and tell me. Never change the policy yourself.
```

### How far it is enforced

- **In your scripts, it is a real gate.** `usage-check` exits with 0 for `ok` and 3 for `hold`, so this starts nothing once you reach the ceiling:

  ```sh
  ~/UsageWidget/usage-check --check claude --model claude-opus-5-6 && claude --model claude-opus-5-6 -p "Review the open issues"
  ```

- **In a chat, it relies on the agent following your instructions.** It does not block a program that never runs the check, and it does not interrupt work already running.
- **It can't see whether paid extra usage is switched on.** Check that in your Claude and Codex account settings.

## Privacy

- It asks the `claude` and `codex` programs on your Mac for their own usage reports: Claude Code's `/usage` command and Codex's `account/rateLimits/read` request. Those programs use their own sign-ins and contact their own services.
- It never reads a saved login, a password or an API key, and it sends nothing anywhere else.
- Checking makes no model call. If a Claude check ever reports a cost, the widget stops checking Claude and the checker answers `hold`.
- Readings, limits and dates stay in the install folder, and Git ignores them here.

Both reports could change in a later version of either program. If so, you will see "can't read" and `hold`, not a guess.

## Turn it off

- Until next login: **•••** > Quit Until Next Login.
- For good: double-click `Uninstall.command` in `~/UsageWidget`, then put that folder in the Trash. If agents still have the instructions, remove those too.

## Work on it

`widget/` holds the Swift app, `usage-check` is one Python file with no dependencies, and `tests/run.sh` runs everything. The tests open a separate copy of the widget for about 30 seconds, with made-up numbers and no alerts.

## License

Copyright 2026 Dazza Greenwood. Licensed under the [Apache License 2.0](LICENSE).
