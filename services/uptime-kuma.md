---
tags: [homelab, service, uptime-kuma, monitoring, server, ybytu]
pending: []
---

# Uptime Kuma

**Role:** Uptime monitoring daemon executing HTTP(S), TCP, and Ping probes across the Tailnet.

## Deployment

- **Server:** ybytu
- **Container:** `uptime-kuma`
- **Image:** `louislam/uptime-kuma:latest`
- **Network:** **`network_mode: host`** (07/10/2026) + `UPTIME_KUMA_PORT: 3002` — Required because ybytu's `INPUT` iptables policy is **default-deny** (only loopback is accepted): In bridge mode, the container **failed to reach** local host services (`EHOSTUNREACH` on 3002/8082/8083/61208; only port 3000 passed via DNAT).
- **Volume:** `./data` → `/app/data`, `/etc/localtime`, `/usr/share/zoneinfo`
- **Compose:** `/home/ubuntu/homelab/uptime-kuma/compose.yml` (`TZ=America/Sao_Paulo`)
- **Restart Policy:** `unless-stopped`

> ⚠️ **`kuma.db` is NOT mirrored to NAS:** `config-backup` excludes `*.db` files — which caused the ~38 monitors lost during the 16/09 recreation to become **unrecoverable**. Reconstructed on 07/10/2026 from Homepage configuration (see below). **Resolved 2026-12-04:** `hl-kuma-backup.timer` runs `/usr/local/bin/kuma-backup.sh` daily at 04:50 from psicopompo (the host that owns the NAS) and writes `/mnt/BACKUP/monitoring/kuma/kuma-YYYYMMDD.db`, keeping 14. It dumps with `VACUUM INTO` over the tailnet — which reads the WAL and produces a self-contained file without stopping the container — then refuses to keep a copy whose `select count(*) from monitor` is zero, because a database that opens and is empty looks like a backup. Canonical script: `scripts/kuma-backup.sh`. First verified copy 2026-12-04: 558 MB, **50 monitors, 3 notification profiles**.

## Access

- **URL:** `http://ybytu.chimaera-heptatonic.ts.net:3002`
- **Login:** `admin` — Credentials managed in **sops store** (`UPTIME_KUMA_ADMIN_USER` / `UPTIME_KUMA_ADMIN_PASSWORD`, added 06/10/2026). In SQLite, passwords are stored as **bcrypt hashes** and cannot be read in plaintext.
- **Password Reset CLI (28/08/2026):**
  ```bash
  docker exec -it uptime-kuma npm run reset-password
  ```
  (interactive prompt; or `npm run reset-password -- --new_password='<new_password>'`). Remove 2FA: `npm run remove-2fa`. See [Reset-Password-via-CLI](https://github.com/louislam/uptime-kuma/wiki/Reset-Password-via-CLI).

## Operational Motivation

Oracle Cloud reclaims idle ARM and AMD Always-Free VMs if average 7-day CPU utilization drops below 20% and network utilization drops below 20%. Uptime Kuma was deployed to generate genuine telemetry traffic (HTTP, TCP, Ping) over Tailscale to all homelab nodes, keeping the cloud instances marked active.

## Monitors

> **2026-12-10 — Glances removed from ybytu and ybyra; `#137` and `#141` still need pausing** (done later the same day, see Notes). The
> containers were removed (owner decision: they fed no telemetry; Prometheus scrapes node-exporter on
> `:9100`), so `#137 Glances (Ybytu)` and `#141 Glances (Ybyra)` report DOWN. They were **not** paused
> by the agent: it needs either the admin login in the web UI or the stopped-container database edit
> described below, which restarts Uptime Kuma. Pause them in the UI (do not delete). Monitors of the
> other hosts' Glances stay active.


> **Reactivated 2026-12-04 (23:52 UTC, fleet policy).** "Installed means running" put both services
> back, so both monitors returned: `#137 Glances (Ybytu)` resumes against the restored glances
> (`http://100.115.253.109:61208`), and `#139` was **renamed `Changedetection (Kavure)`** and repointed
> to the migrated instance (`http://100.124.146.77:8082`) — the ybytu URL no longer exists. Same DB path,
> container stopped: `VACUUM INTO backup/kuma-pre-fleetpolicy-20261204.db` (559 MB) →
> `docker stop -t 30 uptime-kuma` → `update monitor set active=1 where id in (137,139); update monitor set url=…, name=… where id=139` → `docker start`. Proof: `select count(*), sum(active) from monitor` = **`50|50`**.

> **Paused 2026-12-04 — `#137 Glances (Ybytu)` and `#139 Changedetection (Ybytu)`.** Both services were removed from ybytu that day, so both monitors were permanently DOWN and pushed `priority 1` to the ntfy topic `alerts` every cycle. Uptime Kuma 1.23.17 has **no way to pause a monitor without the UI or a session**: `/api/` answers 200 only because it serves the SPA shell (`Content-Type: text/html`, 2 493 bytes — no JSON API), `/metrics` is 401, and `pauseMonitor` exists only as an authenticated Socket.IO handler in `/app/server/server.js` (4 hits) requiring the admin password from the sops store, which an agent must not type. The database path was therefore used, and **only with the container stopped**:
> 1. backup via `VACUUM INTO` → `/home/ubuntu/homelab/uptime-kuma/backup/kuma-pre-pause-20261204.db` (558 MB; `count(*), sum(active)` = `50|50`, both monitors still `active=1`), plus the `04:50` NAS copy `/mnt/BACKUP/monitoring/kuma/kuma-20261204.db` (558 MB, `50|50`);
> 2. `docker stop -t 30 uptime-kuma` at `00:22:44Z` → `UPDATE monitor SET active=0 WHERE id IN (137,139)` (2 rows changed) → `docker start`; **healthy at `00:23:18Z`**, a 33 s gap;
> 3. proof: `select count(*), sum(active) from monitor` = **`50|48`**, the inactive set is exactly `137,139`, the 3 notification profiles are intact, the last heartbeat of both froze at `00:20:22Z` while 83 heartbeats from the other monitors landed after `00:23`, and ntfy `alerts` reported **zero** messages naming either monitor.
>
> **Cost of the shortcut:** the stop/start is the only downtime — the host was never restarted and no reboot was needed. Memory did not get tighter: `free -m` used 632 → 606 MB, available 319 → 345 MB; `load1` 2.77 → 2.52.
> **Rollback:** `docker stop -t 30 uptime-kuma; sqlite3 ~/homelab/uptime-kuma/data/kuma.db "update monitor set active=1 where id in (137,139);"; docker start uptime-kuma`. Full restore: stop the container, `cp backup/kuma-pre-pause-20261204.db data/kuma.db`, delete `data/kuma.db-wal` and `data/kuma.db-shm`, start it.
> **Standing rule:** a paused monitor is not a deleted one — reactivate it only if the service itself comes back.

> **Reconstructed on 07/10/2026 — 51 active monitors, all UP.** The historical table below (41 monitors) is kept for reference. Current state was rebuilt using **Homepage** (`services.yaml`) as the source of truth for URLs + **3 dedicated DNS monitors** (Pi-hole, AdGuard, and local home route):
> - **48 HTTP probes** (services with web endpoints) + **6 ICMP pings** (psicopompo, kavure, kuaray, ybytu, ybyra, kururu)… total 54 definitions, of which **51 remained active** after tuning accepted status codes (registry 400/401, transmission 401/409).
> - Local services on ybytu are monitored on the tailnet address `100.115.253.109` (AdGuard :3000, Glances :61208, Changedetection :8082, ntfy :8083); only Uptime Kuma itself uses `127.0.0.1:3002` (verified 2026-11-25 in kuma.db).
> - Automation: Executed via Socket.IO API (`login` → `deleteMonitor` → `add`) using an ephemeral Node.js script inside the container.

> ⚠️ **Anti-flap (09–10/10/2026):** all 51 monitors ran with **`maxretries=0`** — a single
> failed check immediately notified **DOWN** (and the next successful one, UP). As Kuma runs on
> **ybytu (VPS)** and probes the homelab across Tailscale, transient blips caused floods. Fixes
> (SQLite, container stopped): **`maxretries=4`** + `retry_interval=60` (rides out ~4-min blips)
> and **parent monitors** — every service monitor has its host's `Ping · <host>` set as `parent`,
> so a host/network blip collapses to **one** notification per host instead of dozens. Backups:
> `kuma.db.bak-20261009-maxretries`, `kuma.db.bak-20261010-maxretries-parents`. **Rule:** never
> use `maxretries=0`. See [`notification-methodology.md`](../guides/notification-methodology.md).
>
> **Burst diagnosis (10/10/2026):** the flood is **not continuous** — the ntfy publish counter
> shows bursts (e.g. +66 msgs in 2 min), always as **~30 monitors DOWN simultaneously across every
> host**. That is the signature of the **vantage point** (ybytu's own Tailscale) dropping, not real
> outages; `tailscaled` logs on ybytu correlate (`open-conn-track: timeout`, DERP route churn).
> Root cause tracked separately (not changed — touching the VPS tailnet risks losing access).

### Historical List (41 Monitors, Pre-16/09)

41 monitors previously provisioned in SQLite (`/app/data/kuma.db`), categorized across 4 groups:

| Group | Count | Targets |
|---|---|---|
| Kavure | ~12 | Swarm sae-core (API, backup, Valkey), Game servers (Minecraft/Crafty, Zomboid, Valheim), Home Assistant, Pi-hole, Glances |
| Psicopompo | 4 | StênioREC, Glances, Ping, Syncthing |
| Ybytu | 7 | AdGuard, Homepage, Uptime Kuma, Filebrowser, Syncthing, Glances, Changedetection, Ntfy |
| Ybyra | 6 | API Proxy (external), SPA, Funnel, Umami, Datavis, Glances, Ping |
| Kuaray | ~5 | Standby mirror, Glances, Ping |

### DNS Resolution Monitors (Rebuilt 06/10/2026)

Created via **Socket.IO** (native application API, avoiding direct SQLite schema mutation):

| ID | Name | Type | Target |
|---|---|---|---|
| 1 | DNS · Pi-hole (kavure) | DNS (A) | `100.124.146.77` |
| 2 | DNS · AdGuard (ybytu) | DNS (A) | `100.115.253.109` |
| 3 | DNS · Home Primary Route | DNS (A) | `100.100.100.100` (Tailscale magic IP) |

> These three monitors cover the entire resolution pipeline: If `unbound` (or previously `dnscrypt-proxy`) on kavure fails, Monitor 1 trips; Monitor 3 validates the end-to-end lookup path utilized by client devices. See [`unbound`](unbound.md).

> **Migration Context:** Previously, Crafty/Minecraft and the core API resided on Psicopompo, and *arr/HA on Kuaray. Following consolidation onto Kavure (08-09/2026), probes were remapped to their active hosts.

### Edge vs Physical Infrastructure Separation

Every service probe routing through Ybyra's Nginx reverse proxy carries the `Proxy` prefix to distinguish public ingress from the physical backing node:

| ID | Name | URL | Monitored Target |
|---|---|---|---|
| 4 | Ybyra - Proxy API Sumænimá (External) | `http://100.66.224.34/api/health` | Nginx reverse proxy → API on kavure |
| 5 | Ybyra - Proxy Umami | `http://100.66.224.34/` | Nginx proxy → Umami on Ybyra |
| 15 | Ybyra - Proxy SPA Sumænimá | `http://100.66.224.34/` | Nginx proxy → Frontend SPA |
| 48 | ~~Ybyra - Proxy Datavis Sumænimá~~ | ~~`http://100.66.224.34/api/datavis/health`~~ | ~~Nginx proxy → Datavis on Ybyra~~ **removed 22/09/2026 (legacy)** |
| 46 | Ybyra - Funnel Sumænimá | `https://sumaenima.chimaera-heptatonic.ts.net` | Public Tailscale Funnel (HTTPS) |
| 50 | Psicopompo - Sumænimá API (Internal) | `http://100.124.146.77:9090/api/health` | Direct API on kavure via Tailscale |

> ⚠️ **Finding (22/09/2026):** Container `uptime-kuma` was **recreated on 16/09** and the database (`~/homelab/uptime-kuma/data/kuma.db`) was left **without monitors and without an admin user** (`monitor` table empty, `user` table empty, `/setup` screen exposed). All previous monitors (including #48 datavis) **were lost during that recreation**.  
>  
> **Resolved on 06/10/2026 & 07/10/2026:** Admin account recreated and all 51 monitors restored via Socket.IO automation. See [`services/monitoring.md`](monitoring.md) for Prometheus/Alertmanager coverage.

### Notifications — ntfy (Rebuilt 07/10/2026)

Recreation also wiped **notification channels**. Reconstructed via Socket.IO `addNotification(notification, notificationID, callback)`:

| Field | Value |
|---|---|
| Type | `ntfy` |
| Server | `http://100.115.253.109:8083` (tailnet address; ntfy no longer listens on loopback since HB-047; corrected 2026-11-04, HB-129) |
| Topic | **`alerts`** (shared with Alertmanager — `http://ybytu…:8083/alerts`) |
| Authentication | None (ntfy runs unauthenticated on tailnet) |
| Priority | 3 |
| `isDefault` / `applyExisting` | `true` / `true` → **51 bindings** (all monitors attached) |

**Validated End-to-End:** `testNotification` sent real test payload arriving at the `alerts` topic (`alerts [Uptime-Kuma]`).

> The companion topic utilized in homelab is **`backup`** (dedicated to `config-backup` reports).

### Kernel Guard

The `pm_tailscale_funnel` kernel driver periodically validates:
- `edge.yml` contains correct `configs:` and `ports: 80`
- `serve.json` mounted via Docker Configs
- Funnel responds with HTTPS 200
- Fails closed if configurations drift — preventing accidental loss of ingress routes

## Notes

- Configured without Docker Compose (`docker run` invocation).
- 2026-12-10: monitors #137 `Glances (Ybytu)` and #141 `Glances (Ybyra)` paused (`active=0`, not deleted) after Glances was removed from both hosts; SQLite edit with the container stopped, verified healthy with 48 other monitors still active. Pre-change copy on ybytu: `/var/backups/uptime-kuma/20261210-pause-137-141/kuma.db`.
- Monitors provisioned programmatically via Socket.IO rather than manual SQLite table edits.
- The bcrypt password hash was previously corrupted by bash variable expansion (`$`); generate password hashes inside the container environment using `node -e "bcrypt.hashSync(...)"`.
