#!/usr/bin/env bash
# verify.sh — distinguish "the policy applied" from "the rule count moved".
#
#   ops/verify.sh document [policy.lock]   # canonical GET /acl == policy.lock
#   ops/verify.sh probes                   # exact codes from a NON-server host
#   ops/verify.sh netmap                   # rule-content hash per host (secondary)
#   ops/verify.sh all
#
# The probes run over SSH from PROBE_HOST (default `kururu`, an untagged member
# device). They are never run from psicopompo: it carries tag:server, so its
# shell would test the server plane, not the member path.
#
# TWO MEASURED DEFECTS THIS FIXES (2026-12-06):
#   1. kururu has NO curl (wget only). The old probe ran `curl … || true`, the
#      127 was swallowed, and the empty answer was coerced to `000` — the value
#      being asserted was manufactured by the script.
#   2. `000` is what curl prints BOTH for a filtered port and for a successful
#      connect to a listener that is not HTTP, so `nfs -> 000` proved nothing.
# Now: HTTP is probed with wget, a bare port with `nc -z` or bash `/dev/tcp`, a
# denial is asserted on the CONNECT result (`closed`, never an HTTP code), and a
# missing tool is a hard UNPROBED that fails the run.
#
# A changed PacketFilter count is not proof: `netmap` prints a hash of the rule
# CONTENT and labels it secondary. `document` is the proof that the bytes in
# force are the reviewed bytes.
set -euo pipefail
cd "$(dirname "$0")/.."

cmd_document() { ops/acl-api.sh verify "${1:-policy.lock}"; }

cmd_probes() {
	local host=${PROBE_HOST:-kururu} file=${PROBES_FILE:-ops/probes.expected} ssh_bin=${SSH_BIN:-ssh}
	[ -f "$file" ] || { echo "FAIL: $file is missing" >&2; exit 2; }

	# Ask the host what it has, once. A tool that is not there is UNPROBED,
	# never a fabricated value (kururu has wget, no curl).
	local caps
	caps=$("$ssh_bin" -n -o BatchMode=yes -o ConnectTimeout=8 "$host" \
		'for t in wget nc bash; do command -v $t >/dev/null 2>&1 && printf "%s " $t; done; exit 0' 2>/dev/null)
	# `exit 0` is not cosmetic: the loop's status is the LAST tool's, and a host
	# without bash would return non-zero and look exactly like an unreachable
	# host (measured on kururu, which has wget and nc and no bash).
	if [ -z "${caps// /}" ]; then
		printf 'UNPROBED: no command reached %s (ssh failed)\n' "$host" >&2
		return 3
	fi
	local has_wget=0 has_nc=0 has_bash=0
	case " $caps " in *" wget "*) has_wget=1 ;; esac
	case " $caps " in *" nc "*) has_nc=1 ;; esac
	case " $caps " in *" bash "*) has_bash=1 ;; esac

	local fail=0 unprobed=0 label target kind want got i
	local -a labels=() targets=() kinds=() wants=() gots=()
	while IFS='|' read -r label target kind want; do
		case "$label" in ''|'#'*) continue ;; esac
		got=
		case "$kind" in
			http)
				if [ "$has_wget" -ne 1 ]; then
					printf 'UNPROBED %-14s %s: needs wget on %s; a missing tool is not a status code\n' \
						"$label" "$target" "$host" >&2
					unprobed=$((unprobed + 1)); continue
				fi
				# `if ! got=…` and not `|| true`: a non-zero ssh is an empty
				# answer, which the next line turns into an explicit FAIL.
				# (`set -o pipefail` makes the whole pipeline carry ssh's rc.)
				if ! got=$("$ssh_bin" -n -o BatchMode=yes -o ConnectTimeout=8 "$host" \
					"wget -S -q -O /dev/null --no-check-certificate -T 8 '$target' 2>&1 | sed -n 's|^ *HTTP/[0-9.]* \([0-9][0-9][0-9]\).*|\1|p' | tail -n 1" \
					2>/dev/null | tr -d '\r\n'); then
					got=
				fi
				# No status line = nothing answered. That FAILS; it is never
				# written down as 000 (§ the two defects in the header).
				[ -n "$got" ] || got=no-response
				;;
			port)
				if [ "$has_nc" -eq 1 ]; then
					if ! got=$("$ssh_bin" -n -o BatchMode=yes -o ConnectTimeout=8 "$host" \
						"nc -z -w 8 ${target%:*} ${target##*:} >/dev/null 2>&1 && echo open || echo closed" \
						2>/dev/null | tr -d '\r\n'); then got=; fi
				elif [ "$has_bash" -eq 1 ]; then
					if ! got=$("$ssh_bin" -n -o BatchMode=yes -o ConnectTimeout=8 "$host" \
						"timeout 9 bash -c 'exec 3<>/dev/tcp/${target%:*}/${target##*:}' >/dev/null 2>&1 && echo open || echo closed" \
						2>/dev/null | tr -d '\r\n'); then got=; fi
				else
					printf 'UNPROBED %-14s %s: needs nc or bash on %s\n' "$label" "$target" "$host" >&2
					unprobed=$((unprobed + 1)); continue
				fi
				[ -n "$got" ] || got=no-answer
				;;
			*)
				printf '  FAIL  %-14s unknown probe kind `%s` (http|port)\n' "$label" "$kind"
				fail=1; continue
				;;
		esac
		labels+=("$label"); targets+=("$target"); kinds+=("$kind"); wants+=("$want"); gots+=("$got")
	done < "$file"

	# A `closed` verdict says "the policy dropped it" only if something else
	# connected in the SAME run. Otherwise the host cannot reach the tailnet at
	# all and the denial proves nothing, so it is UNPROBED, not OK.
	local positive=0
	for i in "${!labels[@]}"; do
		if [ "${kinds[$i]}" = http ] && [ "${gots[$i]}" = "${wants[$i]}" ]; then positive=1; fi
		if [ "${kinds[$i]}" = port ] && [ "${wants[$i]}" = open ] && [ "${gots[$i]}" = open ]; then positive=1; fi
	done
	for i in "${!labels[@]}"; do
		if [ "${kinds[$i]}" = port ] && [ "${gots[$i]}" = closed ] && [ "$positive" -ne 1 ]; then
			printf '  UNPROBED %-12s %s -> closed, but nothing connected this run (no control)\n' \
				"${labels[$i]}" "${targets[$i]}"
			unprobed=$((unprobed + 1)); continue
		fi
		if [ "${gots[$i]}" = "${wants[$i]}" ]; then
			printf '  OK    %-14s %-34s -> %s\n' "${labels[$i]}" "${targets[$i]}" "${gots[$i]}"
		else
			printf '  FAIL  %-14s %-34s -> %s (want %s)\n' \
				"${labels[$i]}" "${targets[$i]}" "${gots[$i]}" "${wants[$i]}"
			fail=1
		fi
	done
	# The desk path, from the desk itself (grant 1d).
	if [ "${SKIP_DESK:-0}" != 1 ]; then
		if stenio hub status >/dev/null 2>&1; then
			printf '  OK    %-18s stenio hub status -> 0\n' desk
		else
			printf '  FAIL  %-18s stenio hub status -> non-zero\n' desk
			fail=1
		fi
	fi
	# UNPROBED is a failure of the RUN, not a value: it means the probe did not
	# happen (missing tool, no reachability), and a rollback decision must not
	# be taken on a probe that did not happen.
	[ "$unprobed" -eq 0 ] || return 3
	return "$fail"
}

cmd_netmap() {
	local ssh_bin=${SSH_BIN:-ssh} h
	for h in ${NETMAP_HOSTS:-psicopompo kavure kuaray ybyra ybytu}; do
		local out
		# sudo is NOPASSWD on every homelab host (AGENTS.md §4); -n makes
		# "non-interactive" explicit so a missing rule fails instead of hanging.
		out=$("$ssh_bin" -n -o BatchMode=yes -o ConnectTimeout=8 "$h" \
			'sudo -n tailscale debug netmap' 2>/dev/null | jq -S -c '.PacketFilter' 2>/dev/null) || out=
		if [ -z "$out" ]; then
			printf '  %-10s UNREADABLE\n' "$h"
			continue
		fi
		printf '  %-10s rules=%-3s content-sha256=%s\n' "$h" \
			"$(printf '%s' "$out" | jq 'length')" \
			"$(printf '%s' "$out" | sha256sum | cut -c1-16)"
	done
	echo '  (secondary: this is rule CONTENT, not the proof of apply; see `document`)'
}

case "${1:-}" in
	document) shift; cmd_document "$@" ;;
	probes)   shift; cmd_probes "$@" ;;
	netmap)   shift; cmd_netmap "$@" ;;
	all)      cmd_document; cmd_probes; cmd_netmap ;;
	*) echo "usage: verify.sh document|probes|netmap|all" >&2; exit 2 ;;
esac
