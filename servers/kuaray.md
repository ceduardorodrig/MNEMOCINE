---
tags: [homelab, server, kuaray, docker, storage, media, home-assistant, automation]
pending: [HB-129, HB-113]
---

# kuaray

> ## 🚀 REACTIVATED (2026-10-04)
> Node reintegrated into the active topology via a wired Ethernet link (`enp7s0`, 100 Mb/s full-duplex, 0.28 ms LAN latency).
> Assumes the role of dedicated host for the **Miracena Stack** (offloading active memory from Kavure) and the **Multimedia Stack** (*arr services, torrent, Soulseek), reading primary libraries over NFS from psicopompo.

**Role:** Miracena Client Project Stack (Frappe platform, legacy WordPress/n8n, DBs) + Multimedia Suite (*arr stack, P2P, streaming)  
**Default Shell:** bash (`/bin/bash`)  
**Swarm Role:** **none** — kuaray is **not** a Docker Swarm node (`docker info` → `Swarm: pending`); it runs **standalone Docker/Compose only**. The Sumænimá edge standby lives on **kavure**, not here.  
**2026-11-02:** the leftover swarm state was removed with `docker swarm leave` (`docker info` → `Swarm: inactive`). While it was `pending` the engine retried a TLS renewal in a loop and filled `/var/log/syslog` (about 11 GB in one week). Standalone containers were not touched (32 running before and after). **Side effect (incident, about 15 min, 2026-11-02):** leaving the swarm broke the Docker embedded DNS for the user-defined networks that already existed: containers could still resolve external names but no longer each other (`getent hosts db` returned nothing), so the Frappe stack (frontend and workers: `host not found in upstream`) and WordPress (500, no database) failed. Fixed with `docker compose down && up -d` per project, which recreates the network (volumes untouched). After any `docker swarm leave` or `join` on a host, recreate every compose project and test name resolution between containers. If `kavure` still lists kuaray as a node, remove it there with `docker node rm`.  

**2026-11-02:** the broken Nuxt dashboard `miracena-nuxt` was retired and deleted (container, source directory and Homepage tile removed); `miracena-redis` was removed and its data deleted.  
**`miracena-tunnel` is active again** since 2026-11-05, publishing the platform through Tailscale Funnel (verified 2026-11-26: container running, `tailscale funnel status` shows `https://miracena.chimaera-heptatonic.ts.net (Funnel on)` proxying to `miracena-nginx-proxy-manager:80`; see [`../services/miracena-stack.md`](../services/miracena-stack.md)). **History:** it was intentionally disabled (its Tailscale key was revoked on 2026-10-29 after the WordPress incident, see HB-088 in the archive; the plan is to bring it back later). It kept crash-looping because the compose file says `restart: unless-stopped`; on 2026-11-02 the container was stopped (not removed; the state volume `miracena_tailscale_state` is kept). A later `docker compose up -d` in `/srv/data/miracena` starts it again: the service now sits behind the compose profile `tunnel` (done 2026-11-02), so it starts only with `docker compose --profile tunnel up -d tunnel` once a new key exists (HB-099).  

> **Correction (2026-10-13):** the previous claim — *"`standby` — Docker Swarm worker node holding dormant failover containers"* — was **materially wrong**. Verified live: `docker info` reports `Swarm: pending`, and the Swarm manager (`kavure`) lists only **psicopompo / kavure / ybyra** as nodes. The dormant `sae-edge_*` standby replicas are scheduled on **kavure** (`node.labels.edge_backup == true`), never on kuaray.

## Hardware Specifications

| Component | Specification |
|---|---|
| **OS** | Linux Mint 22.3 (Zena) |
| **Kernel** | 7.0.0-43-generic |
| **CPU** | Intel Core i5-4200U @ 1.60 GHz (Turbo up to 2.60 GHz) — 2C/4T |
| **GPU** | Intel HD Graphics (Haswell) + NVIDIA GeForce GT 740M |
| **RAM** | 5.7 GB (2.8 GB in active use — `free -h`, verified 2026-12-04) |
| **Swap** | 2.0 GiB `/swapfile` + 5.7 GiB `/dev/zram0` (zstd, priority 100) = 7.7 GiB total, 1.5 GiB used (`swapon --show`, `zramctl`, `free -h`, verified 2026-12-04) |
| **System Disk** | 224 GB SATA SSD (Kingston A400) — `/dev/sda2` |
| **Storage Disk** | **Retired 2026-12-06** — 932 GB SATA HDD (Seagate ST1000LM024, 1 TB), `/dev/sdb1`: dying, still attached, unmounted, nothing on the host binds it; physical unplug pending ([guide](../guides/kuaray-storage-20261206.md)) |
| **Tailscale IP** | 100.94.209.99 |
| **Tailscale DNS** | kuaray.chimaera-heptatonic.ts.net |
| **Network Interfaces** | Realtek RTL810xE Fast Ethernet (`enp7s0`: 192.168.3.200/24) + Qualcomm Atheros QCA9565 Wi-Fi (`wlp6s0`, metric 600) |
| **MTU (PPPoE)** | **1492** (NetworkManager) configured to match WAN uplink |
| **Access** | `tailscale ssh kuaray@kuaray` · **OpenSSH key-only** (no password since 13/10 — [detail](../network/tailscale.md)) |

## Operational Workloads

### Miracena Stack (`/srv/data/miracena/`)

| Container | Image | Ports | Responsibility |
|---|---|---|---|
| miracena-postgres | `postgres:16-alpine` | `5432` (internal) | PostgreSQL database for n8n |
| miracena-mariadb | `mariadb:11` | `3306` (internal) | MariaDB database for WordPress |
| miracena-wordpress | `wordpress:6.6.2-php8.3-apache` | `100.94.209.99:8085` | WordPress content management engine (out of service since 2026-10-31, still deployed and running — see the 2026-11-04 note) |
| miracena-n8n | `docker.n8n.io/n8nio/n8n:stable` | `100.94.209.99:5678` | Workflow automation server (out of service since 2026-10-31, still deployed and running) |
| miracena-nginx-proxy-manager | `jc21/nginx-proxy-manager:2.17.1` | `100.94.209.99:81`, `:8180`, `:8445` | Reverse proxy and SSL management |
| miracena-stenio | `ghcr.io/ceduardorodrig/stenio-sentinel:5` | `100.94.209.99:9099` | Governance sentinel for the Miracena stack (`healthy`; `/healthz` answers `401` without a token) |
| miracena-tunnel | `tailscale/tailscale:latest` | HTTPS 443 | Ingress Tailscale Funnel endpoint (active since 2026-11-05; verified 2026-12-04 with Funnel answering `200`; compose profile `tunnel`) |

**Images and ports verified on the host 2026-12-04** (`docker ps --format '{{.Names}}\t{{.Image}}\t{{.Ports}}'` and `docker inspect -f '{{.Config.Image}}'`): WordPress is pinned to `wordpress:6.6.2-php8.3-apache` (not `:latest`), NPM runs `2.17.1`, and every published port in this table is bound to the Tailscale IP `100.94.209.99`. **31** containers are running in total on the host (verified 2026-12-04 20:11, `docker ps -q | wc -l` → `31`; the earlier "thirty" was a stale manual count).

### Frappe platform (`/srv/data/miracena/frappe/compose.yml`, project `miracena-frappe`)

The live Miracena platform: six application units on `miracena/frappe:0.1.0-rc130` plus `mariadb:11.8` and two `redis:6.2-alpine` (verified 2026-12-04 20:11, `docker ps`). The rc130 deploy finished at about **19:28 BRT** that day (containers `Up 43 minutes` at 20:11, image built 19:14); until then the host ran `0.1.0-rc129`, which is what the checks earlier on 2026-12-04 saw.

| Container | Image | Ports | Responsibility |
|---|---|---|---|
| miracena-frappe-frontend-1 | `miracena/frappe:0.1.0-rc130` | `127.0.0.1:8081` | Web frontend (nginx); `/api/method/ping` → `200` |
| miracena-frappe-backend-1 | `miracena/frappe:0.1.0-rc130` | — | Gunicorn application server |
| miracena-frappe-queue-long-1 | `miracena/frappe:0.1.0-rc130` | — | Long job queue worker |
| miracena-frappe-queue-short-1 | `miracena/frappe:0.1.0-rc130` | — | Short job queue worker |
| miracena-frappe-scheduler-1 | `miracena/frappe:0.1.0-rc130` | — | Scheduled jobs |
| miracena-frappe-websocket-1 | `miracena/frappe:0.1.0-rc130` | — | Socket.IO realtime server |
| miracena-frappe-db-1 | `mariadb:11.8` | `3306` (internal) | Platform database (recreated by Watchtower on 2026-11-21) |
| miracena-frappe-redis-cache-1 | `redis:6.2-alpine` | `6379` (internal) | Cache |
| miracena-frappe-redis-queue-1 | `redis:6.2-alpine` | `6379` (internal) | Queue broker |

> **Ingress (verified 2026-12-04):** `tailscale serve` publishes `https://kuaray.chimaera-heptatonic.ts.net:8446` (tailnet only) → `http://127.0.0.1:8081` (Frappe frontend): `tailscale serve status` shows `https://kuaray.chimaera-heptatonic.ts.net:8446` with `/ proxy http://127.0.0.1:8081`; `ss -ltn` shows `100.94.209.99%tailscale0:8446` owned by `tailscaled` and `127.0.0.1:8081` by `docker-proxy`; a request from another tailnet host returned `200` on `/api/method/ping`.

### Multimedia Suite & Homelab Services (`/home/kuaray/homelab/`)

| Container | Image | Ports | Responsibility |
|---|---|---|---|
| lidarr | `lscr.io/linuxserver/lidarr:latest` | `100.94.209.99:8686` | Music collection manager |
| prowlarr | `lscr.io/linuxserver/prowlarr:latest` | `100.94.209.99:9696` | Torrent and Usenet indexer proxy |
| transmission | `lscr.io/linuxserver/transmission:latest` | `100.94.209.99:9091`, `0.0.0.0:51413` (tcp+udp) | BitTorrent client daemon (peer port still on every interface) |
| slskd | `slskd/slskd:latest` | `100.94.209.99:5030` | Soulseek P2P client daemon |
| soularr | `mrusse08/soularr:latest` | `100.94.209.99:8265` | Bridge connecting Soulseek to Lidarr |
| flaresolverr | `ghcr.io/flaresolverr/flaresolverr:latest` | `100.94.209.99:8191` | Cloudflare challenge proxy |
| vert (`big-bear-vert`) | `ghcr.io/vert-sh/vert:sha-a1b0b15` | `100.94.209.99:3030` | Decentralized microblogging web UI |
| node-exporter | `prom/node-exporter:v1.9.0` | `127.0.0.1:9100` + `100.94.209.99:9100` (`host` net) | Host metrics for Prometheus |
| promtail | `grafana/promtail:3.2.0` | — (pushes to Loki) | Log shipping agent |
| syncthing | `linuxserver/syncthing:1.29.7` | `127.0.0.1:8384` + tailnet (`host` net) | Continuous file synchronization |
| glances | `nicolargo/glances:latest` | `100.94.209.99:61208` (`host` net) | Telemetry monitoring agent |
| dockerproxy | `tecnativa/docker-socket-proxy:latest` | `127.0.0.1:2375` + `100.94.209.99:2375` | Secure Docker socket gateway |
| watchtower | `containrrr/watchtower:latest` | `8080` (internal) | Automated container updates |
| autoheal | `willfarrell/autoheal:latest` | — | Automatic container restart monitor |

**Binding migration (verified 2026-12-04):** six services this table used to list as `0.0.0.0` — lidarr, prowlarr, slskd, soularr, flaresolverr and vert — now publish only on the Tailscale IP `100.94.209.99` (`ss -ltn` and `docker ps --format '{{.Ports}}'` agree). `transmission` moved `9091` to the tailnet but keeps the peer port `51413` on `0.0.0.0` (tcp and udp), so it is only partly migrated. `node-exporter` listens on `--web.listen-address=127.0.0.1:9100` and `--web.listen-address=100.94.209.99:9100` (from `docker inspect -f '{{json .Config.Cmd}}' node-exporter`); `promtail` publishes nothing and ships logs to Loki.

> **06/12/2026 — `glances` healthcheck loop fixed (the image moved to the 5.x REST API).** `nicolargo/glances:latest` had resolved to `v5.0.0.1` (image label `org.opencontainers.image.version`), and v5 serves only `/api/5` — the probe in `/home/kuaray/homelab/glances/compose.yml` still asked for `GET /api/4/status`, which answers **404**, so the container never reached `healthy` and `autoheal-autoheal-1` (`AUTOHEAL_CONTAINER_LABEL=all`) recreated it every **~2m44s** (`docker logs autoheal-autoheal-1`: 17:41:44, 17:44:27 on 06/12). The probe now asks `GET /api/5/all/limits` (**200**, measured on the host); `/status` also answers `200` and remains the documented status handler ([Glances RESTful API](https://glances.readthedocs.io/en/develop/api/restful.html) — "Check that the server is up"). Verified 06/12/2026 after `docker compose up -d glances`: `Up 8 minutes (healthy)`, `FailingStreak 0`, `State.Health.Log` three consecutive `exit=0`, and **no** autoheal recreate since the restart. `127.0.0.1:61208` answers nothing on this host — `GLANCES_OPT: -w -B 100.94.209.99` binds only the Tailscale address, so the probe and every check use `100.94.209.99`. Backup `compose.yml.bak-20261206`; rollback: `cp -a` it back and `docker compose up -d glances`.

> **Correction (2026-10-13):** the `syncthing` row previously claimed `0.0.0.0:8384`. Verified live:
> the container runs `network_mode: host` and binds **`127.0.0.1:8384`** plus the **Tailscale IP**
> (`100.94.209.99%tailscale0:8384`) — never `0.0.0.0` (see [`services/syncthing.md`](../services/syncthing.md)
> and [`network/ports.md`](../network/ports.md) §2.5). The `glances` and `dockerproxy` rows also
> **Remediation (2026-10-15):** Native host daemons for **Samba** (`smbd`, `nmbd`) and **XRDP** (`xrdp`, `xrdp-sesman`) were permanently disabled (`systemctl disable --now`) and their corresponding UFW rules (`139`, `445`, `3389`) purged. Neither service had active dependencies in the fleet (remote filesystem access is unified under Tailscale SSH and native SFTP; storage is managed via NFSv4 and Syncthing). This freed ~1 GiB of RAM on Kuaray.

## Storage Architecture & HDD Remediation

- **Primary Media NFS Mount:** Audio libraries mount over NFSv4 from psicopompo (`/mnt/nas/media/music`). Local playback and Lidarr tagging do not depend on the failing local HDD.
- **Secondary Storage (`/dev/sdb1`):** Formatted with an MBR partition starting at sector 2048, bypassing physical sector errors at LBAs 8, 32, and 34–39. It mounted with `nofail,errors=continue`. **Retired 2026-12-06:** no longer mounted from `fstab` (the line is commented and `mnt-storage.mount` is not generated); the disk is still attached, with nothing on the host binding it, and awaits the physical unplug.
- **`/mnt/storage` is NOT mounted (verified 2026-11-26):** since the boot of 2026-11-15 19:51 `mnt-storage.mount` failed with `result 'dependency'`, after `Buffer I/O error on dev sdb1`; `smartd` reports 18 unreadable pending sectors. Because of `nofail` the host booted normally, and the `transmission`, `slskd`, `lidarr` and `syncthing` binds under `/mnt/storage` now resolve to directories on the system SSD. No repair has been attempted (owner decision).
- **Disk assessment, read-only, 2026-11-27.** `smartctl -H` says PASSED, but the disk is failing: 18 pending sectors, ATA error count 1729, 59 UDMA CRC errors, 21 715 power-on hours, 202 499 load cycles, and the last stored self-tests show read failures at LBA about 1 229 023 99x (run at hour 18 115). Kernel `Medium Error ... auto reallocate failed` on sector 1220611056 at the last boot. `/mnt/storage` is still unmounted; the stub under it on the SSD holds about 24 KiB and the SSD has 165 GB free. `lidarr`, `transmission`, `slskd`, `soularr` and `syncthing` are running with binds under that path.
- **Plan (not executed; every step on the disk needs the owner).** (1) Treat the disk as lost: the music library is on the NAS, `backup` was a receive-only mirror of the NAS (decision H2 retires it), torrents and Soulseek downloads (about 15 GB at 2026-10-30) are re-downloadable. (2) Stop the five containers, or move them with HB-087 once its target host is chosen, so nothing grows on the SSD. (3) Only if the owner wants files back: copy from a read-only mount to the NAS, or image with `ddrescue` first; no `fsck`, format or write on the disk. (4) Remove the `fstab` line and the Syncthing `backup` folder on kuaray, then replace or unplug the disk at a planned power-off. Check the SATA cable then (CRC errors). Rollback of 2 and 4: start the containers, restore the line.
- **Disk case closed as a known issue (owner decision, 2026-11-27):** archived as known and mitigated: the host runs from the SSD, `/mnt/storage` stays unmounted (`nofail`), the music library lives on the NAS and no repair or replacement is planned. Not done: the five containers still bind the SSD stub (about 24 KiB used, 165 GB free on 2026-11-27); revisit if it grows or the disk is replaced.
- **Retirement decided (owner, 2026-12-06):** *"disco morto né… serve só como cópia"* — no `fsck`, no rescue, no image. `smartctl -a /dev/sdb` on 2026-12-06 confirms a physical failure and not a cabling or mount accident: `Current_Pending_Sector` 18 (unchanged for 21 days), `Reallocated_Sector_Ct` **0** (the drive has nothing left to remap with), `Offline_Uncorrectable` 0, ATA error count 1 729, UDMA CRC 59, `Power_On_Hours` 21 941, `Load_Cycle_Count` 202 499, and four self-tests ending `Completed: read failure` at LBA 1 229 023 992-997 (hour 18 115). Overall health still reads `PASSED` because no threshold tracks "reallocate failed" — GB-706. `fsck -n` reads the superblock and the bitmaps, then aborts in pass 2 on directory block 152 576 126 (62.5 % in), the same block the 2026-11-15 boot failed on. Nothing on the disk is unique: `/mnt/storage/backup` is the receive-only side of the NAS folder (`/mnt/BACKUP` on psicopompo, 429 GB intact) and the torrent/Soulseek trees are re-downloadable. Verdict, the full reference map, the ordered removal procedure and its rollback: [`../guides/kuaray-storage-20261206.md`](../guides/kuaray-storage-20261206.md). **Still not executed** on 2026-12-06: the `fstab` line, the five compose binds, the Syncthing `backup` folder and the physical unplug. **→ Executed the same day:** the `fstab` line, the four media binds and the Syncthing folder are gone (record below); what remains is the empty stub and the unplug.

- **Administrative retirement executed (2026-12-06, each item measured on the host).** (a) `/etc/fstab:14` is commented with its reason and its original text kept, backup `/etc/fstab.bak-20261206`; after `daemon-reload` and `reset-failed`, `systemctl status mnt-storage.mount` answers `Unit mnt-storage.mount could not be found` (no longer generated) and `systemctl --failed` holds no `c3a9e8fe` unit. (b) The four media binds now point at the SSD: `lidarr` → `/srv/media/torrents` and `/srv/media/downloads/soulseek`, `transmission` → `/srv/media/torrents`, `slskd` and `soularr` → `/srv/media/downloads/soulseek`; each `docker compose config --quiet` is clean, all four started healthy, and `docker inspect` shows no `/mnt/storage` source on any container. (c) Syncthing's `backup` folder was deleted through `DELETE /rest/config/folders/backup` (HTTP 200) and the `/mnt/storage:/mnt/storage` bind left `syncthing/compose.yml`; the container is healthy, mounts only `/DATA`, `/agentic-ai`, `/default` and `/config`, `agentic-ai` reads `completion 100`, `needBytes 0`, psicopompo connected on `192.168.3.100:22000`, and `localBytes` advanced across two samples 20 s apart (1 677 914 863 → 1 677 915 645) — the vault folders still sync. (d) `soularr`, `slskd`, `transmission` and `lidarr` were stopped in that order and stay stopped: `restart: unless-stopped` keeps a manually stopped container down across a daemon restart, so `--restart=no` was not needed. (e) `/mnt/storage` survives as an empty, unreferenced stub (`mountpoint` → not a mountpoint, rc 32); `rm` there was refused by the gate (`GATE-DESTROY`, fail-closed on an unreadable `/etc/stenio/owner-signers.toml`) and is the owner's. Rollback of a–c: `cp -a /etc/fstab.bak-20261206 /etc/fstab`, `docker compose up -d` per project from `compose.yml.bak-20261206-storage`, re-add the folder in the GUI.
- **Leftover, cosmetic:** psicopompo still lists Kuaray as a device of its own `backup` folder, so kuaray's journal prints `INFO: Unexpected folder "backup" … sent from device KSNJAZU…` once per reconnect and `/rest/system/error` is `null`. `/mnt/BACKUP` is intact (429 GB, 50 % of 932 GB). Removing Kuaray from that folder's `Share With` on psicopompo silences it; leaving it means a replacement disk only needs `up -d`, not a re-share.
- **`systemctl --failed` is not a health signal on this host (measured 2026-12-06 22:07 BRT).** `systemctl --failed --no-legend --no-pager | wc -l` answers **42**: **41 `session-c*.scope`** units ("Session of User kuaray" and "Session of User root", left failed by ssh logins/logouts) plus one leftover probe `run-u24167.service` (`/bin/sh -c "echo USER-EQ-EDU HOME=[$HOME]"`). Read the list filtered (`systemctl --failed --no-legend | grep -v '\*.scope'`) or the count means nothing: the only non-session failure was invisible until the session lines were removed. `fstab` holds the retired disk commented (`/etc/fstab:15`, `#UUID=c3a9e8fe…`) and no `c3a9e8fe`/`fsck` unit appears in `systemctl --failed`, which is the clause HB-155 needed. Clearing the scopes is tracked as an open row in [`../backlog.md`](../backlog.md).
- **Automated Backups:** Daily rsync passes export Miracena databases and compose definitions to NAS storage at 05:35.
- **Backup failure alert (2026-11-04, HB-129):** `hl-miracena-backup.service` has `OnFailure=notify-backup-failure@%n.service` and `miracena-backup` runs a preflight (Frappe `backend` and `db` running, else exit 1 with a clear log line). Details: [`backups/backup-rituals.md`](../backups/backup-rituals.md).
- **Automated `docker-ce` upgrade outage (2026-11-17):** `mintupdate-automation-upgrade.service` upgraded `docker-ce` (`29.9.3` → `29.10.0`) at `00:33 BRT`; `docker.service` hit `TimeoutStopUSec=10s` (`SIGKILL`), leaving `miracena-frappe-frontend-1`, `miracena-frappe-scheduler-1`, `miracena-stenio` (`Exit 137`) and `miracena-n8n` (`Exit 143`) stopped with their `restart-manager` terminated. All 4 were started and verified healthy (`200 OK` on `/api/method/ping`, `/healthz`, `/health`) on 2026-11-17.
  - **Root cause (read from the journal on 2026-11-26):** the stop-timeout drop-in of [`guides/docker-registry.md`](../guides/docker-registry.md) is **missing on kuaray** (`/etc/systemd/system/docker.service.d/` holds only `override.conf`; `TimeoutStopUSec=10s` from Mint `system.conf.d/50_linuxmint.conf`, verified 2026-11-26). systemd killed `dockerd` at 10 s; the new daemon force-killed the containers still running during restore (`Container failed to exit within 10s of signal 15`, ids of frontend, scheduler and n8n) and did not restart them, so `restart: unless-stopped` did not help. The containers' start time shows they came back at 17:00 BRT.
  - **Applied 2026-11-27 (owner approved):** `timeout.conf` with `TimeoutStopSec=60s` plus `systemctl daemon-reload`, no restart; `systemctl show docker -p TimeoutStopUSec` reads `1min` (was `10s`). Rollback: remove that file and `daemon-reload`. Source: `provisioning/systemd/docker.service.d/timeout.conf` in MNEMOCINE-OPS PR #27. No `docker-ce` upgrade has exercised it yet.
- **Watchtower scope (verified 2026-11-26):** `miracena-frappe-*` and `miracena-tunnel` carry no `com.centurylinklabs.watchtower.enable=false` label, so Watchtower updates them; it recreated `miracena-frappe-db-1` with a new `mariadb:11.8` image on 2026-11-21 00:38 BRT (`docker logs watchtower`). This contradicts layer 1 of [`guides/container-image-policy.md`](../guides/container-image-policy.md). **Mitigated 2026-11-27 (owner approved):** `WATCHTOWER_DISABLE_CONTAINERS` in `~/homelab/watchtower/compose.yml` excludes `miracena-frappe-db-1`, both `miracena-frappe-redis-*` and `miracena-tunnel` (confirmed in the startup log). Recreating Watchtower moved its daily check to about 15:21 BRT. Rollback: `compose.yml.prev-wt`, then `docker compose up -d watchtower`.
- **Memory under real use (HB-092, Prometheus, 20 days to 2026-11-26):** `node_memory_MemAvailable` minimum 2266 MiB, 5th percentile 2752 MiB, median 3038 MiB of 5825 MiB; swap used peaked at 1953 MiB; `node_vmstat_oom_kill` increase 0. Frappe stack point reading about 320 MiB (`docker stats`). Per-container history is not collected on this host (no cAdvisor series).

## Network Hardware Remediation (Realtek RTL810xE, 2026-10-04)

- Configured `pcie_aspm=off` in GRUB parameters to eliminate ASPM power state conflicts on older Haswell Dell motherboards.
- Performed cold hardware power drain to reset auxiliary PHY controller power.
- Link verified at stable **100 Mb/s Full Duplex** on `192.168.3.200/24`. LAN latency dropped from ~22 ms (Wi-Fi) to 0.28 ms.
- **EEE disabled (2026-10-10):** Energy-Efficient Ethernet was `enabled - inactive`; now forced `off` by `hl-nic-power-tuning.service` (systemd oneshot, `ethtool --set-eee enp7s0 eee off`, runs at boot) — removing the last NIC power-saving state as a possible source of intermittent link stalls. Context: [`network/topology.md`](../network/topology.md#lan-stability--nic--switch-investigation-2026-10-10).

### Tailscale DNS health — HB-013 (2026-10-12, persistence confirmed 2026-10-13)

Tailscale reported `resolvconf … Failed to resolve interface "tailscale": No such device`. Root cause: **`systemd-resolved` was installed but disabled**, so at boot `tailscaled` fell back to the broken `resolvconf` path (log: `dns: [rc=resolvconf resolvconf=openresolv ret=openresolv]`). **Fix (durable):** `systemctl enable --now systemd-resolved` + `/etc/resolv.conf` → `/run/systemd/resolve/stub-resolv.conf` (stub listener active) + restart `tailscaled`. The host now runs in **`systemd-resolved`** mode (`resolv.conf mode: stub`, `nameserver 127.0.0.53`), so the DNS manager is re-detected correctly on every boot. `ybytu` was brought onto the **same** stub topology on 2026-10-13 (its AdGuard no longer holds `0.0.0.0:53`) — see [`ybytu.md`](ybytu.md). Detected by `homelab_tailscale_health` (see [`../network/observability.md`](../network/observability.md)).

## Crash canary — HB-113 (2026-11-06)

kuaray stops dead with no trace to read: no clean shutdown, no OOM, no MCE, no thermal event, empty pstore. This host has **no battery** (`ACPI: battery: Slot [BAT0] (battery absent)`), so any DC interruption is an instantaneous off and the page cache dies with the mains. **The disk does not record its own power cut**, so the decision evidence has to be written *before* the cut.

| | |
|---|---|
| script | `/usr/local/bin/kuaray-canary.sh` |
| unit | `/etc/systemd/system/kuaray-canary.service` (`Type=simple`, `Restart=always`, `RestartSec=5`, root) |
| log | `/var/log/kuaray-canary.log` (rotates to `.log.1` past ~2 MB) |
| interval | one line every 10 s, `sync -d` after every line |
| cost | ~0.09 % of one core, ~0.8 MB RSS (`CPUUsageNSec`: 162 ms over 180 s) |

Each line is self-describing and pipe-separated — `timestamp | boot=<8 hex> | up=<s>s | load=<1min> | pkg=<C>C | fan=<rpm>rpm | pwr=<supply(type:online,status)> | mem=<kB>kB | k=<age>[<msgs>]`. `k=-` means the kernel tail was not sampled on that tick (it is sampled every 2 min); `k=age=Ns` is how long before the write the newest kernel record appeared, followed by up to 5 of them, with firewall rejects and Docker veth churn filtered out.

**Read this first when the host returns from a stop:**

```
tail -50 /var/log/kuaray-canary.log
```

The last line names the second, the load, the package temperature, the fan speed and the AC state immediately before the cut. A **gap larger than 10 s between two lines** means the machine stopped writing at the earlier timestamp (power or board), not that the collector was slow — that gap is the measurement. `systemctl status kuaray-canary` shows whether the collector itself is alive; it restarts by itself, so a `START` line in the middle of the file marks a collector restart, not a host reboot (compare `boot=`).

Why the sync: an unsynced canary looks perfect in normal operation and comes back truncated at the one moment it is needed, so every line is `sync -d`-ed to `/dev/sda2` before the next sleep (cost of that fsync alone: ~0.06 % of a core).

This is the **instrument, not the conclusion**: it does not say what turns the host off. HB-113 stays open until the load test (step 2 of the item) either reproduces a stop or completes with the canary showing margin.

**State on 2026-11-26 (verified read-only):**

- The collector starts by itself after a reboot (`Started kuaray-canary.service`, 2026-11-15 19:51:25).
- **A new abrupt stop happened on 2026-11-15:** the journal of the previous boot ends at **18:00:14** (`journalctl --list-boots`: boot `-1` runs from 09:00:03 to 18:00:14; verified 2026-12-04 — an earlier revision of this note said 19:14:00), next boot 19:51:20, `/boot/efi` dirty bit set, empty pstore, no shutdown marker. `psicopompo` had been shut down cleanly at 18:05 and booted again at 19:51:30; whether a mains cut explains both is **not verified**.
- Its canary lines are **lost**: two files of about 2 MB hold only about 4 days. PR #27 (MNEMOCINE-OPS) appends the last 30 ticks of the previous boot to `/var/log/kuaray-canary.stops.log` (never rotated). **Installed 2026-11-27** and `kuaray-canary` restarted (active, new ticks every 10 s). A one-tick run on a temporary copy of the log with a fake boot id wrote the expected block (header plus 30 ticks); the real stops file appears at the next boot change. Rollback: `sudo install -m 0755 /usr/local/bin/kuaray-canary.sh.prev-i1 /usr/local/bin/kuaray-canary.sh && sudo systemctl restart kuaray-canary`.
- Also installed 2026-11-27: `netwatch-metrics.sh` and `dnat-audit` with `hl-dnat-audit.timer` (units copied by hand, no `--units` on this host). `hl-timeshift-hourly.service` was seen failed at 02:00 that day; **HB-154, measured 2026-12-04:** 163 failures in seven days, 123 of them `Snapshot device not available` / `Device not found: UUID='98ac57ce-…'`, a device absent from `lsblk`. The single `Result=success` at 18:00:01 that day was the *post-repair* state: `/etc/timeshift/timeshift.json` was repointed to the root `sda2` (`92673027-…`, 13:21:29) and one snapshot was written (13:21:30–13:28:03). The residue was a lock collision — `Another instance of this application is running`, 19:00:02, `Result=exit-code` — because a check cannot run while a snapshot does, and systemd logged it as a failed unit. **Fixed 2026-12-04:** `ExecCondition=/bin/sh -c '! pgrep -x timeshift >/dev/null'` skips the unit while an instance runs, plus `TimeoutStartSec=1800` (backup `hl-timeshift-hourly.service.bak-20261204-hb154`); proven both ways — `Result=exec-condition`, exit 0 with a stand-in process, `Result=success` without one. **HB-154 closed 2026-12-04 on that unit fix** (archive). The 25-hour clause of its acceptance never applied: timeshift here runs weekly — `timeshift --list` on 2026-12-06 reads 1 snapshot, `2026-12-04_13-21-30`, 162.2 GB free — so a snapshot can be 7 days old by design. No snapshot-age metric exists (only the unit's own journal line prints the age); that is an observation in this document, not an open row, and it belongs to the weekly triage if the owner wants it tracked.
- `stress-ng` is not installed; the load test needs owner approval (package install, and it may power off the production host).
- Most ticks of the last 4 days report `fan=0rpm`, while direct reads taken during diagnosis returned about 2270 rpm; whether the fan stops at idle is **not verified**. **2026-12-06, re-read:** the ticks now carry `fan=2266rpm` and `pkg=50C` on every sample, so the zero readings were a period, not a dead sensor.

## Package updates stalled for 16 days (2026-12-08)

An `apt-get -qq -y update` started by `apt.systemd.daily` had been running for 16 days and held the lists lock, so no package was updated and nothing warned (verified with `ps` on 2026-12-08). The process was stopped, `apt-get upgrade` installed the pending packages (Docker 29.10.1, Tailscale, OpenSSL, NetworkManager; 3 packages kept back), and `dpkg --audit` came back clean. The upgrade drops the remote session while the network packages are configured, and the services behind the proxy answered 502 for a few minutes. A kernel update leaves a reboot pending: not rebooted. Engine item for the missing alert: GB-826.

## See Also

- [`services/miracena-stack.md`](../services/miracena-stack.md) — Client stack architecture
- [`network/nfs.md`](../network/nfs.md) — NFS remote storage mounts
- [`services/syncthing.md`](../services/syncthing.md) — Syncthing peer configuration

> **2026-11-18 (`nginx2root` audit, verified 2026-11-18):** `miracena-nginx-proxy-manager` (`jc21/nginx-proxy-manager:2.16.0`, `openresty/1.31.1.1`) runs with `http2 off;` and `listen 80;` on both proxy hosts (`8.conf`, `9.conf`), and `miracena-frappe-frontend-1` (`miracena/frappe:0.1.0-rc127`) runs `nginx/1.26.3` behind Tailscale Funnel (`MB-051`). Upstream `jc21/nginx-proxy-manager` has no patched release as of 2026-11-18 (`v2.17.0` from 2026-11-12); `ZoeyVid/NPMplus:2026-11-18-r1` already ships the nginx fix. Remediation: update both images once upstream ships `1.30.7+`/`1.31.9+` (or migrate NPM to `NPMplus:2026-11-18-r1+`) and force-recreate containers (`nginx -s reload` does not replace the in-memory binary).
>
> **Update 2026-11-27 (verified on the host):** both are fixed. NPM runs `jc21/nginx-proxy-manager:2.17.1` (`openresty/1.31.8.1`, release notes: nginx2root backports) and the platform frontend (`miracena/frappe:0.1.0-rc130` at the 2026-12-04 20:11 check, `docker ps`) runs Debian `nginx 1.26.3-3+deb13u11`, the distribution's fixed build (the upstream `1.30.7+` criterion above does not apply to Debian backports).

> **2026-11-04 (HB-129):** kuaray runs Linux Mint with automatic upgrades (`mintupdate-automation-upgrade` daily, no `apt-mark` holds). The owner decided to keep Docker upgrades automatic; the safeguard is `restart: unless-stopped` on the Frappe stack plus the Kuma, ntfy and backup-failure alerts. A `docker-ce` upgrade on 2026-11-04 00:35 stopped the daemon for about 10 hours. The role line above is partly historical: the WordPress/n8n stack was taken out of service on 2026-10-31 but **not removed** — verified 2026-12-04, both are still running (`miracena-wordpress` `wordpress:6.6.2-php8.3-apache` answering `302` on `100.94.209.99:8085`; `miracena-n8n` answering `200` on `100.94.209.99:5678`), and neither carries a compose profile, so a plain `docker compose up -d` starts them. The Miracena platform (Frappe, `0.1.0-rc130`) is the live stack.
