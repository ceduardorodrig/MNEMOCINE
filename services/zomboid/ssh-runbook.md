---
tags: [homelab, service, zomboid, tutorial]
---

# Project Zomboid — SSH Operations Runbook

Operational and maintenance procedures for the dedicated **Project Zomboid (Build 42)** server on kavure via SSH. Canonical architecture: [`project-zomboid.md`](project-zomboid.md).

> **Updated 2026-12-19 (All-in-One Migration):** Routine server operations (Start / Stop / Restart / Save / SteamCMD Updates / Mod Management / Wipes / Backups / Panel Updates) now run **100% through Zomboid Control Panel** (`http://100.124.146.77:3001`). Legacy CLI scripts (`zomboid-{start,stop,restart,status,save,update,ctl}`, `zomboid-playercount`, `hl-zomboid-restart.timer`) were dismantled. Use SSH only for host-level Docker/backup troubleshooting.

## Access Endpoint

```bash
tailscale ssh kavure@kavure
```

## Host-Level Docker Operations (`/srv/data/zomboid/build/ctx/`)

```bash
cd /srv/data/zomboid/build/ctx
docker compose --env-file .env -f docker-compose.yml ps
docker compose --env-file .env -f docker-compose.yml logs -f --tail 100 panel
docker stats --no-stream zomboid-panel zomboid-panel-updater
```

> Do **not** blindly re-run upstream `bootstrap.sh`, which overwrites `docker-compose.yml`. UI updates via `zomboid-panel-updater` preserve `docker-compose.yml` intact.

## Remaining Host Utilities & Systemd Units

| Utility / Unit | Function |
|---|---|
| `hl-zomboid-backup.timer` (`05:15 BRT`) | Runs `/usr/local/bin/zomboid-backup` -> NFS mirror of `/srv/data/zomboid/data/backups/` to `psicopompo:/mnt/BACKUP/zomboid-server-kavure/daily/` + stamps `/srv/health/zomboid-backup-last-ok` |
| `hl-zomboid-health.service` (`:9098`) | Native Rust HTTP status probe for Homepage (see [`zomboid-health.md`](../zomboid-health.md)) |

## Live Diagnostics & Log Inspection

```bash
# PanelBridge Workshop status (live game telemetry & player count)
cat /srv/data/zomboid/data/mod_storage/zcpb/panelbridge/pzserver/status.json.txt

# Check game server boot & Lua errors
grep -c "STACK TRACE" /srv/data/zomboid/data/server-console.txt
grep -iE "SERVER STARTED|PanelBridge|Workshop:" /srv/data/zomboid/data/server-console.txt | tail -n 20

# Network sockets (panel tailnet-only :3001, game UDP 16261-16262)
ss -lunpt | grep -E '16261|16262|3001|9098'
```

## Secrets (SOPS)

Retrieve credentials on `psicopompo` without storing plaintext files on disk:

```bash
/mnt/NVME_PCI/secrets/sops-decrypt.sh ZOMBOID_ADMINPASSWORD
/mnt/NVME_PCI/secrets/sops-decrypt.sh ZOMBOID_RCONPASSWORD
/mnt/NVME_PCI/secrets/sops-decrypt.sh ZOMBOID_PANEL_ADMIN_PASSWORD
```

## See Also
- [`project-zomboid.md`](project-zomboid.md) — Dedicated server specification
- [`zomboid-control-panel.md`](zomboid-control-panel.md) — Web administration console
- [`season2-blueprint.md`](season2-blueprint.md) — Season 2 gameplay & modpack blueprint
- [`../../servers/kavure.md`](../../servers/kavure.md) — Hosting server node profile
