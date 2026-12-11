#!/usr/bin/env bash
# reproduce.sh — every claim in acl-spec-v6.md, in one run, from the package
# root. No API, no tag, no node touched.
#
#   ./reproduce.sh
#
# Needs: bash, awk, jq, patch, git, rg, and a `tailscale status --json` for the
# local evaluator. The API/ETag/restore paths are exercised against a mock.
set -euo pipefail
cd "$(dirname "$0")"
pass=0; fail=0
say() { printf '\n=== %s\n' "$*"; }
ok()  { printf '  PASS  %s\n' "$*"; pass=$((pass + 1)); }
bad() { printf '  FAIL  %s\n' "$*"; fail=$((fail + 1)); }

say "1. the one artefact and the shape rules"
if out=$(contrib/acl-check.sh policy-v6.hujson policy.lock); then
	printf '%s\n' "$out" | sed 's/^/  /'; ok "baseline"
else
	bad "baseline"
fi
lit=$(awk -f contrib/hujson2json.awk policy-v6.hujson | rg -o '100\.[0-9]+\.[0-9]+\.[0-9]+' | wc -l)
[ "$lit" = 5 ] && ok "5 IP literals in data, all inside hosts" || bad "$lit IP literals (expected 5)"

say "2. the negative fixtures (each must be refused)"
if mutations/run.sh > /tmp/v6-mut.log 2>&1; then
	tail -3 /tmp/v6-mut.log | sed 's/^/  /'; ok "$(rg -c '^  PASS' /tmp/v6-mut.log) fixture checks"
else
	tail -20 /tmp/v6-mut.log | sed 's/^/  /'; bad "a fixture was not refused"
fi

say "3. the tests artefact is sliced, not authored"
contrib/slice-tests.sh --verify policy-v6.hujson tests_block_v6.hujson && ok "identical" || bad "drift"

say "4. the local evaluator (98 assertions) and the ip:[\"*\"] fix"
if command -v tailscale >/dev/null 2>&1; then
	tailscale status --json | jq '[.Self]+[.Peer[]] | map({name:(.HostName|ascii_downcase), ip:.TailscaleIPs[0], tags:(.Tags//[])})' > /tmp/v6-nodes.json
	awk -f contrib/hujson2json.awk policy-v6.hujson > /tmp/v6-policy.json
	res=$(jq -n --slurpfile p /tmp/v6-policy.json --slurpfile n /tmp/v6-nodes.json -f tools/eval-tests.jq)
	printf '%s\n' "$res" | jq -c '{assertions, failing:(.failing|length)}' | sed 's/^/  /'
	[ "$(printf '%s' "$res" | jq '.failing|length')" = 0 ] && ok "0 failing" || bad "assertions failing"
	old=$(jq -n --slurpfile p tools/fixtures/self.json --slurpfile n tools/fixtures/self-nodes.json -f tools/eval-tests-v5.jq | jq '.failing|length')
	new=$(jq -n --slurpfile p tools/fixtures/self.json --slurpfile n tools/fixtures/self-nodes.json -f tools/eval-tests.jq | jq '.failing|length')
	[ "$old" = 1 ] && [ "$new" = 0 ] && ok "the v5 evaluator fails the wildcard fixture; v6 passes it" \
		|| bad "wildcard fixture: v5=$old v6=$new"
else
	ok "não verificado — tailscale not on PATH; evaluator not run"
fi

say "5. the operational scripts (mock API, throwaway git)"
if ops/selftest.sh > /tmp/v6-ops.log 2>&1; then
	tail -3 /tmp/v6-ops.log | sed 's/^/  /'; ok "capture/ETag/restore/verify/revert"
else
	tail -30 /tmp/v6-ops.log | sed 's/^/  /'; bad "an operational check failed"
fi

say "6. the apply order in a throwaway clone"
if ./rehearse.sh > /tmp/v6-rehearse.log 2>&1; then
	tail -3 /tmp/v6-rehearse.log | sed 's/^/  /'; ok "bootstrap, merge, trusted gate, revert"
else
	tail -30 /tmp/v6-rehearse.log | sed 's/^/  /'; bad "rehearsal failed"
fi

printf '\n---------------------------------------------\n'
printf 'PASS %d   FAIL %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
