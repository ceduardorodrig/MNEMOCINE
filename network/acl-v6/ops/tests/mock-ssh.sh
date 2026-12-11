#!/usr/bin/env bash
# mock-ssh.sh — stand-in for ssh in ops/selftest.sh (probes and netmap only).
#
# It speaks the three shapes ops/verify.sh asks for: the capability probe
# (`command -v wget|nc|bash`), an HTTP probe over wget (kururu has no curl), and
# a bare-port CONNECT check. It answers with the FINAL value the remote pipeline
# would print, not a raw HTTP code.
#
#   MOCK_NO_WGET=1      the host has no wget  → the HTTP probe is UNPROBED (rc 3)
#   MOCK_NO_RESPONSE=1  wget prints no status line → `no-response`, a FAIL, and
#                       never 000
#   MOCK_NET=down       every connect fails → a `closed` denial with no positive
#                       control is UNPROBED (rc 3)
set -euo pipefail
cmd=${*: -1}
if printf '%s' "$cmd" | rg -q 'tailscale debug netmap'; then
    printf '%s\n' '{"PacketFilter":[{"Srcs":["100.0.0.1/32"],"Dsts":[{"Net":"100.0.0.2/32","Ports":{"First":3003,"Last":3003}}]}]}'
    exit 0
fi
case "$cmd" in
    *'command -v $t'*)
        [ "${MOCK_NO_WGET:-0}" = 1 ] && { printf 'nc bash '; exit 0; }
        printf 'wget nc bash '
        exit 0
        ;;
    *'wget -S'*)
        [ "${MOCK_NO_RESPONSE:-0}" = 1 ] && exit 8
        case "$cmd" in *login*|*8446*) printf '200' ;; *) printf '200' ;; esac
        exit 0
        ;;
    *'nc -z '*)
        [ "${MOCK_NET:-up}" = down ] && { printf 'closed'; exit 0; }
        case "$cmd" in *2049*) printf 'closed' ;; *) printf 'open' ;; esac
        exit 0
        ;;
esac
printf '127'   # an unknown command: the probe reports it, it does not invent one
exit 0
