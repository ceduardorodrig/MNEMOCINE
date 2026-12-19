#!/usr/bin/env bash
# lg-devmode-renew.sh — renew the LG webOS Developer Mode session (HB-164).
#
# Why: the Developer Mode timer on the friend's LG TV (Nuvio TV sideloaded) counts down
# from ~999 h and, at 0, the TV removes the sideloaded app and LG invalidates the token.
# One HTTPS GET resets it. It needs neither the TV's network nor the Key Server.
# Guide: mnemocine/guides/lg-webos-nuvio-devmode.md
#
# The token comes from the sops store and is handed to curl on stdin (-K -), so it never
# appears in the process list. The response is printed; it carries no secret.
set -euo pipefail

SOPS_GET="${SOPS_GET:-/mnt/NVME_PCI/secrets/sops-decrypt.sh}"
URL="${LG_RENEW_URL:-https://developer.lge.com/secure/ResetDevModeSession.dev}"
VAR="LG_WEBOS_DEVMODE_SESSION_TOKEN"

tok="$("$SOPS_GET" "$VAR")"
if [[ ! "$tok" =~ ^[0-9a-f]{64}$ ]]; then
  echo "${VAR} missing or malformed in the sops store (expected 64 hex characters)" >&2
  exit 1
fi

rc=0
resp="$(printf 'url = "%s?sessionToken=%s"\n' "$URL" "$tok" |
  curl -sS --max-time 20 --retry 2 --retry-delay 5 -K - 2>&1)" || rc=$?
if [[ $rc -ne 0 ]]; then
  echo "LG renewal request failed (curl rc=${rc}): ${resp:0:200}" >&2
  exit 1
fi

if [[ "$resp" != *'"result":"success"'* ]]; then
  echo "LG renewal refused (ERR_005 means the session already expired, see the guide): ${resp:0:200}" >&2
  exit 1
fi

echo "LG Developer Mode session renewed: ${resp}"
