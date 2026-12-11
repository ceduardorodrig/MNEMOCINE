#!/usr/bin/env bash
# Count ntfy /alerts volume per priority and per source into a Prometheus textfile metric.
#
# Why a poller and not a cache scrape: the ntfy cache holds 12 h, so a daily reader would
# undercount. This keeps a cursor (the last message id) and accumulates counters across runs,
# which makes a 7-day window meaningful. The first run only bootstraps the cursor, so the
# baseline starts at install instead of inheriting half a day of history.
#
# A poll failure is not a unit failure: the alarm for a poller that stops is AlertAuditStale
# (3 h without a write). Exit 0 so a slow answer from ybytu does not paint the unit red.
set -euo pipefail

STATE_DIR="${STATE_DIR:-/var/lib/hl-ntfy}"
STATE="$STATE_DIR/state.env"
OUT="${OUT:-/var/lib/node-exporter/textfile/ntfy.prom}"
BASE="${NTFY_URL:-http://100.115.253.109:8083}"
TOPIC="${NTFY_TOPIC:-alerts}"

mkdir -p "$STATE_DIR" "$(dirname "$OUT")"

declare -A count=()
last_id=""
last_time=0
# shellcheck disable=SC1090
[[ -r "$STATE" ]] && . "$STATE"

since="1m"
if [[ -n "$last_id" ]]; then
	since="$last_id"
elif [[ ${last_time:-0} -gt 0 ]]; then
	# No id yet (an empty first poll): fall back to a time cursor, a few seconds back.
	since=$(( last_time > 5 ? last_time - 5 : last_time ))
fi

body=""
poll_err="$STATE_DIR/.poll.err"
# --timeout bounds the poll. 240 s is the documented value (HB-150, guide §12): a
# memory-pressure episode on ybytu has served a poll in 73 s, and the oneshot unit
# itself sets no TimeoutStartSec (infinity), so the script is the only bound.
# stderr goes to a file, not to /dev/null: "poll failed" without the reason is the
# kind of mute that sends the next reader to the wrong host.
if body=$(xh --timeout 240 --print b get "$BASE/$TOPIC/json?poll=1&since=$since" 2>"$poll_err"); then
	polled=1
else
	polled=0
	err_text=""
	[[ -s "$poll_err" ]] && err_text=$(tr -d '\n' < "$poll_err" | cut -c1-200)
	echo "ntfy poll failed (since=$since): ${err_text:-no stderr}" >&2
fi

new_last_id="$last_id"
new_last_time="$last_time"
bootstrap=0
[[ ${last_time:-0} -eq 0 ]] && bootstrap=1

if [[ $polled -eq 1 && -n "$body" ]]; then
	if [[ $bootstrap -eq 0 ]]; then
		while IFS=$'\t' read -r prio source; do
			[[ -n "$prio" ]] || continue
			key="${prio}_${source}"
			count[$key]=$(( ${count[$key]:-0} + 1 ))
		done < <(jq -r '
			select(.event == "message")
			| [((.priority // 3) | tostring),
			   (if ((.title // "") | contains("[Uptime-Kuma]")) then "kuma"
			    elif (((.title // "") | startswith("🚨")) or ((.title // "") | startswith("✅"))) then "bridge"
			    else "script" end)]
			| @tsv' <<<"$body")
	fi
	new_last_id=$(jq -r 'select(.event == "message") | .id' <<<"$body" | tail -1)
	new_last_time=$(jq -s 'map(select(.event == "message")) | (max_by(.time) // {}) | .time // 0' <<<"$body")
	[[ -z "$new_last_id" ]] && new_last_id="$last_id"
	[[ "$new_last_time" == "0" ]] && new_last_time="$last_time"
fi

{
	printf 'last_id=%q\n' "${new_last_id:-}"
	printf 'last_time=%s\n' "${new_last_time:-0}"
	for key in "${!count[@]}"; do
		printf 'count[%q]=%s\n' "$key" "${count[$key]}"
	done
} >"$STATE.tmp"
mv "$STATE.tmp" "$STATE"

tmp="$OUT.tmp"
{
	echo '# HELP homelab_ntfy_messages_total Messages read from the ntfy topic, cumulative.'
	echo '# TYPE homelab_ntfy_messages_total counter'
	for prio in 1 2 3 4 5; do
		for source in kuma bridge script; do
			echo "homelab_ntfy_messages_total{priority=\"$prio\",source=\"$source\"} ${count[${prio}_${source}]:-0}"
		done
	done
	echo '# HELP homelab_ntfy_last_message_timestamp_seconds Newest message seen by the poller.'
	echo '# TYPE homelab_ntfy_last_message_timestamp_seconds gauge'
	echo "homelab_ntfy_last_message_timestamp_seconds ${new_last_time:-0}"
	if [[ $polled -eq 1 ]]; then
		echo '# HELP homelab_ntfy_last_run_timestamp_seconds Last successful poll.'
		echo '# TYPE homelab_ntfy_last_run_timestamp_seconds gauge'
		echo "homelab_ntfy_last_run_timestamp_seconds $(date +%s)"
	fi
} >"$tmp"
mv "$tmp" "$OUT"

if [[ $bootstrap -eq 1 ]]; then
	echo "bootstrapped cursor at ${new_last_id:-none}"
else
	echo "polled ${#count[@]} counter(s)"
fi
