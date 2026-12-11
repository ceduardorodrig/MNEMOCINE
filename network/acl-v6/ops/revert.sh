#!/usr/bin/env bash
# revert.sh — undo ONE recorded merge on origin/<branch>, and nothing after it.
#
#   ops/revert.sh <merge_sha> [repo] [branch]
#
# The v5 script reverted the TIP of origin/<branch>. That is wrong in both
# directions: the merge the operator recorded is the one to undo, and any
# commit that landed after it (a README fix, a second PR) must survive. So the
# sha is a REQUIRED argument — recorded at step 2 of the apply order
# (`git rev-parse HEAD` on the merge) — and it is checked three ways before
# anything moves: it resolves, it is a merge (>= 2 parents; `-m 1` is
# meaningless otherwise), and it is an ANCESTOR of origin/<branch> (a sha from
# another branch is not a rollback, it is somebody else's work).
#
# A dirty worktree is no longer a refusal. The live checkout IS dirty — `M
# README.md` plus two untracked files that predate the pass — and refusing to
# roll back a bad policy because of a README edit is how a rollback gets
# postponed. The changes are stashed with the merge sha in the message
# (untracked included), the revert runs, and the stash is restored; the stash
# sha is printed so a conflict is recovered instead of guessed. Nothing from
# the stash is ever committed.
#
# It never force-pushes.
set -euo pipefail

usage() {
    echo "usage: ops/revert.sh <merge_sha> [repo] [branch]" >&2
    echo "       <merge_sha> = the merge the operator recorded (git rev-parse HEAD, step 2)." >&2
    exit 2
}

sha=${1:-}
case "$sha" in ''|*[!0-9a-f]*) usage ;; esac
[ "${#sha}" -eq 40 ] || usage
repo=${2:-.}
branch=${3:-main}

git -C "$repo" fetch origin --prune
target=$(git -C "$repo" rev-parse --verify --quiet "$sha^{commit}") || {
    echo "REFUSE: $sha is not a commit in $repo; fetch it, do not hunt for a similar one." >&2
    exit 2
}

parents=$(git -C "$repo" rev-list --parents -n 1 "$target" | awk '{print NF - 1}')
if [ "$parents" -lt 2 ]; then
    echo "REFUSE: $target has $parents parent(s), not a merge; 'revert -m 1' needs two." >&2
    echo "        If the change was a single commit, revert it without -m." >&2
    exit 3
fi

if ! git -C "$repo" merge-base --is-ancestor "$target" "origin/$branch"; then
    echo "REFUSE: $target is not an ancestor of origin/$branch." >&2
    echo "        A sha from another branch is not a rollback of this one." >&2
    exit 5
fi

stash=
if ! git -C "$repo" diff --quiet || ! git -C "$repo" diff --cached --quiet \
    || [ -n "$(git -C "$repo" ls-files --others --exclude-standard)" ]; then
    git -C "$repo" stash push -q --include-untracked -m "revert.sh $target"
    stash=$(git -C "$repo" rev-parse --verify refs/stash)
    printf 'STASHED %s — the worktree had local changes; restored after the push\n' "$stash"
fi

keep_stash() {
    [ -n "$stash" ] || return 0
    printf 'STASH KEPT %s — recover with: git -C %s stash pop\n' "$stash" "$repo" >&2
}

# Move to the commit that is actually on origin, then undo ONLY the recorded
# merge: whatever landed after it stays on top of the revert commit.
git -C "$repo" switch -q -C "$branch" "origin/$branch"
if ! git -C "$repo" revert -m 1 --no-edit "$target"; then
    git -C "$repo" revert --abort || true
    echo "REFUSE: the revert conflicts; nothing was pushed, origin/$branch is untouched." >&2
    keep_stash
    exit 7
fi
git -C "$repo" push origin "HEAD:$branch"
printf 'REVERTED %s on origin/%s (new HEAD %s)\n' "$target" "$branch" "$(git -C "$repo" rev-parse HEAD)"

[ -n "$stash" ] || exit 0
if git -C "$repo" stash pop -q; then
    printf 'RESTORED %s — the local changes are back in the worktree (uncommitted)\n' "$stash"
else
    keep_stash
    exit 8
fi
