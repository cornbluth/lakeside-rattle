#!/usr/bin/env bash
# Copyright 2026 Lakeside Tech
# SPDX-License-Identifier: Apache-2.0
#
# Claude Code PreToolUse hook. Asks gate_cli before a consequential Bash
# command runs, and blocks any tool call that touches the gate's own files.
# Exit 2 blocks the call (reason on stderr); exit 0 lets it run.
# Fails closed: if the input, the gate or the lock cannot be used, a
# consequential call is blocked. See PATTERNS.md for the action table.

set -u
GATE_BIN="${GATE_BIN:-$(dirname "$0")/../bazel-bin/cli/gate_cli}"
GATE_DIR="${GATE_DIR:-$HOME/.config/lakeside-gate}"
TOKENS="$GATE_DIR/tokens.txt"
STATE="$GATE_DIR/state.txt"
LOCK="$GATE_DIR/lock"

AGENT_CLAUDE_CODE=1
TARGET_THIS_MACHINE=1
SCOPE_RUN=1

block() {
  echo "gate: $1" >&2
  exit 2
}

# Prints the Bash command (empty for other tools). Exits 3 when the call
# names the gate's directory: a file path inside it, or a command that
# mentions it. Any other non-zero exit means the input could not be read.
input="$(cat)"
cmd="$(printf '%s' "$input" | GATE_DIR="$GATE_DIR" python3 -c '
import json, os, sys
gate = os.path.realpath(os.path.expanduser(os.environ["GATE_DIR"]))
data = json.load(sys.stdin)
ti = data.get("tool_input") or {}
if not isinstance(ti, dict):
    sys.exit(1)
for key in ("file_path", "path", "notebook_path"):
    p = ti.get(key)
    if isinstance(p, str) and p:
        rp = os.path.realpath(os.path.expanduser(p))
        if rp == gate or rp.startswith(gate + os.sep):
            sys.exit(3)
cmd = ti.get("command", "")
if not isinstance(cmd, str):
    sys.exit(1)
home = os.path.expanduser("~")
names = {"lakeside-gate", gate, os.environ["GATE_DIR"]}
if gate.startswith(home + os.sep):
    names.add("~" + gate[len(home):])
if any(n and n in cmd for n in names):
    sys.exit(3)
print(cmd)
' 2>/dev/null)"
case $? in
  0) ;;
  3) block "blocked: the call touches the gate's own files ($GATE_DIR)" ;;
  *) block "cannot read the hook input; blocking (fail closed)" ;;
esac

[ -z "$cmd" ] && exit 0

# A command word starts at the line start or after one of these characters:
# separators, a subshell or substitution, a quote, a brace, a backslash
# (\rm) or a slash (/bin/rm).
B='(^|[][;&|(){}`"'"'"'\\/[:space:]])'

# Every action the command matches, from the table in PATTERNS.md.
actions=()
if printf '%s\n' "$cmd" | grep -Eq "${B}git[[:space:]]+([^;&|]*[[:space:]])?push([[:space:]\"')\`;&|]|\$)"; then
  actions+=(1)
fi
if printf '%s\n' "$cmd" | grep -Eq "${B}rm[[:space:]]"; then
  actions+=(2)
fi
if printf '%s\n' "$cmd" | grep -Eq "${B}(curl|wget)[[:space:]].*(-d|--data|-F|--form|-T|--upload-file|--json|-X[[:space:]]*(POST|PUT|PATCH|DELETE)|--request|--post|--method)"; then
  actions+=(3)
fi

[ "${#actions[@]}" -eq 0 ] && exit 0

# One token covers one action. A command with several kinds of action
# would ride on a single token, so it is refused: run them one at a time.
if [ "${#actions[@]}" -gt 1 ]; then
  block "blocked: the command has more than one consequential action (${actions[*]}); run each one on its own"
fi
action="${actions[0]}"

[ -x "$GATE_BIN" ] || block "gate_cli not built; blocking consequential command (fail closed)"
command -v flock >/dev/null 2>&1 || block "flock not found; blocking consequential command (fail closed)"

mkdir -p "$GATE_DIR" || block "cannot create $GATE_DIR; blocking (fail closed)"
touch "$TOKENS" || block "cannot create $TOKENS; blocking (fail closed)"

# Hold the lock from reading the state to writing it, so two calls cannot
# spend the same token.
exec 9>"$LOCK" || block "cannot open the lock file; blocking (fail closed)"
flock -w 10 9 || block "timed out waiting for the gate lock; blocking (fail closed)"

now="$(date +%s)"
reply="$(printf '%s %s %s %s %s\n' "$AGENT_CLAUDE_CODE" "$action" "$TARGET_THIS_MACHINE" "$SCOPE_RUN" "$now" | "$GATE_BIN" "$TOKENS" "$STATE" 2>&1)"
code=$?

if [ "$code" -eq 0 ] && [ "$reply" = "ALLOW" ]; then
  exit 0
fi
block "blocked (action $action): ${reply:-no decision}. Approve it in Telegram to issue a token."
