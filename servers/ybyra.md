---
tags: [homelab, server, ybyra, docker, monitoring, tailscale]
pending: [HB-166]
---

# ybyra

**Role:** Cloud edge gateway (Oracle Cloud Infrastructure Always Free) — Sumænimá primary public ingress, reverse proxy, and analytics  
**Default Shell:** bash (`/bin/bash`)  
**Swarm Role:** `primary` — Docker Swarm worker node executing the `sae-edge` stack  

## Hardware Specifications

| Component | Specification |
|---|---|
| **OS** | Ubuntu 24.04 LTS (KVM virtualized instance) |
| **Kernel** | 7.0.0-1016-oracle |
| **CPU** | AMD EPYC 7551 (2 vCPUs — Oracle free tier shape `VM.Standard.E2.1.Micro`) |
| **RAM** | 954 MB |
| **Boot Volume** | **50 GB** — Re-provisioned 2026-10-08 (downsized from 150 GB to release block storage for ARM capture) |
| **Swap** | 4 GB (`/swapfile`, `prio 10`) + **768 MB ZRAM** (`/dev/zram0`, `lz4`, `prio 100`, `systemd-zram-generator` — added 2026-11-18) |
| **Tailscale IP** | 100.66.224.34 |
| **Tailscale DNS** | ybyra.chimaera-heptatonic.ts.net |
| **Network Interface** | Virtual network (`ens3`: 10.0.0.40/24) |

## Core Operational Responsibilities

- **Primary Edge Ingress:** Terminating external public traffic via Tailscale Funnel.
- **Frontend SPA Hosting:** Serving the static production build of the Sumænimá web application (`/var/www/sumaenima`).
  - **Deploy 2026-11-09:** `stenio --deploy front` rebuilt the frontend and pushed it to `ybyra` (and the standby `kavure`), nginx reloaded, active bundle `assets/index-DRZofKRW.js`, parity confirmed. Pre-deploy snapshot on ybyra: `~/backups/sumaenima.bak-20261109.tar.gz` (4.3 MB) — rollback is `tar xzf` over `/var/www/` and a nginx reload. Rationale: the edge had been serving the 2026-10-31 02:50 build while the sources had moved on (purifier chips, i18n).
- **Reverse Proxy Routing:** Nginx reverse proxy multiplexing frontend routes, backend APIs, and web analytics.

## Public Ingress & Tailscale Funnels

| Public URL | Internal Target | Status |
|---|---|---|
| `https://sumaenima.chimaera-heptatonic.ts.net` | `http://proxy:80` | Active — Ingress for primary web application |

## Docker Swarm Services (`sae-edge` Stack — Managed by kavure)

| Service | Image | Ports | Responsibility |
|---|---|---|---|
| proxy | `nginx-sumaenima:latest` | `0.0.0.0:80` | Reverse proxy (SPA frontend, API gateway, Umami analytics) |
| tunnel | `tailscale/tailscale:latest` | — | Tailscale Funnel ingress gateway |
| umami | `sumaenima-umami:latest` | 3000 | Privacy-preserving web analytics platform |

### Traffic Routing Architecture

All inbound requests arrive through the Tailscale Funnel container and route to Nginx:
- `/` $\rightarrow$ Static React/Vite SPA hosted locally on disk (`/var/www/sumaenima`);
- `/api/` $\rightarrow$ Fast-forwarded over Swarm overlay network (`sae-net`) to `sae-core_api` on kavure;
- `/umami/` $\rightarrow$ Local container route to Umami analytics daemon.

## Standalone Infrastructure Containers

| Container | Image | Ports | Responsibility |
|---|---|---|---|
| glances | `nicolargo/glances:latest` | `100.66.224.34:61208` + `127.0.0.1:61208` | Host telemetry monitoring |
| node-exporter | `prom/node-exporter:v1.9.0` | `0.0.0.0:9100` (nft → tailnet) | Host performance metrics for Prometheus |
| promtail | `grafana/promtail:3.2.0` | — | Log shipping agent forwarding to Loki on kavure |
| dockerproxy | `tecnativa/docker-socket-proxy:latest` | `127.0.0.1:2375` | Secure socket gateway for Homepage (loopback only) |
| dockerproxy-guard | `nginx:alpine` (host network) | `100.66.224.34:2375` | Read-only allow-list in front of `dockerproxy`: only `GET`/`HEAD` and `/containers/json`, `/containers/<id>/stats`, `/version`, `/_ping` reach `127.0.0.1:2375`; every other path and method returns 403 |
| autoheal | `willfarrell/autoheal:latest` | — | Restarts unhealthy containers automatically |
| watchtower | `containrrr/watchtower:latest` | — | Automated container image updater |

> **Correction (2026-10-13):** `node-exporter`, `promtail` and `dockerproxy` were missing from this
> table. Verified live: the standalone set on ybyra is `glances`, `node-exporter`, `promtail`,
> `dockerproxy`, `autoheal`, `watchtower` (alongside the `sae-edge` Swarm services). The `glances`
> bind was also corrected to loopback + the Tailscale IP.
>
> **Verified 2026-12-04:** `docker service ls` reports `sae-edge_proxy`, `sae-edge_tunnel` and
> `sae-edge_umami` replicas on this node (the stack was redeployed during the check), `proxy`
> publishes `0.0.0.0:80`, and `https://sumaenima.chimaera-heptatonic.ts.net` answered HTTP 200.
>
> **Corrected 2026-12-06 — there are seven, not six.** `docker ps --format '{{.Names}}'` lists
> `glances`, `autoheal`, `dockerproxy`, `dockerproxy-guard`, `promtail`, `node-exporter`,
> `watchtower` (plus the three `sae-edge` tasks). `dockerproxy-guard` was created 2026-12-04
> 23:27:48Z from the `dockerproxy` compose project (`service: guard`, `restart: always`,
> `network_mode: host`) and reads `/home/ubuntu/homelab/dockerproxy/nginx.conf`, which allows only
> `GET`/`HEAD` plus `/containers/json`, `/containers/<id>/stats`, `/version`, `/_ping` and returns
> 403 for the rest — it is the read-only front Homepage talks to, and it is what now holds
> `100.66.224.34:2375`; `dockerproxy` itself moved to `127.0.0.1:2375` (verified with
> `docker ps --format '{{.Names}}\t{{.Ports}}'`).

## Container churn — `glances` restart loop (measured 2026-12-06)

The doc said `autoheal` "restarts unhealthy containers automatically"; on this host it was restarting
`glances` every two to four minutes, because the healthcheck probed an endpoint the image no longer
serves.

**Measurement before the fix.** `docker logs autoheal --since 24h | rg -c 'glances.*unhealthy'` →
**281** recreations between 06:08:22 and 20:19:03 UTC, and **115** in the last 6 h — about one every
3 min 05 s (gaps in the log: 19:44:00 → 19:46:56 → 19:49:43). `docker inspect glances` showed
`FailingStreak 1` with
`wget: server returned error: HTTP/1.1 404 Not Found`.

**Cause.** `nicolargo/glances:latest` on this host is **v5.0.0.1** (image labels
`org.opencontainers.image.version=v5.0.0.1`, built 2026-12-05T15:37:51Z), and the compose healthcheck
still called the API 4 route:

    wget -q -O /dev/null http://127.0.0.1:61208/api/4/status    → 404

Probed inside the container: `/api/4/status` → 404, `/api/5/status` → 404,
`/api/5/all/limits` → **200**. Nothing was wrong with glances itself; the probe was.

**Fix (2026-12-06 20:37 UTC).** Backed up `/home/ubuntu/homelab/glances/compose.yml` to
`compose.yml.bak-20261206-healthcheck`, changed the one line with `sd` to
`http://127.0.0.1:61208/api/5/all/limits`, `docker compose config --quiet` → exit 0, then
`docker compose up -d`, which recreated **only** the `glances` container (started
2026-12-06T20:37:49Z). No other container, service or host was restarted.

**Proof.** 17 min 46 s later (`20:55:35Z`): `status=running health=healthy failing=0
started=2026-12-06T20:37:49Z`, `RestartCount 0`, health probes returning `ExitCode 0`, and
`docker logs autoheal --since 2026-12-06T20:37:00 | rg -c glances` → **0** (versus 281/day before).

**Rollback.** `cd /home/ubuntu/homelab/glances && cp -a compose.yml.bak-20261206-healthcheck compose.yml
&& docker compose up -d` — restores the 404 probe and the loop; no data is involved.

## Edge readiness and the funnel gap (2026-12-06)

**Umami was never ready for the public route, and the database is not the reason.** Its own log
(`docker logs sae-edge_umami...`) prints, in order: `✓ Database connection successful`,
`19 migrations found in prisma/migrations`, `No pending migrations to apply`,
`✓ Database is up to date` (18:41:48 → 18:43:11 UTC). The single failure in that log is:

    2026-12-06T18:44:58.966Z  ELIFECYCLE  Command failed.

54 s after `✓ Ready in 0ms` (18:44:04), with no stack trace, and the task restarted at 18:45:08. It is
**not a cgroup OOM**: `memory.events` reads `oom_kill 0` and `memory.peak` = 227,758,080 B
(217 MiB) against a 256 MiB `HostConfig.Memory` cap. It is **not a missing migration** (19/19 applied).
What the numbers do show is a slow boot on a starved host: 169 s from container start (18:41:15) to
`Ready`, with `uptime` at load 3.7–6.8 on 2 vCPU and the healthcheck's `start_period` set to 120 s.

The public `/umami` is broken for a second, independent reason — name resolution, not the app:

    [error] umami could not be resolved (3: Host not found), request: "GET /umami HTTP/1.1"

from 18:34:50 onward, 28 times in the proxy's error log. Inside the proxy, docker's embedded resolver
(`127.0.0.11`) answers `umami-db` → 10.0.2.22 but returns nothing for `umami` or `sae-edge_umami`, so
the `location = /umami` block (`set $umami_root_backend "http://umami:3000"`) can never connect.
Uptime Kuma #107 tracks the consequence: `502` from **18:18:44** through its latest beat at
**20:53:37**. **Not fixed:** both repairs (a network alias for the Swarm service, or a longer
`start_period`) require a stack redeploy from kavure, which restarts `umami` — outside the "only
glances" rule for this turn.

**Public funnel gap.** Uptime Kuma #103 (`https://sumaenima.chimaera-heptatonic.ts.net`) last answered
`200 - OK` at **18:07:13 UTC**, returned `502` at **18:12:16**, and was `200 - OK` again at
**18:14:32** — 7 min 19 s without a successful answer. A second, shorter blip hit only the API probe:
`504` at 18:29:52, `502` at 18:31:04, `200` at 18:32:33, while the `sae-edge_tunnel` and
`sae-edge_proxy` tasks were replaced at 18:30:40/42. The tunnel's own status is unchanged
(`tailscale funnel status` → `https://sumaenima.chimaera-heptatonic.ts.net`, `/ proxy http://proxy:80`);
no tunnel setting was touched.

## Re-provisioning Post-Mortem (150 GB $\rightarrow$ 50 GB Reduction, 2026-10-08)

To release block storage quota for the Always Free ARM instance (`ybytyra`), ybyra was gracefully rebuilt:
1. Active edge traffic failed over to standby replicas on kavure (`sae-edge_proxy-standby`);
2. Legacy 150 GB instance terminated via OCI CLI;
3. Replacement instance launched with fixed 50 GB boot disk and static private IP `10.0.0.40`;
4. Tailscale identity restored from backup, retaining IP `100.66.224.34`;
5. Node rejoined Swarm as worker (`role=primary`), and edge traffic failed back with zero data loss.

## DNS Resolution (2026-10-13)

| Component | Configuration |
|---|---|
| Host resolver | **`systemd-resolved` stub** — `/etc/resolv.conf` → `/run/systemd/resolve/stub-resolv.conf` (`127.0.0.53`); Tailscale on the **`systemd-resolved`** backend injecting `100.100.100.100` (`~.`) into `tailscale0` |
| Global fallback | `9.9.9.9#dns.quad9.net 1.1.1.1#cloudflare-dns.com` with `DNSOverTLS=opportunistic` — **added 2026-10-13** (the `[Resolve]` section was empty); identical to `kuaray`/`kavure` |
| Oracle metadata | `169.254.169.254` (domain `vcn06051818.oraclevcn.com`) remains the link resolver on `ens3` |

> **Why it was changed:** the [`../network/dns.md`](../network/dns.md) egress table claims every
> host carries the global `9.9.9.9`/`1.1.1.1` fallback; `ybyra` was the one host that did not.
> The `~.` route on `tailscale0` still sends general queries to the tailnet race, so the fallback
> is used only when Tailscale is down. Evidence:
> [`../guides/dns-consistency-map.md`](../guides/dns-consistency-map.md) §4.1.

## Shared policy with ybytu (2026-11-29)

ybyra and ybytu follow one policy and automatic upgrades stay enabled: see
[`../guides/cloud-pair-policy.md`](../guides/cloud-pair-policy.md) (parity table, role differences, rollback).
Applied here 2026-11-29 from ybytu: apt timer windows and upgrade limits (an upgrade run at 16:30 UTC finished with
`Result=success`), `config-backup` limits, bandwidth bound and resolver guard, the Docker unit drop-in, health and
container metrics (seen in Prometheus), user lingering (the failed session scopes were cleared, none listed after),
and memory limits on glances, node-exporter, dockerproxy and promtail.

**Deployed 2026-12-02 (HB-144, HB-146, commit 31d70e1).** Installed from `provisioning/systemd/hosts/ybyra/`, byte-identical
to `ybytu`: `apt-daily.service.d/20-limits.conf` (45 min start bound plus the shared resource limits; the legacy
`50-limits.conf` was byte-equivalent in values but sorts later, so it was moved to `50-limits.conf.prev-hb144`, copy in
`/root/hb144-hb146-20261202/`) and `hl-container-metrics.service.d/20-timeout.conf` (`TimeoutStartSec=90s`). The
existing `apt-daily-upgrade.service.d/50-limits.conf` and both timer `20-window.conf` already matched the repository.
Verified live 2026-12-02 22:04 UTC: `TimeoutStartUSec=1min 30s`, `hl-container-metrics.timer` `active`/`enabled`,
`apt-daily.timer` and `apt-daily-upgrade.timer` `enabled`; one real `systemctl start hl-container-metrics.service`
finished `Result=success`, `ExecMainStatus=0`, 22:04:42 → 22:05:07 UTC (25 s), inside the 90 s bound. Automatic
upgrades stayed enabled. Reported, not deleted: `apt-daily-upgrade.service.d/limits.conf.prev-py1` (rollback residue).

## Parity with ybytu (verified 2026-12-04, HB-145)

| Item | ybyra | ybytu | Status |
|---|---|---|---|
| OS / kernel | Ubuntu 24.04.5 LTS, `7.0.0-1016-oracle` | same | `equal` |
| Shape | 2 vCPU (EPYC 7551), 952 MiB RAM | same | `equal` |
| Root disk | 48 GB, 12 GB used (25%) | 48 GB, 19 GB used (39%) | `role` |
| Swap | 4 GB `/swapfile` prio 10 + 768 MiB zram prio 100 | 4 GB `/swapfile` prio 1 + 952.3 MiB zram prio 5 | `role` |
| zram | 768 MiB `lz4`, 432 MiB data / 142 MiB compressed | 952.3 MiB `lzo-rle`, 686 MiB / 204 MiB | `role` |
| Rust-first toolset | `rg fd bat eza sd delta dust procs ouch duf hexyl hyperfine zoxide` | same + `tokei btm vnstat`; `xh` absent on both | `equal` (tokei/btm/vnstat `role`) |
| watchtower | 03:00 daily, cleanup on, timeout 30s | `--interval 86400`, no cleanup | `role` |

**Toolset (installed today).** From noble (main/universe), one package at a time: `ripgrep 14.1.0`,
`fd-find 9.0.0`, `bat 0.24.0`, `eza 0.18.2`, `sd 1.0.0`, `git-delta 0.16.5`, `duf 0.8.1`, `hexyl 0.8.0`,
`hyperfine 1.18.0`, `zoxide 0.9.3`; `fd`→`/usr/bin/fdfind` and `bat`→`/usr/bin/batcat` are symlinks in
`/usr/local/bin`, the same shape ybytu uses. `dust 1.2.6` and `procs 0.14.12` are not packaged for noble and
this host has no Rust toolchain (`cargo`/`rustc` absent; the 1.75 candidate would cost >500 MB on a 952 MiB
VM to build two binaries), so the static amd64 binaries already running on ybytu were streamed in and
verified by SHA-256 (`27dfc49…` dust, `9be54e4…` procs). `ouch 0.8.3` came the same way (`08cc9ca…`).
`tokei 15.0.0` and `btm` were **not** copied: the tokei transfer stalled while ybytu was under memory
pressure (5 m 35 s, then broken pipe) and the partial file was deleted instead of left as a broken tool;
both stay ybytu-only extras, and `xh` is absent on both hosts. The host ran at load 13–21 through the
window (memory pressure), so installs were serialised; available memory stayed at 340–425 MiB and the root
filesystem at 25%, and no service or host was restarted.

**zram is a role difference, not drift.** `768 MiB lz4` (`/etc/systemd/zram-generator.conf`:
`zram-size = min(ram, 768)`, `swap-priority = 100`) spends less CPU per page than `lzo-rle`, which is the
right trade on a 2 vCPU node terminating public ingress; measured 432 MiB of data at 56% of the device.
ybytu's `952.3 MiB lzo-rle` comes from `zram-config 0.8` and spends CPU for ratio — it held 686 MiB of data
(72%) in the same window, against 432 MiB (56%) here; its swappiness moved to 10 the same day, so neither
figure is a steady state. Swap order is identical (zram before swapfile). Not changed: resizing or
re-algorithning zram requires `swapoff` and re-creating the device, and no measurement shows pressure
that justifies it.

**watchtower is a role difference too.** Here `WATCHTOWER_SCHEDULE=0 0 3 * * *`,
`WATCHTOWER_CLEANUP=true`, `WATCHTOWER_TIMEOUT=30s` (`/home/ubuntu/homelab/watchtower/compose.yml`):
cleanup keeps the 48 GB boot volume (re-provisioned 2026-10-08) from filling, and 03:00 is outside the
edge's traffic peak. ybytu runs `--interval 86400` with defaults and no cleanup. Both update every 24 h.

## See Also

- [`guides/cloud-pair-policy.md`](../guides/cloud-pair-policy.md) — shared policy with ybytu
- [`guides/oci-shrink-boot-volume.md`](../guides/oci-shrink-boot-volume.md) — Step-by-step reduction runbook
- [`services/sumaenima-edge.md`](../services/sumaenima-edge.md) — Edge architecture and reverse proxy setup
- [`network/topology.md`](../network/topology.md) — Global mesh network topology

## Security Baseline (2026-10-13)

- **SSH (OpenSSH)**: **key-only** — `PasswordAuthentication no` + `KbdInteractiveAuthentication no` (drop-in `/etc/ssh/sshd_config.d/00-homelab.conf`). Port `:22` is reachable from the **public internet**, but only by **key** (the ~34,000 brute-force attempts in 30 days all failed: `passwordauth no`, `kbdinteractive no`, `permitemptypasswords no`).
- **fail2ban** (1.0.2, active): `sshd` jail (`mode = aggressive`, `bantime 1h`, `findtime 10m`, `maxretry 5`). **`ignoreip` includes the tailnet (`100.64.0.0/10`)** — normal access goes through it and it must **never** be banned.
- **Normal access**: **Tailscale SSH** over the tailnet (does not use OpenSSH). Detail: [`../network/tailscale.md`](../network/tailscale.md).
- **`nginx2root` remediation (verified 2026-11-18, `HB-125` closed):** rebuilt `nginx-sumaenima:latest` against `nginx:stable-alpine` (`nginx/1.30.7`, `sha256:a3979c7c4fb8...`), force-updated `sae-edge_proxy` on `ybyra` and `sae-edge_proxy-standby` on `kavure`, upgraded `ybyra` OS packages (30 packages) and rebooted into kernel `7.0.0-1016-oracle`. Verified live `nginx/1.30.7`, `sae-edge_proxy` healthy, and `https://sumaenima.chimaera-heptatonic.ts.net` returning `HTTP/2.0 200 OK`.
- **VM & APT tuning (verified 2026-11-18):** enabled `/dev/zram0` (`768M`, `lz4`, `prio 100` via `/etc/systemd/zram-generator.conf`), `/etc/sysctl.d/99-homelab-vm.conf` (`vm.page-cluster=0`, `vm.swappiness=60`, `vm.watermark_scale_factor=100`, `vm.min_free_kbytes=32768`), and `/etc/systemd/system/apt-daily-upgrade.service.d/limits.conf` (`MemoryHigh=192M`, `MemoryMax=256M`, `CPUQuota=50%`, `Nice=19`).
- **Compromise review (13/10)**: **no signs** — all successful logins use the **same owner key** (from the Brazilian ISP), with no unusual users/keys/units/cron/outbound connections.
