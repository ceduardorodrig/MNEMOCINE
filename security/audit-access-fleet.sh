#!/usr/bin/env bash
# audit-access-fleet.sh — sweep of SSH keys and cron jobs across the whole Mnemocine fleet.
# Run periodically or via Stenio Sentinel. Publishes to ntfy when a deviation is found.
#
# An unreachable host or a denied privilege read must never read as "host has no keys, therefore
# compliant": that false green is the GB-148 class. Every incomplete read is announced on
# stderr (journal) and the sweep carries on so the remaining hosts still get audited.
set -euo pipefail

NTFY_TOPIC="/alerts"
# Tailnet ntfy (ybytu). Never the public ntfy.sh: its /alerts topic is a shared,
# guessable stream where anyone can read and publish (verified 2026-12-03).
NTFY_URL="http://100.115.253.109:8083"
HOSTS=("psicopompo" "kuaray" "kavure" "ybytu" "ybyra")
KNOWN_KEYS_FILE="/mnt/NVME_PCI/agentic-ai/mnemocine/security/authorized-keys.md"
VIOLATIONS=0
REPORT=""
ERRF="$(mktemp "${TMPDIR:-/tmp}/audit-access-fleet.XXXXXX")"
trap 'rm -f "$ERRF"' EXIT

warn() { echo "audit-access-fleet: $*" >&2; }

# Keeps the first 160 chars of a tool's stderr for the warning, one line.
why() { tr '\n' ' ' < "$ERRF" | cut -c1-160; }

log_alert() {
  REPORT+="$1"$'\n'
  # Not the `((VIOLATIONS++)) || true` idiom: with set -e that idiom needs a mute
  # to survive the first call, and a mute is exactly what hides a real failure (GB-148).
  VIOLATIONS=$((VIOLATIONS + 1))
}

# Without the baseline every key looks unknown: that is a false alarm, not an audit.
[[ -r "$KNOWN_KEYS_FILE" ]] || { warn "baseline missing or unreadable: $KNOWN_KEYS_FILE"; exit 1; }

for H in "${HOSTS[@]}"; do
  # 1. SSH keys
  KEYS=""
  ROOT_KEYS=""
  if [ "$H" = "psicopompo" ]; then
    if ! KEYS=$(cat "$HOME/.ssh/authorized_keys" 2>"$ERRF"); then
      warn "$H: user keys unreadable ($(why)) — SSH key check SKIPPED for this host"
      KEYS=""
    fi
    if ! ROOT_KEYS=$(sudo -n cat /root/.ssh/authorized_keys 2>"$ERRF"); then
      warn "$H: root keys unreadable ($(why)) — ROOT key check SKIPPED for this host"
      ROOT_KEYS=""
    fi
  else
    if ! KEYS=$(ssh -o ConnectTimeout=5 -o BatchMode=yes "$H" 'cat ~/.ssh/authorized_keys' 2>"$ERRF"); then
      warn "$H: user keys unreadable over ssh ($(why)) — SSH key check SKIPPED for this host"
      KEYS=""
    fi
    if ! ROOT_KEYS=$(ssh -o ConnectTimeout=5 -o BatchMode=yes "$H" 'sudo -n cat /root/.ssh/authorized_keys' 2>"$ERRF"); then
      warn "$H: root keys unreadable over ssh ($(why)) — ROOT key check SKIPPED for this host"
      ROOT_KEYS=""
    fi
  fi

  # Validate each key line found
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    [[ "$line" =~ ^# ]] && continue
    # Extract the key body (the base64 field that starts with AAAA).
    KEY_BODY=$(echo "$line" | awk '{for(i=1;i<=NF;i++) if($i ~ /^AAAA/) print $i}')
    # -F: the body is base64, not a regex; -qF matches it literally.
    if [ -n "$KEY_BODY" ] && ! grep -qF -- "$KEY_BODY" "$KNOWN_KEYS_FILE"; then
      log_alert "🚨 [SSH] Unknown key on $H (user): $line"
    fi
  done <<< "$KEYS"

  while IFS= read -r line; do
    [ -z "$line" ] && continue
    [[ "$line" =~ ^# ]] && continue
    KEY_BODY=$(echo "$line" | awk '{for(i=1;i<=NF;i++) if($i ~ /^AAAA/) print $i}')
    if [ -n "$KEY_BODY" ] && ! grep -qF -- "$KEY_BODY" "$KNOWN_KEYS_FILE"; then
      log_alert "🚨 [SSH ROOT] Unknown key on $H (root): $line"
    fi
  done <<< "$ROOT_KEYS"

  # 2. Unexpected cron entries
  CRONS=""
  # `crontab -l` exits 1 with "no crontab for …" when there is simply none: that is an
  # answer, not a failure. Anything else (privilege denied, host down) is a failure and is said
  # out loud instead of being flattened into "no cron entries".
  if [ "$H" = "psicopompo" ]; then
    if ! CRONS=$(sudo -n crontab -l 2>"$ERRF"); then
      CRONS=""
      grep -qi 'no crontab' "$ERRF" || warn "$H: cron check incomplete ($(why))"
    fi
  else
    if ! CRONS=$(ssh -o ConnectTimeout=5 -o BatchMode=yes "$H" 'sudo -n crontab -l' 2>"$ERRF"); then
      CRONS=""
      grep -qi 'no crontab' "$ERRF" || warn "$H: cron check incomplete over ssh ($(why))"
    fi
  fi
  if [ -n "$CRONS" ] && ! echo "$CRONS" | grep -qv "^#"; then
    : # comments only
  elif [ -n "$CRONS" ] && echo "$CRONS" | grep -qvE "^(#|$|no crontab)"; then
    log_alert "⚠️ [CRON] Active root crontab on $H: $CRONS"
  fi
done

if [ "$VIOLATIONS" -gt 0 ]; then
  echo "Violations detected:"
  echo "$REPORT"
  # -f: an HTTP 4xx/5xx is a failed delivery, not a success. Timeouts bound the
  # oneshot unit; the failure is printed instead of being muted by `|| true` (GB-148).
  if ! curl -sf --connect-timeout 5 --max-time 10 \
    -H "Title: Security Audit Alert — Mnemocine" -H "Priority: urgent" -H "Tags: warning,skull" \
    -d "$REPORT" "$NTFY_URL$NTFY_TOPIC" >/dev/null; then
    echo "ntfy publish failed: $NTFY_URL$NTFY_TOPIC (violations above were still found)" >&2
  fi
  exit 1
else
  echo "✅ Every SSH key and cron job in the fleet matches the canonical baseline."
fi
