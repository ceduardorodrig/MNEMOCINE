---
tags: [homelab, backup, storage]
pending: [GB-634]
---

# Backup Strategy

## Current Status (09/08/2026)

| Node | Active Backup | Mechanism | Destination Target |
|---|---|---|---|
| psicopompo | ✅ **Configs + Snapshots + History** | `config-backup` + snapper (nvme/backup/hdd) + restic + etckeeper | `/mnt/BACKUP/` (Local NAS array) |
| ybytu | ✅ Configs (05:00→08:00 UTC) | `config-backup` + etckeeper | `/mnt/BACKUP/configs-homelab/ybytu` |
| ybyra | ✅ Configs | `config-backup` + etckeeper | `/mnt/BACKUP/configs-homelab/ybyra` |
| kuaray | ✅ Configs (reconstructed 08/08) | `config-backup` + etckeeper | `/mnt/BACKUP/configs-homelab/kuaray` |
| kavure | ✅ Game Servers (off-box) + Configs + **Monitoring (13/09)** + **n8n (09/10)** + **autopilot engine/tenant (19/10–21/10)** | NFS off-box (Zomboid/Minecraft/Valheim/Sumænimá Borg) + `config-backup` (engine + tenant `/home/kavure/autopilot/tenants/sumaenima`, `target/` excluded) + etckeeper | `/mnt/BACKUP/*-server-kavure` + `/configs-homelab/kavure` + `/configs-homelab/kavure/sumaenima-socialmedia-autopilot` + `/configs-homelab/kavure/sumaenima` (185 files) + `/mnt/BACKUP/monitoring-server-kavure` + `/mnt/BACKUP/n8n-server-kavure` |

> **Canonical Configuration Backup** (established 09/08/2026): All cluster nodes mirror configuration states to the central NAS (`/mnt/BACKUP/configs-homelab/`) via `config-backup` (05:00–06:00 window), versioned via **git → private GitHub `mnemocine` repository**, **restic** (retention: 14d/8w/6m), and **snapper**. See [`config-backup.md`](config-backup.md).  
> The `agentic-ai` workspace is mirrored nightly to `/mnt/BACKUP/agentic-ai-server-psicopompo`.

## Off-Box NFS Standard (NAS on Psicopompo) — Standardized 07/08/2026

**Architecture:** psicopompo operates as the **Tailnet NAS (NFSv4)**. Services hosting critical mutable state **do not backup over SSH** — writing directly to **mounted NFS export shares** (local mirror → NAS). Eliminating SSH eliminates the 12-hour Tailscale SSH re-authentication timeout (the failure mode that previously broke Zomboid backups).

### Standard Components

| Layer | Standard Specification |
|---|---|
| **NAS Target Directory** | `/mnt/BACKUP/{service}-server-{host}/` (e.g. `zomboid-server-kavure/`, `sumaenima-server-kavure/`) |
| **NFSv4 Export** | psicopompo `/etc/exports`: `rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000`, scoped strictly to client Tailscale IP |
| **Client Mount Point** | `/srv/data/{service}/offbox` — fstab: `nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,nofail` |
| **Sync Execution** | `rsync -a --delete <source>/ <offbox>/daily/` (true mirror; `archive/` for pre-update snapshots) |
| **Failsafe Controls** | Probes TCP port 2049 → **fail-fast**; **3× retries** with 2-minute backoff; command timeouts (15m rsync / 30m cron); error logging; **ntfy** `/backup` alert on final failure |
| **Scheduling** | Systemd timer: `timeout 1800 /usr/local/bin/{service}-backup` |

### Implementation References
- **Zomboid:** `/usr/local/bin/zomboid-backup` (canonical failsafe implementation) — see [`services/zomboid/project-zomboid.md`](../services/zomboid/project-zomboid.md).
- **Sumænimá:** Mount `/srv/data/sumaenimahub/backup` → `/mnt/BACKUP/sumaenima-server-kavure`.

### Onboarding a New Service to the Off-Box Standard
1. Create target directory on NAS + add export line to `/etc/exports` (psicopompo) + execute `exportfs -arv` + permit ports `2049/111` in UFW for client Tailscale IP.
2. On client node: Create `offbox` directory + append entry to `/etc/fstab` (standard options) + mount filesystem.
3. Adapt failsafe script template (based on `zomboid-backup`) for the service (source and destination paths).
4. Configure systemd timer with execution timeout + ntfy alert integration.
5. Document additions in `backups/strategy.md`, [`network/nfs.md`](../network/nfs.md), and service documentation.

## Scope of Backups

### Psicopompo
- Docker volumes (Crafty — **pending complete migration** to kavure; StênioBOT/Umami already migrated)
- Docker configurations (compose files, environment templates)
- Obsidian Vault (synchronized via Syncthing + nightly snapshot)
- **Desktop Configurations (21/09/2026):** `~/.config/hypr`, `~/.config/noctalia`, `~/.config/environment.d`, `~/.config/steam-launch-options`, `~/.local/state/noctalia`. Mirrored via `config-backup` → `/mnt/BACKUP/configs-homelab/psicopompo/` (git → GitHub `MNEMOCINE-CONFIGS` + restic + Google Drive). ⚠️ **snapper does NOT cover `~/.config` — verified 19/10/2026:** it lives on the `@home` subvolume (`nvme0n1p2[/@home]`, device re-measured 2026-12-04 with `findmnt /home`) while the snapper configs cover `/` (`root`), `/mnt/NVME_PCI` (`nvme`) and `/mnt/BACKUP` (`backup`) only, and btrfs snapshots do not cross subvolumes. Instant file rollback therefore comes from the mirror/restic, not from snapper.

### Ybytu
- AdGuard Home configuration (`/var/lib/docker/volumes/adguard_conf/_data/AdGuardHome.yaml`) — **mirrored via `config-backup` since 06/10/2026**
- Homepage dashboard configuration (Docker volumes)

### Ybyra
- Edge configurations (Nginx reverse proxy and compose files)

### Kuaray
- Multimedia libraries (Navidrome, Lidarr) — audio media consolidated on psicopompo since 06/08 (`/mnt/BACKUP/media/`)
- Miracena stack database dumps (n8n + MariaDB + the Frappe platform site, same `miracena-backup` job and health stamp)

### Kavure
- **Project Zomboid (Active):** Daily off-box mirror (05:15, `zomboid-backup` via `hl-zomboid-backup.timer`) targeting psicopompo `/mnt/BACKUP/zomboid-server-kavure/daily/`
- **Valheim (Active since 09/09/2026):** Daily off-box mirror (05:30, `valheim-backup` via `hl-valheim-backup.timer`) targeting `/mnt/BACKUP/valheim-server-kavure/daily/worlds_local/`
- **Sumænimá (`sae-core`):** Daily automated backup via sentinel daemon (Borg + pg_dump) to NFS `/mnt/BACKUP/sumaenima-server-kavure/`
- **Monitoring (Active since 13/09/2026):** Daily off-box snapshot (05:15, `monitoring-backup`) capturing Prometheus TSDB snapshots + Loki/Grafana to `/mnt/BACKUP/monitoring-server-kavure/daily/`
- **General Coverage:** `config-backup` mirrors **entire `/srv/data` directory** to NAS (git + restic). Excluded items (`zomboid/data`, `minecraft`, `sumaenimahub`) maintain independent off-box backup pipelines.

### Stenio hub ledger (kavure) — 5.9.0 / schema 2 gate (2026-12-05)

Engine 5.9.0 raises `SCHEMA_VERSION` from 1 to 2 and migrates `hub.db` **in place** on the first start
(`governance/stenio/src/hub/store.rs:352-375`: one `BEGIN IMMEDIATE`, `ALTER TABLE results ADD COLUMN lesson`,
new unique claim index, `PRAGMA user_version=2`; **no pre-migration snapshot is taken**). From the commit on,
every 5.8.1 binary refuses the ledger. Measured on a throwaway copy with `user_version=2`: `hub status` and
`hub audit` both exit **3** with `{"code":"store_unavailable","message":"ledger schema 2 is newer than this
engine (1); update stenio"}`. The rollback of 5.9.0 is therefore **restore the snapshot *and* the 5.8.1
binary**, never a binary swap alone.

| Artefact | Path on kavure | Measured 2026-12-05 00:38Z |
|---|---|---|
| Live ledger | `/srv/data/stenio-hub/state/hub.db` | 3,715,072 B, `user_version` **1**, 11,001 events |
| Fresh proven snapshot | `backup/hub-20261205T003805015Z.db` | 3,706,880 B, sha256 `c703205a…`, 11,001 events, export 11,001 lines |
| Engine for that schema | `backup/stenio-5.8.1` | 20,224,128 B, sha256 `85007a3e…`, `--version` → `stenio 5.8.1` |
| Off-host copy | `/mnt/BACKUP/configs-homelab/kavure/data/stenio-hub/backup/` (15 `hub-*.db` + exports + engine) | 11,001 events, sha256 `c703205a…`, both sides 2026-12-04 22:2x BRT — see below |
| Signer file the audit needs | `/etc/stenio-hub/owner-signers.toml` | 1,170 B, sha256 `f4e5cc0a…`, **not inside the snapshot** (GB-634) |

**Proof of restore — measured, not "the backup ran".**
- `stenio hub backup --out <dir>` printed `events: 11001`, `restore_test: audit ok`, `pruned: 0` (5.8.1 has
  no `shrink` field; the JSON is `ok/file/events/restore_test/pruned`).
- The snapshot copied to `/tmp` and opened with `sqlite3`: `PRAGMA integrity_check` → `ok`,
  `PRAGMA user_version` → `1`, `SELECT count(*) FROM events` → **11001**, seq 1…11001 with 11001 distinct
  hashes, head `seq 11001 / hash 18020ea0…`.
- 5.8.1 against that copy: `hub audit --json` → `{"chain":true,"events":11001,"ok":true,"problem_count":0}`;
  `hub status` exit 0.
- The off-host artefact restored on psicopompo: copy of `latest.snapshot` → integrity `ok`, `user_version` 1,
  9,413 events, `audit ok`.
- Trap from `stenio-troubleshooting.md` §14 confirmed and undone: the diagnostic run rewrote
  `state/hub.db.backup.json`; the pre-run bytes were put back and verified identical (sha256 `f8460393…`).

**Rollback: schema 2 → schema 1 (run on kavure).**
```bash
sudo systemctl stop stenio-hub
sudo mv /srv/data/stenio-hub/state/hub.db /srv/data/stenio-hub/state/hub.db.schema2-$(date -u +%Y%m%dT%H%M%SZ)
sudo rm -f /srv/data/stenio-hub/state/hub.db-wal /srv/data/stenio-hub/state/hub.db-shm
sudo cp /srv/data/stenio-hub/backup/hub-20261205T003805015Z.db /srv/data/stenio-hub/state/hub.db
sudo chown stenio-hub:stenio-hub /srv/data/stenio-hub/state/hub.db && sudo chmod 0600 /srv/data/stenio-hub/state/hub.db
sudo install -m0755 -o root -g root /usr/local/lib/stenio-hub/stenio.prev-5.8.1 /usr/local/lib/stenio-hub/stenio
sudo -u stenio-hub env STENIO_HUB_DB=/srv/data/stenio-hub/state/hub.db /usr/local/lib/stenio-hub/stenio hub audit --json
sudo sqlite3 -readonly /srv/data/stenio-hub/state/hub.db "PRAGMA user_version; SELECT count(*) FROM events;"
sudo systemctl start stenio-hub && systemctl is-active stenio-hub
```
Step 5 (`audit ok`, `user_version` = 1) is the gate: never start the service on an unproven restore. When
`stenio.prev-5.8.1` is missing (rollout refused, or a second rollout overwrote it), `install` the copy kept in
`backup/stenio-5.8.1` instead. Clients must go back too — a 5.9.0 client sends receipts the 5.8.1 server refuses
as `incomplete_receipt`, and answers `server_outdated`: `~/.local/bin/stenio.prev-5.8.1` over
`~/.local/bin/stenio` on kavure/kuaray/ybytu (on kavure the file did not exist before the rollout — delete it),
and `docker tag stenio-sentinel:prev-5.8.1` + `docker compose up -d` for `miracena-stenio` on kuaray.
`stenio release-engine` has no `--rollback` flag, so this is a manual procedure.

**What the proof does not cover.**
- It proves the file restores, not that the service serves: no client/token test ran against a restarted ledger.
- Everything after event 11,001 is lost by a rollback (the ledger was at 11,046 by 01:00Z); the snapshot is a
  point in time, and a rollback after a day of work costs that day.
- It covers **schema 1 only**. A schema-2 snapshot can only be audited by 5.9.0+, and 5.9.0 opening a schema-1
  snapshot migrates it, so "restore then read" is never read-only with the new binary.
- The audit needs `/etc/stenio-hub/owner-signers.toml`: a rebuilt host that restores the DB without that exact
  file fails the restore test (GB-634).
- **The off-host copy is 15 snapshots now, not one file (fixed 2026-12-04).** `config-backup` excluded `*.db`,
  so the proven snapshots never left kavure and only the timer's third `ExecStart` (`cp` newest `hub-*.db` →
  `latest.snapshot`) produced something the mirror carried. Since 2026-12-04 the script carries
  `stenio-hub/backup/hub-*.db` and keeps `stenio-hub/state/hub.db*` out (a copy of the live WAL database lost
  every row in a measured probe). Proof that day: `hub-20261205T003805015Z.db` sha256 `c703205a…` and 11,001
  export lines on both sides, 132 MiB of snapshot set in the mirror. The two days of staleness before that
  (9,413 events of 2026-12-02) came from the 03 and 04 Dec 04:30 runs failing `backup_invalid` on a grant-signer
  audit — the snapshots and `latest.snapshot` were fine, the signer file was not (§14). What travels, why and
  the alert criterion: [`config-backup.md`](config-backup.md) §What the ledger backup carries off-host.
- Snapshot vs live counts had to be compared by hand: `hub backup` reports no shrink (GB-598).

## Recommendations & Architecture Review

### Completed Milestones (09/08/2026)
1. ✅ **Canonical configuration backups** established across 5 nodes — `config-backup.md`
2. ✅ **Btrfs snapshots** active on all psicopompo drives (snapper) — `snapshots-psicopompo.md`
3. ✅ **restic incremental history** for configurations and vault (14d/8w/6m retention, weekly integrity check)
4. ✅ **etckeeper** tracking `/etc` versioning across all hosts to bare git repositories on NAS — ⚠️ see the correction below (2026-12-04)
5. ✅ Private GitHub repository `mnemocine` mirroring configurations
6. ✅ Centralized secrets store via SOPS/age; plaintext credentials purged from documentation

> **Freshness correction (2026-12-04, HB-551).** Item 4 no longer holds. Each host still commits `/etc`
> locally (`sudo git -C /etc log -1`: psicopompo `251c812` 2026-12-04 02:33, kavure `059e60b` 2026-12-02 20:16,
> ybyra `cc46058` 2026-12-03 00:21), but `/usr/local/bin/etckeeper-push` swallows the push
> (`git push origin "$BR" >/dev/null 2>&1 || true`) and then logs `push ok` unconditionally, so every bare
> repository in `/mnt/BACKUP/repos/git/etckeeper-*.git` is still at 2026-08-09/10, about 116 days behind. On
> kuaray the NAS tip `dfefc96` is not an ancestor of local `HEAD` (`git merge-base --is-ancestor dfefc96 HEAD`
> → exit 128, invalid object), so the push is rejected as non-fast-forward. Local `/etc` history was not
> affected; the NAS copy, which is the backup, is frozen.

> **Resolved 2026-12-04 20:22 BRT — and the cause above was wrong.** `dfefc96` was never a non-fast-forward: `exit 128` was `fatal: Not a valid commit name`, i.e. the object did not exist in that local repository (never fetched), not a failed ancestry test — with the bare repository at hand, `git merge-base --is-ancestor dfefc96 HEAD` on kuaray returns **0**. The real cause was environmental and silent: systemd runs the unit with `HOME` set to the empty string, so `git config --global --add safe.directory` failed (`fatal: $HOME not set`), git read `/.gitconfig`, and every push aborted with `fatal: detected dubious ownership in repository` because the bare repos are owned by `edu:edu` while the unit runs as root. The script now exports `HOME`, passes `-c safe.directory` per command, fails loudly and asserts the NAS tip equals `HEAD` (details and rollback in [`config-backup.md`](config-backup.md)). ybyra's orphan 2026-08-10 lineage was joined with a merge commit (`0df262a`), not a force push (`GATE-HISTORY` denies it to agents). Tips at 20:16–20:22 BRT: psicopompo `8591d74`, kavure `748de35`, kuaray `6be8198`, ybyra `0df262a`.

### Pending Action Items
1. **Off-site backup (3-2-1 Rule):** Google Drive 5TB synchronization via rclone (configurations + vault + repositories)
2. **Monthly recovery drills** and quarterly `restic check --read-data` executions — see `backup-rituals.md`
3. **Off-host cold backup of the age keys** — **pending** (the key is **not** in KeePassXC today). Since 2026-10-13 the store also decrypts with the **kavure** age key (2nd recipient), which already covers a **single-host** loss; the cold copy (KeePassXC / offline USB / paper / hardware key) is what covers losing **both** hosts — see [`recovery/psicopompo-loss.md`](../recovery/psicopompo-loss.md) §2 G1 · HB-064
4. **Push telemetry monitoring in Uptime Kuma** tracking backup health stamps
5. **End-to-end recovery playbooks** testing full restorations for Zomboid, Minecraft, sae-core, and host configurations

## Utility Commands

```bash
# Docker volume backup
docker run --rm -v steniobot_valkey:/volume -v /backup:/backup alpine \
  tar czf /backup/valkey-$(date +%F).tar.gz -C /volume .

# Docker volume restore
docker run --rm -v steniobot_valkey:/volume -v /backup:/backup alpine \
  tar xzf /backup/valkey-2026-06-01.tar.gz -C /volume
```
