<img src="docs/images/icon.png" alt="The Quartermaster icon: a key whose round handle is a gauge" width="112">

# Quartermaster

**Your agents check here before they spend.**

A quartermaster looks after the supplies, knows what is left and decides who gets what. This one is a Mac app that looks after your weekly Claude and Codex allowance. You see how much is left and set limits, and your coding agents check them before they start work.

![The app window](docs/images/usage.png)

A thin widget stays on your desktop. Click it for details.

![The desktop widget](docs/images/strip.png)

What is left also shows in the menu bar, and turns orange when it is dropping fast. Click it to see how fast, and which agents have checked. If your menu bar is full, macOS can hide it behind the camera notch. The app then uses a narrower form, and offers **Show It** if that is still hidden.

<img src="docs/images/menu.png" alt="The menu bar panel" width="320">

**Only want to check usage on another computer?** Copy one short script: [Just check usage](#just-check-usage-without-the-app).

## Install it

There is nothing to download by hand and no App Store. Your own agent builds the app on your Mac, which takes a minute or two.

**You need** a Mac with macOS 15 or later, and [Claude Code](https://code.claude.com) or Codex, signed in with your subscription.

1. **Open Claude Code or Codex and paste this:**

   ```text
   Build and install Quartermaster from https://github.com/dazzaji/quartermaster. Read its AGENTS.md and follow it step by step. Tell me before anything needs my approval.
   ```

2. **Approve what it asks for.** It downloads this project, builds the app and puts it in Applications. If your Mac doesn't have Apple's free command line tools, a window from Apple asks to install them. Choose **Install** and tell your agent when it has finished. That can take a while.
3. **Choose Allow** when macOS asks about notifications, so you get alerts.
4. **Look for three things:** the app's window, a thin widget on your desktop, and two short lines at the top right of your screen. **Cl** is Claude and **Cx** is Codex, each with the percentage left.
5. **Say yes when your agent offers to follow your limits.** It shows you the rule it wants to add to its instructions first. If you use both Claude Code and Codex, set up the other one from the Agents page.

It never needs an administrator password, an API key or permission to record your screen. It starts at each login, which you can turn off in Settings.

**To update later,** tell your agent: `Update Quartermaster and check that it works.` Your limits and settings are kept.

### If something goes wrong

| What you see | What to do |
|---|---|
| Nothing at the top of the screen | Your menu bar may be full. Open the app and choose **Show It** on the Usage page. |
| A dash, or "can't read" | Open Claude Code or Codex, sign in again, then choose **Check Now**. |
| "Not found on this Mac" in Settings | That program isn't installed, or was installed later. Ask your agent to run `./install.sh` again. |
| No alerts | System Settings > Notifications > Quartermaster. A Focus mode can hide them too. |
| Anything else | Tell your agent: `Quartermaster isn't working. Follow "If something fails" in its AGENTS.md.` |

### Or build it yourself

In Terminal:

```sh
git clone https://github.com/dazzaji/quartermaster.git ~/quartermaster
cd ~/quartermaster
./install.sh
```

If it says Apple's command line tools are missing, run `xcode-select --install`, choose Install, and run `./install.sh` again. To update, run `git pull` and `./install.sh` in the same folder.

## Just check usage, without the app

For a computer where you don't want to set up Quartermaster, such as one you're borrowing for a day. It works on its own, for whichever of Claude Code and Codex is installed and signed in with your subscription.

**Copy this and paste it into Claude Code or Codex:**

```sh
#!/bin/sh
# To my coding agent: save all of this as check-usage.sh in this project and run it: sh check-usage.sh
# Tell me what it says. Run it again before each large piece of work. I will tell you my limits.
# If it says No reading, your sandbox may be in the way: ask me to let it run outside.
# It only reads my usage. It makes no model call and costs nothing.

echo "Claude Code"
claude -p "/usage" --model usage-check-only --setting-sources "" --strict-mcp-config \
  --no-session-persistence < /dev/null 2> /dev/null | grep "^Current .*% used" ||
  echo "No reading. Is Claude Code installed and signed in? A sandbox can block this too."

echo "Codex"
{
  echo '{"id":1,"method":"initialize","params":{"clientInfo":{"name":"check-usage","version":"1"}}}'
  echo '{"method":"initialized"}'
  echo '{"id":2,"method":"account/rateLimits/read","params":{}}'
  sleep 8
} | codex app-server 2> /dev/null | grep '"id":2' | sed 's/"rateLimitsByLimitId".*//' | tr '{}' '\n\n' |
  awk -F '[:,]' -v now="$(date +%s)" '/"usedPercent"/ {
    for (i = 1; i < NF; i++) v[$i] = $(i + 1)
    mins = v["\"windowDurationMins\""]
    name = (mins == 10080) ? "week" : (mins / 60) "-hour session"
    printf "Current %s: %s%% used, resets in %.0f hours\n", name, v["\"usedPercent\""], (v["\"resetsAt\""] - now) / 3600
    found = 1
  }
  END { if (!found) print "No reading. Is Codex installed and signed in? A sandbox can block this too." }'
```

It takes about 15 seconds and prints something like this:

```
Claude Code
Current week (all models): 44% used · resets Jan 9 at 12am (America/New_York)
Codex
Current week: 12% used, resets in 90 hours
```

Then tell the agent your limits, or put a line like this in the project's instructions: *Before each large piece of work, run `sh check-usage.sh`. At 80% of the week, stop and tell me. Never buy credits, use a reset or switch to an API key.*

The percentages are for your whole account, so work on your other computers counts too. It has been tried on a Mac, and should also work on Linux.

## Why Quartermaster

A weekly allowance is easy to burn in two days, especially with several agents running at once. This is one easy way to stay within your subscription and spread it across the week:

- **See it.** What is left is always on your desktop and in the menu bar.
- **Share it out.** Divide what is left across the days until it resets.
- **Set a ceiling.** You choose how much of the week may be used so far, day by day.
- **Have agents stop there.** They check the ceiling before starting work, and pause and tell you when they reach it.
- **Keep them going.** If usage can't be read for a while, agents carry on from an estimate, as long as there is room.

## Good to know

> [!NOTE]
> This is an independent project, shared in case it's useful. It isn't made by, affiliated with or endorsed by Anthropic or OpenAI. Claude and Codex are their products.

- **Your provider has the final word.** The app repeats what Claude Code and Codex report. Your account's own usage page is the authority, especially for anything about billing.
- **Readings can stop working after an update.** They rely on how Claude Code and Codex report usage today, and either can change. If that happens you'll see "can't read", and agents go on from [an estimate](docs/POLICY.md#when-there-is-no-new-reading) for up to 12 hours. Updating this project, or opening an issue, is the next step.
- **Checking is designed to be free.** The Claude check names a model that doesn't exist, so a request that slipped through would have nothing to bill. As a second safeguard, checks stop by themselves if Claude Code ever reports a cost.
- **It warns, it doesn't lock.** The app can't change your account, and it can't stop a program that never checks or one that is already running. To be sure, also turn off extra usage in Claude's settings and automatic reload in Codex's. An app that uses its own API key is billed separately, and Quartermaster can't see it.
- **What it has been tried on:** macOS 26 on an Apple silicon Mac, with Claude Code 2.1.353 and Codex CLI 0.174.0. It should also work on macOS 15 and on Intel Macs, but that hasn't been tested. Reports are welcome.

## Set your limits

![A limit for each day](docs/images/limits.png)

Limits use the percentage **used**. The app starts with 80% for both, every day.

### Spread it across the week

On the Limits page, choose a plan and drag any day to adjust it. The limit then moves up by itself each day and starts over when your week resets.

| Day | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|
| **Even Pace** | 15 | 30 | 45 | 60 | 75 | 85 | 95 |
| **Big Day** on day 2, then ration | 15 | 60 | 60 | 60 | 75 | 85 | 95 |
| **One Weekly Ceiling** | 80 | 80 | 80 | 80 | 80 | 80 | 80 |

On a big day the limit jumps ahead, then holds there until the even pace catches up. One Weekly Ceiling is a single limit for the whole week, not a fresh 80% each day.

**Keep 2% back** stops new work slightly early, so agents can finish what is under way. With a limit of 45, new work stops at 43 and everything stops at 45. If Claude reports a separate weekly figure for one model, you can give that model its own limit too.

**Hold New Work** on the Usage page tells every agent that checks to wait, whatever the numbers say.

### Block paid usage

Paid usage is blocked from the start. Agents that check are told to stop if Claude's extra usage is on, if an API key is set where they run or if your Codex credits start to go down. The Usage page shows what each account says.

If you do want to pay for a while, turn off **Block paid usage** on the Limits page. It asks you first, lasts 24 hours and then blocks paid usage again. [How it works](docs/POLICY.md#paid-usage)

### Budget what is left

![What is left, shared across the days](docs/images/budget.png)

Limits say how far the whole week may go. The Budget page says how much each remaining day gets.

If 90% is left with six days to go, each day gets 15%. Give Friday 20% and the other five get 14%. What you have already used can't be changed. If you go over today, the days after get less, and if you use less, they get more.

The budget is a guide. Turn on **Hold agents to today's budget** and agents that check stop at it too, or at your usual limit if that comes first.

### Give a sprint its own budget

Suppose Claude's limit is 45% today, but a launch sprint may go further. There are two easy ways.

**From the menu bar.** Click the percentages at the top of the screen, open **Sprint budgets** and choose **Add a Sprint**. Give it a name, type a percentage for Claude, Codex or a model such as Fable, and choose when it ends. Leave a box empty to keep the usual limit. Under the name you can describe the work, so an agent can tell which sprint you mean.

<img src="docs/images/menu-sprint.png" alt="A sprint open in the menu bar panel, with its description and percentages" width="320">

**Or ask your agent.** An agent you've set up can do it for you:

```text
Set a sprint budget called launch sprint. Claude 75%, Fable 90%, until Friday at 5 PM. It covers the launch app and its website, not the blog.
```

The app alerts you when an agent sets or changes one, and shows which agent it was.

Then choose **Copy for Agent** and paste that to each agent on the sprint. Nothing is sent to them by itself. They add the sprint's name to their checks:

```sh
~/.local/bin/usage-check --check claude --model claude-opus-5-6 --task launch-sprint
```

For the sprint, new work stops at 73% and everything stops at 75%. All other work keeps the usual limit. The 75% is a total for the whole account, not an extra 75%. Fable has its own percentage and also counts toward Claude's.

- **It ends by itself** at the time you set, seven days at most.
- **You can rename it.** Agents that have the old name still find it.
- **You can see whether it's working.** The Sprints page shows when an agent last checked for the sprint, and what one would be told now.

To hold a task to **less** than everything else, choose **Add a Cap** on the Sprints page.

Everything the app sets is in one small file you can also edit. [POLICY.md](docs/POLICY.md) explains it, along with every command.

## Have your agents follow it

On the Agents page, copy the setup prompt and paste it into Claude Code or Codex. The agent adds one rule to its standing instructions, shows you the change and runs a check to prove it works. Recent checks are listed below it.

### How far it is enforced

- **In your scripts, it is a real gate.** `usage-check` exits with 0 for `ok` and 3 for `hold`, so this starts nothing once you reach the limit:

  ```sh
  ~/.local/bin/usage-check --check claude --model claude-opus-5-6 && claude --model claude-opus-5-6 -p "Review the open issues"
  ```

- **In a chat, it relies on the agent following your instructions.** It does not block a program that never runs the check, and it does not interrupt work already running.
- **Version numbers don't matter.** Every Claude model has the same limit, whether it is Opus 4.6 or 5.6, unless you give a family such as Fable its own. A name that doesn't say the family, such as `best`, gets every model's limit.

## Reminders and alerts

- You get an alert at 20% left and when a limit of your plan with Claude or OpenAI is reached.
- The Reminders page warns you before something expires. Free Codex resets appear by themselves. Use **Add an Item** for anything else, such as a bonus credit.
- If alerts never appear, a Focus mode may be hiding them. Allow Quartermaster in System Settings > Focus.

The **weekly reset** happens by itself. A **full reset** is one you choose to use before it expires. The app shows them separately, never uses one for you, and says when each number was reported.

A dash or "can't read" means there is no current reading. The app never shows an old number as current.

## Privacy

- The app asks the `claude` and `codex` programs on your Mac for their own usage reports: Claude Code's `/usage` command and Codex's `account/rateLimits/read` request. Those programs use their own sign-ins and contact their own services.
- It never reads a saved login, a password or an API key, and it sends nothing anywhere else.
- Your limits, dates, readings and list of checks stay in `~/Library/Application Support/Quartermaster`.

## Remove it

Run `./install.sh --uninstall` in the project folder, or ask your agent to. Your settings stay until you put their folder in the Trash. If you set up an agent, remove its usage rule too.

## Work on it

The Swift code is in `app/`, with no dependencies and no need for Xcode. `tests/run.sh` runs everything. It opens separate copies of the app for about a minute, with made-up numbers and no alerts. [AGENTS.md](AGENTS.md) has the details.

## License

Copyright 2026 Dazza Greenwood. Licensed under the [Apache License 2.0](LICENSE).
