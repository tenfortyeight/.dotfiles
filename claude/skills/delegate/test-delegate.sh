#!/usr/bin/env bash
# Checks what delegate.sh decides (whose turn, what each tool may touch, how a
# run ended) against fake codex and agy binaries. No model is called.
set -euo pipefail
DELEGATE="$(cd "$(dirname "$0")" && pwd)/delegate.sh"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home" PATH="$TMP/bin:$PATH" CALLS="$TMP/calls" FAKE=ok DELEGATE_RETRY_WAITS="0 0 0"
LEDGER="$HOME/.claude/delegate/ledger.tsv"
mkdir -p "$TMP/bin" "$TMP/repo/.claude/worktrees/other" "$HOME/.gemini/antigravity-cli"
echo 'code' > "$TMP/repo/file.txt"
echo 'the brief' > "$TMP/brief.md"
echo '{"agentMode":"accept-edits","permissions":{"allow":["command(ls)","write_file(/elsewhere)","edit_file","mcp(*)"],"deny":["command(killall)"]}}' > "$HOME/.gemini/antigravity-cli/settings.json"

cat > "$TMP/bin/codex" <<'F'
#!/usr/bin/env bash
case "$*" in *'mcp list'*)
  [ "$FAKE" = no-list ] && exit 1
  [ "$FAKE" = odd-name ] && { echo '[{"name":"my chat","enabled":true}]'; exit; }
  echo '[{"name":"chat","enabled":true},{"name":"off","enabled":false}]'; exit ;;
esac
printf '%s\n' "$@" > "$CALLS"; cat > "$CALLS.stdin"
while [ $# -gt 0 ]; do case "$1" in -o) out="$2" ;; -C) dir="$2" ;; esac; shift; done
echo touched >> "$dir/file.txt"
case "$FAKE" in
  ok) echo 'codex report' > "$out"; echo 'session id: s1' ;;
  quota) echo "ERROR: You've hit your usage limit for this plan" >&2; exit 1 ;;
  empty) : ;;
  slow) sleep 20 ;;
esac
F
cat > "$TMP/bin/agy" <<'F'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$CALLS"
while [ $# -gt 0 ]; do case "$1" in --settings) echo "$2" > "$CALLS.settings" ;; --conversation) FAKE=ok ;; esac; shift; done
case "$FAKE" in
  ok) echo '{"status":"SUCCESS","response":"agy report"}' ;;
  denied) echo '{"status":"SUCCESS","response":"","conversation_id":"c1","denied_actions":[{"action":"unsandboxed"}]}' ;;
  offline)
    echo x >> "$CALLS.tries"
    if [ "$(wc -l < "$CALLS.tries")" -lt 3 ]; then
      echo '{"status":"ERROR","num_turns":0,"error":"There was a network issue connecting to the server"}'; exit 1
    fi
    echo '{"status":"SUCCESS","response":"agy report"}' ;;
  quota) echo 'quota reached. Resets in 163h' >&2; exit 1 ;;
esac
F
chmod +x "$TMP/bin/codex" "$TMP/bin/agy"

n=0
run() { # <expected exit> <tool> <mode> [options] — sets $report and $said
  local want="$1" rc=0; shift
  n=$((n + 1)); report="$TMP/out/$n.md"
  said="$(bash "$DELEGATE" "$1" "$2" "$TMP/repo" "$TMP/brief.md" "$report" "${@:3}" 2>&1)" || rc=$?
  [ "$rc" = "$want" ] || { echo "FAIL: $* exited $rc, wanted $want: $said" >&2; exit 1; }
}
is() { [ "$2" = "$3" ] || { echo "FAIL: $1: got '$2', wanted '$3'" >&2; exit 1; }; }
called() { grep -qxF -- "$2" "$CALLS" || { echo "FAIL: $1: no '$2' in: $(cat "$CALLS")" >&2; exit 1; }; }
last_tool() { awk -F'\t' '$2=="start"{t=$3} END{print t}' "$LEDGER"; }

# taking turns: codex first, then whoever did not go last
run 0 next review; is 'first turn' "$(last_tool)" codex
run 0 next review; is 'second turn' "$(last_tool)" agy
run 0 next 'do';     is 'third turn' "$(last_tool)" codex
run 0 next check;  is 'checks take turns too' "$(last_tool)" agy

# the allowance is what is left, not what is used
mkdir -p "$HOME/.codex/sessions"
echo '{"payload":{"rate_limits":{"primary":{"used_percent":5.0,"window_minutes":10080,"resets_at":0},"secondary":null}}}' > "$HOME/.codex/sessions/x-s1.jsonl"
run 0 codex review
grep -qF 'codex allowance: 95% left of the 7-day window' <<< "$said" || { echo "FAIL: allowance: $said" >&2; exit 1; }

# codex: what each mode may touch
run 0 codex review
is 'report' "$(cat "$report")" 'codex report'
called 'review is read-only' read-only
called 'connectors are off' mcp_servers.chat.enabled=false
grep -q 'the brief' "$CALLS.stdin" || { echo 'FAIL: brief not sent' >&2; exit 1; }
run 0 codex 'do'
called 'do may edit' workspace-write
called 'no network by default' sandbox_workspace_write.network_access=false
run 0 codex 'do' --network
called 'network when asked' sandbox_workspace_write.network_access=true

# check runs in a copy, so the repo is left alone
echo pristine > "$TMP/repo/file.txt"
run 0 codex check
is 'repo untouched by check' "$(cat "$TMP/repo/file.txt")" pristine
called 'check may write in its copy' workspace-write

# agy: the machine's own settings stay, plus the least each mode needs
run 0 agy review
is 'no auto-accepted edits' "$(jq -r '.agentMode // "unset"' "$CALLS.settings")" unset
is 'agy report' "$(cat "$report")" 'agy report'
is 'review denies edits' "$(jq -c .permissions "$CALLS.settings")" '{"allow":["command(ls)"],"deny":["command(killall)","mcp(*)","write_file(*)"]}'
run 0 agy 'do'
is 'do edits this repo only' "$(jq -c .permissions "$CALLS.settings")" "{\"allow\":[\"command(ls)\",\"write_file($TMP/repo)\"],\"deny\":[\"command(killall)\",\"mcp(*)\"]}"

called 'agy shell is sandboxed' --sandbox
called 'effort is part of the model name' gemini-4-neon-medium
run 0 agy check
is 'check edits its copy only' "$(jq -c .permissions "$CALLS.settings" | sed -E 's|write_file\([^)]*/copy\)|write_file(COPY)|')" '{"allow":["command(ls)","write_file(COPY)"],"deny":["command(killall)","mcp(*)"]}'
run 0 agy review --model some-model-high
called 'a named model is used as given' some-model-high

# how a run ended
FAKE=denied run 0 agy review; is 'resumed after a denial' "$(cat "$report")" 'agy report'
FAKE=quota  run 75 codex review
FAKE=quota  run 75 agy review
rm -f "$CALLS.tries"; FAKE=offline run 0 agy review; is 'connection retried' "$(cat "$report")" 'agy report'
FAKE=empty  run 1 codex review
FAKE=slow   run 124 codex review --timeout 1s
FAKE=no-list run 1 codex review # connectors it cannot list are connectors it cannot turn off
FAKE=odd-name run 1 codex review

# bad calls
run 64 gemini review
run 64 codex deploy
run 64 codex review --bogus
rc=0; bash "$DELEGATE" codex 'do' "$TMP/repo" "$TMP/brief.md" "$TMP/repo/report.md" >/dev/null 2>&1 || rc=$?
is 'report inside the repo refused' "$rc" 64

# a delegated run must not tidy (it pushes branch deletions) or answer the verifier gate
hooks="$(dirname "$DELEGATE")/../../hooks"
git init -q --bare -b main "$TMP/origin.git"
git clone -q "$TMP/origin.git" "$TMP/clone" 2>/dev/null
(
  cd "$TMP/clone"
  git -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m one
  git push -q origin HEAD:main; git remote set-head origin main >/dev/null; git branch merged
  seq 300 > a.sh; git add a.sh; for i in 1 2 3 4 5 6; do echo x > "$i.sh"; done
  export DELEGATED_RUN=1
  bash "$hooks/git-tidy.sh" </dev/null >/dev/null
  echo '{}' | bash "$hooks/verifier-gate.sh"
)
is 'merged branch left alone' "$(git -C "$TMP/clone" branch --list merged | tr -d ' ')" merged

# outcomes land in the ledger
bash "$DELEGATE" note "$report" 'took 3, built on 1, set aside 0'
is 'note recorded' "$(tail -1 "$LEDGER" | cut -f2,7)" "$(printf 'note\ttook 3, built on 1, set aside 0')"
echo 'delegate: all checks passed'
