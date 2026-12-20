#!/usr/bin/env bash
# Copyright 2026 Lakeside Tech
# SPDX-License-Identifier: Apache-2.0
#
# End-to-end checks of the built gate_cli: decisions, state handling and
# input errors. Each case runs in a fresh temporary directory.
#
# Usage, from gate/:  bazel build //cli:gate_cli && tests/e2e.sh
#   GATE_CLI=path/to/gate_cli overrides the binary (default bazel-bin/cli/gate_cli).
# Exits non-zero if any case fails.

set -u
cd "$(dirname "$0")/.." || exit 2
GATE_CLI="${GATE_CLI:-bazel-bin/cli/gate_cli}"
case "$GATE_CLI" in /*) ;; *) GATE_CLI="$PWD/$GATE_CLI" ;; esac
[ -x "$GATE_CLI" ] || { echo "e2e: $GATE_CLI not found; build //cli:gate_cli first" >&2; exit 2; }

WORK="$(mktemp -d)"
trap 'chmod -R u+rwx "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "FAIL: $*"; }

# Token used by most cases: id 1, agent 7, action 3, target 5, scope 3 (bits 0 and 1),
# issued at 100, valid for 60 ticks, so for times 100 to 159.
TOKEN='1 7 3 5 3 100 60'

fresh() {
  D="$(mktemp -d "$WORK/case.XXXX")"
  if [ $# -gt 0 ]; then printf '%s\n' "$1"; else printf '%s\n' "$TOKEN"; fi > "$D/tokens.txt"
}

# run REQUEST [STATE]  → sets OUT and CODE
run() {
  OUT="$(printf '%s\n' "$1" | "$GATE_CLI" "$D/tokens.txt" "${2:-$D/state.txt}" 2>&1)"
  CODE=$?
}

# expect NAME WANT_OUTPUT WANT_EXIT
expect() {
  if [ "$CODE" -eq "$3" ] && [ "$OUT" = "$2" ]; then ok; else bad "$1: got '$OUT' exit $CODE, want '$2' exit $3"; fi
}
# expect_err NAME: exit 2 with a gate: message
expect_err() {
  if [ "$CODE" -eq 2 ] && [[ "$OUT" == gate:* ]]; then ok; else bad "$1: got '$OUT' exit $CODE, want a gate: error and exit 2"; fi
}

# --- Decisions
fresh; run '7 3 5 1 120'; expect "allow a matching request" ALLOW 0
if [ "$(cat "$D/state.txt" 2>/dev/null)" = "1" ]; then ok; else bad "allow records id 1 in STATE"; fi
if [ ! -e "$D/state.txt.tmp" ]; then ok; else bad "allow leaves no STATE.tmp behind"; fi
run '7 3 5 1 121'; expect "replay of a spent token" DENY 0

fresh; run '7 3 5 1 100'; expect "first tick of the window" ALLOW 0
fresh; run '7 3 5 1 159'; expect "last tick of the window" ALLOW 0
fresh; run '7 3 5 1 160'; expect "expired (now = issued_at + ttl)" DENY 0
fresh; run '7 3 5 1 99'; expect "before issued_at" DENY 0
fresh; run '8 3 5 1 120'; expect "wrong agent" DENY 0
fresh; run '7 4 5 1 120'; expect "wrong action" DENY 0
fresh; run '7 3 6 1 120'; expect "wrong target" DENY 0
fresh; run '7 3 5 4 120'; expect "scope bit the token lacks" DENY 0
fresh; run '7 3 5 7 120'; expect "scope wider than the token" DENY 0
fresh; run '7 3 5 3 120'; expect "scope equal to the token" ALLOW 0
fresh '1 7 3 5 3 100 0'; run '7 3 5 1 100'; expect "ttl 0 is never valid" DENY 0
fresh ''; run '7 3 5 1 120'; expect "no tokens" DENY 0

# Two matching tokens: each is spent once, then deny.
fresh $'1 7 3 5 3 100 60\n2 7 3 5 3 100 60'
run '7 3 5 1 120'; expect "two tokens: first allow" ALLOW 0
run '7 3 5 1 121'; expect "two tokens: second allow" ALLOW 0
run '7 3 5 1 122'; expect "two tokens: then deny" DENY 0
if [ "$(tr '\n' ' ' < "$D/state.txt")" = "1 2 " ]; then ok; else bad "two tokens: STATE holds 1 then 2"; fi

# A deny leaves STATE byte for byte as it was.
fresh; printf '9\n' > "$D/state.txt"; cp "$D/state.txt" "$D/before"
run '8 3 5 1 120'; expect "deny with existing state" DENY 0
if cmp -s "$D/state.txt" "$D/before"; then ok; else bad "deny changes STATE"; fi

# A spent id in an existing STATE is honoured.
fresh; printf '1\n' > "$D/state.txt"; run '7 3 5 1 120'; expect "id already in STATE" DENY 0

# --- STATE handling
fresh; run '7 3 5 1 120' "$D/missing/state.txt"; expect_err "STATE in a missing folder fails to write"
fresh; run '7 3 5 1 120'; expect "missing STATE reads as empty" ALLOW 0
fresh; mkdir "$D/state.d"; run '7 3 5 1 120' "$D/state.d"; expect_err "STATE is a directory"
fresh; printf '\377\n' > "$D/state.txt"; run '7 3 5 1 120'; expect_err "STATE is not UTF-8"
fresh; printf 'x\n' > "$D/state.txt"; run '7 3 5 1 120'; expect_err "STATE line is not a number"
fresh; printf '256\n' > "$D/state.txt"; run '7 3 5 1 120'; expect_err "STATE id over 255"
fresh; printf '1 2\n' > "$D/state.txt"; run '7 3 5 1 120'; expect_err "STATE line with two numbers"
if [ "$(id -u)" -ne 0 ]; then
  fresh; printf '1\n' > "$D/state.txt"; chmod 000 "$D/state.txt"
  run '7 3 5 1 120'; expect_err "STATE unreadable"
else
  echo "skip: STATE unreadable (running as root, which ignores file permissions)"
fi

# --- Bad input
fresh; run '7 3 5 1'; expect_err "request with four numbers"
fresh; run '7 3 5 1 120 9'; expect_err "request with six numbers"
fresh; run '7 3 five 1 120'; expect_err "request word not a number"
fresh; run '256 3 5 1 120'; expect_err "request agent over 255"
fresh; run '7 3 5 1 4294967296'; expect_err "request time over u32"
fresh; run ''; expect_err "empty request"
fresh '1 7 3 5 3 100'; run '7 3 5 1 120'; expect_err "token line with six numbers"
fresh '1 7 3 5 300 100 60'; run '7 3 5 1 120'; expect_err "token scope over 255"
fresh; OUT="$("$GATE_CLI" "$D/tokens.txt" < /dev/null 2>&1)"; CODE=$?; expect_err "missing STATE argument"
fresh; run '7 3 5 1 120' ; rm "$D/tokens.txt"; run '7 3 5 1 120'; expect_err "missing TOKENS file"

echo "e2e: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
