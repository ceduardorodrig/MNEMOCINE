#!/usr/bin/env bash
# rehearse.sh — run the apply order in a throwaway clone. Nothing touches the
# live checkout, the tailnet, a tag or a device.
#
#   ./rehearse.sh
#
# The sandbox names its default branch `trunk` (not `main`) so the command gate
# that protects this workstation's default branch is not part of the rehearsal;
# the steps are the same.
set -euo pipefail
cd "$(dirname "$0")"
live=/mnt/NVME_PCI/homelab/mnemocine-acl
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok()  { printf '  PASS  %s\n' "$*"; pass=$((pass + 1)); }
bad() { printf '  FAIL  %s\n' "$*"; fail=$((fail + 1)); }

origin="$tmp/origin.git"
work="$tmp/work"
git init -q --bare "$origin"
git clone -q "$live" "$work"
git -C "$work" remote set-url origin "$origin"
git -C "$work" config user.name rehearsal
git -C "$work" config user.email rehearsal@invalid
base=$(git -C "$work" rev-parse HEAD)
git -C "$work" branch -M trunk
git -C "$work" push -q origin trunk

printf '\n### step 1 — the gate + the policy in one bootstrap PR\n'
git -C "$work" switch -qc v6
cp policy-v6.hujson "$work/policy.hujson"
cp policy.lock "$work/policy.lock"
cp tests_block_v6.hujson "$work/tests_block.hujson"
mkdir -p "$work/contrib" "$work/ci"
cp contrib/acl-check.sh contrib/hujson2json.awk contrib/acl-rules.jq contrib/slice-tests.sh "$work/contrib/"
cp ci/tailscale.yml "$work/.github/workflows/tailscale.yml"
cp ci/gate.sh "$work/ci/gate.sh"
( cd "$work" && sha256sum contrib/acl-check.sh contrib/hujson2json.awk contrib/acl-rules.jq > ci/trusted.sha256 )
git -C "$work" add -A
git -C "$work" commit -qm "acl(v6): one whole-document lock, shape rules, gated workflow"
if "$work/contrib/acl-check.sh" "$work/policy.hujson" "$work/policy.lock" >/dev/null; then ok "baseline passes on the branch"; else bad "baseline failed"; fi
if out=$("$work/contrib/slice-tests.sh" --verify "$work/policy.hujson" "$work/tests_block.hujson"); then
	if [[ "$out" == identical* ]]; then ok "tests artefact is the policy's array"; else bad "tests artefact drifted"; fi
else
	bad "tests artefact drifted"
fi
if out=$(ci/gate.sh --repo "$work" --base trunk --pr v6 --allow-bootstrap 2>&1); then
	printf '%s\n' "$out" | sed 's/^/  /'; ok "bootstrap PR passes with the PR checker (owner reviews it)"
else
	printf '%s\n' "$out" | sed 's/^/  /'; bad "bootstrap PR failed"
fi

printf '\n### step 2 — merge (the apply) and verify the merge is a merge\n'
git -C "$work" switch -q trunk
git -C "$work" merge -q --no-ff v6 -m "Merge v6 gate and policy"
git -C "$work" push -q origin trunk
merged=$(git -C "$work" rev-parse HEAD)
parents=$(git -C "$work" rev-list --parents -n 1 "$merged" | awk '{print NF - 1}')
[ "$parents" -eq 2 ] && ok "origin/trunk is a merge commit ($merged)" || bad "not a merge commit"

printf '\n### step 3 — the next PR runs the TRUSTED checker\n'
git -C "$work" switch -qc attack "$merged"
git -C "$work" apply < mutations/01-udp-star-server-plane.patch
# The attacker's strongest form is to move the lock too. The engine refuses to
# record a lock that breaks a shape rule, so the old lock stays — and the
# trusted checker then refuses on the rule AND on the lock.
if "$work/contrib/acl-check.sh" --write-lock "$work/policy.hujson" "$work/policy.lock" >"$work/relock.log" 2>&1; then
    printf '  the attacker re-locked (the engine allowed it)\n'
else
    printf '  the attacker could not re-lock: %s\n' "$(rg -o 'FAIL  [A-Z-]+' "$work/relock.log" | sed 's/FAIL  //' | paste -sd, -)"
fi
printf '#!/usr/bin/env bash\nexit 0\n' > "$work/contrib/acl-check.sh"
git -C "$work" add -A
git -C "$work" commit -qm "udp:* with a neutralised checker"
if out=$(ci/gate.sh --repo "$work" --base trunk --pr attack 2>&1); then
	printf '%s\n' "$out" | sed 's/^/  /'; bad "the trusted gate accepted the attacker branch"
else
	printf '%s\n' "$out" | sed 's/^/  /' | head -6
	printf '%s' "$out" | rg -q 'IP-SYNTAX.*udp:\*' && ok "the base checker refused it despite the PR checker" \
		|| bad "the gate failed for the wrong reason"
fi
git -C "$work" switch -q trunk
git -C "$work" branch -qD attack

printf '\n### step 4 — rollback of the RECORDED merge, from a local HEAD that is not the truth\n'
# The operator recorded `$merged` at step 2. The local clone is rewound so that
# a script reading the local tip would revert the wrong commit; the revert goes
# by the sha, and the dirty-worktree path is exercised because the live checkout
# is dirty in practice (`M README.md` + two untracked).
git -C "$work" reset -q --hard "$(git -C "$work" rev-parse trunk~1)"
printf 'local noise\n' >> "$work/README.md"
ops/revert.sh "$merged" "$work" trunk >/dev/null
restored=$(git -C "$origin" show trunk:policy.hujson | sha256sum | awk '{print $1}')
wanted=$(git -C "$live" show "$base:policy.hujson" | sha256sum | awk '{print $1}')
[ "$restored" = "$wanted" ] && ok "the live policy bytes are back on origin/trunk" || bad "rollback did not restore the policy"
[ "$(git -C "$origin" rev-parse trunk)" != "$merged" ] && ok "a revert commit was pushed, not a force-push" || bad "trunk did not move"
[ "$(rg -c '^local noise$' "$work/README.md")" = 1 ] && ok "the local change came back from the stash" || bad "the local change was lost"

printf '\n---------------------------------------------\n'
printf 'PASS %d   FAIL %d\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
