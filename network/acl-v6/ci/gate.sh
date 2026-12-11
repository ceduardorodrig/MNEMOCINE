#!/usr/bin/env bash
# gate.sh — run the ACL gate from a ref the pull request cannot change.
#
#   ci/gate.sh --repo <git-dir> --base <ref> --pr <ref> [--allow-bootstrap]
#
# This is the local twin of the workflow. It extracts acl-check.sh,
# hujson2json.awk and acl-rules.jq from <base>, verifies them against
# <base>:ci/trusted.sha256, then runs that checker on <pr>:policy.hujson and
# <pr>:policy.lock. Replacing contrib/ inside the pull request has no effect.
#
# --allow-bootstrap is for the single PR that installs the gate (the base has
# no contrib/ yet). It runs the PR's checker and prints BOOTSTRAP; the owner
# reviews that PR by hand. Every later PR runs the base checker.
set -euo pipefail

repo= base= pr= allow_bootstrap=0
while [ $# -gt 0 ]; do
	case "$1" in
		--repo) repo=${2:?}; shift 2 ;;
		--base) base=${2:?}; shift 2 ;;
		--pr)   pr=${2:?}; shift 2 ;;
		--allow-bootstrap) allow_bootstrap=1; shift ;;
		*) echo "usage: gate.sh --repo DIR --base REF --pr REF [--allow-bootstrap]" >&2; exit 2 ;;
	esac
done
: "${repo:?}" "${base:?}" "${pr:?}"

base_sha=$(git -C "$repo" rev-parse --verify "$base^{commit}")
pr_sha=$(git -C "$repo" rev-parse --verify "$pr^{commit}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT SIGINT SIGTERM
mkdir -p "$tmp/trusted/contrib" "$tmp/trusted/ci" "$tmp/pr"

extract() { git -C "$repo" show "$1:$2" > "$3" 2>/dev/null; }

bootstrap=0
if extract "$base_sha" contrib/acl-check.sh "$tmp/trusted/contrib/acl-check.sh" \
   && extract "$base_sha" contrib/hujson2json.awk "$tmp/trusted/contrib/hujson2json.awk" \
   && extract "$base_sha" contrib/acl-rules.jq "$tmp/trusted/contrib/acl-rules.jq"; then
	checker="$tmp/trusted/contrib/acl-check.sh"
	if extract "$base_sha" ci/trusted.sha256 "$tmp/trusted/ci/trusted.sha256"; then
		( cd "$tmp/trusted" && sha256sum -c ci/trusted.sha256 ) >/dev/null
		echo "TRUSTED base=$base_sha (hashes verified)"
	else
		echo "FAIL  TRUSTED: $base_sha has contrib/ but no ci/trusted.sha256" >&2
		exit 2
	fi
else
	if [ "$allow_bootstrap" -ne 1 ]; then
		echo "FAIL  TRUSTED: $base_sha has no contrib/ (bootstrap PR needs --allow-bootstrap)" >&2
		exit 2
	fi
	bootstrap=1
	extract "$pr_sha" contrib/acl-check.sh "$tmp/trusted/contrib/acl-check.sh"
	extract "$pr_sha" contrib/hujson2json.awk "$tmp/trusted/contrib/hujson2json.awk"
	extract "$pr_sha" contrib/acl-rules.jq "$tmp/trusted/contrib/acl-rules.jq"
	checker="$tmp/trusted/contrib/acl-check.sh"
	echo "BOOTSTRAP pr=$pr_sha — base has no gate yet; this PR installs it" >&2
fi

extract "$pr_sha" policy.hujson "$tmp/pr/policy.hujson"
extract "$pr_sha" policy.lock "$tmp/pr/policy.lock"
bash "$checker" "$tmp/pr/policy.hujson" "$tmp/pr/policy.lock"
