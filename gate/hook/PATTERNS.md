# Gate hook: what counts as consequential

The hook (`gate-hook.sh`) checks each Bash command. A command that matches no row runs
without a check. A match needs a token from `~/.config/lakeside-gate/tokens.txt`.

| Action id | Matches (Bash command) | Agent | Target | Scope bit |
|---|---|---|---|---|
| 1 | `git push` | 1 (Claude Code) | 1 (this machine) | 1 (run) |
| 2 | `rm ...` | 1 | 1 | 1 |
| 3 | `curl` or `wget` that sends data (`-d`, `--data`, `-F`, `--form`, `--upload-file`, `-X POST`, `--post`) | 1 | 1 | 1 |

Limits of this table:
- Target is always 1, so a token for one repo or host covers all of them.
- Matching is by text. `bash -c "git push"` or an alias can slip past.
- Only Bash is gated. Edits and other tools are not.
- Tokens come from a file. Nothing issues them yet: the Telegram approval is not built.
- Times are Unix seconds and must fit a u32 (true until 2106).
