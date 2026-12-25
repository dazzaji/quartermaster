# Instructions for agents

Quartermaster is a macOS app that shows the weekly Claude and Codex allowance left. Its `usage-check` command tells agents whether they may start new work under the owner's limits.

## Install it for someone

They may never have used Terminal. Do the steps in order, run the commands yourself, and say in plain words what is happening. Nothing here needs `sudo`, an API key or a download beyond this repository and Apple's own tools.

1. **Check the Mac.** `sw_vers -productVersion` must be 15 or later. If it isn't, stop and tell them.
2. **Check Apple's command line tools.** Run `xcode-select -p`. If it fails, run `xcode-select --install`, ask them to choose Install in the window that opens, and wait until they say it has finished. `git` needs these tools too, so do this first.
3. **Get the code.** `git clone https://github.com/dazzaji/quartermaster.git ~/quartermaster && cd ~/quartermaster`. If that folder is already this project, run `git pull` in it instead.
4. **Tell them what will happen.** It builds an app on their Mac, puts it in Applications, adds the command `~/.local/bin/usage-check`, opens the app and starts it at each login. If they asked you to install it, go ahead.
5. **Run `./install.sh`.** It takes a minute or two and ends with `Started.` It reaches outside this folder, so in a sandbox ask to run it outside. Don't work around the sandbox.
6. **Check that it works.** Run `~/.local/bin/usage-check`, also outside a sandbox. It prints a line such as `Claude 57% of the week used, resets Mon Dec 28, 12:00 AM` for each program they have. "Not found" is normal for one they don't have. If a program needs signing in, ask them to do that.
7. **Tell them what they'll see.** The app's window. A thin widget on the desktop. Two short lines at the top right of the screen, where Cl is Claude and Cx is Codex, each with the percentage left. A question about notifications, where they should choose Allow.
8. **Offer to follow their limits yourself.** If they say yes, run `~/.local/bin/usage-check --setup claude-code` (Claude Code) or `~/.local/bin/usage-check --setup codex` (Codex), and follow what it prints. Show them the change to your instructions before you save it.
9. **Tell them how to use it.** The limits start at 80% for each program. They can change them on the Limits page, and set a sprint budget by clicking the percentages at the top of the screen or by asking you.

**To update it:** in the project folder, `git pull && ./install.sh`, then step 6. Limits and settings are kept. If the folder is gone, start at step 3.

**To remove it:** `./install.sh --uninstall`. Their settings stay in `~/Library/Application Support/Quartermaster`. Offer to remove the usage rule from your own instructions.

### If something fails

| What happens | What to do |
|---|---|
| "Apple's command line tools are missing" | Step 2, then run `./install.sh` again. |
| "is a different app" or "is a different program" | Something else has the same name. Stop and tell them. Don't delete or rename their files. |
| The build fails | Show them the first error. Try `git pull` once. Don't edit the code to get past it. |
| `usage-check` says "not found" for a program they do have | Run `./install.sh` again from a shell where `command -v claude` or `command -v codex` works. |
| "needs you to sign in again" | Ask them to open that program and sign in. Never handle the sign-in yourself. |
| "can't write in" its folder | You are in a sandbox. Ask to run it outside. |
| Nothing in the menu bar | Open the app. The Usage page offers Show It when macOS has hidden the item. |

Report a failed step as it is.

## Set a sprint budget for someone

A sprint budget gives one named piece of work its own limit for up to seven days. Set one only when the owner asks for it, with the percentages they gave. Don't suggest a number and then record it as theirs.

```sh
~/.local/bin/usage-check --add-sprint "Launch sprint" --limit claude=75 --limit fable=90 \
  --until "2030-01-11 17:00" --about "The launch app and its website, not the blog" \
  --approved "Claude 75, Fable 90, until Friday at 5" --agent "Your name"
```

- `--about` is how other agents know which work this is. Include other names people use for it. If the owner's words leave that open, ask.
- `--approved` is what the owner said, in their words. They get an alert, and the app shows that you set it.
- To change one: `--edit-sprint launch-sprint --limit codex=60 --approved "..."`. To rename it, add `--rename "New name"`. The old name keeps working.
- `--sprints` lists them all with their descriptions. `--remove-sprint NAME` removes one. `--help` has the rest.
- Then tell the owner what you saved and when it ends. Run your own checks for that work with `--task launch-sprint`.

If you are given work and aren't sure whether it belongs to a sprint, run `--sprints` and compare the descriptions. If none clearly fits, check without `--task` or ask. Never pick a sprint because its limit is higher.

## Rules

- **Only the owner changes limits.** Don't edit `usage-policy.json`, add or change a sprint, allow paid usage, use `--set`, `--accept-credits` or `--resume-claude`, or use a usage reset, unless they ask for exactly that.
- **Never put anyone's readings, limits, dates or paths in this repository.**
- Report a failed step as it is. Don't replace it with a guess.

## Work on the code

- `app/Core.swift` reads usage and handles dates and alerts. `app/Policy.swift` holds the limits, the answer and the `usage-check` command. `app/Budget.swift` keeps the week's readings and divides what is left. `app/Window.swift` and `app/Reminders.swift` are the window, `app/Sprints.swift` is the sprint form that the window and the menu bar share, and `app/MenuBar.swift` is the menu bar. `app/main.swift` is the widget and startup. `app/build.sh` builds the app with Apple's command line tools. Xcode isn't needed, so don't use features that need it, such as SwiftUI's `@State`.
- Run `tests/run.sh` before you commit. It opens separate copies for about a minute, with made-up numbers, no alerts and their own folders. It needs a Mac with a screen. The app draws its own test pictures. Never use screen recording.
- Keep working notes, test feedback and plans in `private/`, which Git ignores. Never commit them.
- Checks must stay free. The Claude check names a model that doesn't exist and stops itself if a cost is ever reported. Never read a saved login.
- Limits that are missing, unreadable or unclear must answer `hold`, and so must any definite sign of paid usage. A usage reading that can't be had must not: the check goes on from an estimate, and says that it is one.
