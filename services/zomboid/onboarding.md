---
tags: [homelab, service, zomboid, tutorial]
---

# Project Zomboid — Player Onboarding Guide

Connection and onboarding guide for the **VaiMorreSim** dedicated Project Zomboid server hosted on kavure.

> Tailnet exclusive access (`Public=false`, `Open=true`) — all players connect over Tailscale to `100.124.146.77:16261` (updated 2026-12-19 for Season 2).

## Connection Parameters

| Parameter | Configuration |
|---|---|
| Server Name | `VaiMorreSim` (`pzserver`) |
| Tailnet IP | `100.124.146.77` |
| Port | `16261` (UDP) |
| Join Password | None (Tailscale-gated; admin credentials rotated in SOPS `ZOMBOID_ADMINPASSWORD`) |
| Max Players | 15 |
| Game Branch | Build 42 (`42.23.0`, **public / stable**) |
| Active Mods | **162 Workshop items / 193 Mod IDs** (curated Season 2 pack + ZCP PanelBridge `3809901056`) |

## Joining the Server

1. Create a free account at `https://tailscale.com`, install the Tailscale client, and ask the host to share `kavure` to your Tailscale email.
2. Launch Project Zomboid -> **Options -> Audio** -> enable **VOIP**, select your microphone, and bind **Push-to-Talk** (required for 3D proximity chat and radios).
3. Select **Join** -> **Enter IP** -> `100.124.146.77` (Port `16261`), accept the Workshop mod download prompt, and pick **`Aleatorio (Knox County)`** on spawn.

> **Maintenance & Mod Updates:** Automated restarts and Workshop mod updates are managed 100% by **Zomboid Control Panel** (1 daily mandatory restart at **05:00 BRT** with a 5-minute warning, plus automatic mod-update restarts that wait up to 60 minutes if players are online or restart immediately when empty).

## Web Administration (100% ZCP)

- **Web Dashboard:** `http://100.124.146.77:3001` or `http://kavure.chimaera-heptatonic.ts.net:3001` (Start/Stop/Restart, SteamCMD updates, Mod Manager, live map, backups, RCON console, scheduler, and UI self-updater).
- **First Admin Login (Living Hordes):** On the first in-game admin login after a fresh wipe, configure the **Living Hordes** (`ZombieMigration`) initial setup prompt to initialize map-wide horde migration.
- **Admin Roles:** Permissions persist inside `players.db`.

## See Also
- [`season2-blueprint.md`](season2-blueprint.md) — Season 2 gameplay settings & modpack curation
- [`project-zomboid.md`](project-zomboid.md) — Dedicated server architecture
- [`zomboid-control-panel.md`](zomboid-control-panel.md) — Web administration console
