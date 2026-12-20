# Findings: a proved approval gate in Rattle

We built a small approval gate for an AI coding agent in [Rattle](https://github.com/anthropics/rattle) (tested at upstream commit `3237c14`). The question was simple: what does a proof actually buy you on a real, if small, security component, and what does it cost? These are our notes. Read them as one team's experience with a research preview, not as a review of Rattle.

## What we built

Claude Code runs a hook before each tool call. For a risky command (`git push`, `rm`, a `curl` that sends data) the hook asks `gate_cli`, which answers `ALLOW` or `DENY`. It allows only when a token names the same agent, action and target, covers the requested scope, is inside its time window, and has not been spent. Each token works once.

| Part | Lines | Proved? |
|---|---|---|
| `decide` (`src/lib.rt`) | 69 | Yes, `#![total]`, no axioms |
| Spec (`specs/Lib.antt`) | 26 | It is the claim |
| Proofs and loop invariants (`proofs/`) | 79 | Checked by the build |
| CLI shell (`cli/src/main.rs`) | 97 | No: Rattle's Rust dialect, memory-safe only |
| Hook (`hook/gate-hook.sh`) | 107 | No: bash, tested |

The proved part is small, and that is the point: the decision is the piece you most want right, and it is the piece a proof tool can reach.

## 1. A green proof hid a hole in the contract

The first finished contract said: on `Allow`, the spent list grows by `grant_id(...)`, the id of the first spendable token. `grant_id` returns `0` when no token qualifies. So `used.push(0); return Allow` met the contract, and the build was green. Our mutation checks at the time dropped individual guards; none tried allowing with no token.

We found it after the fact, reading the contract against what we claimed. The fix was one clause: `ensures granted { result ≡ Allow → grantable(...) ≡ true }`, plus a lemma. The lesson is not new, but it was sharp to see: **a proof shows the code meets the contract, not that the contract says what you meant.** Earlier write-ups claimed more than was proved, and we corrected them.

## 2. "Allow only if" is half a spec

With `granted`, `spent` and `unchanged`, the contract limited when `Allow` may happen. A gate that always denied would also have verified. We added the other half:

```
ensures denied { result ≡ types.Deny → specs.grantable req.now at tokens.now used.old ≡ false }
```

Together the two clauses say the gate allows exactly when a token is spendable. The proof took one new lemma, `grantable-none` (four lines: if no index holds a spendable token, the list is not grantable), and the loop invariant we already had. Rattle's first suggestion, `grind_qf`, did not close the goal. `grind (grantable-none, known.loop-i.invariant)` did, on the next build.

## 3. Mutation testing is how you find out the proof bites

`tests/mutate.sh` breaks `lib.rt` ten ways and requires each build to fail: allow with no token; drop the agent, action, target, scope, not-before, expiry or single-use check; allow without recording the id; deny a spendable token. All ten are refused.

A refused build is only evidence if it fails for the right reason, so the script keeps a log per break, and we checked that each one fails in Rattle's theorem step with a false goal, not with a type or syntax error. The `deny-spendable` break fails on the `denied` clause by name. Mutations are incremental builds, so all ten run in under a minute once the toolchain is built.

## 4. Rattle's error messages do real work

When a goal is open, the build prints the goal, the facts in scope, and a stub to paste into `proofs/`, already named and typed. When `grind_qf` fails it says which facts it could not use and what values make the goal false. For someone new to the proof language this was the difference between stuck and moving.

## 5. The proof covers less than the system

Everything around `decide` is ordinary code, and that is where the real gaps are:

- **The hook matches command text.** Aliases, scripts, `eval`, and tools such as `scp` or `gh` get past it. We closed some bypasses we found (`git -C`, `/bin/rm`), but text matching is not a security boundary.
- **The token and state files.** Until they live where the agent account cannot write, an agent could grant itself a token. The hook blocks the plain routes to them; a symlink or a script can still reach them.
- **Races.** The hook takes a lock around the gate, so parallel hook calls cannot spend one token twice. Direct calls to `gate_cli` still could. There is no `fsync` on the state write (we did not find `sync_all` in Rattle's std).
- **The clock** is an input (`date +%s`).
- **Nothing issues tokens yet.** They are written by hand. A real issuer (a phone tap that mints a short-lived token) is the obvious next piece, and the hard one.

[`gate/THREAT_MODEL.md`](gate/THREAT_MODEL.md) lists all of it.

## 6. What it cost

- **Bootstrap:** about 1 h 40 min once, on 24 cores and 30 GiB of RAM, via `./bootstrap.sh`. You also need a nightly Rust toolchain with the `x86_64-unknown-linux-musl` target. After that, a clean gate build is about two minutes and incremental builds are seconds.
- **Bazel layout:** `rattle_binary` picked up the library's `proofs/` when both lived in one package, so the CLI lives in its own package, `gate/cli/`. The path to the Rattle checkout is per machine, in a git-ignored `.bazelrc.user`.
- **The proof work** was the smallest part of the time. Getting the contract right, and checking the proof refuses what it should, took more.

## 7. In a live session

With the hook wired into Claude Code in one test project and a hand-written token, a `git push` was allowed once and denied on replay. `rm`, `curl` and the file-tool block are tested only with sample input (`hook/test-hook.sh`, 35 cases against a stub gate).

## Reproduce

Steps are in the [README](README.md#reproduce). `tests/e2e.sh` runs the built `gate_cli` through 41 cases, and `tests/mutate.sh` repeats the ten breaks.

This is a demonstration, not a security control. Neither it nor Rattle has been audited.
