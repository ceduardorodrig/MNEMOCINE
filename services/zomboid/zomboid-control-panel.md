---
tags: [homelab, service, zomboid-panel, gaming]
---

# Zomboid Control Panel

Web administration interface for the **Project Zomboid** dedicated server.

**Project Repository:** [fpsacha/zomboid-control-panel](https://github.com/fpsacha/zomboid-control-panel) (MIT License, actively maintained for Build 42)  
**Deployment Mode:** **All-in-One (`v2026.12.4`) + `zomboid-panel-updater` sidecar** (migrated 2026-12-19; Watchtower explicitly disabled via `com.centurylinklabs.watchtower.enable=false`)  
**Host Node:** kavure  
**Access Channel:** Tailscale mesh exclusive (`100.124.146.77:3001`)  

## Core Capabilities

- **Full Lifecycle & SteamCMD** — Start, stop, restart (`stop_grace_period: 120s`), wipe, and SteamCMD game updates directly from the Web UI.
- **Server Telemetry & Console** — Live uptime, connected players, host/JVM memory graphs, and interactive Source RCON terminal.
- **Workshop Mod Manager** — Steam Collection import, conflict scanner, dependency-based load-order sorting, and **Mod Auto-Restart** (`delayIfPlayersOnline=true` + immediate restart when empty).
- **Backup Management** — Scheduled world archives (`onlyWhenOnline=true`) with snapshot preview and point-in-time restore.
- **In-Game World Features** — Live Knox County map, weather/events, chunk cleaner, Discord bot, and PanelBridge (Steam Workshop delivery supported on Build 42.23+, keeping `DoLuaChecksum=true` possible unless ZombieBuddy is used).

## Deployment on kavure

Deployed via Docker Compose at `/srv/data/zomboid/build/ctx/docker-compose.yml` (project `zomboid-panel`, verified 2026-12-19). `zomboid-panel-updater` preserves `docker-compose.yml` on UI updates (do **not** blindly re-run upstream `bootstrap.sh`, which overwrites it):

- **Panel container (`zomboid-panel`):** `zomboid-panel-allinone:latest`, `healthcheck.start_period: 900s` (safe for `autoheal` during SteamCMD downloads), Watchtower opted out.
- **Ports:** `100.124.146.77:3001:3001` (Tailscale-only Web UI), `16261-16262/udp` (gameplay); RCON `27015/tcp` stays container-internal.
- **Updater sidecar (`zomboid-panel-updater`):** Internal Compose network only (`3100/tcp`, **never** published to host), token-authenticated (`PANEL_DOCKER_UPDATER_TOKEN` in `0600` `.env`).
- **Bind Mounts:**
  - `/srv/data/zomboid/panel-data:/app/data` and `/srv/data/zomboid/panel-logs:/app/logs` (excluded from `/etc/config-backup.conf`)
  - `/srv/data/zomboid/pz-server:/pz-server` (Build 42 dedicated server install)
  - `/srv/data/zomboid/data:/zomboid` (saves, INI/Sandbox configs, and `backups/` mirrored off-box by `hl-zomboid-backup.timer`)
  - `/srv/data/zomboid/pz-servers:/pz-servers` (extra instances)
- **Access:** `http://100.124.146.77:3001` or `http://kavure.chimaera-heptatonic.ts.net:3001` (`CORS_ORIGINS` configured in `.env`).

## PanelBridge Lua Extension

- Server-side Lua extension for actions beyond standard RCON (teleportation, healing, live mod settings, inventory/events).
- On Build 42.23+, prefer **Steam Workshop delivery** (`Settings -> PanelBridge`), which allows keeping `DoLuaChecksum=true` (unless client bytecode mods such as ZombieBuddy/Project Viewpoint are enabled).

## See Also
- [`project-zomboid.md`](project-zomboid.md) — Dedicated server specification
- [`season2-blueprint.md`](season2-blueprint.md) — Season 2 living blueprint (mods, Sandbox, B42 best practices)
- [`../../servers/kavure.md`](../../servers/kavure.md) — Kavure node specification
