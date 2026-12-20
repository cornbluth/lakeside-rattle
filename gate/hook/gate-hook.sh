#!/usr/bin/env bash
# Copyright 2026 Lakeside Tech
# SPDX-License-Identifier: Apache-2.0
#
# Claude Code PreToolUse hook for Bash. Asks gate_cli before a consequential
# command runs. Exit 2 blocks the call (reason on stderr); exit 0 lets it run.
# Fails closed: if the gate cannot run, a consequential command is blocked.
# See PATTERNS.md for the action table.

set -u
GATE_BIN="${GATE_BIN:-$(dirname "$0")/../bazel-bin/cli/gate_cli}"
GATE_DIR="${GATE_DIR:-$HOME/.config/lakeside-gate}"
TOKENS="$GATE_DIR/tokens.txt"
STATE="$GATE_DIR/state.txt"

AGENT_CLAUDE_CODE=1
TARGET_THIS_MACHINE=1
SCOPE_RUN=1

input="$(cat)"
cmd="$(printf '%s' "$input" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("tool_input",{}).get("command",""))' 2>/dev/null)" || {
  echo "gate: cannot read the hook input; blocking (fail closed)" >&2
  exit 2
}

# action id from the table in PATTERNS.md; empty means not consequential
action=""
if   printf '%s' "$cmd" | grep -Eq '(^|[;&|[:space:]])git[[:space:]]+push([[:space:]]|$)'; then action=1
elif printf '%s' "$cmd" | grep -Eq '(^|[;&|[:space:]])rm[[:space:]]'; then action=2
elif printf '%s' "$cmd" | grep -Eq '(^|[;&|[:space:]])(curl|wget)[[:space:]].*(-d|--data|-F|--form|--upload-file|-X[[:space:]]*POST|--post)'; then action=3
fi

[ -z "$action" ] && exit 0

if [ ! -x "$GATE_BIN" ]; then
  echo "gate: gate_cli not built; blocking consequential command (fail closed)" >&2
  exit 2
fi

mkdir -p "$GATE_DIR"
touch "$STATE" "$TOKENS"
now="$(date +%s)"
reply="$(printf '%s %s %s %s %s\n' "$AGENT_CLAUDE_CODE" "$action" "$TARGET_THIS_MACHINE" "$SCOPE_RUN" "$now" | "$GATE_BIN" "$TOKENS" "$STATE" 2>&1)"
code=$?

if [ "$code" -eq 0 ] && [ "$reply" = "ALLOW" ]; then
  exit 0
fi
echo "gate: blocked (action $action): ${reply:-no decision}. Approve it in Telegram to issue a token." >&2
exit 2
