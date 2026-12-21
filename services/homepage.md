---
tags: [homelab, service, homepage, monitoring]
pending: [HB-132]
---

# Homepage

Central homelab dashboard — aggregates links, live metrics, and real-time health across all services.

**Server:** kavure *(migrated from ybytu on 2026-11-18, `HB-095`)*  
**Port:** `3003` (`100.124.146.77:3003->3000/tcp`, UFW tailnet-only)  
**URL:** `http://kavure.chimaera-heptatonic.ts.net:3003`  

## Stack

| Container | Image | Status |
|---|---|---|
| homepage | ghcr.io/gethomepage/homepage:latest | Up |

> **Bridge DNS & `extra_hosts` on `kavure` (2026-11-18):** `/srv/data/homepage/compose.yml` runs on bridge network (`100.124.146.77:3003:3000`, `mem_limit: 256m`) with explicit `extra_hosts` mapping `kavure`, `ybytu`, `psicopompo`, `kuaray`, and `ybyra` to their Tailscale IPs (preventing `EAI_AGAIN` on short MagicDNS names and `127.0.1.1` `/etc/hosts` loopback collisions).

> **`network_mode: host` + `PORT=3001` (07/10/2026):** Homepage transitioned from `ports: 3001:3000` (bridge) to **host networking** — identical rationale to Uptime Kuma: ybytu's `INPUT` iptables policy is **default-deny** (only loopback is accepted), so inside a bridge network the container **failed to reach** local host services (`EHOSTUNREACH` on `:3002`/`:8082`/`:61208`).  
>  
> Operational impact on `siteMonitor`: Local services on ybytu target **`127.0.0.1`** — with the exception of **glances** (`:61208`), which binds strictly to the Tailscale IP and retains `100.115.253.109`. The healthcheck was updated to `http://127.0.0.1:3001/api/healthcheck`: the compose `${PORT:-3000}` was evaluated **at parse time** to `3000` — which under host networking hit **AdGuard** (returning 401 and flagging Homepage as "unhealthy").  
>  
> ⚠️ **Troubleshooting Tailnet Reachability (`No route to host`):** Se o Homepage responder localmente (`curl http://127.0.0.1:3001` → 200) mas falhar remotamente via Tailscale com `No route to host`, inspecione imediatamente a tabela `nat` do host (`sudo iptables -t nat -S DOCKER`). Regras zumbis de DNAT residuais da antiga configuração bridge sequestram pacotes da porta 3001 antes do listener de host. Procedimento de expurgo e persistência: [`../guides/homelab-traps-2026-10.md`](../guides/homelab-traps-2026-10.md#11-a-zombie-dnat-rule-steals-a-host-port-that-a-host-networked-container-is-listening-on).


## Configuration

Homepage utilizes YAML files located in `/app/config/` (host: `/srv/data/homepage/config/` on kavure).

> **Copies of the config (verified 2026-11-26, closes HB-069).** `config-backup` on kavure has `/srv/data`
> in `SRC_DIRS`, so `compose.yml` and the YAML files are mirrored daily to
> `/mnt/BACKUP/configs-homelab/kavure/data/homepage/` and pushed to the private repo `MNEMOCINE-CONFIGS`.
> `compose.yml`, `services.yaml`, `docker.yaml`, `settings.yaml`, `bookmarks.yaml` and `widgets.yaml` were
> identical live and on the NAS (sha256), and the NAS files matched GitHub (blob ids). The 2026-10-13 claim that
> no copy existed was already wrong for the former ybytu path, which is mirrored too (`ybytu/homelab/homepage/`,
> a pre-migration leftover). Changes are still applied on the host and then documented here.

Configuration files:
- `docker.yaml` — Connected Docker daemon instances (automatic up/down container status)
- `services.yaml` — Service definitions grouped by category
- `bookmarks.yaml` — Quick access bookmarks
- `settings.yaml` — Visual theme, layout, and header settings
- `widgets.yaml` — Dashboard widgets (Disk, Weather, etc.)

### Status Chips (Convention — 07/10/2026)

Homepage provides **two** distinct status indicators, and homelab governance enforces **strictly one per service**:

| Mechanism | Display | When to Use |
|---|---|---|
| `server:` + `container:` | **Docker chip** — "healthy"/"unhealthy" (container healthcheck state) | **Every containerized service** on a host configured in `docker.yaml` |
| `siteMonitor:` | **Latency in ms** (green/red) | **Non-containerized services** (native systemd) or **external/Swarm/Funnel** endpoints |

- **Current state:** 60 services with Docker chips, 14 with `siteMonitor`, **0 with duplicate chips** (13/10/2026, when the **Ybytu Syncthing** `siteMonitor` was added — the Project Zomboid Docker chip was removed and replaced by the `zomboid-health` `siteMonitor` — see changelog).
- Designated for `siteMonitor` (due to lacking a stable, persistent container name): Sumænimá Portal, Sumænimá API/Backup/Umami (**Swarm** services — container names change per task recreation), Minecraft, Valheim and Project Zomboid (native game protocols), Punktfunk/Syncthing-Psicopompo (**bare-metal systemd**), **hl-infer** (native systemd, 12/10), and **Wake-on-LAN** relays (`Power on Kavure/Psicopompo`).

> The Docker status chip reflects the container `healthcheck` — present on **all** production containers since 07/10 (see [`guides/docker-healthchecks.md`](../guides/docker-healthchecks.md)). This is the enforced default: it displays true internal operational health rather than mere port responsiveness.

> ⚠️ **Validation of `services.yaml` (07/10/2026):** PyYAML **does not** flag **duplicate mapping keys** (silently preserving the last occurrence) — a standard `yaml.safe_load` passed while Homepage crashed with `YAMLException: duplicated mapping key`. **Always** validate with a strict duplicate key checker (or `yamllint`) before recreating the container.

### Tile Descriptions (Convention — 13/10/2026)

Every tile carries a **short, consistent** `description` — long text is truncated on the tile, so it adds
noise without adding information. The rule:

> **`description: <What it is> · <Host>`** — one short functional phrase, then the node it runs on.
> **Sentence case**, ASCII, **no parentheticals and no "how"** (`Docker` / `native (systemd)` / `Swarm`).
> Target length **≤ ~40 chars**. Ports, container names and the deployment mechanism live in the
> per-service docs under `mnemocine/services/`, **not** on the tile.

- **Applied (13/10/2026):** all **73** tiles normalized; **69** descriptions rewritten. The 4 already
  compliant were `PaperMC · Kavure`, `Dashboards · Kavure`, `Headless CMS · Kuaray` and `Frontend SSR · Kuaray`.
  The longest description dropped from **82 → 34** chars (`GPU inference gateway · Psicopompo`).
- The "how" moved off the tile (kept in the per-service docs), e.g.
  `hl-infer`: `GPU inference gateway (VRAM leases) · Psicopompo · native (systemd)` → `GPU inference gateway · Psicopompo`;
  `ComfyUI`: `Diffusion image generation — on demand (GPU lease) · Psicopompo` → `Image generation · Psicopompo`.
- The former `Docker · <host>` placeholder on runtime-infra tiles was replaced by the tile's actual
  function: `Auto-update` (Watchtower), `Auto-heal` (Autoheal), `Host metrics` (Node Exporter),
  `Log shipping` (Promtail), `System monitor` (Glances).

### Docker Instances (`docker.yaml`)

| Instance | Endpoint | Server |
|---|---|---|
| `kavure` | `/var/run/docker.sock` | local |
| `ybytu` | `100.115.253.109:2375` | dockerproxy |
| `psicopompo` | `100.82.51.112:2375` | dockerproxy |
| `kuaray` | `100.94.209.99:2375` | dockerproxy |
| `ybyra` | `100.66.224.34:2375` | dockerproxy |

> **Socket proxy hardening (verified 2026-11-27; corrected 2026-12-04).** Homepage reads only the container
> **list** (`/containers/json`) and **stats** (`/containers/{id}/stats`), not inspect, so every proxy runs
> `CONTAINERS=1`, `EVENTS`/`PING`/`VERSION` and `POST=0`, `IMAGES=0`,
> `INFO=0`, `NETWORKS=0`, `SERVICES=0`, `TASKS=0`
> ([Homepage Docker docs](https://gethomepage.dev/configs/docker/)). The `kavure` proxy listens on loopback
> only (Homepage uses the socket). `/api/docker/statuses` answered for all five instances. Rollback per host:
> copy `<compose>.prev-sec2` back and `docker compose up -d dockerproxy`.
> The tailnet policy limits `tcp:2375` to `tag:monitoring` (applied and audited 2026-11-27); follow-up in
> `HB-132`. Still open: anything on kavure can read all proxies.
>
> **2026-12-04 — `kuaray`: nginx guard blocks inspect (`Config.Env`).** The list response carries no `Config`
> or `Env` key; `GET /containers/<id>/json` does. On kuaray that exposed the Miracena MariaDB secrets
> (`MYSQL_PASSWORD`, `MYSQL_ROOT_PASSWORD`, `MYSQL_USER`) and the Frappe stack. A `dockerproxy-guard`
> (`nginx:alpine`, host network) now holds `100.94.209.99:2375` and allowlists only `/_ping`, `/version`,
> `/containers/json` and `/containers/<id>/stats`; inspect, logs, export and events return `403`. The raw
> proxy moved to `127.0.0.1:2375`. Proof: list `200` (34 containers), inspect `403`, stats `200`, Homepage
> `/api/docker/statuses?server=kuaray` `200` (17 chips). Config: `nginx.conf` + `compose.yml` in
> `/home/kuaray/homelab/dockerproxy/`; rollback `cp compose.yml.bak-20261204-envguard compose.yml && docker
> compose up -d --remove-orphans`. The per-endpoint toggle does not exist in tecnativa/docker-socket-proxy
> (`CONTAINERS` is one coarse switch — [README](https://github.com/Tecnativa/docker-socket-proxy#grant-or-revoke-access-to-certain-api-sections)),
> hence the L7 guard. 
>
> **2026-12-04 — `psicopompo`, `ybyra`, `ybytu`: same guard replicated (inspect `403`).**
> The same `nginx.conf` (only the bind IP changes) was applied host by host, `dockerproxy` moved to
> `127.0.0.1:2375` and a `dockerproxy-guard` (`nginx:alpine`, `network_mode: host`) holding the tailnet
> IP. On **psicopompo** the open inspect returned `Config.Env` with ≥42 secret-bearing variables,
> including `BORG_PASSPHRASE`, `TS_AUTH_KEY`, `MERCADOPAGO_ACCESS_TOKEN` and `POSTGRES_PASSWORD`.
> Proof from kavure (the consumer), all three hosts: list `200`, stats `200`, `/_ping`+`/version` `200`,
> **inspect `403`, events `403`, logs `403`**, and `/api/docker/statuses` `200`:

| Host | Containers (list) | Homepage chips (statuses `200`) | 24 h proxy log |
|---|---|---|---|
| psicopompo | 9 | 8 | list/ping from kavure only; a one-off local inspect burst from a bridge container (`172.26.0.1`, 19:59–20:02) plus 3 host self-inspects — not recurring, not Homepage |
| ybyra | 10 | 5 | `/_ping` + `/containers/json` only; zero inspect, zero `/logs` |
| ybytu | 8 | 7 | `/_ping` + `/containers/json` only; zero inspect, zero `/logs` |

> **Caveat (2026-12-04):** `ybyra` and `ybytu` are 952 MiB / 2-vCPU cloud-edge VMs where Docker runs
> on `zram` swap; under load `kswapd0` pins a core and `dockerd` stalls for tens of seconds, so the
> proxy returns `502`/timeouts and `/api/docker/statuses` intermittently returns `000`. The guard itself
> stays correct — in every serving window, proven from kavure, list/stats `200` and inspect/events `403`.
> This is host capacity, not the guard: the guard footprint is ~5 MiB (`nginx:alpine`, idle) and the
> containers total only ≈163 MiB; `psicopompo` (large host) is unaffected and steady.
>
> Config on each host: `nginx.conf` + `compose.yml` under `~/homelab/dockerproxy/` (`/home/edu` on
> psicopompo, `/home/ubuntu` on ybyra and ybytu) with backup `compose.yml.bak-20261204-envguard`.
> Rollback per host: `cp compose.yml.bak-20261204-envguard compose.yml && docker compose up -d --remove-orphans`
> (`sudo` on ybytu for the root-owned file). Local tools on each host keep full access via `127.0.0.1:2375`;
> only the tailnet-facing surface is filtered. `events` is now `403` on all guarded hosts — Homepage does
> not consume it. All four dockerproxy hosts (kuaray, psicopompo, ybyra, ybytu) now refuse inspect over the
> tailnet.

> **2026-12-04 — engine coverage (`INFRA-COMPOSE-SOCKET-PROXY*`, GB-323).** `stenio` now reads the
> proxy's own `compose.yml` (and the NAS mirror, like the other `INFRA-COMPOSE-*` rules):
> **`INFRA-COMPOSE-SOCKET-PROXY`** (ERROR; WARN on the mirror) fires on `POST=1`, `EXEC=1`, a bind that
> is neither loopback nor tailnet (`0.0.0.0`, `::`, no host IP, a LAN address), and `network_mode: host`
> without a loopback/tailnet `BIND_CONFIG` — tecnativa's `haproxy.cfg` denies every non-GET request
> unless `env(POST)` is truthy ([haproxy.cfg](https://github.com/Tecnativa/docker-socket-proxy/blob/master/haproxy.cfg)).
> **`INFRA-COMPOSE-SOCKET-PROXY-INSPECT`** (WARN) fires when `CONTAINERS=1` and reads are not revoked
> (`GET` absent or `1`) on a bind another host reaches, because `GET /containers/{id}/json` is the read
> that returns `Config.Env`. It stays silent on a loopback-only bind, with no published port, with
> `GET=0`, or with `labels: {homelab.socket-proxy.guard: dockerproxy-guard}` on the proxy service — the
> guard itself is never matched (nginx mounts no socket and declares no toggle).
>
> Measured on the mirror (`/mnt/BACKUP/configs-homelab`, verdicts from the rule's own fixtures plus a
> scan of each file): `kavure` silent (`127.0.0.1:2375` only, `POST=0`); `psicopompo`, `kuaray`,
> `ybytu`, `ybyra` → **one INSPECT warning each**, none for a bind or for POST, because the guard in
> front is not declared in the compose. The mirror itself is not current: `ybyra` is the 02:00 and
> `kuaray` the 05:02 snapshot of 2026-12-04, and `psicopompo`/`ybytu`/`kavure` are still the
> 2026-11-27 copies — all five predate today's guard edit, so the next 05:00 `config-backup` is what
> carries the guarded composes to the NAS. Adding the label per host is a two-line compose edit on the
> host (never in `/mnt/BACKUP/`), tracked with `HB-132`.

Each service in `services.yaml` with `server:` + `container:` displays live status automatically. Containers in `Exited` states (e.g. on kuaray) appear offline without manual intervention.

### Groups in `services.yaml` (13/10/2026)

Active ordering (cloud infrastructure placed last); **7 groups / 74 tiles**:
1. **Psicopompo (workstation and NAS)** — Power on Kavure (WoL), Syncthing, Punktfunk, **hl-infer (12/10)**, **ComfyUI (12/10)**, Glances + runtime infra (Watchtower, Autoheal, Node Exporter, Promtail)
2. **Sumænimá (production)** — Portal, API, Backup, Umami Analytics, **StênioREC (13/10)**, Docker Registry
3. **Kavure (services and games)** — Power on Psicopompo (WoL), Project Zomboid, Zomboid Control Panel, Crafty Controller, Minecraft Server, Valheim Server, AioStreams, Comet, n8n Homelab, Grafana, Prometheus, **Loki (12/10)**, **Alertmanager (12/10)**, SearXNG, Pi-hole, Unbound, Home Assistant, Navidrome, Calibre Web + runtime infra
4. **Miracena (Kuaray)** — Portal Miracena, WordPress, **Plataforma Miracena (31/10; link to the tailnet HTTPS address, siteMonitor on `/login` since 2026-12-10, brand icon `/icons/miracena.svg`)**, n8n, NPM Admin, **StênioSentinel (30/10)**
5. **Kuaray (media and staging)** — Syncthing, Transmission, Prowlarr, Lidarr, slskd, FlareSolverr, Soularr, Vert + runtime infra
6. **Ybytu (cloud edge)** — AdGuard Home, Uptime Kuma, Ntfy, Syncthing + runtime infra
7. **Ybyra (cloud edge)** — runtime infra only

> **20/12/2026 — Tile descriptions standardised (`kavure`, `/srv/data/homepage/config/services.yaml`):** five `description:` lines rewritten to the `Purpose · Host` pattern in English: Plataforma Miracena (`Team governance (Frappe) · Kuaray`, was pt-BR without accents), Syncthing Ybytu (`File sync · Ybytu`), Minecraft Server (`Game server · Kavure`, was `PaperMC`), Prometheus (`Metrics database · Kavure`, was `Metrics (TSDB)`) and StênioSentinel (`Governance and MCP server · Kuaray`). Verified on the live API (`/api/services`): new texts served, `Governanca`, `TSDB` and `PaperMC` gone, container healthy. Rollback: `services.yaml.bak-20261220-text` next to the file. Group names (`Cloud Borda`, `Serviços & Games`, `Mídia & Staging`, `ΣÆ Produção`) are still pt-BR/mixed and are keyed in `settings.yaml` `layout:`, so renaming them needs both files in one step; left for the owner's decision. Tiles of the four music services stay: Lidarr, slskd and Transmission were started again the same day (see below), Soularr stays stopped until HB-059.
>
> **20/12/2026 (later) — Group names renamed to English** in `services.yaml` and the `layout:` of `settings.yaml` together (`Psicopompo (workstation and NAS)`, `Sumænimá (production)`, `Kavure (services and games)`, `Kuaray (media and staging)`, `Ybytu (cloud edge)`, `Ybyra (cloud edge)`; `Miracena (Kuaray)` unchanged). Verified: group keys of both files are the same set, `/api/services` lists the new names and none of the old, container healthy. Rollback: `services.yaml.bak-20261220-groups` and `settings.yaml.bak-20261220-groups`. Older notes below keep the old names as history.

> **10/12/2026 (later):** the wallpaper is now the owner's Windows 3 plaid. The `Syncthing · Ybytu` tile has a Docker health chip again, through `syncthing-health` on `ybytu` (`/home/ubuntu/homelab/syncthing-health/compose.yml`): a busybox container on the host network whose only job is to check `http://127.0.0.1:8384/rest/noauth/health`, so the GUI stays on loopback. Verified 10/12/2026 in a rendered screenshot. The Changedetection icon name was fixed (`changedetection`). The Glances health check on `psicopompo` and `kavure` now uses `/api/5/all/limits`: Glances 5 dropped `/api/4`, and autoheal had been restarting both in a loop.

> **10/12/2026 — Frosted glass theme and monitor firewall rule (`kavure`):** `settings.yaml` now sets `theme: dark`, `color: slate`, `headerStyle: boxedWidgets`, `cardBlur: md` and `background` (`image: /icons/background.jpg`, `opacity: 40`). The image is the plain teal Windows 98 desktop, stored in `config/icons/`. `cardBlur` cannot be combined with the background `blur`, `saturate` or `brightness` filters. Backup: `settings.yaml.bak-20261210-theme`. In the same change, a UFW rule on `kavure` allows the Homepage Docker network (`172.29.0.0/16`) to reach TCP `9095`, `9097` and `9098`; the Minecraft, Unbound and Project Zomboid monitors had been timing out. Verified 10/12/2026: Unbound answers 200, the two stopped game servers answer 503.

> **10/12/2026 — Glances removed from both cloud hosts, and every tile audited.** The `glances`
> containers on ybytu and ybyra were removed (owner decision: they fed no telemetry; Prometheus
> scrapes node-exporter on `:9100`). The Ybyra `Glances` tile was deleted; ybytu had none since 04/12.
> Glances tiles of the other hosts stay. The audit (containers on all five hosts, every link and
> monitor) also fixed four tiles: Docker Registry link is `https` (plain HTTP answers 400), Loki link
> points to `/ready` (the root answers 404), the Ybytu Syncthing `siteMonitor` was dropped (its web UI
> listens on loopback only), and the Plataforma Miracena monitor moved to `/login` (the ping method
> answers 403 to `HEAD`). Backup: `services.yaml.bak-20261210-glances`; rollback: copy it over
> `services.yaml`.
>
> Open at the time (the monitor timeouts were fixed later the same day, see the theme note above): the monitors of Project Zomboid, Minecraft Server and Unbound time out from inside the
> Homepage container (`:9098`, `:9095`, `:9097` on kavure) while the endpoints answer on the host; the
> likely cause is the host firewall, which allows container-to-host traffic only on `9100` (verified
> 2026-12-10, `ufw status`). The Transmission, Lidarr, slskd and Soularr tiles show offline because
> those containers have been stopped since 06/12.

> **06/12/2026 — `glances` on kuaray stopped flapping (healthcheck moved to the v5 API).** The
> `Kuaray (Mídia & Staging)` tile had been dropping offline every ~2m44s because `autoheal`
> recreated the container: the probe still called `GET /api/4/status`, which
> `nicolargo/glances:latest` (now `v5.0.0.1`) answers **404**. The probe in
> `/home/kuaray/homelab/glances/compose.yml` now calls `GET /api/5/all/limits` (**200**); the
> container is `Up (healthy)` with `FailingStreak 0` and autoheal logged nothing in the window.
> No `services.yaml` change — `server: kuaray` + `container: glances` was never the problem.
> Detail and rollback: [`../servers/kuaray.md`](../servers/kuaray.md).

> **05/12/2026 — `Changedetection` moved from the Ybytu column to Kavure.** On 04/12 the container
> left ybytu for RAM (952 MiB host) and now runs on kavure with its datastore (62 MB, 8 watches) at
> `http://kavure:8082`; the tile was added to group 3 (`services.yaml:177`), icon
> `changedetection-io`, `server: kavure`, `container: changedetection`. The ybytu data directory is
> kept as rollback. Verified after the edit: YAML parses, 7 groups, homepage `Up (healthy)`, and the
> tile resolves inside group 3.

> **13/10/2026 — `StênioREC` moved back to the Sumænimá column:** the tile had been moved to **Psicopompo**
> on 12/10, but StênioREC is a **Sumænimá product GPU worker**, so it belongs under **Sumænimá (ΣÆ Produção)**.
> Its `server: psicopompo` + `container: steniorec` chip is **truthful and unchanged** (verified live: the
> standalone `steniorec` container, image `sumaenima-server:cuda`, up/healthy on psicopompo). Only the column moved.

> **12/10/2026 — Groups corrected against the live config:** the list above was stale (it documented **5 groups** and placed the Miracena stack — WordPress/NPM/n8n — under **Kavure**, and a non-existent `Sumænimá (Primary Edge)` tile under Ybyra). The config actually has **7 groups**: the Miracena stack has its own group (**Miracena (Kuaray)**) and Ybyra carries only Glances + runtime infra. See the changelog entry below for the GPU/observability additions.

> **08/08/2026:** **CasaOS removed** (uninstalled from kuaray); **Crafty/Minecraft migrated** to kavure (Kavure group); groups reordered (cloud at the bottom).  
>  
> **28/08/2026:** **Infrastructure across all groups** — Each host received `Watchtower`, `Autoheal`, `Node Exporter`, and `Promtail` badges (`server:` + `container:`, Docker badge standard) to monitor core runtime infra. Container names per host: `autoheal-autoheal-1` (kuaray), `monitoring-promtail` (kavure), `promtail` (remaining nodes).  
>  
> **09/08/2026:** **aiostreams and comet migrated from kuaray → kavure** (Kavure group, `100.124.146.77:3000` and `:8000`); purged from Kuaray group. Internal tailnet URLs aligned with group standards.  
> **Crafty Controller** web moved to port **`8444`** (port `8443` was temporarily assigned to aiostreams funnel — later moved to `:10000` on 18/09/2026, see note below) + Docker badge; **Minecraft Server** uses `siteMonitor` pointing to the `minecraft-status` endpoint (kavure `:9095`, SLP probe → compact badge showing true game availability).  
>  
> **Pi-hole and Home Assistant migrated from kuaray → kavure** (Kavure group); **Home Assistant** restricted to **tailnet-only access** (`http://100.124.146.77:8123`, no public Funnel — 18/09/2026); **AioStreams** moved to Funnel port **`:10000`** (`kavure.chimaera-heptatonic.ts.net:10000` → `localhost:3000`) — port `:8443` is unsupported for public Tailscale Funnels (valid ports: 443, 8080, 10000); removed from Kuaray group.  
>  
> **Navidrome and Calibre Web** configured in Kavure group; **Kavita removed (10/08)** — entry removed from Kavure group and container purged from kavure.  
> **Minecraft Server** `description` updated to **`Docker`** — Dominium server executes as a **Java child process inside the `crafty-controller` container** (bind mount `MINECRAFT SERVER` → `/crafty/servers/dominium`); not an isolated container or bare-metal binary. Only the `hl-minecraft-status.service` probe daemon (systemd, `:9095`) runs natively on the host.  
> **Pi-hole** `icon` updated to **`pi-hole`** (vibrant Dashboard Icons asset; the local `pihole.svg` was monochrome).  
>  
> **26/08/2026:** **Mosquitto removed from dashboard** (container uninstalled from kuaray on 16/08 — orphaned entry) and **Rclone GUI removed** (webgui disabled/deleted on psicopompo — port `46295` released; Homepage siteMonitor was the sole open connection). Configuration backup: `services.yaml.bak-20260826`.  
>  
> **01/09/2026:** **Wake-on-LAN integrated** — Entries "Power on Kavure" (Psicopompo group) and "Power on Psicopompo" (Kavure group) with `href` pointing to the WoL relay (Rust binary `wol-relay`/`kururu-wake`, port `9096` — legacy `wol-relay.py` archived in `scripts/archive/`) + `siteMonitor` for health metrics. See [`wol-relay`](wol-relay.md).  
> **02/10/2026:** ✅ **WoL resolved and verified** — Physical testing: kavure **29s** / psicopompo **54s** from soft-off, fully hands-off; root cause of earlier failures was BIOS `Deep Sleep Control`. See [`wol-relay.md`](wol-relay.md) §End-to-End Validation.  
>  
> **03/10/2026:** ⚡ **WoL Smart Dispatcher deployed on Ybytu (`100.115.253.109:9096`)**: Buttons aligned to their respective target cards ("Power on Psicopompo" on Psicopompo card, "Power on Kavure" on Kavure card). Endpoint points to the central dispatcher with automatic failover (attempts Kururu first; if offline, dispatches via x86 peer fallback). Backup: `services.yaml.bak-20261003`.  
>  
> **29/08/2026:** **`Sumænimá (Secondary Edge)` removed from Kuaray group** — kuaray deprecated from Sumænimá topology (secondary edge no longer targets `kuaray:8085`); hot standby now resides on **kavure** (see `network/service-topology.md`). Kuaray group solely hosts homelab media/automation. **`Sumænimá Backup`** (Kavure group) restored to ✅ — health server `:9092` now handles **HEAD** requests (resolved widget bug: `BaseHTTPRequestHandler` lacked `do_HEAD` → 501 on Homepage HEAD probes; fixed 29/08). Monitor points to `http://100.124.146.77:9092/health`.  
>  
> **09/09/2026:** **Valheim Server added** to Kavure group — `valheim-server` (Docker, `mbround18/valheim:3`, port `2456`/udp). Docker badge (container `valheim-server`). Icon `valheim.png` (walkxcode/dashboard-icons). See [`valheim-server`](valheim/valheim-server.md).  
>  
> **10/09/2026:** **Miracena Stack added** to Kavure group — **WordPress** (`miracena-wordpress`, `:8085`), **NPM Admin** (`miracena-nginx-proxy-manager`, `:81`). **n8n updated** to Docker badge (`miracena-n8n`). All Miracena stack services appear on the dashboard with up/down health and label `Docker · Miracena`. See [`miracena-stack`](miracena-stack.md).  
>  
> **27/09/2026:** **Glances on Ybytu normalized + Restart Always Policy** — Glances on Ybytu transitioned from `siteMonitor` to Docker socket (`server: ybytu`, `container: glances`), eliminating HTTP 500 errors from `EHOSTUNREACH` (bridge loopback → tailscale0 blocked by iptables). Core infrastructure containers (`dockerproxy`, `glances`, `node-exporter`, `promtail`, `autoheal`, `watchtower`) updated with `restart: always` across all nodes (`psicopompo`, `ybyra`, `ybytu`) preventing persistent `exited` states following reboots.  
>  
> **09/10/2026:** **`n8n Homelab` tile added** to the **Kavure (Services)** group — the standalone Homelab n8n (`server: kavure`, `container: n8n`, `http://kavure:5678`) was reactivated and is **distinct** from the Miracena n8n (`container: miracena-n8n`, Kuaray group). Both now render live Docker chips. See [`n8n`](n8n.md).

> **12/10/2026 — GPU stack + observability tiles (audit pass):** **`hl-infer`** (native systemd, `:9095`; `siteMonitor` + `href` → `http://psicopompo:9095/v1/health`) and **`ComfyUI`** (Docker chip `comfyui`, description "on demand (GPU lease)") added to the **Psicopompo** group; **`StênioREC`** moved from the Sumænimá group to **Psicopompo** (Docker chip retained — it is the `steniorec` container with a healthy healthcheck, so a `siteMonitor` was **rejected** per the status-chip convention); **`Loki`** (`monitoring-loki`, `:3100`) and **`Alertmanager`** (`monitoring-alertmanager`, `:9093`) added to the **Kavure** group (running and in `ports.md` but absent from the dashboard). Audit also flagged, **not changed**: **`Project Zomboid` tile points at a non-existent container `pz-server`** (the PZ dedicated server runs as a child process of `zomboid-panel` — no docker socket mount), **`Minecraft Server` `description`** drifted from the documented `Docker`, and `ports.md` §2.2 still listed the Miracena stack under **kavure** though it runs on **kuaray** (corrected). Backup: `services.yaml.bak-20261012-gpu-tiles`; strict duplicate-key check + Homepage `js-yaml` pass; reloaded via `GET /api/revalidate` (`{"revalidated":true}`).

> **13/10/2026 — "Sumænimá API" tile description corrected (doc-side):** the live tile still reads
> `description: Fastify Core Swarm · Kavure`, but the API is **not Fastify** — `sae-core_api` is a
> **Rust Axum** service (`sumaenima-server:cpu`, overlay-only on `sae-net:9090`). Verified against
> [`services/steniobot.md`](steniobot.md) (`Rust Axum 0.8 backend`) and the deployed image.
> **Applied on the host (13/10/2026):** the tile now reads `description: REST/WS API · Kavure`
> (normalized in the tile-standardization pass; see the convention above). The `href`/`siteMonitor`
> (`https://sumaenima.chimaera-heptatonic.ts.net/api/health`) are correct and unchanged.

> **13/10/2026 — `Project Zomboid` tile: invalid Docker chip removed (HB-038):** The tile carried
> `server: kavure` + `container: pz-server`, but **no `pz-server` container exists** (Docker API →
> 404), so the chip rendered **"not found"**. Confirmed live on kavure: `zomboid-panel` is the only
> Zomboid container (running/healthy), `docker inspect pz-server` → *no such object*, and the served
> HTML carries no chip for `pz-server` because Homepage 2.5 hydrates Docker status client-side via
> `/api/docker/statuses?server=kavure` — the container is absent from that map, and the UI falls back
> to `{status:"not found"}`. The PZ dedicated server runs as a **native child process of
> `zomboid-panel`** (the panel's active server `VaiMorreSim` has `isRemote:false` → provider
> `native`; the panel has **no docker socket mount**), and the game is currently **down** (no UDP
> `16261/16262` listener; the server has been stopped since **2026-08-26** and `hl-zomboid-restart.timer`
> is gone — only `hl-zomboid-backup.timer` remains). Per the status-chip convention, a game server with
> a custom binary protocol gets a **`minecraft-status`-style HTTP probe + `siteMonitor`** — but **no
> Zomboid status endpoint exists yet** (`zomboid-panel`'s API is auth-gated: `/api/servers/status` →
> `401`; `/api/health` reflects only the panel, and the panel's own healthcheck is `wget :3001/` →
> panel UI). A chip on `zomboid-panel` was **rejected** (the manager stays up while the game is down →
> false uptime). **Applied:** the misleading `server`/`container` keys were **removed** from the tile
> (now `icon` + `href` + `description` only). **Proposed, not yet deployed (kavure is read-only for
> this pass):** a native **`zomboid-health`** endpoint (Rust, mirroring `minecraft-status`: RCON TCP
> `27015` probe → `200` up / `503` down; candidate port `:9098`) + `siteMonitor: http://kavure:9098`.
> Backup: `services.yaml.bak-20261013-zomboid`; strict duplicate-key check + Homepage `js-yaml` pass;
> reloaded via `GET /api/revalidate` (`{"revalidated":true}`).

> ⚠️ **Correction to the entry above (13/10/2026, same day):** the claim that the PZ dedicated server runs as a
> "native child process of `zomboid-panel`" was **wrong**. Evidence: `zomboid-start` is `docker compose up -d`
> (it starts the **`pz-server` container**), `zomboid-stop` is `docker compose down` (it removes it), and the
> `zomboid-stop` log shows `Container pz-server Stopping/Removed` with the pre-stop RCON `save` answered at
> **`127.0.0.1:27015`** — a host-published port that only the container owns. The `zomboid-panel` `isRemote:false`
> flag is a **panel-side artifact**: the panel has no docker socket, does not start the container, and only
> **RCONs** to `pz-server` over the shared `zomboid_default` network. The `pz-server` container exists **whenever
> the game runs**; it was absent on 13/10 only because the game had been `docker compose down`'d on **26/08**.
> See [`zomboid/project-zomboid.md`](zomboid/project-zomboid.md).

> **13/10/2026 — Tile descriptions standardized + `StênioREC` back to the Sumænimá column + `Project Zomboid` gets a real chip (`zomboid-health`):**
> **1. `StênioREC` group corrected** — moved back to the **Sumænimá (ΣÆ Produção)** column (verified live on
> psicopompo: standalone container `steniorec`, `sumaenima-server:cuda`, up/healthy; `server`/`container` chip
> target truthful and unchanged — only the column moved).
> **2. All 73 tile descriptions normalized** to `<What it is> · <Host>` (see the convention above; 69 rewritten,
> longest 82 → 34 chars).
> **3. `Project Zomboid` now has a truthful chip.** A native Rust **`zomboid-health`** endpoint was deployed on
> **kavure `:9098`** (mirroring `minecraft-status`: TCP probe of the game's RCON `27015` → `200 up` / `503 down`,
> HEAD without body) and the tile uses **`siteMonitor: http://kavure:9098`** (no Docker chip). The game has been
> **stopped since 26/08/2026**, so the chip correctly reports **down** today — the whole point is that it cannot
> lie. Source: `MNEMOCINE-OPS/provisioning/zomboid-health/` + `provisioning/systemd/hl-zomboid-health.service`.
> Backup: `services.yaml.bak-20261013-std`; strict duplicate-key check + Homepage `js-yaml` pass; reloaded via
> `GET /api/revalidate` (`{"revalidated":true}`).


> **09/10/2026 — Tile descriptions standardized to English (Tier A):** all `description:` values translated from PT-BR to EN (e.g. `Automação Homelab` → `Homelab Automation`, `Automação & Workflows` → `Automation & Workflows`, `Monitoramento Uptime` → `Uptime Monitoring`, `Servidor Push` → `Push Server`). Backup: `services.yaml.bak-20261009-en`; reloaded via `GET /api/revalidate`.

> **13/10/2026 — `Syncthing · Ybytu` tile added (keeps the edge honest):** ybytu was **re-commissioned** as a Syncthing peer for one purpose — an off-site (datacenter) copy of the KeePass DB, so losing `psicopompo` does not lose the secret store — but it receives **only** `AlgoAqui.kdbx` (`.stignore` = `!/AlgoAqui.kdbx` + `*`; the unencrypted identity documents in that folder never reach the host; see [`syncthing.md`](syncthing.md)). Added to the **Ybytu (Cloud Borda)** group: `icon: syncthing`, `description: File sync · Ybytu`, `siteMonitor: http://127.0.0.1:8384` — loopback on purpose, because the container runs in `network_mode: host` and the probe reaches the local GUI (verified `200` from inside the container). **No `href`**, per Rule 7 as corrected above (the chip renders without one in the current image). **Tiles 73 → 74**, `siteMonitor` 13 → 14. Backup: `services.yaml.bak-20261013-syncthing-ybytu`; strict duplicate-key + Homepage `js-yaml` pass; verified in the served HTML (icon, description, `service-site-monitor` element) and via `GET /api/services`. Deployment notes recorded: **the `services.yaml` and the compose live only on ybytu** (`/home/ubuntu/homelab/homepage/`) — **not** in a repo and **not** mirrored to the NAS, which is a Config-as-Code gap (see the governance note below).

### Status Standard (CONVENTION — Enforced for all additions)

| Service Type | Status Source | Config in `services.yaml` |
|---|---|---|
| **HTTP Service** | Chip `siteMonitor` — latency in **ms** | `siteMonitor: <url>` |
| **Docker service without HTTP** (games, MQTT) | Docker badge (running/stopped dot) | `server:` + `container:` |
| **Native service** (systemd daemon without container) | Chip `siteMonitor` | `siteMonitor: <url>` |

**Rules:**
1. **HTTP → `siteMonitor`** (latency chip in ms). This is the preferred default.
2. **Non-HTTP → Docker badge** (`server` + `container`). E.g.: Valheim Server (`valheim-server`).
   - **Game servers with custom binary protocols (e.g. Minecraft)** → To maintain a **compact chip + true in-game state**, deploy a **lightweight HTTP status endpoint** on the host and configure `siteMonitor: <url>`. On kavure: `minecraft-status` service (port `9095`, Minecraft SLP probe on `25565` → 200 up / 503 down). Avoid the `crafty-controller` badge (the manager stays up even when the server crashes) and avoid the `minecraft` widget (renders an oversized 3-field card outside UI conventions).
   - **⚠️ The Docker chip must point at the container that actually runs the game.** A chip on the *manager* is a false-uptime signal (it stays up while the game is down). The **Project Zomboid** tile's `pz-server` chip was **removed (13/10)** in favour of a **`siteMonitor`**: the game runs in the `pz-server` container, which is **removed** (`docker compose down`) whenever the game is stopped, so a chip would read "not found" rather than a red "down". The **`zomboid-health`** endpoint (`kavure:9098`, RCON `27015` probe) reports the true state — see changelog and [`zomboid/project-zomboid.md`](zomboid/project-zomboid.md).
3. **⚠️ Avoid `customapi` widget** — Renders an oversized card panel rather than a compact status chip and fails easily on API schema changes. Only use when no standard alternative exists and visually validated.
4. **Environment variables**: For credentials/tokens in gethomepage, define them in the config directory `.env` with the **`HOMEPAGE_VAR_` prefix** (e.g. `HOMEPAGE_VAR_CRAFTY_API_KEY=...`) and reference via `{{HOMEPAGE_VAR_CRAFTY_API_KEY}}`. Without the prefix, variables remain unset.
5. **Swarm services** (sae-core/sae-edge): Badge mapped via service name + `swarm: true` on the `docker.yaml` instance (dockerproxy with `SERVICES=1`).
6. **⚠️ Local services on Ybytu (same host as Homepage):** NEVER use the Tailscale IP (`100.115.253.109`) in `siteMonitor` for containers running in `network_mode: host` or lacking DNAT port forwarding. When Homepage ran in bridge mode, it could not reach the host's Tailscale IP (`EHOSTUNREACH` via iptables `icmp-host-prohibited`, throwing 500 errors). Monitor local ybytu containers via Docker Socket (`server: ybytu`, `container: <name>`), retaining the public/tailnet URL in `href` for browser navigation. **(Update 08/10/2026:** The bridge `EHOSTUNREACH` constraint was superseded: Homepage now runs in **`network_mode: host`** and internal probes reach both `127.0.0.1:9096` and `ybytu:9096` cleanly. Docker Socket monitoring remains the recommended default; MagicDNS `siteMonitor` references also function correctly.**)**
7. **⚠️ `siteMonitor` and `href` — version-dependent, do not trust the old "silently dropped" rule.** On 08/10/2026 (Homepage v?) the chip was dropped without an `href`. **Re-verified 13/10/2026 on the running image `ghcr.io/gethomepage/homepage:latest` (Next.js 16.3.8, on ybytu): the `service-site-monitor` element DOES render with `siteMonitor` alone and no `href`** — proven in the served HTML for the new **Syncthing · Ybytu** tile. So an entry that lacks a UI may legitimately carry a `siteMonitor` with no `href`. Keep adding a valid `href` whenever one exists (browser navigation); do **not** invent a dead `href` just to make a chip appear.

> **08/10/2026 — `href` Corrections:** 6 service links for **ybytu** had `http://127.0.0.1:PORT`, opening on the **client machine** rather than ybytu. Migrated to `http://ybytu:PORT` (MagicDNS hostname). Impacted: AdGuard admin (`:3000`), Uptime Kuma (`:3002`), ChangeDetection (`:8082`), Ntfy (`:8083`), and WoL relays (`:9096`). Backup: `services.yaml.bak-20261008-href`.  
>  
> **08/10/2026 — MagicDNS Standard:** **All** remote `href` and `siteMonitor` entries migrated from raw Tailscale IPs to **MagicDNS hostnames** (`100.82.51.112`→`psicopompo`, `100.124.146.77`→`kavure`, `100.94.209.99`→`kuaray`, `100.115.253.109`→`ybytu`, `100.66.224.34`→`ybyra`). Verified: The container resolves all hostnames via Node DNS lookup. **Local services on ybytu maintain `127.0.0.1` in `siteMonitor`** (see Rule 6). Backup: `services.yaml.bak-20261008-nomes`.  
>  
> **08/10/2026 — Cleanup Pass:** Corrected 3 non-standard items: (1) **Crafty** `href` from FQDN to short MagicDNS name (`https://kavure:8444`); (2)+(3) Both `siteMonitor` entries for **wol-relay** updated to `http://ybytu:9096/health`. Final state: Zero hardcoded raw Tailscale IPs in `services.yaml`; FQDNs preserved strictly for public Funnels (`sumaenima.*` and `miracena.*`). Backup: `services.yaml.bak-20261008-magicdns`.  
>  
> **08/10/2026 — `minecraft-status` (HEAD Support):** Minecraft `siteMonitor` raised `<httpProxy> Error` because the native endpoint returned **HEAD responses with bodies** (violating RFC 7231 §4.3.2). Resolved in Rust source (`SUMAENIMA-HUB/provisioning/minecraft-status`): HEAD returns empty body. Validated with zero log errors. See [`minecraft-status.md`](minecraft-status.md).  
>  
> **08/10/2026 — Unbound Tile (Invalid Docker Chip → Mini Endpoint):** The tile used `server: kavure` + `container: unbound`, but unbound is **native systemd** — showing "not found". In accordance with conventions (**native service without HTTP → lightweight HTTP status endpoint + `siteMonitor`**), created **`unbound-status`** (`:9097`, Rust, in `SUMAENIMA-HUB/provisioning/unbound-status/`) with `siteMonitor: http://kavure:9097`. Backup: `services.yaml.bak-20261008-unbound-status`.
>  
> **30/10/2026 — StênioSentinel added to Miracena (Kuaray):** Added tile for **StênioSentinel** (`miracena-stenio`, `:9099`) with Docker badge (`server: kuaray` + `container: miracena-stenio`) and `href: http://kuaray:9099/health`. Icon `/icons/sumaenima.svg`. Monitored live via `dockerproxy` on Kuaray (`100.94.209.99:2375`). Backup: `services.yaml.bak-20261030-stenio`.

### Custom Icons (`config/icons/`)

| Icon | Origin |
|---|---|
| `sumaenima.svg` | Sumænimá branding logo (`logo-8.svg`) |
| `zomboid.png` | Spiffo mascot from Project Zomboid (`spiffo.png` from `fpsacha/zomboid-control-panel`) |
| `zombie.svg` | Panel visual asset (`zombie.svg` from same repository) |

## Maintenance

```bash
docker restart homepage
```

> **Applying Configuration Changes:** Homepage is **statically generated** — after modifying `services.yaml`/`settings.yaml`, regenerate the dashboard via the **refresh button** (bottom right corner) or:  
> ```bash
> curl http://127.0.0.1:3001/api/revalidate   # takes ~1 min; returns on completion
> ```  
> No container rebuild required. `docker restart homepage` also refreshes on initial request.

> **⚠️ Healthcheck:** Upstream container image executes `wget 127.0.0.1:3000` (IPv4) but Next.js 16 binds to IPv6 — causing default healthchecks to fail and triggering autoheal loops. Resolved in `compose.yml` with custom healthcheck using `[::1]`.

Container logs are managed by Docker and Watchtower handles automatic image updates.

> **31/10/2026 — Miracena identity:** the group `Miracena (Kuaray)` carries the client's icon (`config/icons/miracena.svg`, set through `layout:` in `settings.yaml`, which now lists all seven groups in their existing order with `style: column`). New static icons are only served after `docker restart homepage`. Ybyra has no separate Homepage: it is the `Ybyra (Cloud Borda)` group of this instance.

> **31/10/2026:** the Miracena group no longer carries an icon in its title (no other group has one); the platform tile has a single status chip (`siteMonitor` on `/api/method/ping`). Planned: move the whole Homepage to `kavure` (HB-095).
