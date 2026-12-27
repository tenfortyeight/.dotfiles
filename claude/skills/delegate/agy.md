# Antigravity (`agy`): what we have measured

Read this before changing how `delegate.sh` starts `agy`, or when a run behaves oddly. Everything
here was seen in a live run (1.6.2 to 1.6.4, December 2026, macOS, enterprise account). It updates
itself in the background, so re-test before trusting an old line, and correct the line when it has changed.

## Permissions and the shell sandbox

- **The shell's writable folders come from the `write_file` rules.** Name the folder:
  `write_file(/path/to/repo)` lets both the edit tool and the shell write there, and nowhere else we
  tried except `/tmp`. With `write_file(*)`, allowed or denied, the shell cannot write in the repo.
- **`write_file(*)` as an allow rule is also unsafe:** a shell command once created a file in the
  home folder under it.
- **`--settings` replaces the `permissions` block** of the user's settings instead of adding to it.
  Start from the user's file, or `git` fails because it cannot read its own config.
- **A denied action ends the run with an empty answer** and still says `SUCCESS`. `denied_actions`
  in the JSON tells you. Resuming with `--conversation <id>` saves the work.
- **No network and no localhost** from the sandboxed shell. Asking for a bypass is denied when
  nobody is there to approve it. Codex does reach localhost, also with its network off, so send it
  test suites that start a server.

## Starting it

- **Name the model with its effort:** `gemini-4-neon-medium`. `--model` with `--effort` works only
  while its model list loads, and is refused at random when it does not.
- **"Not recognized as a known model" often means offline.** Look for `network issue` in the log.
- **`agy usage` reports no quota** on this type of account. Running out shows as `quota reached`.
- **`--mode plan` writes a plan and asks to go ahead,** so use `review` mode for reports.
- **Hooks do see our environment variables,** which is how `DELEGATED_RUN` turns off `git-tidy`.
