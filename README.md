# lakeside-rattle

**This is a demonstration, not a security control.** It has not been audited. It is built on [Rattle](https://github.com/anthropics/rattle), a research preview that is not maintained and not security audited.

Rattle looks like Rust, and its build fails unless the proofs about the code check. This repo uses it for an approval gate that an AI agent asks before a risky command.

## Status

| Part | State |
|---|---|
| `gate/` verified decision core, CLI, Claude Code hook script | Built |
| Token issuer (Telegram approval) | **Not built.** Tokens are written by hand. |
| Hook inside a live Claude Code session | Tried once, in one test project: a `git push` was allowed, then denied on replay. `rm`, `curl` and the file-tool block are tested only with sample input. |

## What is proved

`decide` in [`gate/src/lib.rt`](gate/src/lib.rt) allows a request only when some token:

- names the same agent, action and target,
- covers every requested scope bit,
- is inside its time window, and
- has not been spent.

It also denies only when no such token exists, so a valid request is always allowed. On `Allow` it records that token's id. On `Deny` it changes nothing. It does not panic and it terminates. The proof uses no axioms.

It is **not** proved that the command-line shell is correct, that the state or token files are intact, or that the agent asks at all. Read [`gate/THREAT_MODEL.md`](gate/THREAT_MODEL.md) before relying on any of it.

What we learned building it is in [`FINDINGS.md`](FINDINGS.md).

## Use

`gate_cli TOKENS STATE < request`

- `TOKENS`: one token per line, `id agent action target scope issued_at ttl`
- `STATE`: spent ids, one per line
- request: `agent action target scope now`

```console
$ echo '1 7 3 5 3 100 60' > tokens.txt
$ echo '7 3 5 1 120' | gate_cli tokens.txt state.txt
ALLOW
$ echo '7 3 5 1 121' | gate_cli tokens.txt state.txt
DENY
```

It exits 0 after a decision and 2 on bad input. The hook, how to wire it into Claude Code, and its limits are in [`gate/hook/PATTERNS.md`](gate/hook/PATTERNS.md). `gate/hook/test-hook.sh` tests the hook against a stub gate and needs no Rattle toolchain.

## Reproduce

Needs x86-64 Linux, rustup and Bazelisk. Upstream suggests about 12 cores and 32 GiB of RAM.

1. Clone `anthropics/rattle` (tested at `3237c14`).
2. In `rattle/antt`, run `rustup target add x86_64-unknown-linux-musl`.
3. In `rattle/rattle`, run `./bootstrap.sh`. It took about 1 h 40 min once, on 24 cores and 30 GiB.
4. In `gate/`, copy `.bazelrc.user.example` to `.bazelrc.user` and set the path to your `rattle/rattle` folder. The file is git-ignored.
5. In `gate/`, run `bazel build //:gate //cli:gate_cli`. The binary is `bazel-bin/cli/gate_cli`.

Tested with Bazel 9.4.0.

## Checking the proof bites

`gate/tests/mutate.sh` breaks `gate/src/lib.rt` one way at a time and requires each build to fail, after checking the unbroken file builds; per-break logs go to `gate/tests/mutate-logs/`. `gate/tests/e2e.sh` runs the built `gate_cli` through 41 allow, replay, expiry, binding, scope, state-file and bad-input cases. Run both from `gate/` on a machine with Rattle. The ten breaks: allowing with no token; dropping the agent, action, target, scope, not-before, expiry or single-use check; allowing without recording the id; and denying a spendable token. All ten are refused at the theorem check.

## What went wrong along the way

The first version of the finished contract accepted an `Allow` with no token at all. The build was green, and the earlier mutation checks had not tried that case. A passing proof shows that the code meets the contract, not that the contract says what you meant.

## Contributing

Issues and pull requests are welcome. Most useful: ways past the hook, holes in the spec (a contract that a wrong `decide` would still meet), and new breaks for `tests/mutate.sh`. For a change to `decide` or its proofs, run `tests/mutate.sh` and `tests/e2e.sh` and say so in the pull request. Replies come when there is time; this is a side project.

## License

Copyright 2026 Lakeside Tech. Licensed under the [Apache License, Version 2.0](LICENSE). Rattle itself is a separate project under its own license.
