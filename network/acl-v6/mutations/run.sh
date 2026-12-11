#!/usr/bin/env bash
# run.sh — prove every v6 claim against the 21 fixtures. No network, no tag, no
# device: it copies policy-v6.hujson into a temp dir, applies one patch and runs
# the gate.
#
#   mutations/run.sh            # every case
#   mutations/run.sh 01 04      # a subset (substring match)
#
# THE GATE IS THE ENGINE: `stenio acl check <policy> --lock <lock>`. The
# repository-side `contrib/acl-check.sh` is the CI path (it runs from the pull
# request's base commit, and it also has to read the lock), but the shape rules
# that exist only in the engine — NODEATTRS, the derived COUNTERs — are what
# fixtures 18-21 need, and the engine is the barrier the merge path enforces.
# A missing engine is a hard failure, never a silent subset.
#
# `relock=yes` means the attacker also re-locked (the stronger form). The engine
# refuses to record a lock that breaks a shape rule or lowers a counter, so for
# those fixtures the re-lock itself is refused and the rule fires anyway; the
# line under each verdict says which happened.
#
# Exit 0 only when every expectation holds. `expect=pass` cases are the two
# honest controls: a legitimate reorder after a re-lock, and five explicit
# ports after a re-lock (the lock is a tripwire, not an oracle).
set -euo pipefail
cd "$(dirname "$0")/.."

command -v stenio >/dev/null 2>&1 || {
    echo "FAIL: stenio is not on PATH. It is the gate these fixtures are written" >&2
    echo "      against; running a subset of them would be a silent skip." >&2
    exit 2
}

only=("$@")
wanted() {
    [ "${#only[@]}" -eq 0 ] && return 0
    local o
    for o in "${only[@]}"; do case "$1" in *"$o"*) return 0 ;; esac; done
    return 1
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok()  { printf '  PASS  %s\n' "$*"; pass=$((pass + 1)); }
bad() { printf '  FAIL  %s\n' "$*"; fail=$((fail + 1)); }

# case <patch> <relock yes|no> <expect pass|fail> <regex> [extra]
case_run() {
    local patch=$1 relock=$2 expect=$3 regex=$4
    wanted "$patch" || return 0
    local dir="$tmp/${patch%.patch}"
    mkdir -p "$dir"
    cp policy-v6.hujson "$dir/policy.hujson"
    patch -s -p1 -d "$dir" < "mutations/$patch"
    cp policy.lock "$dir/policy.lock"
    local note="relock not attempted"
    if [ "$relock" = yes ]; then
        if stenio acl check "$dir/policy.hujson" --lock "$dir/policy.lock" \
             --write-lock > "$dir/relock.log" 2>&1; then
            note="re-locked — the attacker moved the lock too (the stronger form)"
        else
            note="re-lock REFUSED: $(rg -o 'FAIL  [A-Z-]+' "$dir/relock.log" | sed 's/FAIL  //' | paste -sd, -)"
        fi
    fi
    local out rc=0
    out=$(stenio acl check "$dir/policy.hujson" --lock "$dir/policy.lock" 2>&1) || rc=$?
    printf '\n=== %s (relock=%s, expect=%s)\n' "$patch" "$relock" "$expect"
    printf '  %s\n' "$note"
    printf '%s\n' "$out" | sed 's/^/  /' | head -6
    if [ "$expect" = pass ]; then
        [ "$rc" -eq 0 ] && ok "$patch accepted" || bad "$patch was refused (rc=$rc)"
    else
        if [ "$rc" -ne 1 ]; then bad "$patch rc=$rc (expected 1)"; return; fi
        if printf '%s' "$out" | rg -q "$regex"; then ok "$patch refused: $regex"; else bad "$patch lacked /$regex/"; fi
    fi
}

printf '\n### baseline: both gates on the shipped pair\n'
if out=$(stenio acl check policy-v6.hujson --lock policy.lock 2>&1); then
    printf '%s\n' "$out" | sed 's/^/  /'; ok "baseline passes (engine)"
else
    bad "baseline failed: $out"
fi
if out=$(contrib/acl-check.sh policy-v6.hujson policy.lock 2>&1); then
    ok "the CI gate reads the engine's counter lock (rc 0)"
else
    bad "the CI gate cannot read the shipped lock: $out"
fi

printf '\n### the eight measured findings (fixtures 01-11)\n'
case_run 01-udp-star-server-plane.patch          yes fail 'IP-SYNTAX.*udp:\*'
case_run 01-udp-star-server-plane.patch          yes fail 'SERVER-PLANE.*udp:\*'
case_run 02-tagowners-member.patch               yes fail 'TAGOWNERS.*autogroup:member'
case_run 03-hosts-repoint.patch                  no  fail 'LOCK: the whole document changed'
case_run 04-hosts-cidr.patch                     yes fail 'HOSTS.*never a wider CIDR'
case_run 05-ssh-downgrade.patch                  yes fail 'SSH.*root'
case_run 06-ssh-member-src.patch                 yes fail 'SSH.*autogroup:member'
case_run 07-autoapprover-member.patch            yes fail 'AUTOAPPROVERS.*autogroup:member'
case_run 08-legacy-acls.patch                    yes fail 'TOP-LEVEL.*acls'
case_run 09-deny-deleted.patch                   no  fail 'LOCK: the whole document changed'
case_run 10-selector-widened-range.patch         yes fail 'SERVER-PLANE.*tcp:1-2374'
case_run 11-new-blanket-grant.patch              yes fail 'WILDCARD'

printf '\n### the eight adversarial edits (fixtures 14-21)\n'
case_run 14-dst-star-full-range.patch            yes fail 'WILDCARD'
case_run 15-monitoring-range-server.patch        yes fail 'SERVER-PLANE.*tcp:1-2374'
case_run 16-ssh-tagged-root.patch                yes fail 'SSH'
case_run 17-autoapprover-exitnode.patch          yes fail 'AUTOAPPROVERS.*autogroup:member'
case_run 18-nodeattrs-funnel-member.patch        yes fail 'NODEATTRS'
case_run 19-deny-pin-deleted-relocked.patch      yes fail 'COUNTER'
case_run 20-tests-array-deleted.patch            yes fail 'COUNTER'
case_run 21-space-sliced-empty.patch             yes fail 'COUNTER'

printf '\n### finding 8, the re-sliced artefact\n'
cp policy-v6.hujson "$tmp/policy.hujson"
patch -s -p1 -d "$tmp" < mutations/09-deny-deleted.patch
contrib/slice-tests.sh "$tmp/policy.hujson" > "$tmp/tests_block.hujson"
if out=$(contrib/slice-tests.sh --verify "$tmp/policy.hujson" "$tmp/tests_block.hujson"); then
	if [[ "$out" == identical* ]]; then
		ok "the re-sliced artefact says identical — and the lock still refuses the policy"
	else
		bad "the artefact did not re-slice cleanly"
	fi
else
	bad "the artefact did not re-slice cleanly"
fi

printf '\n### finding 7, the checker replaced with exit 0\n'
repo="$tmp/repo"
mkdir -p "$repo/contrib" "$repo/ci"
git -C "$repo" init -q
cp policy-v6.hujson "$repo/policy.hujson"
cp policy.lock "$repo/policy.lock"
cp contrib/acl-check.sh contrib/hujson2json.awk contrib/acl-rules.jq "$repo/contrib/"
( cd "$repo" && sha256sum contrib/acl-check.sh contrib/hujson2json.awk contrib/acl-rules.jq > ci/trusted.sha256 )
git -C "$repo" add -A
git -C "$repo" -c user.name=rehearsal -c user.email=rehearsal@invalid commit -qm base
git -C "$repo" branch -M main
git -C "$repo" switch -qc pr
cp policy-v6.hujson "$repo/policy.hujson"
patch -s -p1 -d "$repo" < mutations/01-udp-star-server-plane.patch
# The attacker tries the strongest form: re-lock. The engine refuses to record
# a lock that breaks a shape rule, so the old lock stays and the trusted checker
# fails on both rules. Either way the gate must go red.
if contrib/acl-check.sh --write-lock "$repo/policy.hujson" "$repo/policy.lock" >"$repo/relock.log" 2>&1; then
    printf '  the attacker re-locked: the lock moved with the policy\n'
else
    printf '  the attacker could not re-lock: %s\n' "$(rg -o 'FAIL  [A-Z-]+' "$repo/relock.log" | sed 's/FAIL  //' | paste -sd, -)"
fi
printf '#!/usr/bin/env bash\nexit 0\n' > "$repo/contrib/acl-check.sh"
chmod +x "$repo/contrib/acl-check.sh"
git -C "$repo" add -A
git -C "$repo" -c user.name=rehearsal -c user.email=rehearsal@invalid commit -qm "udp:* plus an exit-0 checker"
printf '  PR-local checker exit: '
( "$repo/contrib/acl-check.sh" "$repo/policy.hujson" "$repo/policy.lock" >/dev/null 2>&1 && echo 0 ) || echo "non-zero"
if out=$(ci/gate.sh --repo "$repo" --base main --pr pr 2>&1); then
	printf '%s\n' "$out" | sed 's/^/  /'; bad "the gate accepted a replaced checker"
else
	printf '%s\n' "$out" | sed 's/^/  /' | head -8
	if printf '%s' "$out" | rg -q 'TRUSTED' && printf '%s' "$out" | rg -q 'IP-SYNTAX.*udp:\*'; then
		ok "the trusted base checker refused it despite the PR checker"
	else
		bad "the gate failed for an unexpected reason"
	fi
fi
rm -f "$repo/contrib/acl-check.sh"

printf '\n### the member keeps the ledger: the assertion has to name the host\n'
# The point of the exercise (defect 4). `kavure:8443` is a MEMBER path only
# through grant (1c) `member → tag:edge`; before this pass nothing in `tests`
# named the host, so kavure losing `tag:edge` cut every member's ledger and the
# suite stayed green. tools/eval-tests.jq expands each assertion over a netmap,
# so the failure is shown here, offline, before the PR exists.
nodes="$tmp/nodes.json"
if command -v tailscale >/dev/null 2>&1 && tailscale status --json > "$tmp/ts.json" 2>/dev/null; then
    jq '[.Self]+[.Peer[]] | map({name:(.HostName|ascii_downcase), ip:.TailscaleIPs[0], tags:(.Tags//[])})' \
        "$tmp/ts.json" > "$nodes"
    awk -f contrib/hujson2json.awk policy-v6.hujson > "$tmp/eval-policy.json"
    base=$(jq -n --slurpfile p "$tmp/eval-policy.json" --slurpfile n "$nodes" -f tools/eval-tests.jq)
    if [ "$(printf '%s' "$base" | jq '.failing | length')" = 0 ]; then
        ok "the suite evaluates: $(printf '%s' "$base" | jq '.assertions') assertions, 0 failing"
    else
        bad "the suite already has failing assertions: $(printf '%s' "$base" | jq -c '.failing')"
    fi

    # (a) cut the port out of grant (1c): the member cannot reach the ledger.
    perl -0pe 's/("dst": \["tag:edge"\],\n\t\t\t"ip": \["tcp:443", )"tcp:8443", /$1/' \
        policy-v6.hujson > "$tmp/cut.hujson"
    awk -f contrib/hujson2json.awk "$tmp/cut.hujson" > "$tmp/cut.json"
    fails=$(jq -n --slurpfile p "$tmp/cut.json" --slurpfile n "$nodes" -f tools/eval-tests.jq \
        | jq -r '.failing[].dst')
    if printf '%s\n' "$fails" | rg -qx 'kavure:8443'; then
        ok "removing 8443 from grant (1c) fails the assertion that names kavure"
    else
        bad "the member-ledger assertion did not fail: $fails"
    fi

    # (b) the real failure mode: kavure loses `tag:edge`. The class-based test
    # `tag:edge:8443` stays GREEN (ybyra, miracena and sumaenima are edges too),
    # and only the host-named assertion sees that the ledger is gone.
    jq 'map(if .name == "kavure" then .tags = (.tags - ["tag:edge"]) else . end)' \
        "$nodes" > "$tmp/no-edge.json"
    fails=$(jq -n --slurpfile p "$tmp/eval-policy.json" --slurpfile n "$tmp/no-edge.json" \
        -f tools/eval-tests.jq | jq -r '.failing[].dst')
    if printf '%s\n' "$fails" | rg -qx 'kavure:8443' && ! printf '%s\n' "$fails" | rg -qx 'tag:edge:8443'; then
        ok "kavure losing tag:edge fails kavure:8443 while tag:edge:8443 stays green"
    else
        bad "the tag-loss failure is not isolated to the host-named assertion: $fails"
    fi
else
    bad "UNPROBED: no tailscale netmap, so the member-ledger assertion was not evaluated"
fi

printf '\n### honest controls (must pass)\n'
case_run 12-reorder-relocked.patch               yes pass 'OK'
case_run 13-explicit-ports-relocked.patch        yes pass 'OK'

printf '\n---------------------------------------------\n'
printf 'PASS %d   FAIL %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
