#!/usr/bin/env bash
# mock-xh.sh — a tiny stand-in for `xh` used only by ops/selftest.sh.
# It models the four behaviours the operational fixes depend on:
#   * an authenticated GET returns the policy and an ETag;
#   * an unauthenticated GET returns 401 (and --check-status is non-zero);
#   * POST with a stale If-Match returns 412;
#   * MOCK_MODE=lie returns 200 from POST but does not change the policy.
set -euo pipefail
state=${MOCK_STATE:?MOCK_STATE is required}
mode=${MOCK_MODE:-ok}
auth=0 headers=0 check=0 out= method=GET data= ifmatch=
while [ $# -gt 0 ]; do
	case "$1" in
		-q|--quiet) shift ;;
		--check-status) check=1; shift ;;
		-a|--auth) auth=1; shift 2 ;;
		-h|--headers) headers=1; shift ;;
		-o|--output) out=${2:?}; shift 2 ;;
		--data-binary) data=${2:?}; shift 2 ;;
		If-Match:*) ifmatch=${1#If-Match: }; ifmatch=${ifmatch# }; shift ;;
		Content-Type:*) shift ;;
		--timeout) shift 2 ;;
		GET|POST) method=$1; shift ;;
		http://*|https://*) shift ;;
		*) shift ;;
	esac
done

emit() { # body status
	local body=$1 status=$2
	printf '%s' "$status" > "$state/last-status"
	if [ -n "$out" ]; then
		if [ "$headers" -eq 1 ]; then
			printf 'HTTP/1.1 %s\r\nETag: "%s"\r\nContent-Type: application/hujson\r\n\r\n' \
				"$status" "$(cat "$state/etag" 2>/dev/null || echo e0)" > "$out"
		else
			printf '%s' "$body" > "$out"
		fi
	else
		printf '%s' "$body"
	fi
	if [ "$check" -eq 1 ] && [ "$status" -ge 400 ]; then return 1; fi
	return 0
}

if [ "$mode" = unauthorized ]; then
	emit '{"message":"unauthorized"}' 401
	exit $?
fi
if [ "$mode" = require-auth ] && [ "$auth" -eq 0 ]; then
	emit '{"message":"unauthorized"}' 401
	exit $?
fi

if [ "$mode" = error-body ]; then
	emit '{"message":"upstream error"}' 200
	exit 0
fi

case "$method" in
	GET)
		if [ "$headers" -eq 1 ]; then
			emit '' 200
		else
			emit "$(cat "$state/acl")" 200
		fi
		;;
	POST)
		cur=$(cat "$state/etag" 2>/dev/null || echo e0)
		if [ "$ifmatch" != "\"$cur\"" ] && [ "$ifmatch" != "$cur" ]; then
			emit '{"message":"precondition failed"}' 412
			exit $?
		fi
		if [ "$mode" != lie ]; then
			cp "${data#@}" "$state/acl"
			printf 'e%s\n' "$(date +%s%N)" > "$state/etag"
		fi
		emit '{}' 200
		;;
esac
