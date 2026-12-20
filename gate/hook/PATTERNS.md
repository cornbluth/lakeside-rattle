# Gate hook: what counts as consequential

The hook (`gate-hook.sh`) checks each tool call. A Bash command that matches no row runs
without a check. A match needs a token from `~/.config/lakeside-gate/tokens.txt`.

| Action id | Matches (Bash command) | Agent | Target | Scope bit |
|---|---|---|---|---|
| 1 | `git ... push` (options allowed between, e.g. `git -C dir push`) | 1 (Claude Code) | 1 (this machine) | 1 (run) |
| 2 | `rm ...` | 1 | 1 | 1 |
| 3 | `curl` or `wget` that sends data or changes something (`-d`, `--data*`, `-F`, `--form`, `-T`, `--upload-file`, `--json`, `-X POST/PUT/PATCH/DELETE`, `--request`, `--post*`, `--method`) | 1 | 1 | 1 |

A command word is found at the start of a line or after any of `; & | ( ) { } [ ]`, a
backtick, a quote, a backslash, a slash or whitespace. So `(git push)`, `$(rm x)`,
`` `rm x` ``, `bash -c "git push"`, `\rm`, `/bin/rm` and `/usr/bin/git push` all match.

Other rules:
- **Several kinds of action in one command** (for example `git push && rm -rf x`) are blocked
  without asking the gate, because one token would otherwise cover all of them. Run each on its
  own. The same action twice (`rm a; rm b`) needs one token.
- **The gate's own files.** Any tool call is blocked if its `file_path`, `path` or
  `notebook_path` resolves inside the gate directory, or if a Bash command mentions
  `lakeside-gate` or the gate directory's path. This stops the obvious ways for the agent to
  write itself a token or clear the spent list.
- **Locking.** The hook holds `flock` on `$GATE_DIR/lock` while `gate_cli` reads and writes the
  state, so parallel tool calls cannot spend one token twice.
- **Fails closed.** Unreadable input, a missing `gate_cli`, a missing `flock` or a lock that
  is not free within 10 s all block a consequential call.

## Wiring it into Claude Code

In `.claude/settings.json` (project) or `~/.claude/settings.json` (user), with the path to
your checkout:

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash|Write|Edit|MultiEdit|NotebookEdit",
        "hooks": [{ "type": "command", "command": "/path/to/lakeside-rattle/gate/hook/gate-hook.sh" }]
      }
    ]
  }
}
```

The matcher must include the file tools, or the gate directory is only protected from Bash.

## Testing

`gate/hook/test-hook.sh` runs the hook against a stub `gate_cli`, so it needs only Bash,
Python 3 and `flock`, not the Rattle toolchain. It checks the matches above, the
several-actions rule, the gate-directory rule, failing closed, and the lock.

## Limits of this table

- Target is always 1, so a token for one repo or host covers all of them.
- Matching is still by text. Aliases, shell functions, scripts that run these commands,
  `eval` of built-up strings, encoded commands, `find -delete`, `unlink`, `rsync`, `scp`, `gh`
  and other tools that push or send are not caught.
- The gate-directory check is by text and path too. A symlink made elsewhere, `cd` in steps
  with a glob (`cd ~/.config && cd lakeside*`), or a script can still reach the files. The real
  fix is keeping them where the agent's account cannot write (see `THREAT_MODEL.md`).
- Only the tools in the matcher are checked.
- Tokens come from a file. Nothing issues them yet: the Telegram approval is not built.
- Times are Unix seconds and must fit a u32 (true until 2106).
