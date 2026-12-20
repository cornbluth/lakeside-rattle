#!/usr/bin/env bash
# Copyright 2026 Lakeside Tech
# SPDX-License-Identifier: Apache-2.0
#
# Mutation check for the proved core. Breaks src/lib.rt one way at a time and
# builds //:gate. Every mutation must be REFUSED by the Rattle build. If one is
# accepted, the contract is too weak and this script exits 1.
# Restores src/lib.rt on exit, even on Ctrl-C. Run from anywhere. Takes minutes.

set -u
cd "$(dirname "$0")/.."
BAZEL="${BAZEL:-$(command -v bazel || echo "$HOME/.local/bin/bazel")}"
LIB=src/lib.rt
KEEP="$(mktemp)"
cp "$LIB" "$KEEP"
trap 'cp "$KEEP" "$LIB"; rm -f "$KEEP"' EXIT

if ! "$BAZEL" build //:gate >/dev/null 2>&1; then
  echo "baseline build of //:gate fails; fix that first" >&2
  exit 2
fi

mutate() {  # file old new: replace exactly one occurrence
  python3 -I - "$1" "$2" "$3" <<'PY'
import sys
p, old, new = sys.argv[1:4]
s = open(p).read()
if s.count(old) != 1:
    sys.exit(1)
open(p, "w").write(s.replace(old, new))
PY
}

bad=0
m() {  # name old new
  cp "$KEEP" "$LIB"
  if ! mutate "$LIB" "$2" "$3"; then
    echo "$1: MUTATION NOT APPLIED (source changed?)"; bad=1; return
  fi
  if "$BAZEL" build //:gate >/dev/null 2>&1; then
    echo "$1: ACCEPTED (bad)"; bad=1
  else
    echo "$1: refused"
  fi
}

m "allow with no token" '    Decision::Deny
}' '    used.push(0);
    Decision::Allow
}'
m "no agent check" 't.agent == req.agent && ' ''
m "no action check" ' && t.action == req.action' ''
m "no target check" ' && t.target == req.target' ''
m "no scope check" '
            && (req.scope & t.scope) == req.scope' ''
m "no not-before check" 'at >= t.issued_at && at - t.issued_at < t.ttl' 'at.wrapping_sub(t.issued_at) < t.ttl'
m "no expiry check" ' && at - t.issued_at < t.ttl' ''
m "no single-use check" '
            && !is_used(used, t.id)' ''
m "allow without recording" 'used.push(t.id);' ''
m "deny a spendable token" 'used.push(t.id);
            return Decision::Allow;' 'return Decision::Deny;'

cp "$KEEP" "$LIB"
if "$BAZEL" build //:gate >/dev/null 2>&1; then
  echo "restored source builds: ok"
else
  echo "restored source does NOT build"; bad=1
fi
[ "$bad" -eq 0 ] && echo "ALL MUTATIONS REFUSED" || echo "FAILED"
exit "$bad"
