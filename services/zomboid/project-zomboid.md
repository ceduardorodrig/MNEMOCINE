---
tags: [homelab, service, zomboid, gaming]
---

# Project Zomboid — Dedicated Server Specification

Dedicated server deployment for **Project Zomboid (Build 42)**.

**Current Host:** kavure (**Docker All-in-One** — `zomboid-panel-allinone:latest` [`fpsacha/zomboid-control-panel` `v2026.12.4`] + `zomboid-panel-updater`, migrated 2026-12-19)  
**Legacy Container Stack (Decommissioned 2026-12-19):** Separate `danixu86/project-zomboid-dedicated-server` + CLI wrappers (`zomboid-{start,stop,restart,status,save,update,ctl}`, `zomboid-playercount`, `hl-zomboid-restart.timer`) dismantled in favor of 100% Web UI management.  
**Previous Host:** psicopompo (LinuxGSM) — **DECOMMISSIONED** (systemd units, users, and cron triggers purged 2026-08-06; see [`zomboid-psicopompo-handoff.md`](zomboid-psicopompo-handoff.md))  

## Overview

- **Build Version:** Build 42 (**public / stable**, installed via SteamCMD inside ZCP All-in-One; `buildid=27379959`, verified 2026-12-19)
- **Orchestration:** **Docker Compose** on kavure (`/srv/data/zomboid/build/ctx/docker-compose.yml`, project `zomboid-panel`)
- **Network Ports:** `16261-16262/udp` (gameplay/direct), internal RCON `127.0.0.1:27015/tcp` inside container (not published on host), `100.124.146.77:3001/tcp` (Tailscale-only ZCP Web UI)
- **Season 2 Blueprint:** See [`season2-blueprint.md`](season2-blueprint.md) for active gameplay, mod curation, and B42 MP tuning
- **Management Portal:** Zomboid Control Panel All-in-One (see [`zomboid-control-panel.md`](zomboid-control-panel.md))

## Filesystem Layout on Host (kavure)

| Component | Filesystem Path | Container Target |
|---|---|---|
| Stack Definition & `.env` | `/srv/data/zomboid/build/ctx/` | `docker-compose.yml` + `.env` (`0600`, preserved across UI updates) |
| Updater Build Source | `/srv/data/zomboid/build/source/` | `/build/source` (in `zomboid-panel-updater`) |
| Save Data, Config & Backups | `/srv/data/zomboid/data/` | `/zomboid` (backups in `data/backups/`) |
| Dedicated Server Binaries | `/srv/data/zomboid/pz-server/` | `/pz-server` (SteamCMD Build 42 install + `ProjectZomboid64.json`) |
| Extra Multi-Server Instances | `/srv/data/zomboid/pz-servers/` | `/pz-servers` |
| Panel Database & Logs | `/srv/data/zomboid/panel-{data,logs}/` | `/app/data`, `/app/logs` (excluded from `config-backup`) |
| Off-Box NAS Backup Mount | `/srv/data/zomboid/offbox/` | NFSv4 mount from `psicopompo:/mnt/BACKUP/zomboid-server-kavure` |

## Lifecycle Management (100% ZCP Web UI)

Since 2026-12-19, the game server runs natively inside the `zomboid-panel` All-in-One container (`stop_grace_period: 120s`, clean `SIGTERM` save+quit). All legacy `/usr/local/bin/zomboid-*` wrappers, `zomboid-playercount`, and `hl-zomboid-restart.timer` were removed.

| Capability | Execution Standard |
|---|---|
| Start / Stop / Restart / Save / Console / RCON | ZCP Web UI (`http://100.124.146.77:3001`) |
| Game Binary Updates (SteamCMD) & Wipes | ZCP Web UI (`/steam-update`, `/delete-files`, Chunk Cleaner) |
| Workshop Mod Updates & Auto-Restart | ZCP `modChecker` (`delayIfPlayersOnline=true`, immediate restart when empty) |
| Mandatory Daily Restart | ZCP Scheduler (`05:00 BRT`, 5-minute in-game warning) |
| Panel Self-Updates | ZCP UI (`zomboid-panel-updater` sidecar; Watchtower opted out via `com.centurylinklabs.watchtower.enable=false`) |
| Off-Box NAS Backup Mirror | Host `hl-zomboid-backup.timer` (`05:15 BRT`) -> `/usr/local/bin/zomboid-backup` (stamps `/srv/health/zomboid-backup-last-ok`) |
| Homepage Status Probe | Host `hl-zomboid-health.service` (`100.124.146.77:9098`, Valve `A2S_INFO` UDP `127.0.0.1:16261`) |

Manual Docker stack equivalent on `kavure`:
```bash
cd /srv/data/zomboid/build/ctx
docker compose --env-file .env -f docker-compose.yml ps
docker compose --env-file .env -f docker-compose.yml logs -f panel
```

### JVM Memory Management (ZGC Tuning)

Configured inside `/srv/data/zomboid/pz-server/ProjectZomboid64.json` (verified 2026-12-19):
- `-XX:+UseZGC`: Low-pause collector (default in B42).
- `-Xms2g -Xmx6g`: Leaves ~6 GB headroom for OS/off-heap on 12 GB `kavure`.
- `-XX:SoftMaxHeapSize=4g`: Targets <= 4 GB heap during normal play, bursting up to 6 GB during peak hordes.
- `-XX:+ZUncommit -XX:ZUncommitDelay=60`: Returns unused heap pages back to the host OS after 60s.

> Note: A SteamCMD `validate` upgrade resets `ProjectZomboid64.json`; re-verify these ZGC flags after binary updates.

## Compressed RAM Swap (zram)

Kavure utilizes compressed in-memory swap (**zram**) exclusively, avoiding disk-bound swap file latency:
- Block device: `/dev/zram0` (11.5 GB allocated, 100% of physical RAM capacity).
- Compression algorithm: `zstd`.
- Traditional on-disk `/swap.img` was deactivated and deleted on 2026-08-06.

## Backup & Disaster Recovery Architecture

- **Off-Box NAS Mirror (Primary):** `zomboid-backup` triggers at **05:15 BRT** (`hl-zomboid-backup.timer`), synchronizing daily zip archives from `/srv/data/zomboid/data/backups/` to the primary NAS over NFS (`/srv/data/zomboid/offbox/daily/` -> psicopompo `/mnt/BACKUP/zomboid-server-kavure/`).
  - Strict failsafe: TCP port 2049 reachability probe, empty-source guard (preserves `offbox/daily/` when no local zips exist yet), `/srv/health/zomboid-backup-last-ok` Prometheus stamp, and ntfy alerts (`/backup`) on failure.
- **Local Control Panel Backups:** ZCP generates rolling world archives on schedule with `onlyWhenOnline=true` (skipping backups while the server is stopped) and 7-day retention.

## Dashboard Status (Homepage)

The tile uses a **`siteMonitor`** on the native **`zomboid-health`** endpoint (`http://kavure:9098`). Updated on 2026-12-19 (`v2.0.0`) to send a Valve `A2S_INFO` UDP query (`0x41` challenge → `0x49` info reply) to `127.0.0.1:16261`, avoiding both `docker-proxy` TCP false positives (so `27015/tcp` stays container-internal) and `PauseEmpty=true` Lua tick pauses. Verified returning `200 up` live from the `homepage` container. See [`zomboid-health`](../zomboid-health.md) and [`homepage.md`](../homepage.md).

## See Also
- [`season2-blueprint.md`](season2-blueprint.md) — Season 2 living blueprint (mods, Sandbox settings, B42 best practices)
- [`living-hordes-scenario.md`](living-hordes-scenario.md) — Secret 30-year Living Hordes seasonal & ecological scenario (admin reference)
- [`zomboid-health`](../zomboid-health.md) — native HTTP status endpoint for the Homepage tile
- [`../../servers/kavure.md`](../../servers/kavure.md) — Kavure dedicated services node profile
- [`zomboid-control-panel.md`](zomboid-control-panel.md) — Web administration interface
- [`onboarding.md`](onboarding.md) — Player onboarding guide
