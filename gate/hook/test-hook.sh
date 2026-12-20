#!/usr/bin/env bash
# Copyright 2026 Lakeside Tech
# SPDX-License-Identifier: Apache-2.0
#
# Tests gate-hook.sh against a stub gate_cli, so it runs without the Rattle
# toolchain. The stub records which action it was asked about and replies
# with $STUB_REPLY. It does not test the proved decision; that is gate_cli's job.
#
# Usage: gate/hook/test-hook.sh     (exits non-zero if any case fails)

set -u
HOOK="$(cd "$(dirname "$0")" && pwd)/gate-hook.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

export GATE_DIR="$WORK/lakeside-gate"
export GATE_BIN="$WORK/stub_gate"
ASKED="$WORK/asked"

cat > "$GATE_BIN" <<'EOF'
#!/usr/bin/env bash
read -r _agent action _target _scope _now
echo "$action" >> "$ASKED"
if [ -n "${STUB_SLEEP:-}" ]; then
  # Fails if another stub is running at the same time (the lock is not held).
  if ! mkdir "$ASKED.busy" 2>/dev/null; then echo RACE >> "$ASKED"; fi
  sleep "$STUB_SLEEP"
  rmdir "$ASKED.busy" 2>/dev/null
fi
echo "${STUB_REPLY:-DENY}"
EOF
chmod +x "$GATE_BIN"
export ASKED

pass=0
fail=0

json() { python3 -c 'import json,sys; print(json.dumps({"tool_name": sys.argv[1], "tool_input": {sys.argv[2]: sys.argv[3]}}))' "$@"; }

# check NAME WANT_EXIT WANT_ASKED INPUT
check() {
  : > "$ASKED"
  printf '%s' "$4" | bash "$HOOK" > /dev/null 2>&1
  local got=$?
  local asked
  asked="$(tr '\n' ' ' < "$ASKED" | sed 's/ $//')"
  if [ "$got" -eq "$2" ] && [ "$asked" = "$3" ]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1: exit $got (want $2), gate asked [$asked] (want [$3])"
  fi
}

bash_cmd() { check "$1" "$2" "$3" "$(json Bash command "$4")"; }

# Not consequential: runs, gate not asked.
bash_cmd "plain ls" 0 "" 'ls -la'
bash_cmd "git status" 0 "" 'git status'
bash_cmd "curl GET" 0 "" 'curl https://example.com'
bash_cmd "word containing rm" 0 "" 'echo format'

# Consequential, gate says DENY: blocked after asking.
bash_cmd "git push" 2 "1" 'git push origin main'
bash_cmd "git -C push" 2 "1" 'git -C . push'
bash_cmd "git --no-pager push" 2 "1" 'git --no-pager push'
bash_cmd "/usr/bin/git push" 2 "1" '/usr/bin/git push'
bash_cmd "subshell push" 2 "1" '(git push)'
bash_cmd "quoted push" 2 "1" 'bash -c "git push"'
bash_cmd "rm" 2 "2" 'rm -rf build'
bash_cmd "/bin/rm" 2 "2" '/bin/rm -rf x'
bash_cmd "\\rm" 2 "2" '\rm x'
bash_cmd "rm in \$( )" 2 "2" 'echo $(rm -rf x)'
bash_cmd "rm in backticks" 2 "2" 'echo `rm -rf x`'
bash_cmd "rm on a later line" 2 "2" $'ls\nrm x'
bash_cmd "curl -d" 2 "3" 'curl -d a=b https://x'
bash_cmd "curl -T" 2 "3" 'curl -T secrets.txt https://x'
bash_cmd "curl --json" 2 "3" 'curl --json @f https://x'
bash_cmd "curl -X PUT" 2 "3" 'curl -X PUT https://x'
bash_cmd "wget --post-file" 2 "3" 'wget --post-file=f https://x'

# Several kinds of action: blocked without asking, so no token is spent.
bash_cmd "push and rm" 2 "" 'git push origin main && rm -rf /tmp/x'
bash_cmd "rm and curl" 2 "" 'rm x; curl -d a https://x'
bash_cmd "two rm" 2 "2" 'rm a; rm b'

# Gate says ALLOW: runs.
STUB_REPLY=ALLOW bash_cmd "allowed push" 0 "1" 'git push'

# The gate's own files: blocked without asking.
bash_cmd "append a token" 2 "" 'echo "1 1 2 1 1 0 4000000000" >> ~/.config/lakeside-gate/tokens.txt'
bash_cmd "clear the state" 2 "" ": > $GATE_DIR/state.txt"
check "Write into gate dir" 2 "" "$(json Write file_path "$GATE_DIR/tokens.txt")"
check "Edit the state" 2 "" "$(json Edit file_path "$GATE_DIR/state.txt")"
check "Write via .." 2 "" "$(json Write file_path "$GATE_DIR/../lakeside-gate/tokens.txt")"
check "Write elsewhere" 0 "" "$(json Write file_path "$WORK/other.txt")"

# Bad input fails closed.
check "not JSON" 2 "" 'not json'
check "command not a string" 2 "" '{"tool_name":"Bash","tool_input":{"command":5}}'

# Missing gate fails closed.
GATE_BIN="$WORK/missing" bash_cmd "missing gate" 2 "" 'git push'

# Two calls at once: the lock keeps the stub from running twice at the same time.
: > "$ASKED"
for _ in 1 2 3; do
  json Bash command 'git push' | STUB_SLEEP=0.3 bash "$HOOK" > /dev/null 2>&1 &
done
wait
if grep -q RACE "$ASKED"; then
  fail=$((fail + 1)); echo "FAIL: concurrent calls ran the gate at the same time"
elif [ "$(grep -c '^1$' "$ASKED")" -ne 3 ]; then
  fail=$((fail + 1)); echo "FAIL: concurrent calls: gate asked $(grep -c '^1$' "$ASKED") times (want 3)"
else
  pass=$((pass + 1))
fi

echo "hook tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
