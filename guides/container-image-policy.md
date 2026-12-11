---
tags: [homelab, docker, compose, config, tutorial]
---

# Canonical Container Image and Versioning Policy (Mnemocine)

> **Standard Established on 29/10/2026:** Defines tag governance, the update cycle and the Docker image pinning rules on every node of the fleet (`psicopompo`, `kavure`, `ybytu`, `ybyra`, `kuaray`).

---

## 1. Engineering Philosophy: The 4-Layer Hybrid Policy

In high-reliability professional infrastructures (SRE and CNCF standards and corporate production environments), Docker image management is guided by two fundamental principles:

1. **The "Everything `:latest`" Anti-pattern (*Rolling Drift Trap*):**
   - `:latest` images in databases or stateful applications introduce silent breakage in the middle of the night (automatic schema migrations, table corruption, broken legacy plugins).
   - It invalidates reproducibility: it prevents deterministic disaster recovery and vulnerability (CVE) auditing.
2. **The "Total and Unrealistic Freeze" Anti-pattern (*Dependency Rot*):**
   - Pinning strict patches on everything without exception (e.g. `glances:4.3.0.1`, `steamcmd:2024-01`) makes the infrastructure rot. Utilities miss security patches, and game wrapper containers (SteamCMD) break as soon as Valve changes Steam API protocols.

The **4-Layer Hybrid Policy** balances maximum safety where there is data and convenience/agility where the service is ephemeral or driven by external APIs.

```
┌────────────────────────────────────────────────────────────────────────┐
│ CAMADA 1: Pinagem Estrita SemVer (Major.Minor)                         │
│ Bancos de Dados, CMS, Auth, Gateways de Borda (NUNCA auto-update)       │
├────────────────────────────────────────────────────────────────────────┤
│ CAMADA 2: Game Servers & Wrappers de Jogo                              │
│ Wrapper estável / latest + Engine atualizada via SteamCMD no boot      │
├────────────────────────────────────────────────────────────────────────┤
│ CAMADA 3: SemVer Flutuante por Major (:1, :v2, :YYYY.MM)               │
│ Dashboards, automações e indexadores (recebe patches, bloqueia breaks) │
├────────────────────────────────────────────────────────────────────────┤
│ CAMADA 4: Utilitários Stateless de Infraestrutura                      │
│ Telemetria e manutenção contínua (:latest monitorado por Watchtower)   │
└────────────────────────────────────────────────────────────────────────┘
```

---

## 2. The Four Layers of the Homelab

### Layer 1: Strict Pinning (SemVer Patch/Minor) — Critical & Stateful
- **Criterion:** Services that persist relational schemas, customer data, edge TLS certificates or sensitive configuration files.
- **Versioning Rule:** Always pin `major.minor` or `major.minor.patch` (e.g. `mariadb:11`, `postgres:16-alpine`, `wordpress:6.6.2-php8.3-apache`).
- **Watchtower Behavior:** **MANDATORILY DISABLED** via the label `com.centurylinklabs.watchtower.enable: "false"`.
- **Update Procedure:** Exclusively manual, preceded by a full backup (`config-backup`, SQL dump) and a reading of the official changelog.

### Layer 2: Game Servers (SteamCMD / Runtimes)
- **Criterion:** Dedicated game servers where the Docker container acts only as a Linux/GLIBC/Wine environment and Steam download orchestrator.
- **Versioning Rule:**
  - **Project Zomboid:** The container (`zomboid-panel:latest` / `danixu86/project-zomboid-dedicated-server:latest`) MUST stay `:latest` to keep compatibility with Valve libraries. The game server executable is updated via SteamCMD at startup (`app_update 380870 validate`).
  - **Valheim:** Wrapper pinned to the major (`mbround18/valheim:3`) for BepInEx script stability, with a daily game update at 03:00 via the internal SteamCMD.
  - **Minecraft (Dominium / Crafty 4):** The Crafty panel runs on `:latest` or the stable `:4` tag. The game server version (Java Fabric 1.21.1) is 100% static and controlled by the mod ecosystem and `.jar` files in `/srv/data/minecraft/`.

### Layer 3: Floating SemVer by Major (`:1`, `:v2`, `:YYYY.MM`)
- **Criterion:** Auxiliary applications, dashboards, media indexers and automations.
- **Versioning Rule:** Use the most recent Major Version tag (e.g. `uptime-kuma:1`, `adguardhome:v0.107`, `binwiederhier/ntfy:v2`, `grafana/grafana:11`).
- **Benefit:** The container receives bug fixes and security patches automatically, but is shielded from major architecture overhauls that break backward compatibility.
- **`:latest` exceptions in this layer:**
  - **SearXNG (`searxng/searxng:latest`):** It is a rolling-release project that depends on constant adaptations to search engine scrapers. It runs isolated with its own Valkey.
  - **Media Addons and Scrapers (`aiostreams:latest`, `flaresolverr:latest`, `comet:latest`):** Must run the most recent version to keep up with external provider API changes.

### Layer 4: Stateless Infrastructure Utilities
- **Criterion:** Monitoring daemons, socket proxies and cleanup tools that keep no state on disk.
- **Versioning Rule:** `:latest` with continuous updates via Watchtower.
- **Services:** `containrrr/watchtower`, `willfarrell/autoheal`, `nicolargo/glances`, `tecnativa/docker-socket-proxy`.

---

## 3. Full Fleet Mapping (5 Nodes)

### 3.1. Node `psicopompo` (Workstation / AI / Registry)

| Service / Container | Current Image | Layer | Recommended Policy | Watchtower |
|---|---|---|---|---|
| `registry` | `registry:3` | Layer 1 | `registry:3` (Pinned) | Blocked |
| `steniorec` | `sumaenima-server:cuda` | Internal | Local build / CI | Manual |
| `glances` | `nicolargo/glances:ubuntu-latest-full` | Layer 4 | `:ubuntu-latest-full` | Enabled |
| `watchtower` | `containrrr/watchtower:latest` | Layer 4 | `:latest` | Self-managed |
| `autoheal` | `willfarrell/autoheal:latest` | Layer 4 | `:latest` | Enabled |
| `dockerproxy` | `tecnativa/docker-socket-proxy:latest` | Layer 4 | `:latest` | Enabled |
| `node-exporter` | `prom/node-exporter:v1.9.0` | Layer 4 | `prom/node-exporter:v1` | Enabled |
| `promtail` | `grafana/promtail:3.2.0` | Layer 4 | `grafana/promtail:3` | Enabled |

### 3.2. Node `kavure` (Dedicated Server / Swarm Manager)

| Service / Container | Current Image | Layer | Recommended Policy | Watchtower |
|---|---|---|---|---|
| `sae-core_db` | `pgvector/pgvector:pg16` | Layer 1 | `pgvector/pgvector:pg16` | Blocked |
| `sae-core_umami-db` | `postgres:15-alpine` | Layer 1 | `postgres:15-alpine` | Blocked |
| `sae-core_valkey` | `valkey/valkey:8-alpine` | Layer 1 | `valkey/valkey:8-alpine` | Blocked |
| `n8n-postgres` | `postgres:16-alpine` | Layer 1 | `postgres:16-alpine` | Blocked |
| `searxng-valkey` | `valkey/valkey:9-alpine` | Layer 1 | `valkey/valkey:9-alpine` | Blocked |
| `n8n` | `docker.n8n.io/n8nio/n8n:stable` | Layer 3 | `:stable` or `:1` | Blocked (manual) |
| `homeassistant` | `homeassistant/home-assistant:2026.12.0` | Layer 3 | `:YYYY.MM` pinned exact (monthly bump) | Blocked |
| `homepage` | `ghcr.io/gethomepage/homepage:v2.9.1` | Layer 3 | `:v<major.minor.patch>` | Enabled |
| `pihole` | `pihole/pihole:latest` | Layer 3 | `pihole/pihole:2024` or `:latest` | Enabled |
| `calibre` | `crocodilestick/calibre-web-automated:latest`| Layer 3 | `:latest` | Enabled |
| `navidrome` | `deluan/navidrome:latest` | Layer 3 | `:latest` (or `:0.53`) | Enabled |
| `searxng-core` | `searxng/searxng:latest` | Layer 3 | `:latest` | Enabled |
| `aiostreams` | `viren070/aiostreams:latest` | Layer 3 | `:latest` | Enabled |
| `comet` | `ghcr.io/g0ldyy/comet:latest` | Layer 3 | `:latest` | Enabled |
| `valheim-server` | `mbround18/valheim:3` | Layer 2 | `mbround18/valheim:3` (SteamCMD) | Blocked |
| `zomboid-panel` | `ghcr.io/fpsacha/zomboid-panel:latest` | Layer 2 | `:latest` (SteamCMD) | Blocked |
| `crafty-controller` | `registry.gitlab.com/.../crafty-4:latest`| Layer 2 | `:latest` (static Java engine)| Blocked |
| `monitoring-prometheus` | `prom/prometheus:v2.55.1` | Layer 1 | `prom/prometheus:v2` | Blocked |
| `monitoring-grafana` | `grafana/grafana:11.3.0` | Layer 1 | `grafana/grafana:11` | Blocked |
| `monitoring-loki` | `grafana/loki:3.2.0` | Layer 1 | `grafana/loki:3` | Blocked |
| `monitoring-alertmanager` | `prom/alertmanager:v0.27.0` | Layer 1 | `prom/alertmanager:v0.27` | Blocked |

### 3.3. Node `kuaray` (Standby / Miracena / Media Stack)

| Service / Container | Current Image | Layer | Recommended Policy | Watchtower |
|---|---|---|---|---|
| `miracena-wordpress` | `wordpress:6.6.2-php8.3-apache` | Layer 1 | `wordpress:6.6.2-php8.3-apache` | Blocked |
| `miracena-mariadb` | `mariadb:11` | Layer 1 | `mariadb:11` | Blocked |
| `miracena-postgres` | `postgres:16-alpine` | Layer 1 | `postgres:16-alpine` | Blocked |

| `miracena-nginx-proxy-manager` | `jc21/nginx-proxy-manager:latest` | Layer 1 | `jc21/nginx-proxy-manager:2.11` | Blocked |
| `miracena-tunnel` | `tailscale/tailscale:latest` | Layer 4 | `:latest` | Deliberately disabled since 2026-10-29 (HB-099) |
| `prowlarr` | `lscr.io/linuxserver/prowlarr:latest` | Layer 3 | `:latest` | Enabled |
| `transmission` | `lscr.io/linuxserver/transmission:latest` | Layer 3 | `:latest` | Enabled |
| `lidarr` | `lscr.io/linuxserver/lidarr:latest` | Layer 3 | `:latest` | Enabled |
| `slskd` | `slskd/slskd:latest` | Layer 3 | `:latest` | Enabled |
| `soularr` | `mrusse08/soularr:latest` | Layer 3 | `:latest` | Enabled |
| `flaresolverr` | `ghcr.io/flaresolverr/flaresolverr:latest` | Layer 3 | `:latest` | Enabled |
| `syncthing` | `linuxserver/syncthing:1.29.7` | Layer 1 | `linuxserver/syncthing:1` | Blocked |

### 3.4. Node `ybytu` (Cloud Edge / DNS)

| Service / Container | Current Image | Layer | Recommended Policy | Watchtower |
|---|---|---|---|---|
| `adguardhome` | `adguard/adguardhome:v1.0.1` | Layer 3 | `adguard/adguardhome:v1.0` (currently pinned exact) | Blocked (DNS core) |
| `uptime-kuma` | `louislam/uptime-kuma:1.23.17` | Layer 3 | `louislam/uptime-kuma:1` | Enabled |
| `ntfy` | `binwiederhier/ntfy:v2.38.3` | Layer 3 | `binwiederhier/ntfy:v2` | Enabled |
| `changedetection` | `dgtlmoon/changedetection.io:0.71.1` | Layer 3 | `:0.71` (was wrongly documented as `:latest`) | Enabled |

### 3.5. Node `ybyra` (Cloud Edge / Ingress)

| Service / Container | Current Image | Layer | Recommended Policy | Watchtower |
|---|---|---|---|---|
| `sae-edge_proxy` | `.../nginx-sumaenima:latest` | Layer 1 | Built from the SUMAENIMA-HUB repo (`stacks/edge.yml`) — exception **E1** | CI Deploy |
| `sae-edge_umami` | `.../sumaenima-umami:latest` | Layer 1 | Built from the SUMAENIMA-HUB repo (`stacks/edge.yml`) — exception **E1** | CI Deploy |
| `sae-edge_tunnel`| `tailscale/tailscale:latest` | Layer 4 | `:latest` | Enabled |

---

## 4. Operations Runbook: How to Update Safely

### 4.1. Updating Layer 1 Services (Databases, CMS, Auth)
1. **Change Audit:** Read the official release notes of the target version (check for breaking changes or irreversible migrations).
2. **Preventive Snapshot / Backup:**
   ```bash
   config-backup
   # Para bancos de dados (ex: MariaDB na Miracena):
   sudo miracena-backup
   ```
3. **Compose Edit:** Change the semantic tag in the compose file (e.g. `wordpress:6.6.2-php8.3-apache` → `wordpress:6.6.3-php8.3-apache`).
4. **Controlled Deploy:**
   ```bash
   docker compose pull <servico>
   docker compose up -d <servico>
   ```
5. **Health Check:** Follow the logs (`docker compose logs -f <servico>`) and check the status with `docker ps`.

### 4.2. Updating Game Servers (Layer 2)
- **Project Zomboid:**
  ```bash
  zomboid-restart # Executa RCON save prévio e reinicia; o SteamCMD atualiza a build 42
  ```
- **Valheim:**
  - The container's internal script checks for updates via SteamCMD every day at 03:00.
  - To force an immediate manual update: restart the container (`docker restart valheim-server`).
- **Minecraft:**
  - Mod/loader updates follow the Prism Launcher / Server parity runbook via `sync_mods.py` (see `mnemocine/services/crafty.md`).

### 4.3. How to Block Watchtower on Critical Services
To make sure Watchtower ignores stateful containers, declare the label explicitly in `docker-compose.yml`:

```yaml
services:
  meu-banco-ou-cms:
    image: postgres:16-alpine
    labels:
      - "com.centurylinklabs.watchtower.enable=false"
```

### 4.4. Fleet Audit of the Watchtower Label (2026-12-04)

The label is not missing everywhere. The Miracena stack on `kuaray` (`/srv/data/miracena/docker-compose.yml`, lines 9, 32, 65, 93, 118 and 185) already carries `com.centurylinklabs.watchtower.enable=false` on postgres, nginx-proxy-manager, wordpress, mariadb, n8n and stenio. What is really missing are **13 targets**: `psicopompo` 1 (`registry`); `kavure` 6 standalone (prometheus, loki, grafana, alertmanager, n8n-postgres, searxng-valkey) plus 3 Swarm in `stacks/core.yml` (sae-core db, valkey, umami-db — there `labels:` is a **service** label, so it must sit under `deploy.labels` to reach the container); `kuaray` 4 (syncthing, which is not even in `WATCHTOWER_DISABLE_CONTAINERS`, and the frappe db, redis-queue and redis-cache, protected today only by container name in the exclusion list, so renaming a container reopens the gap); `ybytu` 1 (`adguardhome`, whose `labels:` block already exists and only needs the key).

**The order matters, and it is the opposite of the intuitive one.** No host runs `WATCHTOWER_LABEL_ENABLE=true` today: `psicopompo` sets only `DOCKER_API_VERSION` and therefore keeps the 300 s default, the most aggressive schedule of the fleet; `kavure` uses `SCHEDULE=03:00`; `kuaray` uses `POLL_INTERVAL=86400`; `ybytu` uses `--interval 86400`. Without that flag the label is inert. Turning it on first silently freezes every service not explicitly marked `enable=true` (~30: pihole, calibre, navidrome, searxng-core, aiostreams, comet, prowlarr, transmission, lidarr, slskd, soularr, flaresolverr, glances, node-exporter, promtail, autoheal, uptime-kuma, ntfy, homepage, changedetection, dockerproxy).

1. **Opt in first** — write `com.centurylinklabs.watchtower.enable=true` on the services that must keep updating. No restart and no behaviour change: the flag is still off, so the label does nothing yet.
2. **Block second** — add `enable=false` to the 13 targets, recreating each one inside the window below.
3. **Flip last** — set `WATCHTOWER_LABEL_ENABLE=true` and restart Watchtower, one host at a time, then confirm with `docker ps` and `docker logs watchtower`.

| Recreating the container… | Services |
|---|---|
| **Short gap (3–10 s, state on a volume)** | prometheus, loki, grafana, alertmanager, searxng-valkey |
| **Needs a window** | n8n-postgres (n8n down 10–20 s) · registry (hub deploy and pull broken) · adguardhome (edge DNS down 5–10 s) · sae-core db + valkey + umami-db (hub API without a database 10–30 s, needs `docker stack deploy`) · miracena frappe db/redis-queue/redis-cache (client ERP, back up first) · syncthing (pauses the fleet sync mesh) |

> **Scope correction for GB-554.** The original evidence — "`rg` finds zero occurrences across every mirrored compose" ([backlog](../backlog.md)) — looked at the config mirror, not at the hosts. The mirror does not carry `/srv/data/miracena` ([HB-153](../backlog.md)), so "zero occurrences" was a scope artefact, not a statement about the fleet.

---

## 5. Integration with StênioSentinel

The Rust governance engine (`governance/stenio/src/infra.rs`) proactively validates the image rules through the code **`SEC-COMPOSE-PINNED-IMAGE`**:

- Emits a **CRITICAL WARNING** if database or CMS engines (service names containing `wordpress`, `mariadb` or `postgres`) use `:latest` or floating tags without SemVer.
- Accepts `:latest` for telemetry utilities and game server wrappers recognized in the homelab taxonomy.

---

## 6. Exceptions Register

An exception is legitimate only when the tag is **assigned by a pipeline** (nobody types it) or the
project **has no versioned tags at all**. Each entry names the owner of the tag, the reason, and what
would close it. Everything else is a violation, no matter how long it has been running.

### 6.1. E1 — `sae-edge` built images stay `:latest` (owner: SUMAENIMA-HUB build pipeline)

| Service | Image | Why the tag must float |
|---|---|---|
| `sae-edge_proxy` | `psicopompo…:5000/nginx-sumaenima:latest` | Built by `build_infra.sh` / `deploy.yml` on psicopompo, pushed to the local registry and deployed with `docker stack deploy -c stacks/edge.yml sae-edge`. The pipeline overwrites `:latest` on every build; a digest or version pin in `edge.yml` would freeze the edge at the build of the day and make the next `stack deploy` a manual edit — the deploy would silently keep serving the old nginx. |
| `sae-edge_umami` | `psicopompo…:5000/sumaenima-umami:latest` | Same pipeline, same stack, same failure mode. |

**Closing condition:** have the pipeline push `:v<git-sha>` (or `:<semver>`) *in addition to* `:latest`
and let `edge.yml` reference the sha tag; the digest is then reviewable in the diff of every deploy.
Until that exists, pinning here trades a real risk (deploy stops updating the edge) for a cosmetic one
(the tag is not a version), so the exception stands. Digest of the running images is recorded in §7.3.

### 6.2. Sanctioned `:latest` (not violations)

- **Layer 4 utilities** (§2, Layer 4): `containrrr/watchtower`, `willfarrell/autoheal`,
  `nicolargo/glances`, `tecnativa/docker-socket-proxy`, `grafana/promtail`, `prom/node-exporter` when
  floated. They keep no state; `:latest` plus Watchtower is the intended model.
- **Layer 3 projects that only publish `:latest` or that track an external API**: `searxng/searxng`,
  `viren070/aiostreams`, `ghcr.io/g0ldyy/comet`, `ghcr.io/flaresolverr/flaresolverr`,
  `pihole/pihole`, `crocodilestick/calibre-web-automated`, `deluan/navidrome`,
  `lscr.io/linuxserver/{prowlarr,transmission,lidarr}`, `slskd/slskd`, `mrusse08/soularr`.
- **Layer 2 game wrappers**: `ghcr.io/fpsacha/zomboid-panel`, `crafty-4` (the game engine itself is
  updated by SteamCMD inside the container, so the wrapper tag carries no version meaning).

### 6.3. Counting rule (how "violations" is measured)

A container is a **tag-policy violation** when all three hold: (1) it runs a tag that is `:latest` or
absent, (2) the service belongs to Layers 1–3, and (3) it is **not** named in §6.2. Layer 4 utilities
and the §6.1/§6.2 exceptions never count. This rule is what produces the 8 → 2 count in §7.

---

## 7. Audit 2026-12-04: mutable images pinned

Measured against the running fleet (`docker ps --format '{{.Names}} {{.Image}}'` on `psicopompo`,
`kavure`, `ybytu`, `ybyra`, `kuaray`), not against the config mirror.

### 7.1. Result

| Before | After | Delta |
|---|---|---|
| 8 violations (kavure 2, ybytu 4, ybyra 2) | 2 (ybyra, exception E1) | −6 |

### 7.2. What changed (compose edited, container NOT recreated)

| Host | Service | Compose file | Old tag | Pinned to | Version in use |
|---|---|---|---|---|---|
| kavure | `homeassistant` | `/srv/data/homeassistant/compose.yml` | `:latest` | `2026.12.0@sha256:c9919da0…` | 2026.12.0 (`io.hass.version`) |
| kavure | `homepage` | `/srv/data/homepage/compose.yml` | `:latest` | `v2.9.1@sha256:62d91aa4…` | v2.9.1 (`org.opencontainers.image.version`) |
| ybytu | `adguardhome` | `/home/ubuntu/homelab/adguardhome/compose.yml` | `:latest` | `v1.0.1@sha256:53ab5679…` | v1.0.1 |
| ybytu | `uptime-kuma` | `/home/ubuntu/homelab/uptime-kuma/compose.yml` | `:latest` | `1.23.17@sha256:3d632903…` | 1.23.17 (`/app/package.json`) |
| ybytu | `ntfy` | `/home/ubuntu/homelab/ntfy/compose.yml` | `:latest` | `v2.38.3@sha256:874299b2…` | 2.38.3 |
| ybytu | `changedetection` | `/home/ubuntu/homelab/changedetection/compose.yml` | `:latest` | `0.71.1@sha256:abac7e59…` | 0.71.1 |

Pins take effect at the **next** `docker compose up -d` of that service. No container was recreated or
restarted by this audit: on `kavure` both containers still report the image they started with and
`StartedAt` 2026-12-03T06:04Z. Rollback: the four `ybytu` files and the two `kavure` files were copied
byte-for-byte to `/var/backups/compose-pin-20261204/<service>/compose.yml` **on their own host** before
the edit, and `config-backup` mirrors the result at 05:00.

Both `kavure` edits were validated with `docker compose config -q` on the host. The four `ybytu` edits
were validated the same way against byte-identical copies of those files, because the node went dark
mid-audit (see §7.5); the change itself is a single scalar on line 4 of each file and was read back with
`rg -n 'image:'` before the node dropped.

### 7.3. Exceptions with the digest they run today

| Service | Running digest | Note |
|---|---|---|
| `sae-edge_proxy` | `sha256:e9c55089…` / `f1b0c46d…` / `b1fd042e…` (three stale `nginx-sumaenima:latest` entries on ybyra) | `docker image prune` on ybyra would drop the two unreferenced ones; the running one is the first |
| `sae-edge_umami` | `sha256:1c05593d…` | service at `0/1` replicas since 2026-11-30 — see the follow-up in the backlog, not a tag question |

### 7.4. Two documentation defects this audit closed

1. `changedetection` was documented as "`:latest` allowed" while the Layer 3 rule says floating by
   major — the service was never on the allow-list, so the doc contradicted itself.
2. `homepage` was mapped to `ybytu` and recommended `:v0`; it runs on **kavure** and is at `v2.9.1`.
   `adguardhome` was recommended `:v0.107`, but upstream is on the `v1.0.x` line since the 1.0 release.

Both are the same failure mode: a recommendation column that was never re-read against the fleet, so a
service can "comply" with a table that describes a version it stopped running years of releases ago.

### 7.5. Verification debt on `ybytu` (2026-12-04, 22:33 UTC)

`ybytu` stopped answering on every port (22/53/3002/8083) and disappeared from the tailnet during this
audit, after already showing `load average 22.07` with 620 of 952 MB used at 22:18 UTC — before the
compose edits landed. The four files were edited and read back **before** it dropped; what is unverified
is only the post-edit `docker compose config -q` on the host itself and the container start times. When
the node returns:

```sh
ssh ybytu 'for s in adguardhome uptime-kuma ntfy changedetection; do
  sudo docker compose -f /home/ubuntu/homelab/$s/compose.yml config -q && echo "$s OK"; done
  docker inspect --format "{{.Name}} {{.State.StartedAt}}" adguardhome uptime-kuma ntfy changedetection'
```

A `StartedAt` older than the edit means nothing was recreated, which is the intended state; a newer one
means something ran `up -d` and the pin is already live — then `docker ps --format '{{.Image}}'` must
print the version, not `:latest`. The node's instability (1 GB VPS, load 22, ports flapping between 22:15
and 22:35) is an availability question, not a tag question, and it took `adguardhome` (edge DNS),
`uptime-kuma` and `ntfy` (the fleet's alert topic) with it: the alerting path has no off-node witness
that survives `ybytu`, which is exactly the failure `agent-global-rules` §"reporting in" warns about.
