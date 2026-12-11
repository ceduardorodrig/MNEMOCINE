#!/usr/bin/env bash
# acl-check.sh — the ACL v6 gate. One artefact (policy.lock) plus shape rules.
#
#   contrib/acl-check.sh [policy.hujson] [policy.lock]
#   contrib/acl-check.sh --write-lock [policy.hujson] [policy.lock]
#
# Exit 0: the canonical whole document matches policy.lock AND the shape rules
#         in acl-rules.jq hold.
# Exit 1: at least one violation. Every line is prefixed with its rule name.
# Exit 2: the policy or the lock could not be read/parsed (never apply).
#
# policy.lock holds the sha256 of `jq -S -c` over the comment-stripped WHOLE
# document — every section, tests included. There is no second copy of the
# grants and no positional diff. Regenerating the lock is the deliberate act;
# the pull-request diff then shows the whole widening in one place.
#
# The workflow runs THIS file from the pull request's base commit, not from the
# pull request, so replacing it in the branch does not neutralise the gate.
#
# The barrier against a direct push is NOT branch protection: measured
# 2026-12-05, `gh api repos/ceduardorodrig/MNEMOCINE-ACL/branches/main/protection`
# answers 403 "Upgrade to GitHub Pro or make this repository public", so no
# status check can be made required. The barrier is the engine's own gate —
# `stenio acl check <policy> --lock <lock>` — run on the pull request's exact
# head by `stenio hub merge` (patches/gb-669-hub-merge-acl.patch; applied only
# by the owner because src/hub/merge.rs is a GATE-TRUST anchor).
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)

# The lock has one writer, the engine, and it records counters beside the
# sha256. Read the hash from either shape — `sha256: <hash>  policy.hujson`
# (engine) or `<hash>  policy.hujson` (the pre-counter v6 lock) — so this
# checker keeps working on a counter-carrying lock instead of reporting
# "no sha256" on a file that has one.
lock_sha() {
    awk '!/^#/ { for (i = 1; i <= NF; i++) if ($i ~ /^[0-9a-f]{64}$/) { print $i; exit } }' "$1" 2>/dev/null || true
}

mode=check
if [ "${1:-}" = "--write-lock" ]; then
	mode=write
	shift
fi
policy=${1:-policy.hujson}
lock=${2:-policy.lock}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT SIGINT SIGTERM

if ! awk -f "$here/hujson2json.awk" "$policy" > "$tmp/p.json" 2> "$tmp/awk.err"; then
	echo "FAIL  PARSE: cannot read $policy"
	cat "$tmp/awk.err" >&2
	exit 2
fi
if ! jq -e . "$tmp/p.json" > /dev/null 2> "$tmp/jq.err"; then
	echo "FAIL  PARSE: $policy is not valid HuJSON/JSON after comment stripping"
	cat "$tmp/jq.err" >&2
	exit 2
fi

canon=$(jq -S -c . "$tmp/p.json" | sha256sum | awk '{print $1}')

if [ "$mode" = write ]; then
    # ONE writer. The lock records derived counters beside the sha256 (grants,
    # tests, sshTests, hosts, ip entries per grant, wildcard port-address
    # pairs) and the engine refuses to record a DECREASE. A lock written
    # without counters is a dead end: the engine then answers "the existing
    # lock predates counters and the document changed; run --write-lock on the
    # unchanged policy first", which is impossible once the change is made.
    # Measured 2026-12-06 on this very package.
    if command -v stenio >/dev/null 2>&1; then
        exec stenio acl check "$policy" --lock "$lock" --write-lock
    fi
    echo "REFUSE: --write-lock needs the engine: stenio acl check $policy --lock $lock --write-lock" >&2
    echo "        A lock written without counters cannot be extended later; that is why" >&2
    echo "        this script does not write one. Install stenio (the gate that is installed)." >&2
    exit 2
fi

status=0

want=$(lock_sha "$lock")
if [[ ! "$want" =~ ^[0-9a-f]{64}$ ]]; then
	echo "FAIL  LOCK: $lock is missing or holds no sha256"
	status=1
elif [ "$canon" != "$want" ]; then
	echo "FAIL  LOCK: the whole document changed."
	echo "      committed $want"
	echo "      current   $canon"
	echo "      Inspect the complete policy diff. If the change is intended, regenerate"
	echo "      the lock in the same commit: contrib/acl-check.sh --write-lock"
	echo "      The lock diff is the authorisation; it is not a formality."
	status=1
fi

if ! violations=$(jq -r -f "$here/acl-rules.jq" "$tmp/p.json" 2> "$tmp/rules.err"); then
	echo "FAIL  RULES: acl-rules.jq could not evaluate the policy"
	cat "$tmp/rules.err" >&2
	exit 2
fi
if [ -n "$violations" ]; then
	printf '%s\n' "$violations"
	status=1
fi

if [ "$status" -eq 0 ]; then
	entries=$(jq '[.grants[] | (.ip // []) | length] | add // 0' "$tmp/p.json")
	printf 'OK  lock %s  grants=%s tests=%s hosts=%s ip-entries=%s  %s\n' \
		"${canon:0:12}" \
		"$(jq '.grants | length' "$tmp/p.json")" \
		"$(jq '.tests | length' "$tmp/p.json")" \
		"$(jq '.hosts // {} | length' "$tmp/p.json")" \
		"$entries" "$policy"
fi
exit "$status"
