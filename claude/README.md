# Claude Code config

The portable half of `~/.claude` — generic engineering practice only, no job- or
machine-specific content. `../install.sh` symlinks it into place; `link.sh` does
the work and is safe to run on its own. It also removes links left dangling by a
file retired from this repo, so a deleted hook or agent doesn't linger.

## What is here

| Path | What it is |
|---|---|
| `CLAUDE.md` | Global instructions: TDD cycle, code principles, error handling, security basics, quality gates, git workflow, "verify don't recall", how a piece of work runs, working hands-off, the lead as coordinator, sharing repos and environments with other sessions, definition of done |
| `settings.json` | Hook wiring, generic permission allow rules, a deny on `pkill` and `killall` (they match by name or command-line substring, and one stray `pkill -f cat` once quit every app in the session; stop a process with `kill <pid>` after finding it), theme, effort level, subagent effort (`CLAUDE_CODE_SUBAGENT_EFFORT=medium` in `env`; Claude-only, Codex and opencode ignore it), transcript retention. All paths `$HOME`-relative. Merged with the machine-local overlay, see below |
| `hooks/` | Eight enforcement hooks, `git-tidy.sh`, `agy-hook.sh` (Antigravity payload adapter), and guard tests |
| `skills/` | `go` (pre-PR chain), `scope` (kickoff interview), `verify`, `checkpoint`, `review-squad`, `pr-review`, `issue`, `create-issue`, `workflow-trace`, `release-notes` (cheerful notes on what shipped), `wwad` (web design that looks decided, not generated), `demo-video` (a narrated screencast of the real app), `delegate` (builds, checks and reviews by Codex or Antigravity, then a "yes, and" reconciliation). Skills rather than `commands/`: Claude Code treats the two alike, and a skill also loads in Codex and opencode |
| `agents/` | Two stack-generic Node.js agents: error handling and persistence. Written to load in both Claude Code and OpenCode: `mode: subagent` is read only by OpenCode, and OpenCode ignores the Claude-style `model: sonnet` alias, so keep both lines |

## Other agent tools

`~/.claude` is the master for opencode, Codex, and Antigravity (`agy`) too.
`link.sh` writes their files whether or not the tool is installed yet, so a
tool installed later finds its config already in place:

| Path | For | What |
|---|---|---|
| `~/.codex/AGENTS.md` | Codex | built, see below |
| `~/.codex/hooks.json` | Codex | built from `codex-hooks.json` plus optional machine-local `hooks.local.json`; calls the shared `~/.claude/hooks` scripts |
| `~/.codex/agents/*.toml` | Codex | built from the two Markdown agents, with their names, descriptions and instructions; model and effort inherit the session defaults |
| `~/.config/opencode/AGENTS.md` | opencode | built, see below |
| `~/.agents/skills/<name>` | Codex, opencode, Antigravity | each skill in `skills/`, linked. Codex reads user skills only from here, and Antigravity loads them globally too |
| `~/.config/opencode/agents` | opencode | link to `~/.claude/agents` |
| `~/.gemini/antigravity-cli/settings.json` | Antigravity | built from `agy-settings.json` plus optional machine-local `settings.local.json` |
| `~/.gemini/config/plugins/dotfiles/` | Antigravity | generated plugin with separate `always_on` rules, `agents/*.md` with explicit `tools`, and `hooks.json` calling `agy-hook.sh` |

Neither Codex nor opencode follows `@` imports or reads a rules dir, so `link.sh` **builds**
both `AGENTS.md` files: `CLAUDE.md`, then `~/.claude/rules/*.md`, then
`CLAUDE.local.md`. Like `settings.json`, re-run `link.sh` after editing any of
them. Without its own file opencode would fall back to `~/.claude/CLAUDE.md`
alone and miss the personal and per-machine parts.
Never copy either generated `AGENTS.md` into this public repo: it contains
machine-local rules and personal instructions.

opencode also reads `~/.claude/skills`, so it sees each skill twice by the same
name, both copies the same file. Codex's `config.toml` and `auth.json` and
opencode's `opencode.json` stay machine-local: the first holds trusted project
paths, the second a credential.

opencode resolves the agents' `model: sonnet` to nothing and runs them on the
session model. Claude's permissions and auto mode stay Claude-only. Codex runs
the shared guards through its native hooks; opencode has no hook wiring here.

### Codex hooks and agents

`link.sh` generates the user-level hook definitions and standalone TOML agents
supported by Codex CLI 0.169.0. It does not change `config.toml`, memory or the
instruction size limit. Run it from the permanent checkout: the shared hook
symlinks point into whichever checkout ran the script.

Codex requires trust for each exact hook definition. After generating, open
`/hooks` in Codex, review and trust the hooks, then start a fresh session.
Untrusted or changed hooks are skipped; generation alone does not activate them.
The setup never writes trust records or bypasses that review.

Machine-specific callbacks belong in `~/.codex/hooks.local.json`, using the same
`{"hooks": {"Event": [...]}}` shape as `codex-hooks.json`. Objects merge
recursively and lists concatenate without duplicates, as for Claude settings.
Move callbacks worth keeping from an existing `hooks.json` into that overlay
before rebuilding. A differing generated hooks or agent file is saved alongside
with a `.replaced-<timestamp>` suffix. Edit the sources and re-run `link.sh`;
changes to generated files are replaced on the next build.

The Codex `Bash` matcher includes shell commands, and `Edit|Write` includes
`apply_patch`. Codex passes patch text in `tool_input.command`; the shared file
parser handles additions, updates, deletions and move destinations, resolving
relative paths against the hook payload's `cwd`. SOPS protection checks every
existing affected file, and validation checks every remaining affected file.
The Stop gate uses `stop_hook_active` to avoid repeated continuations, and
SessionStart runs `git-tidy` with a bounded timeout.

### Antigravity (`agy`)

`link.sh` generates two pieces for Antigravity without touching Claude, Codex,
or opencode outputs:

- **CLI settings (`~/.gemini/antigravity-cli/settings.json`)**: built by merging
  `agy-settings.json` (which only denies `command(killall)` and
  `command(pkill)`) with an optional untracked
  `~/.gemini/antigravity-cli/settings.local.json` (for `colorScheme`,
  `trustedWorkspaces`, `agentMode`, and machine-specific allow rules). Edits made via
  `/config`, `/settings`, or `/permissions` are saved alongside as
  `.replaced-<timestamp>` on the next build, so keep permanent local settings in
  `settings.local.json`.
- **Generated plugin (`~/.gemini/config/plugins/dotfiles/`)**: validated with
  `agy plugin validate --strict` before replacing the installed plugin.
  - **Rules (`rules/*.md`)**: `CLAUDE.md`, each `~/.claude/rules/*.md`, and
    `CLAUDE.local.md` are emitted as separate `trigger: always_on` rule files
    rather than one combined `AGENTS.md`, because Antigravity caps each rule
    file at 24,000 bytes (including `@` includes). `link.sh` strips the
    trailing `@~/.claude/CLAUDE.local.md` include from `00-claude.md` (since
    `99-local.md` loads it separately) and fails loudly if any generated rule
    exceeds 24,000 bytes.
  - **Subagents (`agents/*.md`)**: generated from `claude/agents/*.md` with
    `model: inherit`, `subagent: true`, and an explicit `tools` list
    (`read_file`, `write_file`, `edit_file`, `run_command`).
  - **Hooks (`hooks.json`)**: built from `agy-hooks.json` plus optional
    `~/.gemini/config/agy-hooks.local.json`. All events (`PreToolUse` on
    `run_command` and `write_file|edit_file`, `PostToolUse` on
    `write_file|edit_file`, `PreInvocation`, `Stop`, and `SessionStart`) route through the single
    thin adapter [`agy-hook.sh`](hooks/agy-hook.sh), which switches into the
    session `cwd`, translates Antigravity's camelCase payload (`toolCall`,
    `continuationActive`) to the shared `~/.claude/hooks/*.sh` scripts, and
    turns exit `2` into Antigravity's JSON `deny` (`PreToolUse`) or `continue`
    (`Stop`). Warnings and validator output are queued and handed to the model
    by `PreInvocation`, because a tool hook can only block a call or replace its
    result. An unblocked call still goes through agy's normal permission checks.

Never commit generated Antigravity output (`~/.gemini/config/plugins/dotfiles/`
or `~/.gemini/antigravity-cli/settings.json`): they contain `CLAUDE.local.md`,
machine rules, and local workspace paths.

## settings.json is built, not linked

Claude Code has only one settings file that applies in every project,
`~/.claude/settings.json`. It reads `~/.claude/settings.local.json` just for
sessions started in `~` itself. So a machine's own permissions, hooks and model
can't go in a file of their own that Claude Code picks up everywhere, and they
can't go here either, because this repo is public.

`link.sh` therefore **builds** `~/.claude/settings.json` by merging this
`settings.json` with an optional, untracked `~/.claude/settings.local.json`:
objects merge recursively, lists concatenate without duplicates, and a scalar in
the local file wins. Job-specific allow rules (internal CLIs, container names,
work directories) and machine-specific hooks go in the local file.

Two consequences:

- **Edit a source, then re-run `link.sh`.** Changing `claude/settings.json` does
  nothing until the next build.
- **Changes made inside Claude Code don't survive a build.** `/config`, `/model`
  and "don't ask again" write to the built file. The next build notices the
  drift, saves the old file to `~/.claude/backups/replaced-*/`, and overwrites
  it. Move anything worth keeping into `settings.local.json`.

## Auto mode

The auto mode classifier reads its `autoMode` block from `~/.claude/settings.json`
only — never from a repo's `.claude/settings*.json` — so the built file is the
one place it can live. Its three lists do different jobs, and mixing them up is
why routine deploys stayed blocked:

- **`allow`** is the only lever that clears a block. Each entry is a prose
  exception that overrides a matching `soft_deny` rule. The generic ones live
  here: user-requested operations, read-only git and forge reads, read-only
  diagnosis of your own prod host, decrypting your own sops secrets.
- **`environment`** is context, not permission. Telling it "operations the user
  asked for are routine" changes nothing; naming the deploy target, the prod host
  and the secrets store does. Those facts are job-specific, so they go in
  `settings.local.json`.
- **`soft_deny`** adds blocks. Here it only adds force-push and history rewrite on
  a default branch.

Every list starts with `"$defaults"`. Setting a list without it **replaces** the
shipped entries rather than adding to them. The lists concatenate on build, so
the one `"$defaults"` here covers the local entries too.

A subagent's classifier sees only the subagent's own transcript, not the "go" you
gave its parent, so it blocks what the parent was told to do. There is no rule
here that relays that consent, deliberately: the prompt a subagent reads is
written by its parent, so a relay is agent-authored text the subagent cannot
verify — a prompt-injected lead could manufacture a "go" that was never given.
The lead runs those steps itself instead, which is what `CLAUDE.md` says under
"You are the coordinator".

The classifier also refuses to let a session widen its own `allow`. That is
deliberate, so expect to ask for those changes rather than make them.

`claude auto-mode config` prints what is in effect; `claude auto-mode critique`
reviews the custom rules.

## The hooks

Claude Code delivers each hook its payload as **JSON on stdin**. There is no
`$CLAUDE_TOOL_INPUT` or `$CLAUDE_FILE_PATH` environment variable — a hook written
against those greps an empty string, matches nothing, and exits 0. It looks
configured and enforces nothing. Every hook here reads stdin with `jq`.

| Hook | Event | Enforces |
|---|---|---|
| `deploy-ref-guard` | PreToolUse | No deploy unless `HEAD == origin/<default>` and the tree is clean (`# REF-OVERRIDE`) |
| `sops-guard` | PreToolUse | Never edit an encrypted SOPS file in place |
| `aws-profile-guard` | PreToolUse | Mutating AWS calls must name an explicit profile |
| `commit-hygiene` | PreToolUse | Oneliner commit messages: no heredoc, `-F -` or `$(cat` in the commit segment (also `git -C dir commit`); heredocs elsewhere in the command pass |
| `stale-base-guard` | PreToolUse | Warns when committing onto a base that is behind origin, at most once per branch per hour |
| `terraform-push-reminder` | PreToolUse | Warns that CI is linux/amd64 before pushing `.tf` changes |
| `post-edit-validate` | PostToolUse | terraform fmt / yamllint / shellcheck / kustomize / JSON validity |
| `verifier-gate` | Stop | Blocks ending a turn on substantive unverified source changes. Stands down in runs started by `delegate`, where the sender verifies |
| `git-tidy` | SessionStart | Not a guard, and off in runs started by `delegate`: removes merged, clean, idle worktrees, merged branches (your own on the remote) and checkpoints older than 14 days; started in a folder of repos, does this for each repo one level down |

Whether to deploy at all is left to auto mode and the instructions; the guard
only makes sure what gets deployed is what is on origin.

Run `bash ~/.claude/hooks/test-guards.sh` to confirm it fires.
Run `bash ~/.claude/hooks/test-file-input.sh` for Claude file input and Codex
patch coverage, including multi-file validation and SOPS moves/deletions.
Run `bash ~/.claude/hooks/test-agy-hook.sh` for the Antigravity adapter.
Run `bash ~/.claude/skills/delegate/test-delegate.sh` for the delegate script; it uses fake CLIs and
calls no model.

### Per-repo specifics

The guards stay generic; a repo declares its own particulars:

- `.claude/deploy-commands` — extra deploy entrypoints, one extended-regex per
  line. Universal verbs (kubectl, terraform, helm, `gh pr merge`, `deploy.sh`)
  are already covered globally.
- `.claude/notify` — channel and target id for the `/go notify` step, which runs
  only when asked.

## Requirements

`jq` is required — every hook parses its payload with it. Without it the deploy
guard and `verifier-gate` warn on stderr and stand down; the remaining six go
quiet, so check for `jq` first if a hook seems inert. `verifier-gate` stands down
rather than blocking because its loop guard reads `stop_hook_active` through `jq`,
and a Stop hook that cannot read that flag could block repeatedly.

`jq`, `shellcheck` and `yamllint` are in the `Brewfile`. `terraform` and `kustomize`
are **not** — `post-edit-validate` skips whichever validators are absent, so install
them only if you work with those file types.

`peon-ping` is a Homebrew formula, not tracked here. The hook entries that call it
are guarded, so nothing breaks when it is absent.

## What is deliberately NOT here

`~/.claude` also holds transcripts (`projects/`), typed history, per-project
memory, caches and machine-local settings. Those are gitignored: they contain
employer work product, and memory holds personal notes. This repo is public.

`~/.claude` itself is a real directory, not a symlink to this one — only the files
in `link.sh`'s explicit list are linked, for the same reason the dotfiles symlink
loop uses a list rather than a glob.
