#!/usr/bin/env bash
# Copyright 2026 Lakeside Tech
# SPDX-License-Identifier: Apache-2.0
#
# Checks that the proofs bite: breaks src/lib.rt one way at a time and
# requires `bazel build //:gate` to FAIL for each break. The unbroken file
# must build first, or nothing here means anything.
#
# Usage, from gate/:  tests/mutate.sh
#   BAZEL=bazelisk overrides the bazel command. Logs go to tests/mutate-logs/.
# Exits non-zero if the baseline fails, a break does not apply, or a break builds.
#
# Each break is one exact text replacement in lib.rt. If lib.rt changes and a
# replacement no longer matches, the script stops: update the break, don't skip it.
#
# A refused build is counted as the proof biting. Read the logs to check each
# failure is a proof or contract error, not something unrelated.

set -u
cd "$(dirname "$0")/.." || exit 2
BAZEL="${BAZEL:-bazel}"
SRC=src/lib.rt
LOGS=tests/mutate-logs
mkdir -p "$LOGS"

[ -z "$(git status --porcelain -- "$SRC")" ] || { echo "mutate: $SRC has uncommitted changes; commit or stash them first" >&2; exit 2; }
BACKUP="$(mktemp)"
cp "$SRC" "$BACKUP"
trap 'cp "$BACKUP" "$SRC"; rm -f "$BACKUP"' EXIT INT TERM

# name|old text|new text   (\n is a newline; the old text must occur exactly once)
BREAKS=(
  'allow-no-token|    Decision::Deny\n}|    used.push(0);\n    Decision::Allow\n}'
  'drop-agent|t.agent == req.agent && |'
  'drop-action| \&\& t.action == req.action|'
  'drop-target| \&\& t.target == req.target|'
  'drop-scope|            \&\& (req.scope \& t.scope) == req.scope\n|'
  'drop-not-before|at >= t.issued_at \&\& |'
  'drop-expiry| \&\& at - t.issued_at < t.ttl|'
  'drop-single-use|            \&\& !is_used(used, t.id)\n|'
  'allow-without-recording|            used.push(t.id);\n|'
  'deny-spendable|            used.push(t.id);\n            return Decision::Allow;|            return Decision::Deny;'
)

apply() {
  python3 - "$SRC" "$1" "$2" <<'EOF'
import sys
path, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
unesc = lambda s: s.replace("\\n", "\n").replace("\\&", "&")
old, new = unesc(old), unesc(new)
text = open(path).read()
n = text.count(old)
if n != 1:
    sys.exit(f"matches {n} times, need exactly 1: {old!r}")
open(path, "w").write(text.replace(old, new))
EOF
}

echo "baseline: building unchanged $SRC"
if ! "$BAZEL" build //:gate > "$LOGS/baseline.log" 2>&1; then
  echo "mutate: the unchanged build fails; see $LOGS/baseline.log" >&2
  exit 2
fi

refused=0
built=0
for entry in "${BREAKS[@]}"; do
  IFS='|' read -r name old new <<< "$entry"
  cp "$BACKUP" "$SRC"
  if ! apply "$old" "$new"; then
    echo "mutate: break '$name' does not apply to $SRC" >&2
    exit 2
  fi
  if "$BAZEL" build //:gate > "$LOGS/$name.log" 2>&1; then
    built=$((built + 1))
    echo "BUILT (proof did not bite): $name   log: $LOGS/$name.log"
  else
    refused=$((refused + 1))
    echo "refused: $name   log: $LOGS/$name.log"
  fi
done

cp "$BACKUP" "$SRC"
echo "mutate: ${#BREAKS[@]} breaks, $refused refused, $built built"
[ "$built" -eq 0 ]
