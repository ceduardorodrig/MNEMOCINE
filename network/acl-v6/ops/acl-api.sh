#!/usr/bin/env bash
# acl-api.sh — capture, ETag, restore and document verification for the ACL.
#
#   ops/acl-api.sh capture <dir>
#   ops/acl-api.sh etag
#   ops/acl-api.sh restore <recorded-file>
#   ops/acl-api.sh verify [policy.lock]
#
# Every command is `set -euo pipefail`; a failed HTTP status stops the script
# before it can overwrite anything. The capture REFUSES to overwrite an
# existing file, validates that the body is a policy (not a 401 body), and
# writes a `.sha256` sidecar; a capture is complete only when body + sidecar +
# marker exist. The restore POSTs the recorded bytes (never a fresh GET) with
# an ETag from an AUTHENTICATED GET, then reads the policy back and compares
# the canonical sha256 before it claims success.
#
# Environment: TS_API_KEY (required), TS_TAILNET (required), TS_API_URL
# (optional override, used by the self-test).
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
extra=()
cleanup() { rm -rf "$work"; [ "${#extra[@]}" -eq 0 ] || rm -f "${extra[@]}"; }
trap cleanup EXIT

api_url() {
	if [ -n "${TS_API_URL:-}" ]; then printf '%s' "$TS_API_URL"; return; fi
	: "${TS_TAILNET:?TS_TAILNET is required}"
	printf 'https://api.tailscale.com/api/v2/tailnet/%s/acl' "$TS_TAILNET"
}

canon_hash() { # file -> canonical whole-document sha256
	awk -f "$here/contrib/hujson2json.awk" "$1" | jq -S -c . | sha256sum | awk '{print $1}'
}

need_key() { : "${TS_API_KEY:?TS_API_KEY is required (a tailnet API key with policy_file scope)}"; }

cmd_capture() {
	local dir=${1:?usage: capture <dir>}
	need_key
	mkdir -p "$dir"
	local d=${ACL_DATE:-$(date +%F)}
	local body="$dir/acl-before-$d.hujson" side="$dir/acl-before-$d.hujson.sha256" mark="$dir/capture-$d.ok"
	if [ -e "$body" ] || [ -e "$side" ] || [ -e "$mark" ]; then
		echo "REFUSE: $body (or its sidecar/marker) already exists; a capture is never overwritten" >&2
		exit 3
	fi
	local tmp_body tmp_side tmp_json
	tmp_body=$(mktemp "$dir/.capture.XXXXXX")
	tmp_side=$(mktemp "$dir/.capture-sha.XXXXXX")
	tmp_json=$(mktemp "$dir/.capture-json.XXXXXX")
	extra+=("$tmp_body" "$tmp_side" "$tmp_json")
	xh -q --check-status -a "$TS_API_KEY:" GET "$(api_url)" -o "$tmp_body"
	# A 401/403 body is JSON too. A policy has grants and tagOwners; an error
	# body has neither. Both the parse and the shape are required.
	awk -f "$here/contrib/hujson2json.awk" "$tmp_body" > "$tmp_json"
	jq -e '(.grants | type) == "array" and (.tagOwners | type) == "object"' "$tmp_json" >/dev/null \
		|| { echo "REFUSE: the API body is not a policy (401/403 body?); nothing written" >&2; exit 4; }
	local h
	h=$(sha256sum "$tmp_body" | awk '{print $1}')
	[[ "$h" =~ ^[0-9a-f]{64}$ ]] || { echo "REFUSE: no sha256 for the body" >&2; exit 4; }
	printf '%s  %s\n' "$h" "$(basename "$body")" > "$tmp_side"
	mv -n "$tmp_body" "$body"
	mv -n "$tmp_side" "$side"
	[ -e "$body" ] && [ -e "$side" ] || { echo "REFUSE: a final file appeared during the capture" >&2; exit 3; }
	printf 'captured %s\n%s\n' "$body" "$(cat "$side")" > "$mark"
	printf 'CAPTURED %s  sha256=%s\n' "$body" "$h"
}

cmd_etag() {
	need_key
	local tmp
	tmp="$work/headers"
	xh -q --check-status -a "$TS_API_KEY:" GET "$(api_url)" -h -o "$tmp"
	local etag
	etag=$(awk 'BEGIN{IGNORECASE=1} /^etag:/ {sub(/^[Ee][Tt][Aa][Gg]:[[:space:]]*/, ""); sub(/\r$/, ""); print; exit}' "$tmp")
	if [ -z "$etag" ]; then
		echo "FAIL: the authenticated GET returned no ETag; refusing to build If-Match from nothing" >&2
		exit 5
	fi
	printf '%s\n' "$etag"
}

cmd_restore() {
	local file=${1:?usage: restore <recorded-file>}
	need_key
	[ -f "$file" ] || { echo "FAIL: $file does not exist" >&2; exit 2; }
	[ -f "$file.sha256" ] || { echo "FAIL: $file.sha256 is missing; the capture is incomplete" >&2; exit 2; }
	local want sum
	want=$(awk 'NR == 1 {print $1}' "$file.sha256")
	sum=$(sha256sum "$file" | awk '{print $1}')
	[ "$want" = "$sum" ] || { echo "FAIL: $file does not match its sidecar" >&2; exit 2; }

	local etag resp current
	etag=$(cmd_etag)
	resp="$work/response"
	current="$work/current"
	xh -q --check-status -a "$TS_API_KEY:" POST "$(api_url)" \
		"If-Match: $etag" "Content-Type: application/hujson" \
		--data-binary @"$file" -o "$resp"
	xh -q --check-status -a "$TS_API_KEY:" GET "$(api_url)" -o "$current"
	local got
	got=$(canon_hash "$current")
	if [ "$got" != "$(canon_hash "$file")" ]; then
		echo "FAIL: POST returned 200 but the policy in force is not the recorded file" >&2
		echo "      recorded $(canon_hash "$file")" >&2
		echo "      current  $got" >&2
		exit 6
	fi
	printf 'RESTORED %s canonical=%s\n' "$file" "$got"
}

cmd_verify() {
	local lock=${1:-policy.lock}
	need_key
	local tmp
	tmp="$work/acl"
	xh -q --check-status -a "$TS_API_KEY:" GET "$(api_url)" -o "$tmp"
	local got want
	got=$(canon_hash "$tmp")
	# The lock is the engine's (sha256 beside derived counters): read the hash
	# from `sha256: <hash>  policy.hujson` as well as the older bare form, or a
	# counter-carrying lock reads as empty and "NOT APPLIED" becomes a lie.
	want=$(awk '!/^#/ { for (i = 1; i <= NF; i++) if ($i ~ /^[0-9a-f]{64}$/) { print $i; exit } }' "$lock")
	if [ "$got" = "$want" ]; then
		printf 'APPLIED canonical=%s (the whole document in force is policy.lock)\n' "$got"
	else
		printf 'NOT APPLIED canonical=%s wanted=%s\n' "$got" "$want"
		exit 1
	fi
}

case "${1:-}" in
	capture) shift; cmd_capture "$@" ;;
	etag)    shift; cmd_etag "$@" ;;
	restore) shift; cmd_restore "$@" ;;
	verify)  shift; cmd_verify "$@" ;;
	*) echo "usage: acl-api.sh capture <dir> | etag | restore <file> | verify [policy.lock]" >&2; exit 2 ;;
esac
