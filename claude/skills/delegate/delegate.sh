#!/usr/bin/env bash
# Hand a job to a coding agent from another model family, and get a report back.
#
# Usage: delegate.sh <codex|agy|next> <review|check|do> <workdir> <brief> <report> [options]
#        delegate.sh note <report> "<what came of it>"
#
#   next     whichever of the two did not go last
#   review   read only
#   check    may run and write, in a throwaway copy of <workdir>
#   do       edits <workdir>; never commits or pushes
#
# Options: --effort <level>    default medium
#          --model <id>        codex: its own config; agy: gemini-4-neon-<effort>
#          --timeout <time>    default 45m; agy may add 5m to write up after a denial
#          --network           codex do/check only; off by default
#
# Exit: 0 report written, 64 bad call, 75 out of quota (use the other tool),
#       124 timed out, 1 anything else. Raw output is in <report>.log.
set -euo pipefail

STATE="$HOME/.claude/delegate"
LEDGER="$STATE/ledger.tsv"

usage() { sed -n '4,20s/^# \{0,1\}//p' "$0"; }
bad_call() { echo "delegate: $1" >&2; exit 64; }

record() { # <event> <tool> <mode> <workdir> <report> <detail>
  mkdir -p "$STATE"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$@" >> "$LEDGER"
}

whose_turn() {
  local last=''
  [ -f "$LEDGER" ] && last="$(awk -F'\t' '$2 == "start" { t = $3 } END { print t }' "$LEDGER")"
  if [ "$last" = codex ]; then echo agy; else echo codex; fi
}

rules() { # <tool> <mode> <dir>
  case "$2" in
    do) echo "Do only what the brief asks, in $3. Preserve work that is already there." ;;
    *)  cat <<EOF
Give an independent assessment. Do not change the work itself.
- Start with what is worth keeping and building on.
- For each problem: the evidence (file:line, a quote or command output), who it hurts and how,
  and the change that would make it better. A problem without a way forward is half a finding.
- Sort them: must fix (broken, unsafe, or misses the goal), then ideas that would improve it.
- Say how sure you are, and what you could not check. Finding nothing is a fine answer.
EOF
    ;;
  esac
  cat <<EOF
- You are the one doing this job: do not hand it to another agent or start the delegate skill.
- No commits, pushes, deploys or messages to anyone. This overrides any standing instruction to push.
- If the sandbox blocks a command, carry on without it and list it under "Could not run".
- End with your full report as the last message.
EOF
  [ "$1" = agy ] && cat <<EOF
- Start every shell command with: cd $3 &&
- The shell has no network$([ "$2" = review ] && echo " and is read-only").
- Never ask for a sandbox bypass: it is denied and ends the run.
EOF
  printf '\n# Brief\n\n'
}

run_codex() { # <mode> <dir> <prompt> <report>
  local sandbox=workspace-write args=() servers server
  [ "$1" = review ] && sandbox=read-only
  [ -n "$model" ] && args+=(-m "$model")
  # Connectors run outside the sandbox and can post or change things as the user.
  servers="$(cd "$2" && codex --disable plugins --disable apps mcp list --json 2> "$4.log" |
    jq -r '.[] | select(.enabled).name | if test("^[A-Za-z0-9_-]+$") then . else error("cannot turn off connector: \(.)") end' 2>> "$4.log")" || { echo 'cannot list the connectors to turn off' >> "$4.log"; return 1; }
  for server in $servers; do args+=(-c "mcp_servers.$server.enabled=false"); done
  timeout -k 10 "$limit" codex exec --color never --skip-git-repo-check -C "$2" -s "$sandbox" \
    --disable plugins --disable apps ${args[@]+"${args[@]}"} \
    -c "model_reasoning_effort=$effort" -c "sandbox_workspace_write.network_access=$network" \
    -o "$4" - < "$3" > "$4.log" 2>&1
}

# This machine's settings, minus what it allows for edits and connectors, plus
# the least the mode needs. The sandbox takes its writable folders from these same
# rules, so name the folder: write_file(*) leaves the shell unable to write there.
agy_settings() { # <mode> <dir>
  local base="$HOME/.gemini/antigravity-cli/settings.json"
  [ -f "$base" ] || base=/dev/null
  jq -nc --arg mode "$1" --arg dir "$2" '(input? // {}) | del(.agentMode)
    | .permissions.allow = [.permissions.allow[]? | select(test("^(write_file|edit_file|mcp)(\\(|$)") | not)]
    | .permissions.deny += ["mcp(*)"]
    | if $mode == "review" then .permissions.deny += ["write_file(*)"]
      else .permissions.allow += ["write_file(\($dir))"] end' "$base"
}

run_agy() { # <mode> <dir> <prompt> <report>
  local args conversation git_dir wait rc
  args=(--sandbox --model "${model:-gemini-4-neon-$effort}" --output-format json --settings "$(agy_settings "$1" "$2")")
  # A worktree keeps its git data elsewhere, and agy cannot read what it was not given.
  git_dir="$(git -C "$2" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" && args+=(--add-dir "$git_dir")

  ask_agy() { # <prompt> [args]
    (cd "$2" && timeout -k 10 "$limit" agy "${args[@]}" "${@:4}" -p="$1") < /dev/null > "$3.json" 2>> "$3.log" || return $?
    jq -r '.response // empty' "$3.json" > "$3"
  }
  : > "$4.log"
  for wait in ${DELEGATE_RETRY_WAITS:-5 15 0}; do
    rc=0; ask_agy "$(cat "$3")" "$2" "$4" || rc=$?
    never_connected "$4.json" || break
    sleep "$wait"
  done
  [ "$rc" -eq 0 ] || return "$rc"
  # A denied action ends the turn with an empty answer. Resume once to save the work.
  conversation="$(jq -r 'select((.denied_actions // []) != []) | .conversation_id // empty' "$4.json")"
  if ! has_text "$4" && [ -n "$conversation" ]; then
    limit=5m # it only has to write up what it already did
    ask_agy 'That action was denied and cannot be approved here. Carry on without it and end with your full report, listing what you could not run.' \
      "$2" "$4" --conversation "$conversation" || return $?
  fi
}

# No turn was taken, so nothing was done and asking again is safe. Offline, agy also
# calls a valid model unknown, because it could not fetch its model list.
never_connected() { # <agy json>
  jq -e '.status == "ERROR" and .num_turns == 0 and
    ((.error // "") + (.response // "") | test("network issue|not recognized as a known model"))' "$1" > /dev/null 2>&1
}

has_text() { grep -q '[^[:space:]]' "$1" 2>/dev/null; }

out_of_quota() { # <report> — only the end of the log: the job itself may be about quotas
  { tail -n 5 "$1.log"; cat "$1.json" 2>/dev/null || true; } |
    grep -qiE 'hit your usage limit|quota reached|exhausted your (quota|capacity)|RESOURCE_EXHAUSTED'
}

codex_allowance() { # <report> — `agy usage` has nothing to show on every account type
  local id file
  id="$(sed -n 's/^session id: //p' "$1.log" | head -1)"
  [ -n "$id" ] || return 1
  file="$(find "$HOME/.codex/sessions" -name "*$id.jsonl" 2>/dev/null | head -1)"
  [ -n "$file" ] || return 1
  grep '"rate_limits":{' "$file" | tail -1 | jq -r '.payload.rate_limits | [.primary, .secondary][] | values
    | "codex allowance: \(100 - .used_percent)% left of the \(.window_minutes / 1440 * 10 | round / 10)-day window, resets \(.resets_at | todate)"'
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  note)
    [ $# -eq 3 ] || bad_call 'note needs a report path and a text'
    record note - - - "$2" "$3"; exit 0 ;;
esac

[ $# -ge 5 ] || { usage >&2; exit 64; }
tool="$1" mode="$2" workdir="$3" brief="$4" report="$5"; shift 5
effort=medium model='' limit=45m network=false
while [ $# -gt 0 ]; do
  case "$1" in
    --network) network=true; shift; continue ;;
    --effort|--model|--timeout) [ $# -ge 2 ] || bad_call "$1 needs a value" ;;
    *) bad_call "unknown option $1" ;;
  esac
  case "$1" in --effort) effort="$2" ;; --model) model="$2" ;; --timeout) limit="$2" ;; esac
  shift 2
done

case "$mode" in review|check|do) ;; *) bad_call "unknown mode $mode" ;; esac
[ "$tool" = next ] && tool="$(whose_turn)"
case "$tool" in codex|agy) ;; *) bad_call "unknown tool $tool" ;; esac
[ -d "$workdir" ] || bad_call "no such folder: $workdir"
[ -s "$brief" ] || bad_call "empty or missing brief: $brief"
for needed in "$tool" jq timeout; do command -v "$needed" >/dev/null || bad_call "$needed is not installed"; done

workdir="$(cd "$workdir" && pwd -P)"
mkdir -p "$(dirname "$report")"
report="$(cd "$(dirname "$report")" && pwd -P)/$(basename "$report")"
case "$report" in "$workdir"/*) bad_call 'keep the report outside the work folder' ;; esac
[ ! -e "$report" ] || bad_call "report already exists: $report"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
dir="$workdir"
if [ "$mode" = check ]; then
  dir="$(cd "$tmp" && pwd -P)/copy"
  mkdir "$dir"
  tar -C "$workdir" --exclude './.claude/worktrees' -cf - . | tar -C "$dir" -xf -
fi
{ rules "$tool" "$mode" "$dir"; cat "$brief"; } > "$tmp/prompt"

echo "delegate: $tool $mode started"
record start "$tool" "$mode" "$workdir" "$report" "effort=$effort"
started=$SECONDS rc=0
export DELEGATED_RUN=1 # verifier-gate stands down, or its answer replaces the report
case "$tool" in
  codex) run_codex "$mode" "$dir" "$tmp/prompt" "$report" || rc=$? ;;
  agy)   run_agy "$mode" "$dir" "$tmp/prompt" "$report" || rc=$? ;;
esac
if [ "$rc" -eq 0 ]; then
  has_text "$report" || rc=1
elif [ "$rc" -ne 124 ]; then
  rc=1
fi
if [ "$rc" -eq 1 ] && out_of_quota "$report"; then rc=75; fi

record end "$tool" "$mode" "$workdir" "$report" "exit=$rc seconds=$((SECONDS - started))"
if [ "$tool" = codex ]; then codex_allowance "$report" || echo 'codex allowance: not reported'; fi
echo "delegate: $tool $mode exit=$rc report=$report"
[ "$rc" -eq 0 ] || tail -n 5 "$report.log" >&2
exit "$rc"
