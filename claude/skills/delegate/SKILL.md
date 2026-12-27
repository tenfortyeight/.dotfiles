---
name: delegate
description: >
  Hand a build, a check, a review or research to another model family (Codex or Google
  Antigravity, `agy`), then reconcile what comes back in a "yes, and" spirit. Use for well-specified
  work that does not need this conversation, for the independent check in /go step 3, to pace Claude
  usage, or when the user asks for Codex, Gemini, Antigravity or a second opinion, or types /delegate.
user-invocable: true
---

# /delegate

They do the work, you own the result. Skip it when the job is smaller than its brief, or when it
needs this conversation, connectors, a browser or production: keep that in Claude. Never put
secrets or personal data in a brief.

If you were started by this skill yourself, do the job you were given and do not delegate it on.

## Run

```bash
bash ~/.claude/skills/delegate/delegate.sh <codex|agy|next> <review|check|do> <workdir> <brief> <report>
```

Run it in the background from the lead session, with brief and report in the scratchpad and a new
report name each time. `--help` lists the options and exit codes.

| Mode | For | Notes |
|---|---|---|
| `review` | plans, docs, designs, diffs | Read only |
| `check` | proving a change works | Runs the tests in a throwaway copy |
| `do` | building, fixing, writing | Edits the folder; use a worktree when anyone else is working there |

- **Who:** `next` takes turns, which is the default. Name one when it matters: both
  when a decision deserves two views, Codex when tests call a server on
  localhost (blocked for `agy`) or the job needs the network (`--network`), and never
  the tool that built something to check it.
- **Effort:** `medium` is the default. Use `--effort high` for security, money, data or hard bugs.
- **Exit 75** means out of quota: give the same brief to the other tool, or to a fresh Claude agent
  when the other tool built the thing under review. After a failed `do`, look
  at `git status` first, because half the work may be there.

- **When `agy` behaves oddly,** read [agy.md](agy.md) first: it lists its quirks, each seen in a
  live run. Add what you learn there.

## Brief

They know nothing of this conversation, so the brief holds everything:

- **Goal**, in the user's own words, and what done looks like.
- **Context:** files, what was found or ruled out, decisions made and why.
- **Limits:** what must not change, and the repo's own rules file.
- **Where to look**, for a review: base and head, or the paths. Leave out your own verdict and
  reasoning; a reviewer who reads them repeats your mistakes.
- **Report:** for `do`, what changed, what was run with its output, and what is open.

## After a build

The report is a claim. Read the whole diff, run the checks yourself, including any it lists under
"Could not run", and test what a user sees. Fix small things; send larger gaps back with a new brief.

## Reconcile: "yes, and"

The point is a better result than either side had alone, not a winner. Read everything first, and
begin with what is right.

1. **Check each point** against the code, the docs and the goal, then give it one answer:
   - **Yes:** it holds up. Do it.
   - **Yes, and:** there is something in it, even when the proposed fix is off. Say what is right,
     then build on it: combine it with your idea, or use the simpler thing it points at.
   - **No, because:** the evidence says otherwise, or the user already decided it. Show which.
   "Yes, and" is about ideas. It never turns a wrong fact into a right one or waves a real bug
   through, and it does not grow the scope: a good idea outside the goal is parked for the user.
2. **Send it back once** when you built on something or said no to a must-fix. The new brief holds
   their report, your answers with evidence, and the updated result. Ask them to do the same: what
   is now settled, what they would add to your version, and what still stands and why. With two
   reviewers, give each the other's points as well.
3. **Then decide.** After that round the lead settles it on evidence. Take it to the user only when
   it would change their goal or a decision they made: both views at their strongest, and your pick.
4. **Record what came of it**, so we learn who is good at what:
   `delegate.sh note <report> "took 3, built on 2, no to 1: strong on edge cases, too strict on style"`.
   Runs and notes are in `~/.claude/delegate/ledger.tsv`.

Tell the user what got better because of it, what you said no to and why, and what needs them.
Name who did what. Give report paths; do not paste reports.
