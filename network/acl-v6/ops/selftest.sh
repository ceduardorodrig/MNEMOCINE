#!/usr/bin/env bash
# selftest.sh — run the operational scripts against mock-xh and a throwaway
# git repository. No network, no tailnet, no tag.
#
#   ops/selftest.sh
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok()  { printf '  PASS  %s\n' "$*"; pass=$((pass + 1)); }
bad() { printf '  FAIL  %s\n' "$*"; fail=$((fail + 1)); }
run_rc() { local rc=0; "$@" >/dev/null 2>&1 || rc=$?; printf '%s' "$rc"; }

mkdir -p "$tmp/bin" "$tmp/state"
cp ops/tests/mock-xh.sh "$tmp/bin/xh"
chmod +x "$tmp/bin/xh"
export PATH="$tmp/bin:$PATH"
export MOCK_STATE="$tmp/state"
export TS_API_KEY="dummy"
export TS_API_URL="http://mock.local/api/v2/tailnet/test/acl"
cp policy-v6.hujson "$tmp/state/acl"
printf 'e0\n' > "$tmp/state/etag"

printf '\n### capture\n'
d="$tmp/cap1"
r=$(run_rc ops/acl-api.sh capture "$d")
[ "$r" = 0 ] && ok "capture returns 0" || bad "capture rc=$r"
[ -f "$d/acl-before-$(date +%F).hujson" ] && [ -f "$d/acl-before-$(date +%F).hujson.sha256" ] \
	&& ok "body + sha256 sidecar written" || bad "capture files missing"
before=$(sha256sum "$d"/acl-before-*.hujson | awk '{print $1}')
r=$(run_rc ops/acl-api.sh capture "$d")
[ "$r" = 3 ] && ok "a second capture refuses (exit 3)" || bad "second capture rc=$r"
after=$(sha256sum "$d"/acl-before-*.hujson | awk '{print $1}')
[ "$before" = "$after" ] && ok "the first capture is untouched" || bad "the capture was overwritten"

d2="$tmp/cap401"
r=$(MOCK_MODE=unauthorized run_rc ops/acl-api.sh capture "$d2")
[ "$r" != 0 ] && ok "a 401 stops the capture (rc=$r)" || bad "a 401 was accepted"
[ ! -d "$d2" ] || [ -z "$(find "$d2" -maxdepth 1 -name 'acl-before-*' 2>/dev/null)" ] && ok "no rollback artefact from a 401" \
	|| bad "a 401 left a final artefact"

d3="$tmp/cap200error"
r=$(MOCK_MODE=error-body run_rc ops/acl-api.sh capture "$d3")
[ "$r" = 4 ] && ok "a 200 error body is refused by shape (exit 4)" || bad "200 error body rc=$r"
[ ! -d "$d3" ] || [ -z "$(find "$d3" -maxdepth 1 -name 'acl-before-*' 2>/dev/null)" ] && ok "no artefact from a 200 error body" \
	|| bad "a 200 error body left a final artefact"

printf '\n### ETag\n'
hdr="$tmp/hdr"
set +e
MOCK_MODE=require-auth xh -q --check-status GET "$TS_API_URL" -h -o "$hdr" >/dev/null 2>&1
old_rc=$?
set -e
[ "$old_rc" -ne 0 ] && ok "the old unauthenticated GET is 401 (rc=$old_rc)" || bad "the mock did not require auth"
etag=$(ops/acl-api.sh etag)
[ "$etag" = '"e0"' ] && ok "the authenticated GET returns $etag" || bad "etag was '$etag'"

printf '\n### restore\n'
# move the API to a different policy, then restore the recorded file
cp policy-v6.hujson "$tmp/recorded.hujson"
sha256sum "$tmp/recorded.hujson" > "$tmp/recorded.hujson.sha256"
awk '!/"tcp:3003"/' policy-v6.hujson > "$tmp/state/acl"
printf 'e9\n' > "$tmp/state/etag"
r=$(run_rc ops/acl-api.sh restore "$tmp/recorded.hujson")
[ "$r" = 0 ] && ok "restore verifies the document it POSTed" || bad "restore rc=$r"
[ "$(sha256sum "$tmp/state/acl" | awk '{print $1}')" = "$(sha256sum "$tmp/recorded.hujson" | awk '{print $1}')" ] \
	&& ok "the API now holds the recorded bytes" || bad "the API does not hold the recorded bytes"

cp "$tmp/state/acl" "$tmp/before-lie"
awk '!/"tcp:3003"/' policy-v6.hujson > "$tmp/state/acl"
printf 'e10\n' > "$tmp/state/etag"
r=$(MOCK_MODE=lie run_rc ops/acl-api.sh restore "$tmp/recorded.hujson")
[ "$r" = 6 ] && ok "a 200 that changed nothing is refused (exit 6)" || bad "lie rc=$r"

printf '\n### verify distinguishes applied from a count\n'
cp policy-v6.hujson "$tmp/state/acl"
r=$(run_rc ops/acl-api.sh verify policy.lock)
[ "$r" = 0 ] && ok "APPLIED when the canonical document matches" || bad "verify rc=$r"
{ printf '// harmless comment\n'; cat policy-v6.hujson; } > "$tmp/state/acl"
r=$(run_rc ops/acl-api.sh verify policy.lock)
[ "$r" = 0 ] && ok "a comment-only change is still APPLIED" || bad "comment rc=$r"
awk '!/"tcp:3003"/' policy-v6.hujson > "$tmp/state/acl"
r=$(run_rc ops/acl-api.sh verify policy.lock)
[ "$r" = 1 ] && ok "a removed port is NOT APPLIED" || bad "removed port rc=$r"
[ "$(jq '.grants|length' <(awk -f contrib/hujson2json.awk policy-v6.hujson))" = \
  "$(jq '.grants|length' <(awk -f contrib/hujson2json.awk "$tmp/state/acl"))" ] \
	&& ok "the grant count is unchanged — the count is not the proof" || bad "the count changed too"

printf '\n### probes, on the tool the host has and on the CONNECT result\n'
cp ops/tests/mock-ssh.sh "$tmp/bin/ssh"
chmod +x "$tmp/bin/ssh"
cat > "$tmp/probes.ok" <<'EOF'
homepage|http://kavure:3003/|http|200
ledger|100.124.146.77:8443|port|open
nfs|100.82.51.112:2049|port|closed
EOF
r=$(PROBES_FILE="$tmp/probes.ok" SSH_BIN="$tmp/bin/ssh" SKIP_DESK=1 run_rc ops/verify.sh probes)
[ "$r" = 0 ] && ok "a 200, a CONNECT open and a CONNECT closed pass" || bad "probe set rc=$r"
cat > "$tmp/probes.bad" <<'EOF'
homepage|http://kavure:3003/|http|201
EOF
r=$(PROBES_FILE="$tmp/probes.bad" SSH_BIN="$tmp/bin/ssh" SKIP_DESK=1 run_rc ops/verify.sh probes)
[ "$r" = 1 ] && ok "a wrong value fails (exit 1)" || bad "wrong-value probe rc=$r"
cat > "$tmp/probes.deny" <<'EOF'
nfs|100.82.51.112:2049|port|closed
EOF
r=$(PROBES_FILE="$tmp/probes.deny" SSH_BIN="$tmp/bin/ssh" SKIP_DESK=1 run_rc ops/verify.sh probes)
[ "$r" = 3 ] && ok "a denial with no positive control is UNPROBED (exit 3)" || bad "uncontrolled denial rc=$r"
r=$(MOCK_NO_WGET=1 PROBES_FILE="$tmp/probes.ok" SSH_BIN="$tmp/bin/ssh" SKIP_DESK=1 run_rc ops/verify.sh probes)
[ "$r" = 3 ] && ok "a host without wget is UNPROBED, never 000 (exit 3)" || bad "missing-tool rc=$r"
r=$(MOCK_NO_RESPONSE=1 PROBES_FILE="$tmp/probes.ok" SSH_BIN="$tmp/bin/ssh" SKIP_DESK=1 run_rc ops/verify.sh probes)
[ "$r" = 1 ] && ok "no HTTP status line is a FAIL (no-response), never 000" || bad "no-response rc=$r"
r=$(MOCK_NET=down PROBES_FILE="$tmp/probes.ok" SSH_BIN="$tmp/bin/ssh" SKIP_DESK=1 run_rc ops/verify.sh probes)
[ "$r" = 1 ] && ok "a dead path is caught by the open/200 control (exit 1)" || bad "network-down rc=$r"
r=$(NETMAP_HOSTS=mock SSH_BIN="$tmp/bin/ssh" run_rc ops/verify.sh netmap)
[ "$r" = 0 ] && ok "netmap prints a rule-content hash" || bad "netmap rc=$r"

printf '\n### revert takes the recorded merge, not the tip, and survives a dirty tree\n'
origin="$tmp/origin.git"
git init -q --bare "$origin"
git clone -q "$origin" "$tmp/work"
(
    cd "$tmp/work"
    git config user.name rehearsal; git config user.email rehearsal@invalid
    printf 'base\n' > policy.hujson; printf 'readme\n' > README.md
    git add .; git commit -qm base; git branch -M trunk; git push -q origin trunk
    git switch -qc feature
    printf 'feature\n' >> policy.hujson
    git commit -qam feature; git push -q origin feature
    git switch -q trunk
    git merge -q --no-ff feature -m 'merge feature'
    git push -q origin trunk
    printf 'second\n' > README.md
    git commit -qam 'a commit AFTER the merge'
    git push -q origin trunk
)
merged=$(git -C "$tmp/work" rev-parse 'trunk^')   # the merge, one below the tip
after=$(git -C "$tmp/work" rev-parse trunk)       # what landed after it
# the live checkout is dirty: one modified file and two untracked ones
printf 'local edit\n' > "$tmp/work/README.md"
printf 'u1\n' > "$tmp/work/untracked-one.txt"
printf 'u2\n' > "$tmp/work/untracked-two.txt"
r=$(run_rc ops/revert.sh "$merged" "$tmp/work" trunk)
[ "$r" = 0 ] && ok "revert returns 0 on a dirty worktree" || bad "revert rc=$r"
[ "$(git -C "$origin" show trunk:policy.hujson)" = base ] && ok "the recorded merge is undone (policy back to base)" || bad "the policy was not restored"
[ "$(git -C "$origin" show trunk:README.md)" = second ] && ok "the commit AFTER the merge is NOT reverted" || bad "the revert took a later commit"
[ "$(git -C "$origin" rev-list --parents -n 1 trunk | awk '{print NF - 1}')" -eq 1 ] \
    && ok "the revert commit has one parent (a normal commit)" || bad "wrong parent count"
[ "$(git -C "$origin" rev-parse 'trunk^')" = "$after" ] \
    && ok "the revert sits on top of the tip; no history was rewritten" || bad "history moved"
[ "$(bat --paging=never --style=plain "$tmp/work/README.md")" = 'local edit' ] \
    && ok "the dirty edit is back in the worktree (uncommitted)" || bad "the dirty edit was lost"
[ -f "$tmp/work/untracked-one.txt" ] && [ -f "$tmp/work/untracked-two.txt" ] \
    && ok "both untracked files are back" || bad "untracked files were lost"
[ -z "$(git -C "$tmp/work" stash list)" ] && ok "the stash was restored, not left behind" || bad "a stash was left behind"
[ -n "$(git -C "$tmp/work" status --short | rg 'README.md')" ] \
    && ok "nothing from the stash was committed" || bad "the local change was committed"

printf '\n### revert refuses what it cannot prove\n'
r=$(run_rc ops/revert.sh "$after" "$tmp/work" trunk)
[ "$r" = 3 ] && ok "a sha that is not a merge is refused (exit 3)" || bad "non-merge rc=$r"
# park the dirty tree so the fixture branch can be created (its assertions are
# above; this is only the test's own noise, not the scenario)
git -C "$tmp/work" stash push -q --include-untracked -m 'selftest: park' 
git -C "$tmp/work" switch -qc other "$merged^1"
git -C "$tmp/work" merge -q --no-ff origin/feature -m 'merge on another branch'
other=$(git -C "$tmp/work" rev-parse HEAD)
r=$(run_rc ops/revert.sh "$other" "$tmp/work" trunk)
[ "$r" = 5 ] && ok "a merge that is not an ancestor of origin/trunk is refused (exit 5)" || bad "foreign merge rc=$r"
git -C "$tmp/work" switch -q trunk && git -C "$tmp/work" stash pop -q
r=$(run_rc ops/revert.sh)
[ "$r" = 2 ] && ok "no merge sha is a usage error (exit 2)" || bad "missing sha rc=$r"

printf '\n---------------------------------------------\n'
printf 'PASS %d   FAIL %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
