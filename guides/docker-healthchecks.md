---
tags: [homelab, docker, monitoring, tutorial]
---

# Container Healthchecks (Homelab Standard)

**Rule:** Every Docker service must have an explicit **healthcheck** — enabling `autoheal` to restart unhealthy containers. The only documented exception is **distroless** images (which lack an internal shell), covered instead by an **external watchdog**.

## Standard Specification

```yaml
healthcheck:
  test:
    - CMD-SHELL
    - <command>
  interval: 60s
  timeout: 10s
  retries: 3
  start_period: 30s   # 40s for slower applications
```

Application rules:

- **Always test the check command INSIDE the container before applying** — listening ports, interface binds, and installed binaries vary by image (e.g., `glances` and `node-exporter` listen on the Tailnet IP rather than localhost; `wordpress`, `flaresolverr`, and `npm` only bundle `curl`; `crafty` only includes `bash`).
- Prefer `wget -q -O /dev/null <url>`; fall back to `curl -fsS -o /dev/null <url>` when wget is missing; use `nc -z 127.0.0.1 <port>` for TCP services without HTTP; `bash -c 'exec 3<>/dev/tcp/127.0.0.1/<port>'` as a last resort; and `valkey-cli ping` / `redis-cli ping` for key-value stores.
- Place the block **immediately after the `image:` key** in the service definition (a safe convention preventing multi-line indentation errors) and **validate the YAML syntax** (`docker compose config -q`) prior to redeploying.
- Create a backup copy of the compose file before editing (`*.bak-YYYYMMDD-healthcheck`).

## Exception: Distroless Containers → External Watchdog *(Historical Context)*

`dnscrypt-proxy` (kavure) ran on an image **without a shell** → it could not execute an in-container healthcheck. It was monitored by [`provisioning/dns-watchdog`](../../../homelab/mnemocine-ops/provisioning/dns-watchdog/) (Rust) via `hl-dns-watchdog.timer` (2 min) on kavure — covering frozen process states. **Since 2026-10-08**, dnscrypt-proxy is disabled, and the same watchdog monitors **native `unbound`** via `--service unbound` (systemd alone cannot detect a "running but unresponsive" daemon; the probe with a unique test label also catches broken upstream links).

## Exception: one-shot init containers *(measured 2026-12-04)*

A service whose success signal is its **exit code** is not health-checkable: `restart: "no"` plus a dependant
that waits with `depends_on: … condition: service_completed_successfully`
([compose reference, `depends_on`](https://docs.docker.com/reference/compose-file/services/#depends_on)) means the
container is already gone before a probe interval elapses — and a probe that fires during its wait loop reports
`unhealthy`, so `autoheal` restarts a site creation halfway through. A healthcheck here is not "missing
coverage": it is a defect waiting for the first slow deploy. `HEALTHCHECK` is described by Docker as a check of
"a container's health on startup" ([Dockerfile reference](https://docs.docker.com/reference/dockerfile/#healthcheck)),
which a container that exits 0 never reaches.

The fleet's instance is the Frappe stack — `configurator`, `create-site`, `migrate`. One file in three identical
copies (`sha256 4eb66ef8…`, checked 2026-12-04): `/mnt/NVME_PCI/homelab/miracena-infra/compose/frappe/compose.yml`
(source), `/srv/data/miracena/frappe/compose.yml` on kuaray (live) and the NAS mirror. `configurator` (`:17`,
`restart: "no"`), `create-site` (`:38`, waited for at `:44`) and `migrate` (`:76`, waited for at `:89`) are all
of this class.

**Known engine gap:** `INFRA-COMPOSE-HEALTHCHECK` does not honour the class and reports 6 warnings
(3 services × 2 mirrored hosts) that are not defects. `INFRA-COMPOSE-RESTART-POLICY` already exempts them through
`completed_successfully_targets()` (`governance/stenio/src/infra.rs:314`); the healthcheck branch
(`governance/stenio/src/infra.rs:458`) never calls it. Teaching that branch the same exemption is the remediation.
Do **not** silence it with `homelab.healthcheck: watchdog`: the label asserts an external watchdog, and none
watches these three.

## Coverage Status (2026-10-09 — Fleet Aligned)

> ✅ **2026-10-09 — Sweep completed fleet-wide.** The NAS mirror scan (`INFRA-COMPOSE-HEALTHCHECK`) reports **0 warnings** (down from 24). Additions this pass: `slskd`, `vert`, `autoheal`, `watchtower` (kuaray); `autoheal`, `watchtower` (ybyra); `autoheal`, `watchtower`, `zomboid-panel`, `pz-server`, `pihole`, `calibre`, `cadvisor`, `valheim` (kavure); `umami` hub compose (psicopompo). Legacy leftovers **removed** (no cold storage — not needed): `sumaenima-backup` (kuaray), the stale `sumaenima/docker-compose.yml` (ybyra — live `nginx.conf` preserved), and `crowdsec`/`nginx-proxy-manager` (ybytu).

| Host | With Healthcheck | Notes |
|---|---|---|
| **kavure** | monitoring (prometheus, loki, cadvisor, promtail, grafana, alertmanager, alertmanager-ntfy), searxng, HA, navidrome, node-exporter, glances, dockerproxy, crafty, pihole, calibre, n8n, valheim (native `pidof`), autoheal; `watchtower` via watchdog label; `unbound` via Rust watchdog; `sae-core_backup` (Swarm) | `pz-server` intentionally stopped (healthcheck declared; game RCON `:27015`) |
| **kuaray** | miracena-*, *arr, transmission, syncthing, glances, promtail, node-exporter, dockerproxy, slskd, vert, autoheal; `watchtower` via watchdog label | — |
| **ybytu** | adguardhome, changedetection, glances, promtail, node-exporter, ntfy, dockerproxy, homepage, uptime-kuma, autoheal; `watchtower` via watchdog label | — |
| **ybyra** | glances, promtail, node-exporter, dockerproxy, autoheal; `watchtower` via watchdog label; edge `proxy`/`tunnel`/`umami` (Swarm `sae-edge`) | — |
| **psicopompo** | registry, glances, promtail, node-exporter, dockerproxy, autoheal; `watchtower` + `winboat` via watchdog label; hub `umami` | — |

> **Swarm Services:** `sae-core_backup` and `sae-edge_umami` received healthchecks **inside the stack file** (`provisioning/stacks/{core,edge}.yml`) **and** via surgical `docker service update`.

> **Standardized `autoheal` (2026-10-07):** ybyra previously used `AUTOHEAL_CONTAINER_LABEL=autoheal` (only restarting containers with this label), meaning new healthchecks did **not** trigger restarts. It now uses `all`, matching the other 4 hosts, and received a managed `compose.yml` (`/home/ubuntu/homelab/autoheal/`).

### ⚠️ Identified Orphan: `sae-core_asciline`

The Swarm service `sae-core_asciline` (image `sumaenima-asciline-launch:latest`, port 8766, provisioned **2026-09-29**) **does not exist in the current `core.yml`** — it is a remnant of an earlier stack iteration (referred to in legacy docs as `n`/`sae-core_n`). It was left untouched during this pass. **Closed 2026-12-04:** `docker service ls` on kavure lists 11 services and `sae-core_asciline` is not among them — the orphan is gone, so the note is historical only.

> **Compose files created during this pass** (migrating former `docker run` commands): `dockerproxy` (ybytu, ybyra, psicopompo), `glances` (ybyra, psicopompo), `node-exporter` (psicopompo), and `adguardhome` (ybytu). All now adhere to config-as-code standards.

## Stenio Governance Enforcement (`INFRA-COMPOSE-HEALTHCHECK` Rule — 2026-10-07)

The governance engine contains a native sibling rule to `INFRA-COMPOSE-RESTART` (in `infra.rs` via `serde_yaml`): it iterates through `services:` and requires, **per service**, either a `healthcheck` **or** an explicit label exception for *distroless* images:

```yaml
    labels:
      homelab.healthcheck: watchdog
```

**Coverage:** The `homelab` scope audits the vault tree **and** the **NAS mirror** (`/mnt/BACKUP/configs-homelab`, maintained by `config-backup`) — without this, the rule would find no live compose files (the vault contains 0). Only **structural compose checks** run against the mirror (rules matching `SEC-*` are excluded on captured runtime configs), and `golden/` directories are ignored to prevent duplicate alerts. Mirror scanning triggers only when targeting the live vault (external `--path` checks do not sweep the NAS).

- **Severity:** `Warning` — non-blocking quality gate. Can be promoted to `Error` once all mirror copies are aligned and warning counts reach zero.
- **Status (2026-10-09, updated):** Dropped from ~60 → **0 warnings** across all five hosts. The 09/10 pass closed the last items: legacy/duplicate stacks were **deleted** (not cold-stored) at the user's request, and every remaining service received an explicit `healthcheck` (real probes) or the documented `homelab.healthcheck: watchdog` label (distroless: `watchtower`). The `valheim` image embeds a native `HEALTHCHECK` (`pidof valheim_server.x86_64`), now mirrored in compose. Distroless/services covered by an external watchdog retain the label — note that the Homepage Docker chip cannot show internal health for those (it shows running only).
- **Status (2026-12-04, measured):** fleet sweep of 88 containers — 78 running on the four reachable hosts (kavure 31, kuaray 30, psicopompo 8, ybyra 9 including the three `sae-edge` Swarm tasks) all report a healthcheck and `healthy`; ybytu's 10 were read from `/var/lib/docker` because its daemon socket was wedged (load 30, 952 MB RAM, `docker ps` stuck in `D`): the 5 that answered are `hc=ok` and the other 5 declare one in the mirrored compose, runtime unverified. **No live service is missing a healthcheck**; the only `hc=none` seen was `miracena-frappe-rc-create-site-1`, a one-shot of the rc130 rehearsal stack that disappeared mid-sweep. The 6 open `INFRA-COMPOSE-HEALTHCHECK` warnings are the one-shot class above, not coverage debt.
- **Validation:** Synthetic tests (`--path` external target) confirm the rule triggers **only** on services missing both `healthcheck` and the exemption label. `cargo test` 20/20, `--self-test` 60/60, `--guardian` zero integrity violations.

## Useful Commands

```bash
# Identify containers lacking a healthcheck
for c in $(docker ps --format '{{.Names}}'); do
  docker inspect --format '{{.Name}} {{if .State.Health}}{{.State.Health.Status}}{{else}}NONE{{end}}' "$c"
done

# Check available probing binaries inside a container
docker exec <c> sh -c 'for b in wget curl nc bash; do command -v $b; done'
```
