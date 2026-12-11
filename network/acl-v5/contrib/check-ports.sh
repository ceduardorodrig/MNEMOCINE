#!/usr/bin/env bash
# check-ports.sh — the committed port list vs the policy. Runs in the merge path.
#
#   contrib/check-ports.sh [policy.hujson] [acl-ports.expected.hujson]
#
# Exit 0: every grant carries exactly the ports the committed list allows.
# Exit 1: a port was ADDED, a port was REMOVED, a grant was added/removed, or a
#         range appeared on the server plane. Prints every offending entry.
# Exit 2: the policy did not parse (a broken HuJSON must never reach an apply).
#
# No Python (the vault gate rejects .py, ARCH-NO-PYTHON). Two pieces: an awk
# HuJSON→JSON pre-pass (string-aware, drops `//` comments and trailing commas)
# and jq for the set arithmetic.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
policy=${1:-policy.hujson}
expected=${2:-acl-ports.expected.hujson}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT SIGINT SIGTERM

to_json() { awk -f "$here/hujson2json.awk" "$1"; }

if ! to_json "$policy" > "$tmp/p.json" 2>"$tmp/awk.err"; then
	echo "FAIL: could not read $policy"; cat "$tmp/awk.err"; exit 2
fi
if ! jq -e . "$tmp/p.json" > /dev/null 2>"$tmp/jq.err"; then
	echo "FAIL: $policy is not valid HuJSON/JSON after comment stripping:"
	cat "$tmp/jq.err"; exit 2
fi
if ! to_json "$expected" > "$tmp/e.json" || ! jq -e . "$tmp/e.json" > /dev/null; then
	echo "FAIL: $expected is not valid HuJSON/JSON"; exit 2
fi

NORM='{src:(.src|sort), dst:(.dst|sort), ip:((.ip // [])|sort)}'
jq "[ .grants[] | $NORM ]" "$tmp/p.json" > "$tmp/pn.json"
jq "[ .[] | $NORM ]" "$tmp/e.json" > "$tmp/en.json"

status=0
if ! diff -u "$tmp/en.json" "$tmp/pn.json" > "$tmp/ports.diff"; then
	status=1
	echo "PORT LIST MISMATCH — $policy does not match $expected"
	echo
	jq -nr --slurpfile a "$tmp/en.json" --slurpfile b "$tmp/pn.json" '
	  [ range(0; ([($a[0]|length), ($b[0]|length)] | max)) as $i
	    | { grant: ($i + 1),
	        src: (($b[0][$i] // $a[0][$i] // {}).src // []),
	        dst: (($b[0][$i] // $a[0][$i] // {}).dst // []),
	        new:     ($i >= ($a[0]|length)),
	        sel:     (($a[0][$i] // {}) as $e | ($b[0][$i] // {}) as $p
	                  | (($e.src // []) != ($p.src // [])) or (($e.dst // []) != ($p.dst // []))),
	        added:   (if $i >= ($a[0]|length) then ($b[0][$i].ip // [])
	                  else (($b[0][$i].ip // []) - ($a[0][$i].ip // [])) end),
	        removed: (if $i >= ($a[0]|length) then []
	                  else (($a[0][$i].ip // []) - ($b[0][$i].ip // [])) end) }
	    | select((.added|length) > 0 or (.removed|length) > 0 or .new or .sel) ]
	  | .[]
	  | "  grant #\(.grant)\(if .new then "  [NEW GRANT]" else "" end)  src=\(.src|join(",")) dst=\(.dst|join(","))"
	    + (if (.added|length)   > 0 then "\n    ADDED   "   + (.added|join(" "))   else "" end)
	    + (if (.removed|length) > 0 then "\n    REMOVED " + (.removed|join(" ")) else "" end)
	    + (if .sel then "\n    SELECTORS CHANGED (src/dst are part of the committed list)" else "" end)
	'
	if ! jq -e 'length == $e' --argjson e "$(jq 'length' "$tmp/en.json")" "$tmp/pn.json" > /dev/null; then
		echo "  GRANT COUNT: expected $(jq 'length' "$tmp/en.json"), policy has $(jq 'length' "$tmp/pn.json")"
		echo "  (a new grant is a new blast radius: it needs its own entry above)"
	fi
	echo
	echo "An ADDED port is not a mistake to silence: add the listener to"
	echo "mnemocine/network/ports.md, then edit BOTH files in one commit."
fi

# Structural rule, independent of the list: the server plane has no ranges.
# A regenerated expected file cannot make `tcp:1-2374` legitimate.
# The selector test is membership, not equality: a grant that merely CONTAINS
# tag:server on both sides is still the server plane, and widening the selector
# (adding tag:monitoring to the same grant) must not step out of this rule.
# Measured 2026-12-05: with `== ["tag:server"]` the widened-selector mutation
# returned `OK 31 grants, 127 port entries` while re-opening tcp:1-2374.
ranges=$(jq -c '[ .grants[]
                  | select((.src|index("tag:server")) and (.dst|index("tag:server")))
                  | (.ip // [])[]
                  | select(test("^(tcp|udp):[0-9]+-[0-9]+$")) ]' "$tmp/p.json")
if [ "$(echo "$ranges" | jq 'length')" -ne 0 ]; then
	status=1
	echo "SERVER-PLANE RANGE: $(echo "$ranges" | jq -r 'join(" ")')"
	echo "  grant (5) is a closed list; a range re-opens every port in it."
fi

if [ "$status" -eq 0 ]; then
	echo "OK  $(jq 'length' "$tmp/pn.json") grants, $(jq '[.[] | (.ip|length)] | add' "$tmp/pn.json") port entries — matches the committed list"
fi
exit "$status"
