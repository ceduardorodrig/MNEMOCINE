---
tags: [homelab, server, ybyra, docker, monitoring, tailscale]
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
| dockerproxy | `tecnativa/docker-socket-proxy:latest` | `100.66.224.34:2375` | Secure socket gateway for Homepage |
| autoheal | `willfarrell/autoheal:latest` | — | Restarts unhealthy containers automatically |
| watchtower | `containrrr/watchtower:latest` | — | Automated container image updater |

> **Correction (2026-10-13):** `node-exporter`, `promtail` and `dockerproxy` were missing from this
> table. Verified live: the standalone set on ybyra is exactly `glances`, `node-exporter`, `promtail`,
> `dockerproxy`, `autoheal`, `watchtower` (alongside the `sae-edge` Swarm services). The `glances`
> bind was also corrected to loopback + the Tailscale IP.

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
