# Instructions to paste into CLAUDE.md or AGENTS.md

Change the path if you installed somewhere else.

```markdown
## Usage budget

My limits are in `~/UsageWidget/usage-policy.json`. Read them live. Never rely on a percentage from an old message, log or screenshot.

Before starting substantial work, launching agents or beginning a batch, run the check for each provider you will use:

- `~/UsageWidget/usage-check --check claude --model ACTUAL_MODEL`
- `~/UsageWidget/usage-check --check codex`

Add `--task EXACT_NAME` only for a task I have named. Continue on `ok`. On `hold`, start nothing new: finish or save what is under way, then tell me the reason. At the limit itself, stop. Check again during long work.

If the check is missing or fails, pause and tell me. Do not work around it. Do not change the policy, use a reset, accept a credit change, buy credits or switch to an API key unless I ask for that specifically.
```
