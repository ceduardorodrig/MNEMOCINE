#!/usr/bin/env bash
# slice-tests.sh — copy the `tests` array out of the policy, byte for byte.
#
#   contrib/slice-tests.sh policy.hujson > tests_block.hujson
#   contrib/slice-tests.sh --verify policy.hujson tests_block.hujson
#
# Why this exists: in v3 the tests artifact was a hand-kept copy and it drifted
# (the UDP half of the KDE Connect path was in the policy and not in the file a
# reviewer read). Here the artifact cannot disagree with the policy, because it
# is not authored — it is sliced.
set -euo pipefail

if [ "${1:-}" = "--verify" ]; then
	policy=${2:?policy path}
	artifact=${3:?artifact path}
	tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
	"$0" "$policy" > "$tmp"
	if diff -q "$tmp" "$artifact" > /dev/null; then
		echo "identical: $(awk '/^		\{/{n++} END{print n+0}' "$tmp") blocks, $(wc -l < "$tmp") lines"
	else
		echo "DRIFT — the artifact is not the policy's array:"; diff -u "$tmp" "$artifact" | head -40; exit 1
	fi
	exit 0
fi

policy=${1:-policy.hujson}
awk 'BEGIN{n=0} /^\t"tests": \[$/{n=1} n{print} n && /^\t\],$/{exit}' "$policy"
