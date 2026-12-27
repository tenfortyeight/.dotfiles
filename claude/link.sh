#!/usr/bin/env bash
#
# Symlink the portable Claude Code config into ~/.claude, and build
# ~/.claude/settings.json from it plus this machine's settings.local.json.
#
# Called by ../install.sh; safe to run on its own. Idempotent.
#
# ~/.claude is NOT symlinked wholesale — it also holds transcripts, history,
# per-project memory and caches that are machine-local and, in several cases,
# confidential. Only the files listed below are linked, and the list is
# explicit rather than a glob for the same reason the dotfiles symlink loop is.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CLAUDE_DIR="$HOME/.claude"

info() { printf '\033[36m▸\033[0m %s\n' "$*"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; }
warn() { printf '  \033[33m!\033[0m %s\n' "$*"; }

info "Claude Code config"
mkdir -p "$CLAUDE_DIR/hooks" "$CLAUDE_DIR/skills" "$CLAUDE_DIR/agents"

have() { command -v "$1" >/dev/null 2>&1; }

stash() { # <path-relative-to-~/.claude> — move a real file/dir aside before replacing it
  local dir
  dir="$CLAUDE_DIR/backups/replaced-$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$dir/$(dirname "$1")"
  mv "$CLAUDE_DIR/$1" "$dir/$1"
  warn "replaced real $1 (saved to backups/$(basename "$dir")/$1)"
}

link() { # <src-relative-to-here> <dest-relative-to-~/.claude>
  local src="$HERE/$1" dest="$CLAUDE_DIR/$2"
  [ -e "$src" ] || { warn "missing $1 — skipped"; return 0; }
  mkdir -p "$(dirname "$dest")"
  # `ln -sfn` replaces a symlink, but DESCENDS INTO a real directory and creates
  # the link inside it — silently leaving the real dir in place and unmanaged.
  # Move any real file/dir aside first so the link always lands where intended.
  if [ -e "$dest" ] && [ ! -L "$dest" ]; then
    stash "$2"
  fi
  ln -sfn "$src" "$dest"
  # Prove the link resolves — a dangling link is worse than no link.
  [ -e "$dest" ] || { warn "$2 links to a missing target"; return 1; }
  ok ".claude/$2"
}

# settings.json is BUILT, not linked: the portable settings.json here, merged
# with an optional untracked ~/.claude/settings.local.json holding this
# machine's own permissions, hooks and model. Claude Code has no user-level
# local file of its own (it reads ~/.claude/settings.local.json only in sessions
# started in ~), so the overlay is folded in here. Objects merge recursively,
# lists concatenate without duplicates, and a scalar in the overlay wins.
#
# Anything Claude Code writes into settings.json itself (/config, /model) is
# overwritten by the next build — backed up first, so move keepers into the
# overlay.
merge_json() {
  jq -s '
    def merge($a; $b):
      if ($a|type) == "object" and ($b|type) == "object" then
        reduce ($b|keys_unsorted[]) as $k ($a; .[$k] = merge($a[$k]; $b[$k]))
      elif ($a|type) == "array" and ($b|type) == "array" then $a + ($b - $a)
      elif $b == null then $a
      else $b end;
    reduce .[] as $s ({}; merge(.; $s))
  ' "$@"
}

build_settings() {
  local dest="$CLAUDE_DIR/settings.json" tmp
  local sources=("$HERE/settings.json")
  [ -f "$CLAUDE_DIR/settings.local.json" ] && sources+=("$CLAUDE_DIR/settings.local.json")
  have jq || { warn "jq not found — cannot build settings.json"; return 1; }

  tmp="$(mktemp "$CLAUDE_DIR/settings.json.XXXXXX")"
  merge_json "${sources[@]}" > "$tmp" || { rm -f "$tmp"; warn "settings merge failed — settings.json left as is"; return 1; }
  chmod 644 "$tmp"

  # A real file that differs from the build holds edits made outside both
  # sources — keep a copy rather than silently dropping them.
  if [ -f "$dest" ] && [ ! -L "$dest" ] &&
     ! diff -q <(jq -S . "$dest" 2>/dev/null) <(jq -S . "$tmp") >/dev/null; then
    stash settings.json
  fi
  mv "$tmp" "$dest"
  ok ".claude/settings.json (built from ${#sources[@]} source(s))"
}

# A file retired from this repo leaves its old link behind, dangling. Remove
# those — but only links into this repo, so links other tools made are left be.
prune() {
  local l
  for l in "$CLAUDE_DIR"/hooks/* "$CLAUDE_DIR"/skills/* "$CLAUDE_DIR"/agents/* "$HOME"/.agents/skills/*; do
    [ -L "$l" ] && [ ! -e "$l" ] || continue
    case "$(readlink "$l")" in
      "$HERE"/*) rm "$l"; warn "removed ${l#"$HOME"/}, its target is gone" ;;
    esac
  done
}

link CLAUDE.md    CLAUDE.md
build_settings

for f in sops-guard deploy-ref-guard \
         aws-profile-guard commit-hygiene terraform-push-reminder \
         stale-base-guard post-edit-validate verifier-gate git-tidy test-guards \
         file-input test-file-input agy-hook test-agy-hook; do
  chmod +x "$HERE/hooks/$f.sh" 2>/dev/null || true
  link "hooks/$f.sh" "hooks/$f.sh"
done

SKILLS=(go scope verify checkpoint review-squad pr-review issue create-issue workflow-trace release-notes wwad demo-video delegate)
for s in "${SKILLS[@]}"; do
  link "skills/$s" "skills/$s"
done

for a in nodejs-error-security-guardian nodejs-persistence-expert; do
  link "agents/$a.md" "agents/$a.md"
done

prune

# Other agent tools follow the same instructions, skills and agents, so there is
# one master to edit. Written whether or not the tool is installed yet, so one
# install brings everything back and installing a tool later needs no re-run.
tool_link() { # <target> <link>
  local target="$1" dest="$2"
  [ -e "$target" ] || { warn "missing ${target#"$HOME"/} — skipped"; return 0; }
  mkdir -p "$(dirname "$dest")"
  if [ -e "$dest" ] && [ ! -L "$dest" ]; then
    mv "$dest" "$dest.replaced-$(date +%Y%m%d-%H%M%S)"
    warn "replaced real ${dest#"$HOME"/} (saved alongside it)"
  fi
  ln -sfn "$target" "$dest"
  ok "${dest#"$HOME"/}"
}
tool_link "$CLAUDE_DIR/agents" "$HOME/.config/opencode/agents"
# ~/.agents/skills is Codex's user skills dir; opencode reads it as well as
# ~/.claude/skills. Pointed straight into this repo so prune() covers them.
for s in "${SKILLS[@]}"; do
  tool_link "$HERE/skills/$s" "$HOME/.agents/skills/$s"
done

# Neither Codex nor opencode follows @ imports or reads a rules dir, so their
# global AGENTS.md is BUILT: the master instructions, then this machine's rules
# and personal file. Like settings.json it is generated — edit the sources and
# re-run. opencode would otherwise fall back to ~/.claude/CLAUDE.md alone.
build_agents_md() { # <dest>
  local dest="$1" f
  mkdir -p "$(dirname "$dest")"
  rm -f "$dest"
  {
    printf '<!-- Generated by dotfiles claude/link.sh from ~/.claude. Edit the sources there and re-run. -->\n\n'
    cat "$CLAUDE_DIR/CLAUDE.md"
    for f in "$CLAUDE_DIR"/rules/*.md "$CLAUDE_DIR/CLAUDE.local.md"; do
      [ -f "$f" ] || continue
      printf '\n'
      cat "$f"
    done
  } > "$dest"
  ok "${dest#"$HOME"/} (built)"
}
build_agents_md "$HOME/.codex/AGENTS.md"
build_agents_md "$HOME/.config/opencode/AGENTS.md"

# These are generated too; preserve edits from outside their sources before
# replacing them. Authentication, memory and config.toml remain machine-local.
publish_tool_file() { # <temporary build> <destination>
  local tmp="$1" dest="$2"
  if [ -e "$dest" ] && ! cmp -s "$tmp" "$dest"; then
    mv "$dest" "$dest.replaced-$(date +%Y%m%d-%H%M%S)"
    warn "saved previous ${dest#"$HOME"/} alongside it"
  fi
  chmod 644 "$tmp"
  mv "$tmp" "$dest"
  ok "${dest#"$HOME"/} (built)"
}

build_codex() {
  local tmp a dest
  local sources=("$HERE/codex-hooks.json")
  mkdir -p "$HOME/.codex/agents"
  [ -f "$HOME/.codex/hooks.local.json" ] && sources+=("$HOME/.codex/hooks.local.json")
  tmp="$(mktemp "$HOME/.codex/hooks.json.XXXXXX")"
  merge_json "${sources[@]}" > "$tmp" || { rm -f "$tmp"; return 1; }
  publish_tool_file "$tmp" "$HOME/.codex/hooks.json"
  for a in nodejs-error-security-guardian nodejs-persistence-expert; do
    dest="$HOME/.codex/agents/$a.toml"
    tmp="$(mktemp "$dest.XXXXXX")"
    # The two source agents have single-line YAML metadata. JSON string escaping
    # is valid TOML basic-string escaping; do not carry Claude's model alias over.
    jq -ern --rawfile agent "$HERE/agents/$a.md" '
      $agent | capture("^---\\nname: (?<name>[^\\n]+)\\ndescription: (?<description>[^\\n]+)\\n.*?---\\n(?<body>.*)$"; "m") |
      "# Generated by claude/link.sh; edit the source Markdown agent.\n" +
      "name = " + (.name|tojson) + "\n" +
      "description = " + (.description|tojson) + "\n" +
      "developer_instructions = " + (.body|tojson)
    ' > "$tmp" || { rm -f "$tmp"; return 1; }
    publish_tool_file "$tmp" "$dest"
  done
}
build_codex

AGY_RULE_MAX_BYTES=24000

emit_agy_rule() { # <src> <dest> [strip-local-include]
  local src="$1" dest="$2" strip_include="${3:-0}" content bytes tmp_body
  tmp_body="$(mktemp)"
  if [ "$strip_include" = "1" ]; then
    # CLAUDE.local.md is emitted as its own rule file; stripping the @-include
    # prevents double-loading and keeps CLAUDE.md independent of local byte size.
    sed '/^@~\/\.claude\/CLAUDE\.local\.md$/d' "$src" > "$tmp_body"
  else
    cp "$src" "$tmp_body"
  fi
  # Trim trailing blank lines left after stripping the include.
  content="$(cat "$tmp_body")"
  rm -f "$tmp_body"

  if printf '%s\n' "$content" | head -1 | grep -qx -- '---'; then
    if printf '%s\n' "$content" | awk 'NR==1{next} /^---$/{exit} {print}' | grep -q '^trigger:'; then
      printf '%s\n' "$content" > "$dest"
    else
      {
        printf -- '---\ntrigger: always_on\n'
        printf '%s\n' "$content" | tail -n +2
      } > "$dest"
    fi
  else
    {
      printf -- '---\ntrigger: always_on\n---\n\n'
      printf '%s\n' "$content"
    } > "$dest"
  fi

  bytes="$(wc -c < "$dest" | tr -d ' ')"
  if [ "$bytes" -gt "$AGY_RULE_MAX_BYTES" ]; then
    printf 'ERROR: Antigravity rule %s (from %s) is %s bytes (cap is %s)\n' \
      "$dest" "$src" "$bytes" "$AGY_RULE_MAX_BYTES" >&2
    return 1
  fi
}

build_antigravity() {
  local agy_cli="$HOME/.gemini/antigravity-cli"
  local agy_cfg="$HOME/.gemini/config"
  local plugin_dir="$agy_cfg/plugins/dotfiles"
  local stage tmp f a dest
  local settings_sources=("$HERE/agy-settings.json")
  local hooks_sources=("$HERE/agy-hooks.json")

  have jq || { warn "jq not found — cannot build Antigravity config"; return 1; }

  mkdir -p "$agy_cli" "$agy_cfg/plugins"
  [ -f "$agy_cli/settings.local.json" ] && settings_sources+=("$agy_cli/settings.local.json")
  tmp="$(mktemp "$agy_cli/settings.json.XXXXXX")"
  merge_json "${settings_sources[@]}" > "$tmp" || { rm -f "$tmp"; return 1; }
  publish_tool_file "$tmp" "$agy_cli/settings.json"

  stage="$(mktemp -d "$agy_cfg/plugins/.dotfiles.XXXXXX")"
  trap 'rm -rf "${stage:-}"' RETURN

  mkdir -p "$stage/rules" "$stage/agents"
  jq -n '{
    name: "dotfiles",
    version: "1.0.0",
    description: "Generated from dotfiles claude/ and ~/.claude. Edit the sources and re-run link.sh."
  }' > "$stage/plugin.json"

  emit_agy_rule "$CLAUDE_DIR/CLAUDE.md" "$stage/rules/00-claude.md" 1 || return 1
  for f in "$CLAUDE_DIR"/rules/*.md; do
    [ -f "$f" ] || continue
    emit_agy_rule "$f" "$stage/rules/10-$(basename "$f")" || return 1
  done
  if [ -f "$CLAUDE_DIR/CLAUDE.local.md" ]; then
    emit_agy_rule "$CLAUDE_DIR/CLAUDE.local.md" "$stage/rules/99-local.md" || return 1
  fi

  for a in nodejs-error-security-guardian nodejs-persistence-expert; do
    dest="$stage/agents/$a.md"
    jq -ern --rawfile agent "$HERE/agents/$a.md" '
      $agent | capture("^---\\nname: (?<name>[^\\n]+)\\ndescription: (?<description>[^\\n]+)\\n.*?---\\n(?<body>.*)$"; "m") |
      "---\n" +
      "name: " + .name + "\n" +
      "description: " + (.description|tojson) + "\n" +
      "model: inherit\n" +
      "subagent: true\n" +
      "tools:\n" +
      "  - read_file\n" +
      "  - write_file\n" +
      "  - edit_file\n" +
      "  - run_command\n" +
      "---\n" +
      .body
    ' > "$dest" || return 1
  done

  [ -f "$agy_cfg/agy-hooks.local.json" ] && hooks_sources+=("$agy_cfg/agy-hooks.local.json")
  merge_json "${hooks_sources[@]}" > "$stage/hooks.json" || return 1

  if have agy; then
    agy plugin validate --strict "$stage" >/dev/null || {
      warn "Antigravity plugin validation failed"
      agy plugin validate --strict "$stage" >&2 || true
      return 1
    }
  fi

  rm -rf "$plugin_dir"
  mv "$stage" "$plugin_dir"
  trap - RETURN
  ok ".gemini/config/plugins/dotfiles (built)"
}
build_antigravity

# peon-ping is installed out of band (a Homebrew formula, but NOT declared in this
# repo's Brewfile) and is not tracked here. The hook entries tolerate its absence,
# so nothing breaks on a machine without it.
have jq || warn "jq not found — every hook reads its payload with jq and will no-op without it"
have shellcheck || warn "shellcheck not found — the PostToolUse shell validator will be silent"

ok "done — run 'bash $HOME/.claude/hooks/test-guards.sh' to verify the guards fire"
