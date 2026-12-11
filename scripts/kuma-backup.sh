#!/usr/bin/env bash
# kuma-backup.sh — daily, consistent snapshot of the Uptime Kuma database.
#
# Why this exists: `/mnt/BACKUP/configs-homelab` mirrors compose files and never
# `*.db`, so the Kuma database — 50 monitors and 3 notification profiles — had no
# copy anywhere until 2026-12-04. The monitoring document already recorded 38
# monitors lost once (2026-09-16) for exactly this reason.
#
# How: `VACUUM INTO` reads the WAL and writes a self-contained database file
# without stopping the container, so the copy is consistent while Kuma keeps
# running. A plain `cp` of a live SQLite file is not.
#
# Runs on psicopompo (the host that owns /mnt/BACKUP) against ybytu over the
# tailnet; the artifact stays outside the tailnet-only host so a dead ybytu still
# leaves the last good backup readable.
set -euo pipefail

REMOTE="${KUMA_HOST:-ybytu}"
DB="${KUMA_DB:-/home/ubuntu/homelab/uptime-kuma/data/kuma.db}"
DEST="${KUMA_DEST:-/mnt/BACKUP/monitoring/kuma}"
KEEP="${KUMA_KEEP:-14}"
STAMP="$(date +%Y%m%d)"
TMP="/tmp/kuma-${STAMP}.db"
OUT="${DEST}/kuma-${STAMP}.db"

if [ ! -d "$DEST" ]; then
  echo "destination missing: $DEST" >&2
  exit 1
fi

# 1. Consistent dump on the remote, without stopping the container. The target
#    file must not exist first: VACUUM INTO refuses to overwrite ("output file
#    already exists"), which otherwise reads as a database error.
#    `timeout` is the only bound this path has: the oneshot unit sets no
#    TimeoutStartSec, and a wedged `tailscale ssh` would hold the run forever
#    (same reasoning as the 240 s poll in hl-ntfy-metrics.sh). 300 s covers a
#    VACUUM of this database several times over; exit 124 means the bound fired.
rc=0
out="$(timeout 300 tailscale ssh "root@${REMOTE}" "rm -f '${TMP}'; sqlite3 '${DB}' \"VACUUM INTO '${TMP}'\"" 2>&1)" || rc=$?
if [[ $rc -ne 0 ]]; then
  echo "VACUUM INTO failed on ${REMOTE} (rc=${rc}, 124 = timeout): ${out}" >&2
  exit 1
fi

# 2. Pull it to the host that owns the NAS.
if ! scp -q -o ConnectTimeout=20 "root@${REMOTE}:${TMP}" "${OUT}.part"; then
  echo "copy failed from ${REMOTE}:${TMP}" >&2
  exit 1
fi

# 3. Prove the copy before trusting it: a database that opens but has no monitor
#    is worse than no backup, because it looks like one.
monitors="$(sqlite3 -readonly "${OUT}.part" 'select count(*) from monitor;')"
if [ "${monitors:-0}" -lt 1 ]; then
  echo "copy opened but holds ${monitors:-0} monitors — refusing to keep it" >&2
  rm -f "${OUT}.part"
  exit 1
fi
mv "${OUT}.part" "${OUT}"

# 4. Rotate, keeping the newest ${KEEP} files. The listing is captured before it is
#    consumed: reading it must not be silent (a broken listing is how a rotation
#    quietly stops happening) and must not abort a run whose backup is already in place.
listing=""
if ! listing="$(find "$DEST" -maxdepth 1 -name 'kuma-*.db' -type f -printf '%T@ %p\n')"; then
  echo "warning: could not list ${DEST} — rotation skipped" >&2
  listing=""
fi
if [[ -n "$listing" ]]; then
  printf '%s\n' "$listing" | sort -rn | awk 'NR>'"${KEEP}"' {print $2}' | while read -r old; do rm -f "$old"; done
fi

# 5. Remove the remote scratch file; leaving it behind grows /tmp on a small host.
#    Best-effort by design, but not silent: the leftover is named on stderr.
if ! timeout 60 tailscale ssh "root@${REMOTE}" "rm -f '${TMP}'" 2>/dev/null; then
  echo "warning: remote scratch ${TMP} left on ${REMOTE} — remove it by hand" >&2
fi

echo "kuma backup: ${OUT} (${monitors} monitors, $(stat -c %s "${OUT}") bytes)"
