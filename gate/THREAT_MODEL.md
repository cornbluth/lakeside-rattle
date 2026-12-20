# Threat model: lakeside gate

Status: demonstration, not a production control. Rattle is a research preview, unmaintained, and not security audited. This gate has not been audited either.

## What the gate is

An approval check for consequential actions by an AI agent (first target: Claude Code). Before a risky command runs, a hook asks the gate `ALLOW` or `DENY`. The gate allows only when an issued token matches the request, is unspent and unexpired, and covers the requested scope.

## What is proved

`decide` in `src/lib.rt` is `#[total]` and its build verifies with no open goals and no axioms. The proof checks the contract in `decide`'s `ensures` clauses, the loop invariants in `proofs/Invariants.antt`, and the lemmas in `proofs/Lib.antt`.

| Invariant | Claim | Where it is checked |
|---|---|---|
| I1 Default deny | With no matching token, the result is `Deny`. | `ensures` on `decide`; loop invariant. |
| I2 Single use | A spent id is never granted again. | `is_used` loop; `Allow` appends the id, and `member` is checked before granting. |
| I3 Expiry | `Allow` only if `issued_at ≤ at` and `at − issued_at < ttl`. | Guard in `decide`; spec `ok` in `specs/Lib.antt`. |
| I4 Binding | `Allow` only if agent, action and target match the token. | Guard in `decide`; `covered` / `ok`. |
| I5 No escalation | `Allow` only if `req.scope ⊆ token.scope`. | Guard in `decide` (`req.scope & t.scope == req.scope`). |
| I6 Totality | `decide` and `is_used` never panic and always terminate. | `#![total]`, `#[total]`, and the loop measures. |
| I7 Monotonic state | On `Allow`, `used` grows by exactly the granted id. On `Deny`, `used` is unchanged. | `ensures` on `decide`: `used.new ≡ used.old ++ [grant id]` and `used.new ≡ used.old`. |

Mutation checks: each of these was broken on purpose, and the build refused it: removing the scope check (I5), removing the single-use check (I2), removing the expiry check (I3), and making the default `Allow` (I1). Each was restored and the build passed again.

The proof is only as good as its specification. `specs/Lib.antt` is written by hand and has not been reviewed by a second person or checked against the Rust code by anything other than the compiler's contract check.

## What is not proved

Taken from the blueprint, plus what the slices added.

- **The token issuer.** That the Telegram bot issues a token only after a real tap. Nothing issues tokens yet. Tokens are written by hand.
- **The state file.** Its integrity between runs (another writer, deletion, rollback). The shell rewrites the whole file on `ALLOW`, not atomically, so a crash mid-write can corrupt it. A rollback of the file re-enables spent tokens.
- **The clock.** `now` is an input. The hook takes it from `date +%s`. A wrong clock can extend or cut expiry.
- **The caller.** That Claude Code consults the gate. The hook covers Bash only. Edits, other tools, and any agent that bypasses the hook are not checked.
- **The hook's matching.** It matches command text with a short list (`git push`, `rm`, sending `curl`/`wget`). Aliases, `bash -c`, scripts that run these commands, and encoded commands can slip past.
- **The shell.** `gate_cli` is in the Rust dialect and not proved. It is memory-safe, but it is trusted to pass the decision and state through correctly. A bug there is not covered by the proof.
- **Target and identifiers.** The hook always uses target 1 and agent 1. A token therefore covers every repo and host. Ids are `u8`: at most 256 agents, actions, targets and tokens. Ids beyond that wrap or fail to parse.
- **Rattle itself.** Rattle's own threat model applies: the trusted frontend, the x86 and Linux model gap, and the trusted compiler. The proof says nothing about the compiled executable's behaviour beyond the library it calls.
- **Denial of service.** An attacker who can run commands can fill or delete the state file or token file. The gate fails closed when the binary is missing, but not when the files are missing: a missing token file means every consequential command is denied, which blocks legitimate work.

## Attacks considered

| Attack | Result |
|---|---|
| Reuse a spent token | Denied (I2). |
| Use a token after its window | Denied (I3). |
| Use a token for another action, agent or target | Denied (I4). |
| Ask for more scope than the token grants | Denied (I5). |
| Edit the token file to add a token | Not stopped. The file is trusted. |
| Edit or delete the state file to reset spent tokens | Not stopped. |
| Rename a command to dodge the pattern list | Not stopped. |
| Run the hook with a missing binary | Blocked (fails closed). |

## Accepted risks

- The gate is a speed bump for a careful operator, not a boundary against a determined agent running on the same account. Anything that can write to `~/.config/lakeside-gate` can grant itself access.
- Tokens are long-lived enough to matter: each has a TTL chosen by the issuer.

## Before relying on this

1. Move the state file update to a write-then-rename, and lock it while deciding.
2. Build the issuer, so tokens come from an approval and not a hand edit.
3. Store the token and state files outside the agent's writable area, or sign them.
4. Gate Bash by structure (parse the command), not by text patterns.
5. Get a second person to review `specs/Lib.antt` against the intent in this document.
