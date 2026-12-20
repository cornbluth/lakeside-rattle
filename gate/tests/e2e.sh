#!/usr/bin/env bash
# Copyright 2026 Lakeside Tech
# SPDX-License-Identifier: Apache-2.0
#
# End-to-end run of the real gate_cli (build it first: bazel build //cli:gate_cli).
# Uses a temp dir, never ~/.config/lakeside-gate. Exits 1 if any case differs.

set -u
cd "$(dirname "$0")/.."
G="${GATE_BIN:-$PWD/bazel-bin/cli/gate_cli}"
[ -x "$G" ] || { echo "gate_cli not built: $G" >&2; exit 2; }
W="$(mktemp -d)"
trap 'chmod -R u+rw "$W" 2>/dev/null; rm -rf "$W"' EXIT
cd "$W"

fail=0
# check NAME EXPECTED_OUTPUT EXPECTED_EXIT REQUEST [STATE]
check() {
  out="$(printf '%s\n' "$4" | "$G" tokens.txt "${5:-state.txt}" 2>/dev/null)"; code=$?
  if [ "$out" = "$2" ] && [ "$code" -eq "$3" ]; then
    echo "ok    $1"
  else
    echo "FAIL  $1: got '$out' exit $code, want '$2' exit $3"; fail=1
  fi
}

# token: id 1, agent 7, action 3, target 5, scope bits 1+2, valid 100..159
printf '1 7 3 5 3 100 60\n' > tokens.txt

check "allow"                    ALLOW 0 "7 3 5 1 120"
check "replay of spent token"    DENY  0 "7 3 5 1 121"
[ "$(cat state.txt)" = "1" ] && echo "ok    state holds the spent id" || { echo "FAIL  state is '$(cat state.txt)'"; fail=1; }

rm -f state.txt
check "not yet valid"            DENY  0 "7 3 5 1 99"
check "expired (now 160)"        DENY  0 "7 3 5 1 160"
check "wrong target"             DENY  0 "7 3 6 1 120"
check "wrong action"             DENY  0 "7 4 5 1 120"
check "scope escalation"         DENY  0 "7 3 5 16 120"
check "wrong agent"              DENY  0 "8 3 5 1 120"
check "malformed request"        ""    2 "7 3"
[ ! -s state.txt ] && echo "ok    denials left state empty" || { echo "FAIL  state not empty after denials"; fail=1; }

mkdir statedir
check "STATE is a directory"     ""    2 "7 3 5 1 120" statedir

if [ "$(id -u)" -ne 0 ]; then
  echo 1 > locked.txt; chmod 000 locked.txt
  check "STATE chmod 000"        ""    2 "7 3 5 1 120" locked.txt
  chmod 600 locked.txt
  [ "$(cat locked.txt)" = "1" ] && echo "ok    unreadable STATE left unchanged" || { echo "FAIL  locked state changed"; fail=1; }
else
  echo "skip  STATE chmod 000 (running as root, permissions do not apply)"
fi

rm -f state.txt
check "allow from missing STATE" ALLOW 0 "7 3 5 1 120"

[ "$fail" -eq 0 ] && echo "E2E PASSED" || echo "E2E FAILED"
exit "$fail"
