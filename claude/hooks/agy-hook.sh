#!/usr/bin/env bash
# Thin adapter translating Antigravity lifecycle hook payloads (camelCase JSON)
# to the existing Claude/Codex hook scripts under ~/.claude/hooks/.
#
# Usage: agy-hook.sh <PreToolUse|PostToolUse|Stop|SessionStart> <script-name>
#        agy-hook.sh PreInvocation
#
# Antigravity has no way to say "allowed, but note this" on a tool call, and
# PostToolUse can only replace the tool's own result. So anything a script prints
# without blocking is queued, and PreInvocation hands it to the model next.
set -uo pipefail

event="${1:-}"
target="${2:-}"
command -v jq >/dev/null 2>&1 || { echo '{}'; exit 0; }

payload="$(cat 2>/dev/null || true)"
[ -n "$payload" ] || payload='{}'

inject() { # <message>
  jq -cn --arg msg "$1" '{injectSteps: [{systemMessage: {systemMessage: $msg}}]}'
}

artifacts="$(printf '%s' "$payload" | jq -r '.artifactDirectoryPath // empty' 2>/dev/null || true)"
notes="${artifacts:+$artifacts/scratch/dotfiles-hook-notes}"

queue_note() { # <message>
  [ -n "$1" ] && [ -n "$notes" ] || return 0
  mkdir -p "$(dirname "$notes")" && printf '%s\n' "$1" >> "$notes"
}

if [ "$event" = "PreInvocation" ]; then
  if [ -s "$notes" ]; then
    inject "$(cat "$notes")"
    rm -f "$notes"
  else
    echo '{}'
  fi
  exit 0
fi

script="$(dirname "${BASH_SOURCE[0]}")/$target.sh"
[ -n "$target" ] && [ -f "$script" ] || { echo '{}'; exit 0; }

# Antigravity runs hooks with CWD set to the plugin/hooks.json directory;
# switch to the session's cwd so git-based hooks inspect the right repo.
cwd="$(printf '%s' "$payload" | jq -r '.cwd // .workspacePaths[0] // empty' 2>/dev/null || true)"
if [ -n "$cwd" ] && [ -d "$cwd" ]; then
  cd "$cwd" || true
fi

translated="$(printf '%s' "$payload" | jq -c '
  (.cwd // .workspacePaths[0] // "") as $cwd |
  (.toolCall.name // "") as $tool |
  (.toolCall.args.CommandLine // .toolCall.args.command // "") as $cmd |
  (.toolCall.args.Path // .toolCall.args.TargetFile // .toolCall.args.file_path // .toolCall.args.path // "") as $file |
  {
    cwd: $cwd,
    tool_name: $tool,
    stop_hook_active: (.continuationActive // false),
    tool_input: (
      {}
      + (if $cmd != "" then {command: $cmd} else {} end)
      + (if $file != "" then {file_path: $file} else {} end)
    )
  }
' 2>/dev/null || echo '{}')"

if [ "$event" = "Stop" ]; then
  term_reason="$(printf '%s' "$payload" | jq -r '.terminationReason // empty' 2>/dev/null || true)"
  case "$term_reason" in
    ""|NO_TOOL_CALL) ;;
    *) echo '{"decision":"stop"}'; exit 0 ;;
  esac
fi

stdout_file="$(mktemp)"
stderr_file="$(mktemp)"
trap 'rm -f "$stdout_file" "$stderr_file"' EXIT

rc=0
printf '%s' "$translated" | bash "$script" >"$stdout_file" 2>"$stderr_file" || rc=$?

out="$(cat "$stdout_file" 2>/dev/null || true)"
err="$(cat "$stderr_file" 2>/dev/null || true)"

case "$event" in
  PreToolUse)
    if [ "$rc" -eq 2 ]; then
      reason="${err:-$out}"
      jq -cn --arg reason "${reason:-Blocked by $target}" '{decision: "deny", reason: $reason}'
    else
      queue_note "$out"
      echo '{}'
    fi
    ;;
  PostToolUse)
    queue_note "$out"
    echo '{}'
    ;;
  Stop)
    if [ "$rc" -eq 2 ]; then
      reason="${err:-$out}"
      jq -cn --arg reason "${reason:-Blocked by $target}" '{decision: "continue", reason: $reason}'
    else
      echo '{"decision":"stop"}'
    fi
    ;;
  SessionStart)
    if [ -n "$out" ]; then
      inject "$out"
    else
      echo '{}'
    fi
    ;;
  *)
    echo '{}'
    ;;
esac
