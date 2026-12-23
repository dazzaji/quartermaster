# Your usage policy

`usage-policy.json` is the one place your limits live. Point instructions at it instead of copying numbers, which go stale.

The widget shows the percentage **left**. The policy uses the percentage **used**. A limit of 80 means stop when 20% is left.

```json
{
  "enabled": true,
  "claude": 80,
  "codex": 60,
  "reserve": 2,
  "model_limits": {"fable": 50},
  "task_caps": {"nightly-review": {"claude": 40}},
  "exceptions": {}
}
```

| Setting | What it does |
|---|---|
| `enabled` | `false` turns your own limits off. The provider's limits still apply. |
| `claude`, `codex` | The most of each weekly allowance to use, across every session on the account. |
| `reserve` | Points kept back to finish work already under way. With 80 and 2, new work stops at 78 and everything stops at 80. |
| `model_limits` | A limit for models whose name contains this word. If Claude reports a separate weekly figure for the model, it is compared with that. Otherwise it is compared with the overall week. |
| `task_caps` | A tighter limit for one named task. A cap can never raise a limit. |
| `exceptions` | A limit you approve for one named task, for up to seven days. It can be higher. |

## Checking

```sh
usage-check --policy                                     # the limits in force
usage-check --check claude --model claude-opus-5-6
usage-check --check codex --task nightly-review
```

`ok` exits with 0 and `hold` with 3. A reading is shared for one minute so that many agents checking together don't overload the provider. `--fresh` skips that. Anything missing, unreadable or invalid is a `hold`, never a guess. An unknown task name is a `hold` too, so a typo can't pick the wrong limit. So is a vague model name such as `best`: give the full name, for example `claude-opus-5-6`.

## An exception

```json
"exceptions": {
  "launch-week": {
    "starts_utc": "2030-01-07T09:00:00Z",
    "expires_utc": "2030-01-09T09:00:00Z",
    "limits": {"codex": 90},
    "approval": "Who approved it, when, and for what"
  }
}
```

It applies only to `--task launch-week`, only to the providers listed, and only between those times. Then the usual limits return. The percentage is a total for the account, not an extra amount.

## Paid credits

The first Codex check remembers your credit balance. If the balance changes later, Codex checks answer `hold` until you look into it and run `usage-check --accept-credits`. If Codex reports no balance, this check does nothing.

The checker can't see whether paid extra usage is on. Check that in your account settings.

If a Claude check ever reports a cost, Claude checks stop until you run `usage-check --resume-claude`. Update Claude Code first.

## Rules that make it work

1. **Only the owner changes limits**, approves exceptions, accepts a credit change, resumes stopped checks or uses a reset.
2. **A reset is not permission.** Unused allowance is not a reason to start more work.
3. **When in doubt, stop.** A failed check means pause and tell the owner.
4. **Subscription only.** Never fall back to an API key or paid credits to get around a hold.

These are instructions to agents, not a lock. A program that never runs the check is not stopped.
