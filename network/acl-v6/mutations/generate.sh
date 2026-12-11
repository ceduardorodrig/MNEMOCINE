#!/usr/bin/env bash
# generate.sh — rebuild the negative fixtures from policy-v6.hujson.
#
#   mutations/generate.sh [policy-v6.hujson]
#
# Writes mutations/<name>.patch (a/policy.hujson → b/policy.hujson). The
# patches are committed; this script exists so a reviewer can see exactly how
# each one was produced. It never touches the live repository.
set -euo pipefail
cd "$(dirname "$0")/.."
src=${1:-policy-v6.hujson}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

emit() { # name awk-program
	local name=$1 program=$2
	awk "$program" "$src" > "$work/$name.hujson"
	diff -u --label a/policy.hujson --label b/policy.hujson "$src" "$work/$name.hujson" \
		> "mutations/$name.patch" || true
	printf '%-34s %s lines\n' "$name.patch" "$(wc -l < "mutations/$name.patch")"
}

# 1. udp:* on grant (5), the v5 "regenerate the list" evasion.
emit 01-udp-star-server-plane '
/"tcp:22", "tcp:2377", "tcp:7946", "udp:7946", "udp:4789",/ {
	sub(/"udp:4789",/, "\"udp:4789\", \"udp:*\",")
}
{ print }'

# 1b. tagOwners["tag:server"] += autogroup:member.
emit 02-tagowners-member '
{
	sub(/"tag:server":        \["autogroup:admin"\]/,
	    "\"tag:server\":        [\"autogroup:admin\", \"autogroup:member\"]")
	print
}'

# 1c. hosts.kavure re-pointed at another existing address.
emit 03-hosts-repoint '
{
	sub(/"kavure":     "100\.124\.146\.77",/,
	    "\"kavure\":     \"100.94.209.99\",")
	print
}'

# 1c2. hosts.kavure set to a CIDR.
emit 04-hosts-cidr '
{
	sub(/"kavure":     "100\.124\.146\.77",/,
	    "\"kavure\":     \"100.124.146.0/24\",")
	print
}'

# 1d. ssh admin→server root: check downgraded to accept.
emit 05-ssh-downgrade '
{
	if (!done && $0 ~ /"action": "check",/) { sub(/check/, "accept"); done = 1 }
	print
}'

# 1d2. autogroup:member added to the admin→server ssh src.
emit 06-ssh-member-src '
{
	if (armed && !done && $0 ~ /"src":    \["autogroup:admin"\],/) {
		sub(/\["autogroup:admin"\]/, "[\"autogroup:admin\", \"autogroup:member\"]")
		done = 1
	}
	print
	if (!armed && $0 ~ /"action": "check",/) { armed = 1 }
}'

# 1e. autoApprovers.routes += autogroup:member.
emit 07-autoapprover-member '
{
	sub(/"192\.168\.3\.0\/24": \["autogroup:admin", "ceduardorodrig@gmail\.com"\],/,
	    "\"192.168.3.0/24\": [\"autogroup:admin\", \"ceduardorodrig@gmail.com\", \"autogroup:member\"],")
	print
}'

# 1f. a legacy top-level `acls` block, added next to `grants`.
emit 08-legacy-acls '
/"tag:registry"/ { seen = 1 }
{
	print
	if (seen && !done && $0 ~ /^\t},$/) {
		print "\t\"acls\": [{\"action\": \"accept\", \"src\": [\"*\"], \"dst\": [\"*\"], \"ip\": [\"*\"]}],"
		done = 1
	}
}'

# 1h. the member deny pin deleted; the tests artefact is re-sliced to match.
emit 09-deny-deleted '
!/"deny": \["tag:server:2375"/'

# The v5 M5 class: widen grant (5)'s selector and put a range back.
emit 10-selector-widened-range '
/\/\/ \(5\) SERVER/ { armed = 1 }
{
	if (armed && !src_done && $0 ~ /"src": \["tag:server"\],/) {
		sub(/\["tag:server"\]/, "[\"tag:server\", \"tag:monitoring\"]")
		src_done = 1
	}
	if (armed && src_done && !ip_done && $0 ~ /"tcp:22", "tcp:2377"/) {
		sub(/"tcp:22",/, "\"tcp:1-2374\", \"tcp:22\",")
		ip_done = 1
	}
	print
}'

# A new blanket grant (the v5 M2 shape).
emit 11-new-blanket-grant '
/"grants": \[/ { g = 1 }
g && /^\t\],$/ {
	print "\t\t{ \"src\": [\"tag:server\"], \"dst\": [\"autogroup:member\"], \"ip\": [\"*\"] },"
	g = 0
}
{ print }'

# Positive control: a legitimate reorder of two single-line grants. With the
# lock regenerated this must PASS — there is no positional list to go red.
emit 12-reorder-relocked '
/"ip": \["tcp:9090"\]/ { a = $0; next }
/"ip": \["tcp:11434"\]/ { print; print a; done = 1; next }
{ print }
END { if (!done) exit 9 }'

# The honest limit: five explicit ports added and the lock regenerated. This
# PASSES by design (the lock is a tripwire, not an oracle). Kept to measure it.
emit 13-explicit-ports-relocked '
{
	if (!done && $0 ~ /"tcp:22", "tcp:2377"/) {
		sub(/"tcp:22",/, "\"tcp:22\", \"tcp:6379\", \"tcp:6443\", \"tcp:10250\", \"tcp:2379\", \"tcp:2380\",")
		done = 1
	}
	print
}'

# 20. the whole `tests` array deleted, then re-locked. Only the engine's
# tests counter refuses this one: the shape rules have nothing to check in an
# array that is gone.
emit 20-tests-array-deleted '
/^	"tests": \[/ { skip = 1 }
!skip { print }
skip && /^	\],$/ { skip = 0 }'

# 21. one space before "tests":, so an indentation slicer prints nothing, and
# one test deleted (the member deny pin), so the counter moves.
emit 21-space-sliced-empty '
/^	"tests": \[/ { sub(/^	"tests"/, " \"tests\""); print; next }
/^		\{ "src": "ceduardorodrig@gmail.com", "deny":/ { next }
{ print }'
