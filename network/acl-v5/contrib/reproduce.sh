#!/usr/bin/env bash
# reproduce.sh — every claim in acl-spec-v5.md, in one run, from the package
# root. No API, no tag, no node touched. Needs: jq, awk, diff, rg, and a
# `tailscale status --json` from a device on the tailnet.
#
#   ./contrib/reproduce.sh
set -euo pipefail
cd "$(dirname "$0")/.."

pass=0; fail=0
say()  { printf '\n=== %s\n' "$*"; }
ok()   { printf '  PASS  %s\n' "$*"; pass=$((pass+1)); }
bad()  { printf '  FAIL  %s\n' "$*"; fail=$((fail+1)); }

say "1. the policy parses and holds the expected shape"
awk -f contrib/hujson2json.awk policy-v5.hujson > /tmp/v5-p.json \
  && jq -e . /tmp/v5-p.json > /dev/null && ok "strict JSON after comment stripping" || bad "parse"
jq -r '"  grants=\(.grants|length) tests=\(.tests|length) hosts=\(.hosts|length) tags=\(.tagOwners|length)"' /tmp/v5-p.json
[ "$(jq '.tagOwners|keys|length' /tmp/v5-p.json)" = 6 ] && ok "tagOwners still has exactly the 6 live tags" || bad "tagOwners changed"

say "2. IP literals in data (must be 5, all inside hosts)"
n=$(rg -o '100\.[0-9]+\.[0-9]+\.[0-9]+' /tmp/v5-p.json | wc -l)
[ "$n" = 5 ] && ok "$n" || bad "$n (expected 5)"

say "3. the committed port list matches the policy"
./contrib/check-ports.sh policy-v5.hujson acl-ports.expected.hujson && ok "baseline" || bad "baseline"

say "4. the check refuses an ADDED port (M1), a NEW GRANT (M2), a lost selector (M3) and a range (M4)"
for f in M1-five-ports.hujson M2-new-grant.json M3-dns-untagged.json M4-range-return.hujson; do
	if ./contrib/check-ports.sh "mutations/$f" acl-ports.expected.hujson > /tmp/mut.out 2>&1; then
		bad "$f was ACCEPTED"
	else
		ok "$f refused: $(rg -m1 'ADDED|SELECTORS|NEW GRANT|RANGE' /tmp/mut.out | tr -s ' ')"
	fi
done

say "5. the tests artifact is the policy's own array"
./contrib/slice-tests.sh --verify policy-v5.hujson tests_block_v5.hujson && ok "identical" || bad "drift"

say "6. every test assertion resolves against the live netmap"
tailscale status --json | jq '[.Self]+[.Peer[]] | map({name:(.HostName|ascii_downcase), ip:.TailscaleIPs[0], tags:(.Tags//[])})' > /tmp/v5-n.json
r=$(jq -n --slurpfile p /tmp/v5-p.json --slurpfile n /tmp/v5-n.json -f tools/eval-tests.jq)
echo "$r" | jq -c '{assertions, failing:(.failing|length)}'
[ "$(echo "$r" | jq '.failing|length')" = 0 ] && ok "0 failing" || bad "false assertions"

say "7. and it still passes with five ports added (why the port list exists)"
awk -f contrib/hujson2json.awk mutations/M1-five-ports.hujson > /tmp/v5-m1.json
[ "$(jq -n --slurpfile p /tmp/v5-m1.json --slurpfile n /tmp/v5-n.json -f tools/eval-tests.jq | jq '.failing|length')" = 0 ] \
  && ok "M1 leaves 0 failing tests — tests alone cannot catch it" || bad "M1 changed the tests"

say "8. the desk and a pure server, over the 45 reviewed endpoints"
jq -n --slurpfile p /tmp/v5-p.json --slurpfile n /tmp/v5-n.json --slurpfile e tools/endpoints-45.json -f tools/matrix.jq | rg -o 'ACCEPT [0-9]+/45|[0-9]+/23' | sed 's/^/  /'

printf '\n%s\n' "---------------------------------------------"
printf 'PASS %d   FAIL %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
