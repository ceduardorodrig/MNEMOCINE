---
tags: [homelab, backup, ritual, checklist]
---

# Backup & Verification Rituals

> "A backup that has never been restored does not exist." — Golden operational rule.  
> Primary objective: Detect backup failures BEFORE disaster strikes.

## Standard Backup Window (05:00–06:00 BRT / 08:00 UTC on Cloud VPS)

Documented in `config-backup.md`. To modify schedule times: Edit `/etc/systemd/system/hl-*.timer` on target host and update this document. Cloud VPS nodes: **ybytu** at **08:00 UTC** (= 05:00 BRT); **ybyra** at `OnCalendar=*-*-* 05:00:00` in its own UTC clock = **02:00 BRT** (measured 2026-12-04), outside this window — always synchronize operational windows relative to BRT.

## Daily Rituals (Automated)

- [x] 03:00 `sumaenima-backup` (sentinel sae-core on kavure) → ntfy `/backup`
- [x] 05:00 `config-backup` (all 5 hosts) → ntfy `/backup`
- [x] 05:15 `zomboid-backup` (savegame snapshots → NFS)
- [x] 05:20 `agentic-ai-backup` → `/mnt/BACKUP/agentic-ai-server-psicopompo`
- [x] 05:40 `restic-configs-backup` (configs + agentic-ai; retention: 14d/8w/6m)
- [x] 05:55 `etckeeper-push` + `configs-git-push` (GitHub private mirror `MNEMOCINE-CONFIGS`) — size guard (>95 MB aborts with ntfy `high`) + health stamp (19/10/2026). ⚠️ The etckeeper push has not reached the NAS since 2026-08-10: the unit exits 0 and logs `push ok` while the bare repositories stay frozen (measured 2026-12-04, see `strategy.md` §Freshness correction).

**Verification Signals:** Mobile ntfy notifications; mtime freshness on `/srv/health/*` files; **monitored automatically since 28/08** — Grafana (`BackupNotRun` alert) queries health files via node_exporter textfile collector (`homelab_backup_last_ok_seconds`). Rule (read live from Prometheus, 19/10/2026): `(time() - homelab_backup_last_ok_seconds) > 26 * 3600` — it has **no job filter**, so every new stamp is covered the moment it exists (that is how `job="configs-git-push"` joined on 19/10). See [`services/monitoring.md`](../services/monitoring.md).  
**Canonical Source of Schedules:** [`automations/schedules.json`](../automations/schedules.json) + [overview tables](../automations/README.md) — maintain strictly in sync.

## Weekly Rituals

- [ ] **restic repository integrity check** (Sun 06:00, automated via `hl-restic-configs-check.timer`).
- [ ] Spot-check stamp freshness (Grafana already alerts at >26 h; this is the on-demand view):
      `sudo rg -N homelab_backup_age_seconds /var/lib/node-exporter/textfile/health_files.prom | awk '{j=$1; sub(/.*job="/,"",j); sub(/".*/,"",j); printf "%-30s %5.1f h\n", j, $2/3600}'`
      Every row must read `< 24 h`. The file is regenerated every 5 min by `hl-health-metrics.timer` from `/srv/health/*-last-ok` (verified 19/10/2026: `configs-git-push` included).

## Monthly Recovery Drills

- [x] **Docker prune** (1st of each month at 04:00, automated via `hl-docker-prune.timer` on psicopompo) — cleans build cache and dangling layers; complements the 30GB garbage collection threshold in `daemon.json`. See [`guides/docker-disk-cleanup.md`](../guides/docker-disk-cleanup.md).

1. **Physical Restoration Drill** (dry-run verifications do not suffice):
   - Direct Mirror: Extract 1 configuration directory from `/mnt/BACKUP/configs-homelab/{host}/` to `/tmp` and inspect file integrity.
   - Restic: `restic -r /mnt/BACKUP/repos/restic/configs --insecure-no-password restore latest --target /tmp/restic-test` and verify extracted contents.
   - Etckeeper: Clone bare repository `/srv/backup-gitrepos/etckeeper-{host}.git` and verify `/etc/fstab`. ⚠️ This drill currently verifies an August state: the bare repositories are frozen at 2026-08-09/10 (measured 2026-12-04) — check the local `git -C /etc log` instead until `etckeeper-push` is fixed.
2. **Service Spin-Up Drill:** Pick 1 containerized service (e.g. launch a compose stack from restored configuration) and document findings.
3. **Snapper Snapshots:** Inspect `sudo snapper -c nvme list` (confirm weekly snapshots exist); check disk headroom via `df -h`. ⚠️ Snapshots **pin reflink extents** — disk space from pruned Docker layers is only released once older snapshots are deleted (`snapper -c nvme delete --sync <n>`). See [`snapshots-psicopompo.md`](snapshots-psicopompo.md).

## Quarterly / On-Demand Audits

- [ ] `restic check --read-data` (reads entire repository payload) — I/O intensive; execute during off-peak windows.
- [ ] Audit configuration `EXCLUDES` (verify zero secret leakage: `git -C /mnt/BACKUP/configs-homelab ls-files | grep -iE 'shadow|\.env$|passwd'`).
- [ ] Test end-to-end restoration for Zomboid, Minecraft, and sae-core (Borg) into isolated staging environments.
- [ ] Inspect orphaned Btrfs subvolumes: `btrfs subvolume list -o /mnt/NVME_PCI/.snapshots`.

## Architectural Decisions & Exclusions

- **Known exposure (HB-094, accepted 2026-10-31):** the client's dumps with third-party personal data are also mirrored unencrypted to Google Drive.
- **Unencrypted Local Backups:** Primary NAS backup storage is unencrypted by explicit user preference (preventing key-loss lockouts) — secrets are encrypted upstream via SOPS/age.
- **Off-Site Storage:** ✅ **Active** (09/08) — Google Drive 5TB mirrored via rclone (`gdrive:BACKUP MNEMOCINE`, unencrypted remote mirror). See [`services/rclone.md`](../services/rclone.md).
- **etckeeper Bare Repositories:** Replicated strictly to internal NAS (never pushed to GitHub).
- **Age Encryption Keys & Master Secrets:** `age-keys-backup.txt` and plaintext `secrets.env` are NEVER stored on the NAS. ✅ **Off-host copy exists since 2026-11-23:** both age private keys sit in one passphrase-protected file, `/mnt/BACKUP/secrets-escrow/age-keys-YYYY-MM-DD.gpg` (`scripts/age-keys-escrow.sh create|verify`; `verify` decrypted it and matched the two `.sops.yaml` recipients, 2026-11-23). It rides the NAS, restic and the Google Drive mirror, so only the passphrase protects it, and `sops-store-guard` check 7 (05:10) fails if it goes missing, stale or malformed. The passphrase lives in the owner's head/KeePass, never in the store. A KeePass/USB copy is **not verified** (HB-064 claims 2026-10-13, nothing probed). Since 2026-10-13 the store also decrypts with the **kavure** age key (2nd recipient), so a **single-host** loss is covered; the cold copy is what covers losing **both** hosts — see [`../recovery/psicopompo-loss.md`](../recovery/psicopompo-loss.md) §2 G1 · HB-064.

## Secrets backup chain — the complete routine (documented 2026-11-23)

What protects the sops/age secrets, in daily order (`fonte:` units and scripts read on psicopompo 2026-11-23; `rclone-gdrive-backup` SRC=/mnt/BACKUP with no exclusion of these paths):

| Time | Job | What it does for the secrets |
|---|---|---|
| 05:00 | `config-backup` | host configs to `/mnt/BACKUP/configs-homelab` (secret files are excluded or gitignored) |
| 05:10 | `sops-store-guard` | 8 checks: vault decrypts with both recipients and is above the entry floor, NAS mirror, restic copy, kavure replica refreshed, KeePass copy, recipients equal the two keys, age-keys escrow present/armored/fresh, Google Drive holds the escrow, the kdbx copy and the store no more than 2 days behind (added 2026-11-24). FAIL = ntfy |
| 05:20 | `agentic-ai-backup` | vault (incl. `mnemocine/secrets.enc.env`, ciphertext) to `/mnt/BACKUP/agentic-ai-server-psicopompo` |
| 05:40 | restic | `/mnt/BACKUP/configs-homelab` + the store + `/mnt/BACKUP/secrets-escrow` |
| 05:55 | `configs-git-push` | private GitHub mirror, first syncs with the remote (fast-forward or replay of `auto:` commits, never force; fails on divergence, 2026-11-25), then gated by `stenio secrets-guard` (fails closed); the mirror CI repeats it as a blocking step after the push (2026-11-24) |
| 06:30 | `rclone-gdrive-backup` | whole `/mnt/BACKUP` to Google Drive `BACKUP MNEMOCINE`, including `secrets-escrow/` (age-keys `.gpg` + `keepass/AlgoAqui-*.kdbx`) and the store ciphertext |

Copies of each secret asset (what survives what):

- **Store `secrets.enc.env` (ciphertext, 2 recipients):** vault + Syncthing (kuaray) + NAS + restic + Google Drive + kavure replica. Safe to copy anywhere.
- **Age private keys:** psicopompo and kavure (plaintext, `~/.config/sops/age/keys.txt`, never synced) + `age-keys-YYYY-MM-DD.gpg` (AES-256, passphrase) on NAS, restic and Google Drive. The passphrase is the only thing that must stay outside this chain (owner's head/KeePass).
- **Plaintext master `/mnt/NVME_PCI/secrets/secrets.env`:** deliberately in no backup; it is regenerated by decrypting the store (`sops -d`).
- **KeePass `AlgoAqui.kdbx`:** daily copy in `secrets-escrow/keepass` (14 kept), Syncthing recovery mirror on ybytu, restic, Google Drive.

Rebuild test: lose both hosts, fetch `age-keys-*.gpg` from Google Drive, `gpg -d` with the passphrase, put the keys in `~/.config/sops/age/keys.txt`, `sops -d mnemocine/secrets.enc.env`. `scripts/age-keys-escrow.sh verify` proves the first half; the daily guard proves the store half.

## Incident: Silent Backup Outages (28/08 — Caught by Observability)

Upon deploying Prometheus textfile health file monitoring, **3 backups were found silently failing**:

| Backup Pipeline | Symptom | Root Cause | Remediation |
|---|---|---|---|
| `restic-configs` (psicopompo) | Stale for 19 days + daily ntfy "restic FAILED" | Missing `$HOME`/`$XDG_CACHE_HOME` in systemd unit environment | Injected `Environment=HOME=/root XDG_CACHE_HOME=/root/.cache` into `hl-restic-configs-backup.service` |
| `rclone-gdrive` (Off-site) | Stale for 4 days | `--max-delete 200` tripped by excessive churn of `.git` files | Added exclusion `/configs-homelab/**/.git/**` + raised `--max-delete 5000` |
| `config-backup` ybytu/ybyra (VPS) | Stale for 7 days | NFS `Stale file handle` after server reboot | Remounted `/srv/backup-configs` on VPS nodes |
| `sumaenima-backup` (kavure) | Internal container crond broken | Image started executing as non-root `appuser` (v2.22.0) | Migrated scheduling to host systemd timer `hl-sumaenima-backup.timer` (03:00) |

**Key Takeaway:** The Grafana alert `BackupNotRun` (>26h) now covers all backup jobs across all hosts. It reads the **health stamps** (`/srv/health/*-last-ok` → `homelab_backup_last_ok_seconds`); the stamps were **not** removed — they are the indicator. What was removed in 2026-08 were the *legacy* stamps of jobs already covered elsewhere. A job without a stamp is invisible to the alert: that is exactly how the GitHub push failed quietly from 16 to 19/10/2026 (see below).

## Incident: Silent Off-Site Push Failure (16–19/10/2026 — psicopompo)

Not a "backup outage" but its worst cousin: the **GitHub off-site copy was frozen for 3 days with zero signal**. Every run of `configs-git-push` exited `status=1` ("push FALHOU") while Grafana stayed green and ntfy stayed mute — the job had **no health stamp** and **no `OnFailure=`**, and the script discarded git's error output.

| Item | Detail |
|---|---|
| Trigger | 17/10 commit picked up `ybytu/homelab/uptime-kuma/kuma.snapshot` (**106 → 134 MB**); GitHub rejects the **whole push** for any file >100 MB |
| Detected by | manual audit of the backup chain (19/10) — **not** by monitoring |
| Impact | none on data: the NAS mirror, restic and Google Drive were all current; only the 2nd off-site copy (GitHub) was stale |
| Fix | `.gitignore` rule for the snapshot; the 3 never-pushed commits folded into one and pushed; **size guard** (>95 MB → abort + ntfy `high`); **health stamp**; **`OnFailure=`**; git diagnostics to journald |
| Verified | guard tested live (100 MB probe file → aborted, no push, both alerts fired); happy path re-run (`OK`, stamp touched); `ls-remote` == local HEAD |

**Rule extracted:** a backup job without (a) a freshness stamp and (b) an `OnFailure` alert is a silent-failure candidate. Audit any new job against both. Full detail: [`config-backup.md`](config-backup.md) §Incident.

## miracena-backup: preflight and failure alert (2026-11-04, HB-129)

On 2026-11-04 `hl-miracena-backup.service` failed at 05:35 (Frappe containers stopped after a Docker auto-upgrade) and sent no alert because the unit had no `OnFailure=`. Fixed on kuaray and in the repo (`mnemocine-ops`, commit `ba430d7`):

- `hl-miracena-backup.service` now has `OnFailure=notify-backup-failure@%n.service` (ntfy topic `backup`, template resolves `ybytu.chimaera-heptatonic.ts.net:8083` to the tailnet IP, so it works).
- `/usr/local/bin/miracena-backup` starts with a preflight: `docker compose -f /srv/data/miracena/frappe/compose.yml ps --status running --services` must list `backend` and `db`; otherwise it logs `PREFLIGHT FAILED: ... backup NOT attempted` and exits 1 (the alert fires). Test modes: `MIRACENA_BACKUP_PREFLIGHT_ONLY=1` (check only) and `MIRACENA_BACKUP_SIMULATE_DOWN=1` (force the failure).
- Backups of the replaced files on kuaray: `/usr/local/bin/miracena-backup.bak-20261104` and `/etc/systemd/system/hl-miracena-backup.service.bak-20261104`.
- Verified: preflight OK on the live stack (rc 0), simulated down (rc 1), and `systemctl start notify-backup-failure@hl-miracena-backup.service.service` delivered one test message to ntfy.

## Change Management Procedure

1. Edit the relevant runbook (`config-backup.md`, `snapshots-psicopompo.md`) FIRST.
2. Apply operational changes (systemd timer, script, config).
3. Validate with dry-run and live execution, then update task checkboxes in documentation.
