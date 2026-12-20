# Threat model: lakeside gate

Status: demonstration, not a production control. Rattle is a research preview, unmaintained, and not security audited. This gate has not been audited either.

## What the gate is

An approval check for consequential actions by an AI agent (first target: Claude Code). Before a risky command runs, a hook asks the gate `ALLOW` or `DENY`. The gate allows only when an issued token matches the request, is unspent and unexpired, and covers the requested scope.

## What is proved

`decide` in `src/lib.rt` is `#[total]` and its build verifies with no open goals and no axioms. The proof checks the contract in `decide`'s `ensures` clauses, the loop invariants in `proofs/Invariants.antt`, and the lemmas in `proofs/Lib.antt`.

`decide` has four `ensures` clauses:

- `granted`: `Allow` only if some token is spendable for this request now (`specs.grantable`).
- `spent`: on `Allow`, the new `used` list is the old one plus the id of the first spendable token (`specs.grant_id`).
- `unchanged`: on `Deny`, `used` does not change.
- `denied`: `Deny` only if no token is spendable. Together with `granted`, `Allow` happens exactly when some token is spendable.

"Spendable" is `specs.ok`: same agent, action and target, requested scope bits all in the token, `issued_at ≤ at`, `at − issued_at < ttl`, and id not in `used`.

| Invariant | Claim | Clause |
|---|---|---|
| I1 Default deny | With no spendable token, the result is `Deny`. | `granted` |
| I2 Single use | A spent id is never granted again, given the same `used` list is passed back. | `granted`, `spent` |
| I3 Expiry | `Allow` only inside the token's time window. | `granted` |
| I4 Binding | `Allow` only if agent, action and target match. | `granted` |
| I5 No escalation | `Allow` only if `req.scope ⊆ token.scope`. | `granted` |
| I6 Totality | `decide` never panics and terminates. Running out of stack or heap is not ruled out. | `#![total]` |
| I7 Monotonic state | `used` only grows, by the granted id. | `spent`, `unchanged` |

The contract now says both when `Allow` may happen (`granted`) and when it must (`denied`), so a gate that always denied no longer verifies. The end-to-end runs still check the real binary and the shell around it.

Mutation checks on the current code (`tests/mutate.sh`), all refused at the theorem check: allow with no token; drop the agent, action, target or scope check; drop the not-before check; drop the expiry check; drop the single-use check; allow without recording the id; deny a spendable token.

An earlier version of this contract lacked the `granted` clause. It accepted an `Allow` with no token (recording id 0), although this document then claimed I1 to I5 were proved. `granted` closes that gap.

The proof is only as good as its specification. `specs/Lib.antt` is written by hand and has not been reviewed by a second person or checked against the Rust code by anything other than the compiler's contract check.

## What is not proved

Taken from the blueprint, plus what the slices added.

- **The token issuer.** That the Telegram bot issues a token only after a real tap. Nothing issues tokens yet. Tokens are written by hand.
- **The state file.** Its integrity between runs (another writer, deletion, rollback). On `ALLOW` the shell writes `STATE.tmp` and renames it over the state file, so a crash leaves the old or the new list, not half of one. It does not `fsync`, so a power loss can still lose the last write. A missing file reads as empty; any other read error stops the shell. A rollback or deletion of the file re-enables spent tokens.
- **The clock.** `now` is an input. The hook takes it from `date +%s`. A wrong clock can extend or cut expiry.
- **The caller.** That Claude Code consults the gate. The hook checks Bash commands, and blocks file tools aimed at the gate directory. Other edits, other tools, and any agent that bypasses the hook are not checked.
- **The hook's matching.** It matches command text against a short list (`git push`, `rm`, sending `curl`/`wget`), now including `git -C dir push`, `/bin/rm`, `\rm`, subshells, substitutions and quoted commands. Aliases, functions, scripts that run these commands, `eval`, encoded commands and other tools that push or send still slip past. See `hook/PATTERNS.md`.
- **The shell.** `gate_cli` is in the Rust dialect and not proved. It is memory-safe, but it is trusted to pass the decision and state through correctly. A bug there is not covered by the proof.
- **Target and identifiers.** The hook always uses target 1 and agent 1. A token therefore covers every repo and host. Ids are `u8`: at most 256 agents, actions, targets and tokens. `gate_cli` rejects larger numbers.
- **Rattle itself.** Rattle's own threat model applies: the trusted frontend, the x86 and Linux model gap, and the trusted compiler. The proof says nothing about the compiled executable's behaviour beyond the library it calls.
- **Concurrency.** The hook holds `flock` on `$GATE_DIR/lock` around `gate_cli`. `gate_cli` itself takes no lock, so anything that calls it directly, without the hook, can still race.
- **Denial of service.** Anyone who can write the token or state file can block legitimate work. With no tokens, every matched command is denied.

## Attacks considered

| Attack | Result |
|---|---|
| Reuse a spent token | Denied (I2). |
| Use a token after its window | Denied (I3). |
| Use a token for another action, agent or target | Denied (I4). |
| Ask for more scope than the token grants | Denied (I5). |
| Edit the token file to add a token | The hook blocks file tools aimed inside the gate directory and Bash commands that name it. Not stopped by other routes (symlinks, globs, scripts). The file is trusted. |
| Edit or delete the state file to reset spent tokens | Same as above. |
| Join two actions in one command to spend one token | Blocked by the hook before the gate is asked. |
| Make the state file unreadable so spent ids look unspent | Stopped: only a missing file reads as empty. |
| Rename a command to dodge the pattern list | Not stopped. |
| Run the hook with a missing binary | Blocked (fails closed). |
| Send the hook unreadable input | Blocked (fails closed). |
| Race two calls on one token | Stopped by the hook's lock. Not stopped for direct `gate_cli` calls. |

## Accepted risks

- The gate is a speed bump for a careful operator, not a boundary against a determined agent running on the same account. Anything that can write to `~/.config/lakeside-gate` can grant itself access.
- The issuer chooses each token's TTL. Nothing caps it.

## Before relying on this

1. Done in part: the state update is write-then-rename and the hook locks around it. Add `fsync`, and move the lock into `gate_cli`.
2. Build the issuer, so tokens come from an approval and not a hand edit.
3. Store the token and state files outside the agent's writable area, or sign them.
4. Gate Bash by structure (parse the command), not by text patterns.
5. Get a second person to review `specs/Lib.antt` against the intent in this document.
