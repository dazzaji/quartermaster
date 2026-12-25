# Your limits

The app's Limits, Budget and Sprints pages set everything here. This page is for people and agents who want to know how it works, or who prefer to edit the file. It is `~/Library/Application Support/Quartermaster/usage-policy.json`.

The app shows what is **left** in large numbers. Limits use the percentage **used**. A limit of 80 means stop when 20% is left.

```json
{
  "enabled": true,
  "hold": false,
  "claude": 80,
  "codex": 60,
  "daily": {"claude": [15, 30, 45, 60, 75, 85, 95]},
  "reserve": 2,
  "model_limits": {"fable": 50},
  "task_caps": {"nightly-review": {"claude": 40}},
  "exceptions": {}
}
```

| Setting | What it does |
|---|---|
| `enabled` | `false` turns your own limits off. The provider's limits still apply. |
| `hold` | `true` answers `hold` to every check. It is the Hold New Work button. |
| `claude`, `codex` | The most of each weekly allowance to use, across every session on the account. |
| `daily` | A limit for each of the seven days after the reset, in place of the single number. A day starts at the hour your week resets. If the reset time isn't known, the lowest of the seven applies. |
| `budget` | How you share out what is left. See [below](#a-budget-for-each-day). |
| `reserve` | Points kept back to finish work already under way. With 80 and 2, new work stops at 78 and everything stops at 80. |
| `model_limits` | A limit for models whose name contains this word. If Claude reports a separate weekly figure for the model, it is compared with that. Otherwise it is compared with the overall week. |
| `task_caps` | A tighter limit for one named task. A cap can never raise a limit. |
| `exceptions` | A sprint budget: limits you approve for one named piece of work, for up to seven days. They can be higher. See [below](#a-sprint-budget). |

## Checking

```sh
usage-check --policy                                     # the limits in force
usage-check --check claude --model claude-opus-5-6
usage-check --check codex --task nightly-review
usage-check --sprints                                    # each sprint, what it covers and its limits
usage-check --handoff nightly-review                     # the text to paste into an agent
```

`ok` exits with 0 and `hold` with 3. A reading is shared for one minute so that many agents checking together don't overload the provider. `--fresh` skips that. Limits that are missing, unreadable or invalid are a `hold`. So is an unknown task name.

Version numbers never matter: `claude-opus-4-6` and `claude-opus-5-6` get the same answer, and so will the next one. Only a family with its own limit, such as Fable, is treated differently. A name that doesn't say the family, such as `best`, gets every model's limit.

The answer also says which rule applied (`policy`), the reason (`why`) and, on a hold, whether work under way may finish (`may_finish_current_work`). `--policy` gives the path of the file it read (`file`) and whether this is a separate test copy (`separate_copy`).

## When there is no new reading

Claude Code and Codex sometimes can't give new figures for a while. That doesn't stop your agents. The check goes by the last confirmed figures and estimates where usage is now:

- **The pace** is half as much again as over the three hours before the last reading, and at least 2% of the week an hour.
- **The runway** ends when the estimate reaches the point where new work stops, or after 12 hours without a reading. Then the answer is `hold`, and work under way may finish.
- **After a weekly reset** the estimate starts again from zero.

For example, at 45% with an 80% limit, agents have the full 12 hours. At 74% they have about two. A reading up to five minutes old counts as new. Claude Code repeats its last figures without saying so when it can't get new ones, so the app looks at when they were fetched.

Such an answer has `estimated`, the `estimate` (with `session` only while that session lasts), how old the last reading is (`seconds_old`) and, when known, the cause (`no_new_reading_because`). `reading` always holds the last confirmed figures. Every `ok` also has `keep_going_until`: how long an agent may go on if it later gets no answer at all. The app alerts you after an hour without a new reading.

An estimate never gets past a definite reason to stop: a limit already reached, your Hold New Work button, a check that cost something or a sign of [paid usage](#paid-usage).

## A budget for each day

```json
"budget": {
  "enforce": false,
  "claude": {"week_ends_utc": "2030-01-14T17:00:00Z", "days": {"5": 20}}
}
```

Without this, what is left is divided evenly across the days until the reset. `days` holds only the days you set yourself, where 1 is the day after the reset and the number is that day's share of the week. The rest share what remains. They apply to one week, the one ending at `week_ends_utc`.

With `enforce` on, checks stop at today's budget or the usual limit, whichever is lower. A sprint's own limit replaces both for that sprint. The budget covers the whole account, not one model.

Today's use is worked out from readings the app keeps for eight days. If it had no reading for more than 12 hours across the start of a day, it can't tell which day that use belongs to, so it doesn't count it against today. The page says when today is counted from.

## A sprint budget

Add one from the menu bar or the Sprints page, ask an agent, use the command, or edit the file. All four write the same thing.

```sh
usage-check --add-sprint "Launch sprint" --limit claude=75 --limit fable=90 --until 2d \
  --about "The launch app and its website, not the blog" --approved "What the owner said"
usage-check --edit-sprint launch-sprint --limit codex=60 --approved "What the owner said"
usage-check --edit-sprint launch-sprint --rename "Spring release" --approved "What the owner said"
usage-check --remove-sprint spring-release
```

`--limit codex=usual` goes back to the usual limit. `--until` takes `2d`, `12h`, or a date and time such as `"2030-01-09 17:00"`.

```json
"exceptions": {
  "launch-sprint": {
    "starts_utc": "2030-01-07T09:00:00Z",
    "expires_utc": "2030-01-09T09:00:00Z",
    "limits": {"claude": 75},
    "model_limits": {"fable": 90},
    "description": "The launch app and its website, not the blog",
    "also_known_as": ["spring-release"],
    "approval": "Who approved it, when, and for what"
  }
}
```

It applies only to `--task launch-sprint`, only to the programs and models listed, and only between those times. Then the usual limits return. The percentage is a total for the account, not an extra amount.

- **`model_limits`** covers one Claude model for this sprint. That model also counts toward Claude, so Claude's limit still applies. You need `limits`, `model_limits` or both.
- **`description`** says what the work is. Agents see it in `--sprints`, in each check for the sprint and in the text to paste.
- **`also_known_as`** holds earlier names. Renaming a sprint adds the old one, and agents using it still find the sprint. Capitals and spaces in a name don't matter. A name that could mean two sprints is a `hold`.
- **`added_by`** is filled in when an agent sets the sprint. The app then alerts the owner.

The command asks for `--approved` so there is a record. It can't tell whether the owner really said it, which is why the app alerts them.

## Paid usage

Paid usage is blocked unless you allow it. While it is blocked, a check answers `hold` when:

- **Claude's extra usage is on.** Claude Code reports this along with your usage. If it was off when last seen, that stands for up to 12 hours without a new report. If the app has never been able to tell, that is a `hold`.
- **An API key is set where the agent runs.** For Claude that is `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN`, `CLAUDE_CODE_USE_BEDROCK` or `CLAUDE_CODE_USE_VERTEX`. For Codex it is `CODEX_API_KEY`. The app looks only at whether it is set.
- **Your Codex credit balance changed.** Codex spends credits by itself once your week is used up.

To allow it, turn off **Block paid usage** on the Limits page. It lasts 24 hours, then paid usage is blocked again. The file holds this as `paid_usage_until_utc`. Your own limits still apply, so agents work past your allowance only if you also turn off **Use my limits**. The app alerts you when paid usage is allowed, when extra usage is on and when your credits change.

The first Codex check remembers your credit balance. If the balance changes later, Codex checks answer `hold` until you accept the new one in the app or run `usage-check --accept-credits`. Every Codex answer says `credits_changed`, true or false, even when it is a `hold` for another reason. An account that has never had a balance leaves it out. If a balance was there before and Codex stops reporting it, it counts as unchanged for up to 12 hours. After that it is a `hold`.

If a Claude check ever reports a cost, Claude checks stop until you choose Resume Claude Checks in the app or run `usage-check --resume-claude`. Update Claude Code first.

## Rules that make it work

1. **Only the owner changes limits**, approves sprints, accepts a credit change, allows paid usage, resumes stopped checks or uses a reset.
2. **A reset is not permission.** Unused allowance is not a reason to start more work.
3. **A glitch is not a stop.** With no new reading, keep going on the estimate for as long as the answer is `ok`. With no answer at all, go by the last answer: an `ok` counts until its `keep_going_until`. After that, pause and tell the owner.
4. **Subscription only.** Never fall back to an API key or paid credits to get around a hold.

These are instructions to agents, not a lock. A program that never runs the check is not stopped.
