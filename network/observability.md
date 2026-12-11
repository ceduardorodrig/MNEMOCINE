---
tags: [homelab, network, monitoring]
pending: []
---

# Network Observability — Universal Path-Segment Model

A **durable, reusable** way to understand and troubleshoot the homelab network: model the
path as **segments**, measure every boundary with the **existing** observability stack, and
localise any incident to the failing segment — without guesswork.

> **Design rule — reuse, never a new stack.** Everything here rides on the components that
> already run: **node_exporter** (metrics) → **Prometheus** → **Grafana** → **Alertmanager → ntfy**,
> plus **promtail → Loki** for logs. The only additions are a **config-driven shell collector**
> (`netwatch-metrics.sh`, the homelab textfile-collector standard) and alert/dashboard entries.

## Why a segment model

The network is a chain: **NIC → cable → switch → gateway → uplink → internet → tailnet**.
Measuring only the endpoints ("is the server up?") cannot tell **where** a fault is. Measuring
**every boundary** turns a vague "the network dropped" into a concrete, evidence-backed answer,
and lets us **eliminate variables one by one** (cable, switch, router, ISP, DERP).

The same model stays valid when the ISP, router or physical location changes: only the
**targets config** changes, never the code.

## Segments

| # | Segment | Question it answers | Signal |
|---|---|---|---|
| 1 | **NIC / cable** | Is the physical link healthy? | `node_network_carrier`, `node_network_receive_errs_total`, `homelab_nic_errors` (`ethtool -S`) |
| 2 | **Switch (LAN)** | Can peers on the same switch reach each other by LAN IP? | `homelab_net_ping_*{target="lan_*"}` |
| 3 | **Gateway** | Is the router reachable? | `homelab_net_ping_*{target="gateway"}` |
| 4 | **Uplink / ISP** | Where does loss start? Did the WAN re-dial? | router syslog (session up/down), public-IP changes |
| 5 | **Internet** | Is the raw WAN path lossy? | `homelab_net_ping_*{target="internet_*"}` (multiple diverse targets) |
| 6 | **Tailnet (overlay)** | Are Tailscale peers / the DERP relay reachable? | `homelab_net_ping_*{target="tailnet_*"}`, `homelab_tailscale_health`, Loki (`no-derp-connection`, `derphttp`) |
| 7 | **External witness** | Is the home down as seen **from outside**? | `ybytu` pings the home over the tailnet (`home_*` targets) |

## Implementation

### Collector — `netwatch-metrics.sh`
- **Source of truth:** `MNEMOCINE-OPS/provisioning/scripts/netwatch-metrics.sh`
  (installed by `install-homelab-tools.sh`, `SHELL_TOOLS`).
- **Units:** `MNEMOCINE-OPS/provisioning/systemd/hl-netwatch-metrics.{service,timer}` (every **15 s**).
  **Measured 2026-12-06:** ybytu runs it at **60 s** — slowed deliberately on 2026-12-04 because the fork storm was feeding a memory-starved host (952 MB RAM, `pswpout` ~3.7k pages/s). The other four keep 15 s. Always read the timer on the host before quoting a cadence: `systemctl show -p TimersMonotonic hl-netwatch-metrics.timer`.
- **Output:** `/var/lib/node-exporter/textfile/netwatch.prom` → read by the node_exporter
  textfile collector (same mechanism as `health_files.prom`, `smart.prom`, `containers.prom`).

### Collector budgets — `collector-budgets.txt` (GB-202)

The collectors themselves are workloads on 2 vCPU hosts, and until 2026-12-04 nothing read what
they were allowed to spend. [`collector-budgets.txt`](collector-budgets.txt) is now the ceiling
per collector (host, scope, name, CPU % of one core, MiB), and
`stenio hostops collector-budget --host H` compares it with the host:

- **unit** rows: `systemctl show` of every installed service (not a `'*.service'` glob, which
  only sees the units loaded right now), reading `CPUQuotaPerSecUSec`, `CPUWeight`, `MemoryMax`
  and `MemoryHigh`. No `CPUQuota`/`MemoryMax` is a finding, and so is a cap above the ceiling.
  `CPUWeight=` is a proportional share and is reported, never counted as a cap.
- **container** rows: `docker stats --no-stream`, i.e. what the container spends now, against the
  ceiling. A collector present on the host with no row is also a finding, because its ceiling
  would be unread.

`--units-file`/`--stats-file` replay a captured dump, which is how the check is tested without
systemd on the runner. Budgets: `mnemocine/network/collector-budgets.txt`. Rule detail:
`stenio --explain OPS-COLLECTOR-COST-BUDGET`.

> **2026-12-06 — fourth row: `hl-netwatch-metrics` 25 %/64 MiB.** Measured before writing it, one run
> of `/usr/local/bin/netwatch-metrics.sh` with `/usr/bin/time -v` on every host that carries the unit:
> 0.17–0.96 s of CPU inside a 3.8–6.7 s run, peak RSS 19–20 MiB (psicopompo exits before probing:
> 0.00 s, 4 MiB). ybyra is the worst case at **17 % of one core**, so the 15 % cap ybytu had carried
> since the 2026-12-04 relief would have throttled it into the next 15 s interval — the row is 25 %,
> and all five hosts now cap the unit (`CPUQuota=25 %`, `MemoryMax=64M`; ybytu keeps 15 % because its
> timer runs at 60 s, and its drop-in gained only `MemoryMax=64M`).

### Targets — `/etc/homelab/netwatch-targets.conf`
One line per probe, `"<segment> <host-or-ip>"`; versioned templates in
`MNEMOCINE-OPS/provisioning/templates/netwatch-targets-<host>.conf`:

| Host | Segments probed |
|---|---|
| **kavure** | `gateway`, `lan_nas`, `tailnet_nas`, `internet_{quad9,cloudflare,google}`, `tailnet_{ybytu,ybyra}` |
| **psicopompo** | `gateway`, `lan_kavure`, `tailnet_kavure`, `internet_{quad9,cloudflare,google}`, `tailnet_{ybytu,ybyra}` |
| **kuaray** | `gateway`, `lan_kavure`, `tailnet_kavure`, `tailnet_psicopompo`, `internet_{cloudflare,google}` |
| **ybyra** (cloud edge) | `gateway`, `internet_{cloudflare,google}`, `tailnet_{kavure,psicopompo,ybytu}` |
| **ybytu** (external witness) | `gateway`, `internet_{cloudflare,google}`, `home_{kavure,psicopompo}_tailnet`, `tailnet_ybyra` |

> **Coverage:** the collector runs on every node with **node_exporter** (6 of 6 since 2026-11-27; `kururu` has no systemd, see the note below).
>
> **Surveyed 2026-11-26:** Alpine 3.20.3 armv7, `crond` available, `prometheus-node-exporter 1.8.0-r3` in the community repository (not installed), interface `mlan0`, no `bash`. MNEMOCINE-OPS PR #28 makes the collector parse busybox `ping` and adds `netwatch-targets-kururu.conf`. Still needed, with the owner's approval: install on the host, an ACL grant `tag:server` → `100.127.188.45:9100`, and a Prometheus scrape target.
>
> **Installed 2026-11-27:** the PR #28 collector is on psicopompo, kavure, kuaray, ybytu and ybyra (checksum equal to the repo, one successful run each). Rollback per host: `netwatch-metrics.sh.prev-i1` in `/usr/local/bin`.
>
> **kururu, 2026-11-27:** node_exporter and the collector run on it ([`../servers/kururu.md`](../servers/kururu.md#metrics-hb-018-installed-2026-11-27)), and since 2026-11-27 Prometheus on kavure scrapes `100.127.188.45:9100` (`instance="kururu"`, grant [MNEMOCINE-ACL PR #18](https://github.com/ceduardorodrig/MNEMOCINE-ACL/pull/18) merged; verified `up` = 1).
>
> **Known defect (verified 2026-11-26):** `homelab_net_ping_rtt_seconds` carries the value in **milliseconds** (kavure gateway reads `0.317` for a sub-millisecond LAN ping).

> **To adapt to a new ISP / router / house:** edit the `gateway`/`internet_*` lines. To add a
> node, append `tailnet_<name>`. Nothing else changes — the dashboard and alerts are
> label-driven and adapt automatically.

### Metrics reference

| Metric | Labels | Meaning |
|---|---|---|
| `homelab_net_ping_up` | `target` | `1` if the target answered ping |
| `homelab_net_ping_loss_ratio` | `target` | lost fraction (0..1) |
| `homelab_net_ping_rtt_seconds` | `target` | average RTT of answered pings |
| `homelab_nic_errors` | `device`, `type` | raw `ethtool -S` error counter (cable/PHY health) |
| `homelab_tailscale_health` | — | `1` when Tailscale reports no health issue (the benign `--accept-routes` advisory is ignored) |

### Alerts (Alertmanager → ntfy, group `network`)
`NetworkCarrierDown`, `NetworkRxErrors`, `NetworkRxMissed`, `NetPingLoss`,
`TailscaleHealthDegraded` — see [`../services/monitoring.md`](../services/monitoring.md).

### Dashboard
Grafana → **Network Stability** (`uid: network-stability`): reachability, loss, RTT, carrier,
NIC error rate, Tailscale health, and a Loki log panel (Tailscale rebind/DERP, NFS, Swarm,
link down).

## Interpretation table

Read the failing probe; the segment that fails points at the culprit:

| Observation | Conclusion |
|---|---|
| `homelab_nic_errors` / `node_network_*` errors rise, carrier flaps | **Cable / NIC** (segment 1) |
| `lan_*` peer unreachable while `gateway` is fine | **Switch / cable** (segment 2) |
| `gateway` unreachable | **Router / LAN** (segment 3) |
| `internet_*` all fail together while `gateway` is fine | **Uplink / ISP** (segment 4) |
| only one `internet_*` target fails | that **target/route**, not the WAN (segment 5) |
| `tailnet_*` fail / `homelab_tailscale_health=0` while internet is fine | **Tailnet / DERP** (segment 6) |
| `home_*` (ybytu) fails while the home's own probes are fine | the **external path** / cloud side (segment 7) |

> **Correlated failures across hosts** (e.g. two hosts losing the same target at the same
> time) indicate the **shared** segment (WAN or DERP), not the individual host.

## Evidence log (why this exists)

- **2026-10-09/10** — Valheim players dropped; root cause: `kavure` Tailscale
  `netcheck reported send error → Rebind`, cascading to MagicDNS, Swarm and NFS.
- **2026-10-12 12:43** — Swarm `memberlist: Suspect` on kavure/psicopompo/ybyra; root cause:
  the **Tailscale DERP São Paulo relay** reset the connection
  (`derp.Recv ... connection reset by peer`, ~13 s) — a **tailnet** fault, not LAN/WAN.
- Router syslog proved the **WAN session never dropped** in those windows → the losses were
  **degradation**, not a full outage.
- **2026-10-12/13** — `homelab_tailscale_health=0` on `ybytu` and `kuaray`. Root cause: the
  Tailscale Linux DNS manager misdetection (upstream
  [`#19062`](https://github.com/tailscale/tailscale/issues/19062)) — the `resolvectl` `resolvconf`
  shim is classified as `openresolv`, and Tailscale's own `resolvconf-overwrite` marker makes it
  recur every boot. Detail: [`../servers/ybytu.md`](../servers/ybytu.md),
  [`../servers/kuaray.md`](../servers/kuaray.md), [`tailscale.md`](tailscale.md).

## See Also

- [`topology.md`](topology.md) — physical topology, switch, IP allocation
- [`tailscale.md`](tailscale.md) — tailnet, exit nodes, subnet router, peer relays
- [`dns.md`](dns.md) — resolution chain
- [`collector-budgets.txt`](collector-budgets.txt) — CPU/memory ceiling per collector (`OPS-COLLECTOR-COST-BUDGET`)
- [`../services/monitoring.md`](../services/monitoring.md) — the observability stack
- [`../guides/notification-methodology.md`](../guides/notification-methodology.md) — alert policy
