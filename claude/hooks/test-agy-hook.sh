#!/usr/bin/env bash
# Exercise the Antigravity adapter with the payload shapes agy sends.
set -euo pipefail
ADAPTER="$(cd "$(dirname "$0")" && pwd)/agy-hook.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1 — got: $2" >&2; exit 1; }

payload() { # <tool> <args-json> [extra-json]
  local extra="${3:-}"
  jq -nc --arg cwd "$TMP/work" --arg art "$TMP/artifacts" --arg tool "$1" \
    --argjson args "$2" --argjson extra "${extra:-"{}"}" \
    '{cwd: $cwd, artifactDirectoryPath: $art, toolCall: {name: $tool, args: $args}} + $extra'
}
hook() { # <event> [script], payload on stdin
  bash "$ADAPTER" "$@"
}
expect_empty() { [ "$(jq -c . <<<"$2")" = '{}' ] || fail "$1" "$2"; }
note() { payload '' '{}' | hook PreInvocation | jq -r '.injectSteps[0].systemMessage.systemMessage // empty'; }

# A clone one commit behind origin, so stale-base-guard has something to say.
git init -q --bare -b main "$TMP/origin.git"
git clone -q "$TMP/origin.git" "$TMP/work" 2>/dev/null
commit() { git -C "$1" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q --allow-empty -m "$2"; }
commit "$TMP/work" one
git -C "$TMP/work" push -q origin HEAD:main
git -C "$TMP/work" remote set-head origin main >/dev/null
git clone -q "$TMP/origin.git" "$TMP/other"
commit "$TMP/other" two
git -C "$TMP/other" push -q origin HEAD:main

# exit 2 becomes a deny, for commands and for file edits
out="$(payload run_command '{"CommandLine":"git commit -F -"}' | hook PreToolUse commit-hygiene)"
[ "$(jq -r .decision <<<"$out")" = deny ] || fail 'heredoc commit denied' "$out"
printf 'a: ENC[AES256_GCM,data:x]\n' > "$TMP/work/s.enc.yaml"
out="$(payload edit_file "{\"Path\":\"$TMP/work/s.enc.yaml\"}" | hook PreToolUse sops-guard)"
[ "$(jq -r .decision <<<"$out")" = deny ] || fail 'encrypted edit denied' "$out"

# a warning lets the command through and reaches the model once
out="$(payload run_command '{"CommandLine":"git commit -m x"}' | hook PreToolUse stale-base-guard)"
expect_empty 'stale base does not block' "$out"
out="$(note)"; [[ "$out" == *'1 commit(s) behind origin/main'* ]] || fail 'stale base warning delivered' "$out"
out="$(note)"; [ -z "$out" ] || fail 'warning delivered once' "$out"

# validator output is a note: the edit's own result, or its error, stays intact
printf '{ broken\n' > "$TMP/work/bad.json"
for extra in '{}' '{"error":"old text not found"}'; do
  out="$(payload edit_file "{\"Path\":\"$TMP/work/bad.json\"}" "$extra" | hook PostToolUse post-edit-validate)"
  expect_empty 'edit result untouched' "$out"
  out="$(note)"; [[ "$out" == *'INVALID JSON'* ]] || fail 'validator output delivered' "$out"
done

echo 'agy-hook: deny, warnings, validator notes and untouched edit results passed'
