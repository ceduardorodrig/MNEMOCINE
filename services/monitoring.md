---
tags: [homelab, service, grafana, prometheus, loki, monitoring]
pending: []
---

# Observability — Grafana + Prometheus + Loki

Central homelab monitoring and observability stack: host telemetry (node_exporter) + container metrics (cAdvisor) + storage metrics (SMART) + systemd units + backup freshness + log aggregation (promtail/Loki) + alerting (Alertmanager → **alertmanager-ntfy** → ntfy).

**Server:** kavure  
**Grafana:** `http://kavure.chimaera-heptatonic.ts.net:3002` (admin, credential `GRAFANA_ADMIN_PASSWORD` in sops store)  
**Prometheus:** `http://kavure.chimaera-heptatonic.ts.net:9091`  
**Loki:** `http://kavure.chimaera-heptatonic.ts.net:3100`  
**Alertmanager:** `http://kavure.chimaera-heptatonic.ts.net:9093`  

> **Deployment (28/08/2026):** Config-as-code located at `/srv/data/monitoring/`. Superseded legacy glances/homepage polling with enterprise telemetry. **Home dashboard:** `Homelab Health`.

## Stack (kavure)

| Container | Function | Host Port |
|---|---|---|
| monitoring-prometheus | Time-series metrics engine + alert rule evaluation | `9091` |
| monitoring-grafana | Visualization dashboards | `3002` |
| monitoring-loki | Multi-tenant log aggregation | `3100` |
| monitoring-promtail | Node log collector (kavure) | — |
| monitoring-cadvisor | Container resource metrics (kavure) | internal |
| monitoring-alertmanager | Routes firing alerts → the bridge below | `9093` |
| monitoring-alertmanager-ntfy | Alertmanager → ntfy webhook bridge (Go templates, §Alerting) | internal |

## Host Collectors (node_exporter Textfile Collector)

Custom metrics exported via the **textfile collector** (homelab standard — zero extraneous daemon containers; scripts execute via host systemd timers):

| Script (All Hosts) | Timer | Metrics Exported |
|---|---|---|
| `health-files-metrics.sh` | `hl-health-metrics.timer` (5 min) | `homelab_backup_last_ok_seconds`/`_age_seconds` (age of `/srv/health/*-last-ok` stamps) + `homelab_systemd_unit_active`/`_failed` (critical units: mnt-storage, tailscaled, docker, hl-* timers) |
| `container-metrics.sh` | `hl-container-metrics.timer` (2 min) | `homelab_container_state{name,state}` (running/restarting/exited/...) + `homelab_container_health{name,health}` and `homelab_container_started_seconds{name}` for containers with a healthcheck (31/10/2026; deployed on psicopompo, kavure, ybytu, kuaray; canonical copy in `MNEMOCINE-OPS/provisioning/scripts/`). **Note (corrected 2026-11-08):** `autoheal` is **not** a safety net for this fleet. It only touches containers that carry its label, and `adguardhome` explicitly opts out (`autoheal: "false"`, [`adguard-home.md`](adguard-home.md)); worse, `autoheal` itself exited at the start of the 2026-11-06 incident and was never restarted. The deeper reason the sentence above was wrong: a container whose process died while Docker still records `Running=true` **never becomes `unhealthy` to a restarter** — it simply reports `Up 4 days (unhealthy)` forever while `:53` refuses (32 h on ybytu, see [`../servers/ybytu.md`](../servers/ybytu.md)). Anything a container cannot repair about itself must be probed **from another host**: `hl-adguard-probe.timer` is the first instance of that rule ([HB-118](../backlog.md)). |
| `netwatch-metrics.sh` | `hl-netwatch-metrics.timer` (**15 s**) | `homelab_net_ping_{up,loss_ratio,rtt_seconds}{target}`, `homelab_nic_errors{device,type}` (ethtool `-S`), `homelab_tailscale_health` — the **network path-segment model**. Targets in `/etc/homelab/netwatch-targets.conf`; source `MNEMOCINE-OPS/provisioning/scripts/`. See [`network/observability.md`](../network/observability.md). |
| `adguard-probe.sh` (**kavure**, probes a service on **ybytu**) | `hl-adguard-probe.timer` (**2 min**) | `homelab_adguard_probe_ok{target}`, `homelab_adguard_filter_ok{target}`, `homelab_adguard_consecutive_failures{target}`, `homelab_adguard_last_ok_timestamp_seconds`, `homelab_adguard_state{target,state}` — a **DNS transaction whose expected answer is `0.0.0.0`**, so a listening socket served by an orphaned `docker-proxy` cannot fake liveness. Posts to ntfy on `OK→DOWN` (after 3 consecutive failures) and on recovery; a failed delivery is logged as `NTFY DELIVERY FAILED`, never swallowed. Deliberately installed **alert-only**: the repair actor (`docker rm -f` + recreate on ybytu) is a privileged cross-host action awaiting the owner's decision ([HB-118](../backlog.md)). Installed 2026-11-08. |
| `smart-metrics.sh` (psicopompo/kuaray/kavure — **physical disks only**) | `hl-smart-metrics.timer` (15 min) | `smartmon_smart_available`, `smartmon_health`, `smartmon_temperature_celsius`, `smartmon_{reallocated_sector_ct,current_pending_sector,offline_uncorrectable}_raw_value`, `smartmon_power_on_hours`, `smartmon_power_cycle_count`, `smartmon_load_cycle_count`, `smartmon_unsafe_shutdown_count`, `smartmon_udma_crc_error_count`, NVMe: `smartmon_nvme_{percentage_used,available_spare,media_errors,data_units_written,power_on_hours,unsafe_shutdowns}`, Non-SMART USB/SD cards: `smartmon_usb_ioerr_total`/`smartmon_usb_iorequest_total` |

> `smart-metrics.sh` invokes `smartctl -j` (JSON) + `smart-metrics.py` (parser). Cloud VPS nodes (ybytu/ybyra) do **not** support SMART (virtual disks).  
> Collector scripts output to `/var/lib/node-exporter/textfile/`; node_exporter on each host exposes them via `--collector.textfile.directory`.  
>  
> **Expanded (12/09):** Modern parser introduces `smartmon_smart_available` (suppressing false `health=0` alerts on devices lacking SMART controller hardware — such as SD cards on psicopompo connected via NORELSYS `0x2537:1081` USB card readers which **lack SMART support**), power-on hours/cycles, load cycles, unsafe shutdowns, UDMA CRC, and native NVMe telemetry. `smart-metrics.sh` detects USB storage lacking SMART and exports kernel I/O error counters (`/sys/block/*/device/ioerr_cnt`). **Seagate Firmware Bug:** `Power_On_Hours` raw value uses a multi-byte packed format — parser uses `power_on_time.hours` (top-level decoded field). Reference smartctl_exporter #108.

> **Human-Readable Labels (28/08):** Target `instance` labels across all jobs are **rewritten via relabeling** (`prometheus/prometheus.yml`) with the machine hostname — `psicopompo`, `kuaray`, `ybytu`, `ybyra`, `kavure`. Dashboards and alert notifications surface clean hostnames instead of `IP:port`. Adding new nodes requires appending the IP target with a corresponding relabel rule.

## Scrape Jobs

- **`node`** — node_exporter **across all 5 hosts** (`:9100`) + textfile metrics (health/systemd/container/smart)
- **`cadvisor`** — Container engine metrics on kavure
- **`n8n`** — `/metrics` on **both** n8n instances (Homelab on kavure, Miracena on kuaray)
- **`hl-infer`** — `/metrics` on the GPU inference gateway (psicopompo `:9095`), instance relabelled `psicopompo`
- **`prometheus`/`loki`/`grafana`/`alertmanager`** — Self-monitoring endpoints

## Logs (Loki)

- **promtail deployed on all 5 nodes** → Central Loki instance on kavure (`100.124.146.77:3100`). Each node appends `host=<hostname>` labels.
- **psicopompo:** promtail runs with `network_mode: host` (container bridge routing cannot traverse the tailnet through exit nodes).
- Ingestion rate limit: 32 MB/s (calibrated on 28/08 to ingest initial backlogs).

## Alerting (Prometheus → Alertmanager → alertmanager-ntfy → ntfy)

> **Webhook Bridge (09/10/2026):** Alertmanager originally posted directly to the ntfy `alerts` topic. Because Alertmanager's `webhook_configs` **does not support Go templating**, raw JSON payloads were posted directly without readable titles — creating noisy code dumps on mobile screens. The flow now routes: **Alertmanager → `alertmanager-ntfy`** (container `monitoring-alertmanager-ntfy`, image `ghcr.io/alexbakker/alertmanager-ntfy:1.2.1`, `http://alertmanager-ntfy:8000/hook`, internal compose network) → ntfy `/alerts`.  
> - **Config:** `/srv/data/monitoring/alertmanager-ntfy/config.yml` (Go templates: Title `🚨 Fired` / `✅ Resolvido` + summary, body containing alert description, host, start time via `{{ .StartsAt.Local.Format "02/01/2006 15:04" }} BRT`, `X-Click` pointing to generatorURL, priority by severity — `urgent` critical / `low` warning / `min` resolved, tags `rotating_light`/`+1`).  
> - **Healthcheck & Timezone:** Invokes native `--health-check` binary flag (runs in `scratch` image without shell). Environment `TZ=America/Sao_Paulo` + mounts `/etc/localtime` e `/usr/share/zoneinfo` para converter timestamps UTC do Alertmanager para o horário de Brasília.  
> - **End-to-End Validation (09/10):** Synthetic alert payload confirmed clean formatting in mobile `/alerts`.  
> - **Bridge Failure Failure-Domain:** If the bridge crashes, Alertmanager cannot dispatch (webhook returns 5xx) — inspect `docker logs monitoring-alertmanager-ntfy`.

> **Small-host load alert (2026-11-28, HB-117):** `SmallHostLoadHigh` in group `homelab` of `/srv/data/monitoring/prometheus/alerts.yml`: `node_load1{job="node",instance=~"ybytu|ybyra"} > 8` for 10 min, `warning` (severity read from the live file on 2026-12-04 — this note said `critical`). Covers `ybytu` and `ybyra` since 2026-11-29 (it was limited to `ybytu` because a busy build host passes 8 normally). Tested with `promtool test rules` (fires at 12; silent at 8 and for another host; the test fails without the rule, with threshold 7 and without the host filter). `promtool check config` passed, reload HTTP 200, rule health `ok`. In the previous 7 days the 10-minute minimum was above 8 for about 64 sampled minutes. Delivery goes through `ntfy` on `ybytu` itself. Rollback: `cp -p alerts.yml.prev-hl2 alerts.yml` in that folder, then `POST /-/reload`.
> **Alert rules are versioned and tested in the repository (HB-141, 2026-11-28).** Until this date `alerts.yml` existed only on `kavure` and its mirror, and no automatic `promtool test rules` ran anywhere. [`provisioning/prometheus/alerts.yml`](https://github.com/ceduardorodrig/MNEMOCINE-OPS/tree/main/provisioning/prometheus) is now the repository copy (sha256 `49c7a9ef3d304ac76981a3301455f711e87c8474d08276a7832e404e75a47228`, byte-identical to the live file on 2026-11-28) and `alerts.test.yml` carries the `SmallHostLoadHigh` case. The workflow `.github/workflows/prometheus-rules.yml` runs `promtool check rules` and `promtool test rules` with promtool **2.55.1** pinned by sha256 — the version `monitoring-prometheus` runs (`prom/prometheus:v2.55.1`); bump both together. Deploy is still manual: copy `alerts.yml` to `/srv/data/monitoring/prometheus/` keeping the previous as `alerts.yml.prev-<agent>`, then `POST /-/reload` on the Prometheus API. No installer copies the file today.
> **Cloud-pair alert rules deployed (2026-11-29, AL1):** kavure's `alerts.yml` now matches the repository copy from MNEMOCINE-OPS PR #41 (24 alerting rules, `CloudPairContainerExited` added, `SmallHostLoadHigh` covers ybytu and ybyra). The previous file is kept as `alerts.yml.prev-al1`; the reload returned HTTP 200 and every rule reports health `ok`.
> **Bridge delivery, 48 h to 2026-11-28 12:10 UTC (HB-118d):** `alertmanager_notifications_failed_total{integration="webhook"}` about 5 of 337 (1.5 %), far below the 91 % of the 2026-11-08 incident.

> **Alert Inhibition (09/10/2026):** `alertmanager.yml` had **0 inhibit rules**, so a single host
> going down produced dozens of simultaneous alerts (storm). Two rules added:
> (1) a specific `NodeDown`/`n8nDown` inhibits the generic `PrometheusDown` for the same
> `instance`+`job` (removed the duplicate pair that fired together every 4h); (2) `NodeDown`
> inhibits every other warning/critical alert of the **same host** (disk, CPU, container, systemd;
> `BackupNotRun` was carved out on 2026-12-04 — see the GB-549 note below) — the root cause is already the `NodeDown`. Validated with `amtool check-config`.
> Notification policy (priority, topics, anti-flap) is canonical in
> [`../guides/notification-methodology.md`](../guides/notification-methodology.md).

> **Inhibition hardening and rule selectors (2026-12-04, GB-549):** `alertmanager.yml` now carries **4** inhibit rules: the 48 h `BackupNotRun` page is explicitly exempt from the host-wide `NodeDown` silence (a falling host must not hide a dead backup — that was the defect found on 2026-12-04), and `ContainerRestarting` now inhibits `ContainerFlapping` with `equal: ['instance','name']` — the specific cause (state `restarting`, `for: 10m`) silences the generic consequence (3 restarts in 1 h) for the same container only, never for the host, and the target is a `warning`, so no page is lost. `ContainerFlapping` also gained `for: 15m`: it is the broadest container rule, so it must confirm for longer than the specific `ContainerRestarting` (10m) instead of firing the instant the third restart lands. In `alerts.yml`, 19 of the 20 expressions that had no `job=` selector now carry one (`job="node"` for the `node_exporter`/textfile families — CPU, filesystem, inodes, backup stamps, systemd, SMART, containers, NIC, ping, tailscale, ntfy stamp — and `job="hl-infer"` for the GPU gateway); the 20th, `PrometheusDown`, is deliberately left generic (`up{job!~"n8n|hl-infer"} == 0`), because it is the fallback for every other job. No `instance` matcher was added anywhere, because the selector must narrow by **source** and never by host: `count by(instance)` was identical before and after for every metric family, so host-wide coverage is unchanged. Validated with `promtool check rules` (26 rules) and `amtool check-config` (4 inhibit rules); both reloads returned HTTP 200. Rollback: `prometheus/alerts.yml.bak-20261204-rules` and `alertmanager/alertmanager.yml.bak-20261204-rules` (both under `/srv/data/monitoring/`). Re-read against the live files on 2026-12-04: 26/26 rule names and severities match, all 26 expressions carry a `job` matcher (`job="node"` for the node/textfile families, `job="hl-infer"` for the GPU gateway, `job="n8n"` for n8n, and `job!~"n8n|hl-infer"` for `PrometheusDown`), and Prometheus/Alertmanager report 26 rules and 4 inhibit rules, every rule `health=ok`. The repository copy (`MNEMOCINE-OPS`, HB-141) is **not** updated by this change: the sha256 recorded above no longer matches the live file until that PR lands.

> **Inhibition matrix (live read, 2026-12-04):** four source→target pairs — `BackupNotRun`→`BackupLate` (`instance`,`job`), `ContainerRestarting`→`ContainerFlapping` (`instance`,`name`), `NodeDown|n8nDown`→`PrometheusDown` (`instance`,`job`), and `NodeDown`→any `warning|critical` except `NodeDown|PrometheusDown|BackupNotRun` (`instance`). The only critical target is `PrometheusDown`, and that pair is duplicate suppression, not a lost page: for `job="node"` the source is `NodeDown` (also critical) on exactly the same series, and the `n8nDown` leg can never match because `PrometheusDown` excludes `job="n8n"`. `BackupNotRun` is a source only, never a target.

| Alert | Condition | Severity |
|---|---|---|
| `NodeDown` | `up{job="node"}==0` for 5m | critical |
| `SmallHostLoadHigh` | `node_load1{job="node",instance=~"ybytu\|ybyra"} > 8` for 10m (HB-117) | warning |
| `CloudPairContainerExited` | standalone cloud-pair container in `exited` state for 10m; Swarm task containers skipped (2026-11-29) | warning |
| `HighCPU` | CPU > 90% for 10m | warning |
| `DiskNearlyFull` | mount > 90% for 10m | warning |
| `InodeNearlyFull` | inodes > 90% for 10m | warning |
| `BackupLate` | backup health stamp age > 26h (`for: 30m`) | warning |
| `BackupNotRun` | backup health stamp age > 48h (`for: 30m`) | critical |
| `SystemdUnitFailed` | systemd unit in failed state (`for: 5m`) | warning |
| `SmartDiskError` | reallocated sectors > 100, or pending/uncorrectable > 0 (`for: 10m`, `keep_firing_for: 10m`) | warning |
| `SmartDiskTemp` | `smartmon_temperature_celsius{job="node"} > 55` (`for: 10m`) | warning |
| `ContainerRestarting` | container in restarting state for 10m | warning |
| `ContainerUnhealthy` | container whose healthcheck reports `unhealthy` for 15m, `keep_firing_for: 10m` (2026-12-03) | warning |
| `ContainerFlapping` | `changes(homelab_container_started_seconds{job="node"}[1h]) >= 3 and on(name, instance) homelab_container_started_seconds{job="node"}` (`for: 15m`): crash loop or **autoheal churn** (31/10/2026) | warning |
| `ContainerExitedNfs` | `calibre`, `navidrome` or `crafty-controller` in `exited` state for 10m (HB-100, added 2026-11-26) | warning |
| `n8nDown` | scrape target unreachable (`for: 5m`) | warning |
| `PrometheusDown` | any scrape target down **except** `n8n` and `hl-infer`, which have their own rule (`for: 5m`) | critical |
| `AlertAuditStale` | ntfy volume poller silent for more than 3h, or its stamp missing (`for: 30m`) | warning |
| `NetworkCarrierDown` | physical NIC `carrier == 0` (20 s) | warning |
| `NetworkRxErrors` | `increase(node_network_receive_errs_total{job="node",device=~"en[ops].*"}[5m]) > 0` (`for: 1m`) | warning |
| `NetworkRxMissed` | `delta(homelab_nic_errors{type=~"rx_missed.*"}[5m]) > 100` (`for: 5m`, `keep_firing_for: 5m`, updated 2026-11-17) | warning |
| `NetPingLoss` | `homelab_net_ping_loss_ratio >= 0.5` (`for: 2m`, updated 2026-11-17) | warning |
| `TailscaleHealthDegraded` | `homelab_tailscale_health == 0` (30 m) | warning |
| `HlInferDown` | `up{job="hl-infer"} == 0` for 5m | warning |
| `HlInferVramExhausted` | `hl_infer_vram_effective_free_bytes < 512 MiB` for 15m | warning |
| `HlInferUnmanagedConsumer` | `hl_infer_unmanaged_consumers > 0` for 10m: a process holds VRAM without a lease (ADR-020) | warning |

> **GPU arbitration group (added 12/10/2026):** `alerts.yml` group `gpu-gateway` watches the
> centralized GPU inference gateway ([`hl-infer`](hl-infer.md)) on psicopompo. Losing it means the
> GPU has no arbiter (no VRAM accounting, no fixed windows) — hence critical.

> **Network alert group (added 10/10/2026, reworked 12/10):** `alerts.yml` group `network` catches the intermittent path blips that drop Valheim players, stall NFS and disturb Swarm. Device filter `device=~"en[ops].*"` (physical NICs only). Full path-segment model: [`network/observability.md`](../network/observability.md).

> **Real Production Catches (28/08):** Upon initial deployment, the stack **immediately identified** (a) kuaray's HDD suffering 37 pending sectors (`SmartDiskError` firing) and (b) ybytu/ybyra config backups stalled for 7 days due to an NFS `Stale file handle` (`BackupNotRun`). Both remediated same-day.  
>  
> **Disk Failure Warning (12/09):** EXPANSION-2TB on psicopompo (`/dev/sdg`) actively degraded — reallocated sector count surged from 280 → 25,400 with 8 pending + 8 uncorrectable sectors emerging during ext4 formatting (forcing latent bad blocks to surface). smartd tracked normalized health dropping from 99 → 61 in real time. Drive marked dying; quarantined from holding primary data.  
>  
> **False Positives Remediated (09/10/2026):** (a) `n8nDown`/`PrometheusDown` fired every 4 hours because the Prometheus `n8n` job scraped the deprecated kavure target — Miracena stack (including n8n) moved to **kuaray** on 04/10; scrape target updated to `100.94.209.99:5678` (instance relabeled `kuaray`). (b) `BackupNotRun` on scryfall-mirror was false: The rewritten `scryfall-sync` Rust binary (29/09) omitted touching the health stamp — fixed via `ExecStartPost` in the systemd unit (see [`scryfall-mirror`](scryfall-mirror.md)).

> **`BackupNotRun` on kavure closed (verified 2026-11-26, HB-005):** over the previous 20 days the kavure episodes were `valheim-backup` and `monitoring-backup` (2026-11-14 to 11-17) and a short `scryfall-prefetch` one (11-15). The journals show real failures for the first two (`timeout`, `mount NFS ausente`), fixed on 11-17; no kavure episode since, and every kavure stamp was under 15 h old. The mtime of the empty stamp file is the intended indicator.
>
> **AdGuard probe updated on kavure (2026-11-26, HB-118f):** installed `adguard-probe.sh` from `MNEMOCINE-OPS` (previous copy `/usr/local/bin/adguard-probe.sh.prev`). With a seeded failure count of 5 and a healthy answer, the old script exported `consecutive_failures 5` and the new one `0`.
>
> **AdGuard probe updated again on kavure (2026-11-27, HB-118):** the PR #28 version (an undelivered alert is retried) is installed; one run `Result=success`, `homelab_adguard_probe_ok 1`. Alert delivery was not exercised live. Rollback: `/usr/local/bin/adguard-probe.sh.prev-i1`.
>
> **Known-and-accepted silence (2026-10-30):** `SmartDiskError` for `kuaray` `/dev/sdb` (dying HDD, already known; the host is being retired from the homelab — HB-087) is **silenced for 90 days** in Alertmanager (silence `5582a8e6-3742-48f4-a4c6-342c7b3c4d7a`, matchers `alertname`+`instance`+`device`). It is a runtime silence (not in `alertmanager.yml`), so it **expires on its own on 2027-01-28** and the alert returns if the disk is still monitored. Scoped to that one disk: temperature, `NodeDown` and backup alerts for kuaray still fire. List/remove: `curl http://100.124.146.77:9093/api/v2/silences` · `DELETE /api/v2/silence/<id>`.
>
> **Known-and-accepted silence (2026-11-17):** `SmartDiskError` for `psicopompo` `/dev/sdf` (`EXPANSION-2TB` `ST2000LM007-1R8174`, serial `ZDZ6D6X9`, unmounted external USB dying since HB-001 with 25,320 reallocated / 32 pending / 32 uncorrectable sectors) is **silenced for 30 days** (`720h`, silence `89fae8ed-3550-4a6e-bb39-936cfe66f788`, expires `2026-12-17`) until physically unplugged. Scoped strictly to `device="/dev/sdf"`; internal disks (`sda`, `sdb`, `sdc`) remain active.

## Fundamental Services and Off-Host Probes

The block below is read by the Stenio rule `FUNDAMENTAL-NO-OFFHOST-PROBE` (GB-232; engine PR pending, the released binary does not read it yet). It records what is installed, read on kavure on 2026-11-27 (`/usr/local/bin/adguard-probe.sh`, lines 25-28; `hl-adguard-probe.timer` active). The alert URL of the probe points at ntfy on **ybytu**, the host of the watched service, so the alert path is not independent and the rule reports it until that changes.

```toml stenio-fundamental
fundamental = ["adguardhome"]

[[probe]]
service = "adguardhome"
service_host = "ybytu"
probe_host = "kavure"
port = 53
query = "doubleclick.net"
expect = "0.0.0.0"
alert_host = "ybytu"
```

## Long-Term Retention & Recording Rules (12/09)

- **Prometheus Retention:** Extended from `--storage.tsdb.retention.time=30d` → **365d** in `compose.yml`. TSDB footprint was ~1.9GB/30d → ~23GB/year (modest footprint stored on kavure NAS volume).  
- **Recording Rules** (`prometheus/rules.yml`): Group `smart-trends`, 1 data point per day per disk evaluated via `max_over_time[...24h]` hourly. Metrics: `smart:reallocated_sectors:max_1d`, `smart:pending_sectors:max_1d`, `smart:uncorrectable_sectors:max_1d`, `smart:temperature:max_1d`, `smart:power_on_hours:max_1d`, `smart:load_cycle_count:max_1d`, `smart:udma_crc_errors:max_1d`, `smart:nvme_percentage_used:max_1d`, `smart:nvme_media_errors:max_1d`, `smart:usb_ioerr:max_1d`.  
  - ⚠️ Recording rules reside in the SAME TSDB storage as raw metrics — bumping retention to 365d is mandatory to preserve historical trendlines.  
  - ⚠️ `max_over_time[24h]` only yields series after 24 continuous hours of data ingestion.

## Grafana Dashboards

- Provisioned Datasources: **Prometheus** (uid `prometheus`) + **Loki** (uid `loki`).  
- Provisioned Dashboards: **Homelab Health** (default landing page), **Node Exporter Full**, **Docker and system monitoring**, **SMART 1-Year Trend** (12/09), **Network Stability** (10/10), **GPU Gateway (hl-infer)** (12/10).  
- **Homelab Health** (uid `homelab-health`): Hosts overview (CPU/RAM/load/uptime), Disks (storage + inodes), SMART health status, Backups (freshness age), Failed systemd units, Container health (restarting/running per node), CPU/RAM/Network/IO time series.  
- **SMART 1-Year Trend** (uid `smart-trends`): Daily aggregated series (`smart:*:max_1d`) for reallocated/pending sectors, thermals, power-on hours, NVMe % wear, and USB/SD I/O errors.  
- Authentication: `admin` + `GRAFANA_ADMIN_PASSWORD`. `GF_USERS_ALLOW_SIGN_UP=false`.

## Off-Box Backup (13/09/2026)

- **Destination:** NAS psicopompo `/mnt/BACKUP/monitoring-server-kavure/` (NFS export `100.124.146.77`, mounted at `/srv/data/monitoring/offbox` — fstab standard `soft,timeo=30,retrans=2`).  
- **Timer:** `hl-monitoring-backup.timer` (Daily at **05:15**) → `/usr/local/bin/monitoring-backup` (failsafe homelab standard: NFS reachability check → 3× retries → ntfy `/backup` → health stamp `/srv/health/monitoring-backup-last-ok`, tracked by `BackupNotRun`).  
- **Payload:** Prometheus TSDB snapshot (`POST /api/v1/admin/tsdb/snapshot` — requires `--web.enable-admin-api`, added 13/09) + rsync `--delete` of Loki and Grafana directories → `daily/{prometheus,loki,grafana}/`.  
- **⚠️ Active storage remains strictly LOCAL on kavure** (Docker volumes) — Official Prometheus documentation explicitly states **TSDB on NFS is unsupported** (causes irreversible database corruption). NFS is strictly a backup transit medium.

## Maintenance

- **Updates:** Kavure's Watchtower daemon manages image refreshes.  
- **Configuration:** Modify `/srv/data/monitoring/` and run `docker compose restart <service>` (Prometheus hot-reload: `POST /-/reload`).  
- **Add Alerts / Dashboards:** Modify `prometheus/alerts.yml` (+ reload) or `grafana/dashboards/` (JSON) and run `docker compose restart grafana`.  
- **Tune Retention / Rules:** Modifying `compose.yml` (`--storage.tsdb.retention.time`) requires recreating the container; `rules.yml` changes only require a reload.  
- **Mirrors:** Configs and dashboards are mirrored by `config-backup` (kavure `/srv/data` → NAS). `.env` is excluded (managed in sops secret store).
- **Collector journal noise (HB-011, resolved 12/10):** the 15 s `hl-netwatch-metrics.timer` emitted a `Starting`/`Finished` pair every cycle that promtail shipped to Loki. Fixed with a promtail `drop` stage (expression `network path probes`) on kavure/psicopompo/ybytu — verified 0 lines in Loki.

## See also
- [[n8n]] — Metrics scraped by Prometheus
- [[homepage]] — Grafana/Prometheus dashboard shortcuts in Kavure group
- [[backup-rituals]] — Monitored backup health stamps (28/08)
## Off-box backup — incident resolved (2026-10-13)

The `hl-monitoring-backup` (Prometheus/Loki/Grafana → NFS on psicopompo) had been **failing for days**
(12–13/10, exit 1 after ~4 min) and the log only said `snapshot Prometheus falhou (resposta: )` — **with no
reason**, because `curl`'s `stderr` went to `/dev/null`. There were **two real bugs hidden** behind
that silence:

1. **Wrong URL:** `PROM_URL` pointed to `http://localhost:9091`, but the Prometheus container
   publishes **only on the tailnet IP** (`100.124.146.77:9091`) — nothing listens on loopback, so the
   snapshot never connected. Fixed to the tailnet IP **and** `curl`'s `stderr` now goes to
   the log (the next failure is diagnosable).
2. **Non-standard rsync:** the 3 calls used plain `-a`, which tries to preserve owner/group. The NAS
   exports with **`all_squash,anonuid=1000`** — every client writes as `edu` and **cannot `chown`**
   → `chown: Operation not permitted`. They now use **`--no-o --no-g`**, the same pattern that
   `config-backup` already used (this script was the only one off-standard).

**Verified live:** `exit 0`; log `snapshot → rsync prometheus/loki/grafana OK → backup OK —
health file atualizado`; and **5.0 GB** (prometheus) + **537 MB** (loki) + **15 MB** (grafana) on the NAS.
Health file (marker) at `/srv/health/monitoring-backup-last-ok`. Commit `242a209` (MNEMOCINE-OPS).
