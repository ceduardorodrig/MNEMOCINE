---
tags: [homelab, server, ybytu, dns, monitoring, changedetection, ntfy]
pending: [HB-117, GB-577, HB-163]
---

# ybytu

> OS hostname: `ybytu-vnic` (displayed in Tailscale as `ybytu`)

**Role:** Cloud utility server (Oracle Cloud Infrastructure Always Free) — DNS, dashboard portal, notification gateway, and monitoring  
**Default Shell:** bash (`/bin/bash`)  

## Hardware Specifications

| Component | Specification |
|---|---|
| **OS** | Ubuntu 24.04 LTS |
| **Kernel** | 7.0.0-1016-oracle |
| **CPU** | AMD EPYC 7551 (2 vCPUs — Oracle free tier shape `VM.Standard.E2.1.Micro`) |
| **RAM** | 954 MB (ZRAM swap: **952.3 MB**, `zram0` / `lzo-rle` — measured 2026-11-06: swap was **1:1 of RAM**; the `477 MB` previously written here was stale). **Corrected 2026-12-06:** a 4 GiB disk swap file `/swapfile` (created 2026-11-29 16:50, mode `600`, priority 1) now sits beside the zram, so `SwapTotal` reads **5048 MB** — 952 zram + 4096 file — read from `/proc/swaps` and `free -m` on 2026-12-06 (`used 486`, `free 4562` of the total). The margin this host relies on is therefore no longer RAM-sized, and `HB-145` still lists `ybytu has no disk swap file` as a parity difference, which is stale for this host since 2026-11-29 |
| **Disk Storage** | 50 GB virtual block volume |
| **Tailscale IP** | 100.115.253.109 |
| **Tailscale DNS** | ybytu.chimaera-heptatonic.ts.net |
| **Network Interface** | Virtual network (`ens3`: 10.0.0.136/24, MTU 9000) |

## Core Operational Responsibilities

- **Tailnet Exit Node:** Configured exit node providing egress routing for mobile and remote devices.
- **Network-Wide Ad-Blocking DNS:** AdGuard Home container answering DNS requests across the mesh.
- **Central Portal Dashboard:** Homepage dashboard rendering homelab services and live container states.
- **Uptime Monitoring:** Uptime Kuma executing external HTTP and port probes.
- **Change Detection:** Changedetection.io monitored upstream software repositories and document releases — container removed 2026-12-04 (RAM relief); its data remains under `/home/ubuntu/homelab/changedetection/data`.
- **Push Notification Gateway:** Self-hosted ntfy instance receiving systemd and backup failure webhooks.

## Docker Workloads (Standalone Containers)

All workloads execute as Docker containers managed via Docker Compose:

| Container | Image | Ports | Responsibility |
|---|---|---|---|
| adguardhome | `adguard/adguardhome:latest` | `100.115.253.109:53`, `127.0.0.1:53`, `0.0.0.0:3000` | DNS server & admin panel (`mem_limit: 128m`, `oom_score_adj: -500`) |
| glances | `nicolargo/glances:latest` | `100.115.253.109:61208` | Node telemetry metrics (`mem_limit: 64m`) — **back on 2026-12-04** (fleet policy; see RAM relief) |
| dockerproxy | `tecnativa/docker-socket-proxy:latest` | `100.115.253.109:2375` | Secure socket gateway for Homepage |
| node-exporter | `prom/node-exporter:v1.9.0` | `0.0.0.0:9100` (nft → tailnet) | Host performance metrics for Prometheus |
| promtail | `grafana/promtail:3.2.0` | — | Log shipping agent forwarding to Loki on kavure |
| uptime-kuma | `louislam/uptime-kuma:latest` | `0.0.0.0:3002` (`host` net) | Service availability monitor |
| changedetection | `dgtlmoon/changedetection.io:latest` | — | Web page alteration alerts — **moved to kavure 2026-12-04** (`100.124.146.77:8082`); data kept here as rollback |
| ntfy | `binwiederhier/ntfy:latest` | `100.115.253.109:8083` (tailnet only) | Push notification service |
| watchtower | `containrrr/watchtower:latest` | — | Automated container image updater |
| autoheal | `willfarrell/autoheal:latest` | — | Restarts unhealthy containers automatically |

> **Correction (2026-10-13):** `node-exporter` and `promtail` were missing from this table.
> Verified live: both run on ybytu (the node ships host metrics to Prometheus and logs to Loki).
> The `glances`/`dockerproxy` binds were also corrected to their real Tailscale-IP binds
> (they do not listen on `0.0.0.0`/`127.0.0.1` as previously written).
>
> **2026-11-18 (`HB-095` + VM tuning):** `homepage` was migrated to `kavure:3003` (retired on `ybytu`, compose backup at `/home/ubuntu/homelab/homepage/docker-compose.yml.bak-20261119-migrated`). Applied `/etc/sysctl.d/99-homelab-vm.conf` (`vm.page-cluster=0`, `vm.swappiness=60`, `vm.watermark_scale_factor=100`, `vm.min_free_kbytes=32768`) and `mem_limit` across the compose-managed containers (`256m` changedetection, `192m` uptime-kuma, `128m` adguardhome/ntfy, `96m` promtail, `64m` glances, `48m` node-exporter, `32m` dockerproxy; `autoheal` and `watchtower` run via `docker run`). **Superseded for one key on 2026-12-04:** `vm.swappiness` left this file for [`/etc/sysctl.d/99-homelab-swappiness.conf`](#vmswappiness-lowered-to-10-2026-12-04-hb-117); the other three values are unchanged in `99-homelab-vm.conf`.

## DNS Architecture & Upstream Resolution

- **Host resolver (2026-10-13):** `systemd-resolved` in **stub mode** — `/etc/resolv.conf` is a
  symlink to `/run/systemd/resolve/stub-resolv.conf` (`127.0.0.53`), and Tailscale runs on the
  **`systemd-resolved`** backend, injecting `100.100.100.100` (`~.`) into `tailscale0`. Global
  fallback `9.9.9.9#dns.quad9.net 1.1.1.1#cloudflare-dns.com` with `DNSOverTLS=opportunistic`.
  This is the **fleet standard** (see [`../guides/dns-consistency-map.md`](../guides/dns-consistency-map.md)).
- **AdGuard bind (2026-10-13):** the container publishes DNS on the **tailnet IP**
  (`100.115.253.109:53`) + **loopback** (`127.0.0.1:53`) only — **not** `0.0.0.0:53`. This frees
  `127.0.0.53:53` for the stub listener (the root fix for HB-013 below). Admin console stays on
  `0.0.0.0:3000` (reachable via the tailnet). In-container `bind_hosts` stays `0.0.0.0` because
  `docker-proxy` forwards host `IP:53` → container `172.22.0.2:53`.
- **Primary Upstream:** `tcp://100.124.146.77:5053` (Native recursive `unbound` resolver on kavure, queried over Tailscale).
  - *Note on TCP Transport:* AdGuard Home uses TCP to avoid known UDP packet drop bugs ([AdguardTeam/AdGuardHome#7628](https://github.com/AdguardTeam/AdGuardHome/issues/7628)).
- **Encrypted Fallback:** `tls://9.9.9.9` and `tls://1.1.1.1` (DNS-over-TLS). Tuned `upstream_timeout: 1s` (2026-10-15) and labeled container `autoheal: "false"` so if residential WAN goes down, lookups failover to DoT in <250 ms without client timeout or autoheal restart loops.
- **Log Retention Policy:** `querylog.interval` is bounded to 7 days with memory buffer set to 200 queries, preventing memory exhaustion on this 1 GB instance.

### Tailscale DNS health — HB-013 (2026-10-12, root-caused and fixed 2026-10-13)

**Symptom.** Tailscale reported `Tailscale failed to set the DNS configuration of your device: running /usr/sbin/resolvconf -m 0 -x -a tailscale: Failed to resolve interface "tailscale": No such device`, so `homelab_tailscale_health` dropped to `0` (see [`../network/observability.md`](../network/observability.md)).

**Root cause (verified against the Tailscale source and the upstream bug [`tailscale/tailscale#19062`](https://github.com/tailscale/tailscale/issues/19062)).** AdGuard Home binds `0.0.0.0:53`, so `systemd-resolved` runs with `DNSStubListener=no` and cannot be the actual resolver; Tailscale therefore (correctly) uses its **`direct`** DNS mode and writes its own `/etc/resolv.conf`. That file's header contains the literal `resolvconf-overwrite` (`https://tailscale.com/s/resolvconf-overwrite`), and on the **next** `tailscaled` start `resolvOwner()` substring-matches `resolvconf` inside Tailscale's own comment and returns `resolvconf`. `resolvconfStyle()` then sees `/usr/sbin/resolvconf` — a `resolvectl` shim shipped by the `systemd-resolved` package (`dpkg -S`) — and returns `openresolv`, so the openresolv manager calls `resolvconf -a tailscale`, which the shim rejects. **This reproduces on every boot / unclean shutdown.**

**Fix (2026-10-13, durable — applied and verified live).** The port conflict is removed at the source: AdGuard now publishes DNS only on the **tailnet IP + loopback** (freeing `0.0.0.0:53`, hence `127.0.0.53`); `DNSStubListener=no` was removed from `/etc/systemd/resolved.conf`; `/etc/resolv.conf` was re-pointed to `/run/systemd/resolve/stub-resolv.conf`; and the inert `adguardhome.conf.bak*` residue was deleted. After `systemctl restart systemd-resolved` and a **`tailscaled` restart**, Tailscale re-detected the backend and logged `dns: [resolved-ping=yes rc=resolved resolved=file nm=no resolv-conf-mode=stub ret=systemd-resolved]` — it now runs the fleet-standard **`systemd-resolved`** mode, exactly like [`kuaray.md`](kuaray.md), and the `#19062` trample loop is gone.

> The earlier **`tailscaled` drop-in** workaround (`10-resolvconf-misdetect.conf`, an `ExecStartPre`
> re-linking `/etc/resolv.conf` to the resolved **uplink** file) is **obsolete and not installed** —
> with the stub symlink, `resolvOwner()` returns `systemd-resolved` on its own.
> `/etc/systemd/system/tailscaled.service.d/` is intentionally empty.

**Verification (live, 2026-10-13).** `tailscale dns status` → both race resolvers (`100.115.253.109` + `100.124.146.77`) + MagicDNS; `/etc/resolv.conf` → stub; **both** paths filter (`getent hosts doubleclick.net` → `::` **and** `resolvectl query --cache=no doubleclick.net` → `0.0.0.0` + `::` — the old divergence is gone); `resolvectl query kavure.chimaera-heptatonic.ts.net` → `100.124.146.77` (not public IPs); `tailscale status --json` → `Health: []`. Pre-change copies of every edited file are kept in `/root/dns-unification-backup-2026-10-13/`.

**HB-013 status.** Root cause fixed and verified; the item stays **open** only for the **reboot-persistence** confirmation (the symlink survives reboot by design — Tailscale no longer writes `resolv.conf`) and for backlog archival, both the owner's step. Detected by `homelab_tailscale_health` (see [`../network/observability.md`](../network/observability.md)).

## Incident 2026-11-06 — 15 h of thrash, no reboot (HB-117)

Between 06:54Z and 21:53Z the host stayed powered, stayed up on the wire, and became unusable. Nothing was killed and nothing was restarted: the machine lost both cores to its own page reclaim.

| Time (UTC) | Event |
|---|---|
| 06:54:48 | `apt-daily-upgrade.service` starts (`ExecMainStartTimestamp`) |
| 06:55:27 | `Packages that will be upgraded: apt apt-utils ca-certificates libapt-pkg6.0t64 python3-twisted` |
| 06:55:41–06:56:34 | `apt` / `libapt-pkg6.0t64` / `apt-utils` install (`/var/log/apt/history.log`) |
| 06:55 → 07:05 | `node_load1` **1.90 → 12.43** on 2 vCPU |
| 07:02:12 | first `page allocation failure: order:0, mode:0x820(GFP_ATOMIC)` — `swapper/0` |
| 07:25 | peak `node_load1` **17.74**; `SwapFree` 0 MiB of 952 MiB |
| 07:47:27 | `kswapd0` joins the failing allocators; 08:05:37 `containerd` does too |
| 08:43:27–08:46:16 | `ca-certificates` installs — 2 m 49 s for one package |
| 08:50 | last `node_load1` sample (**15.96**) and last promtail line in Loki — scrape target lost |
| 15:00:20 | last tailnet packet; `tailscaled` stops answering |
| 20:58:22 | `global_oom`: the kernel kills the uid-1001 `systemd --user` instance (PID 3854444) |
| 21:14:20 / 21:27:58 | last `page allocation failure`s — the 21:27:58 one is raised by `ntfy` itself |
| 21:29:57 | `global_oom` selects `AdGuardHome` (PID 852692) — the kill **landed** (corrected 2026-11-08, see below) |
| *(gap)* | **no telemetry for 12 h 50 m.** `NodeDown` (`for: 5m`) fired on schedule and was routed to `ntfy` *on this host* — the alert had nowhere to land |
| 21:40 | scrape resumes, `node_load1` **16.47** — still thrashing |
| 21:42:11–21:43:30 | `python3-twisted` installs |
| 21:53:03 | `All upgrades installed`; the unit exits at 21:53:20 |
| 21:50 → 22:00 | load **12.77 → 0.46** |
| 22:06 | `uptime -s` = 2026-10-31 01:21:14 → 6 d 20 h, **no reboot** |

**What it was.** Not memory exhaustion *at the onset*. `MemAvailable` held 294–364 MiB while the box could still be scraped, and the `GFP_ATOMIC` failures are what fragmentation looks like — an atomic allocation cannot sleep to reclaim, so it fails while memory still reads as available. The trigger was a 952 MiB swap (`SwapTotal`, 1:1 of RAM) driven to **zero** free: `node_vmstat_pgmajfault` at **600–1 100/s**, `node_procs_blocked` at **10–15**, and both vCPU **96–100 %** busy on reclaim and refault. `apt-daily-upgrade` itself used **619 s of CPU** across 14 h 58 m of wall time, so it was blocked and the CPU went to the kernel — and the missing dpkg-log lines for 11-06 mean *why* it stalled is not established, only that it did.

**The tail was OOM, and the earlier verdict missed it.** The kernel invoked the global OOM killer twice — 20:58:22Z (`Out of memory: Killed process 3854444 (systemd)`, UID 1001) and 21:29:57Z (`AdGuardHome`, PID 852692). So "thrash, not OOM" describes the onset and not the whole 15 h.

**Corrected 2026-11-08: the kill did land, and the runtime never noticed.** The earlier reading — that the killer "made no progress" because PID 852692 was still the container's `Pid` — described the recorded state, not the real one. `/proc/852692` no longer exists and `docker exec adguardhome` answers `cannot exec in a stopped state`, while the container still reports `Running=true`, `StartedAt` 2026-11-04T01:31:30Z and `RestartCount=0`, so Docker kept printing `Up 4 days (unhealthy)` over a corpse. `:53` (tailnet IP and loopback) and `:3000` are held only by the orphaned `docker-proxy` processes, which forward to `172.22.0.2` — an address that no longer exists — so every query returns `connection refused`. Measured consequence: **AdGuard served no DNS from 2026-11-06 21:29:57Z until at least 2026-11-08 05:00Z — roughly 32 hours — and nothing reported it.** A dead container wearing a green badge is invisible to every check that reads Docker state, and the Uptime Kuma monitor for it had been failing **1874 of 1985 beats over two days**, so that alarm was blind before the container died. The fleet-wide cost of losing this peer during a home-WAN flap is itemised in **HB-118**.

**Restored 2026-11-08 06:16Z (03:16 local).** `docker rm -f adguardhome` followed by `docker compose -f /home/ubuntu/homelab/adguardhome/compose.yml up -d` — the zombie could not be repaired any other way, because `docker stop/start/restart` address a state Docker no longer has. The container came back as PID 828788, `health=healthy`, `RestartCount=0`, volumes `adguard_conf`/`adguard_workdir` intact (config and query history preserved). Verified from psicopompo: `dig @100.115.253.109 doubleclick.net +short` → `0.0.0.0` (filtering active), `dig … example.com` → `172.66.147.243 / 104.20.23.154`, `:3000` answering. So the peer had been dark for **32 h 46 m** — the interval between the OOM kill and this manual recreate — and nothing in the fleet reported it. That gap is the item, not the restart.

**What did not happen.** No container died, and none restarted. At 22:06Z `ntfy` was `Up 45 hours`, `uptime-kuma Up 19 hours`, `homepage Up 4 days`, `node-exporter Up 6 days`, `promtail Up 29 hours` — every one predates 06:54Z, so neither Docker nor `containerd` restarted anything, and the missing logs are **starvation, not death** (this corrects the first reading, which had promtail and node_exporter dying). The host was never rebooted either: `uptime -s` is 2026-10-31 01:21:14.

**The outcome — and why this section exists.** The host did not come back from a rescue; it came back when the upgrade finally finished. `unattended-upgrade` logged `All upgrades installed` at 21:53:03Z and load was 0.46 nine minutes later. The remedy proposed at 08:50 was a reboot. A reboot would have looked like a fix and would have destroyed the only evidence that explains the cause, while leaving `apt-daily-upgrade` armed for the next window (next firing: 2026-11-07 06:54:07Z). The absence of a reboot is the reason the cause is known.

**Why nobody was told.** `NodeDown` exists in the `homelab` rule group with `for: 5m`, so it fired within five minutes of 08:50Z — and its single receiver is `ntfy`, on this host. For the next twelve hours and fifty minutes the fleet alarm was pointing at the machine that was mute, and nothing recorded that the alert had been dropped. `ntfy` never died; it simply was not scheduled, which is the worst version of this failure: the container looks `healthy` to anyone who checks.

**The margin was already thin.** On 11-04 and 11-05 the box ran with only **~250 MiB** of zram free at rest, against a 952 MiB swap. One package unpack of incompressible `.deb` payloads was enough to reach zero, so the next scheduled upgrade is a repeat, not a rare coincidence.

**Prevention.** → **HB-117**: move `ntfy` (and preferably `uptime-kuma`) off this host; bound the upgrade (`RandomizedDelaySec=0`, `MemoryMax`/`CPUQuota`, `vm.swappiness` below 60, alert on `node_load1 > 8` for 10 min); and add an external dead-man's switch on `/alerts` that fires when nothing arrives for 30 min.

**Applied 2026-11-08 — the two bounds that address the cause directly.** (1) `apt-daily-upgrade.service` is capped by the drop-in `/etc/systemd/system/apt-daily-upgrade.service.d/50-limits.conf`: `MemoryHigh=192M`, `MemoryMax=256M`, `CPUQuota=50%`, `Nice=19`, `IOWeight=50` — read back with `systemctl show`, `MemoryHigh=201326592`, `MemoryMax=268435456`, `CPUPerSecUSec=500ms`. A runaway unpack now kills only what runs inside that unit; the 14 h 58 m stall can no longer take the resolver with it. (2) `adguardhome` carries `oom_score_adj: -500` in its compose, so it loses the global OOM race last. Still open from HB-117: moving `ntfy`/`uptime-kuma` off this host, the swappiness tuning, the external dead-man's switch, and the RAM margin itself (see the Ranked cuts below).

**Recurrence 2026-11-16/17 (HB-117).** `hl-uptime-kuma-backup.service` (running `sqlite3 ... kuma.db .backup ...` against a 397 MiB `kuma.db` while `uptime-kuma` was actively writing, growing `kuma.snapshot-wal` to 404 MiB) and post-invoke `apt-check` stalled in `D` state (`folio_wait_bit_common`) since Nov 14, saturating zram swap (`951 MiB / 952 MiB`, `node_load1` 14.5–16.8, `wa` 88–92%) and causing >2s DNS probe latency that triggered false `adguard-probe.sh` recovery alerts. `hl-uptime-kuma-backup.{timer,service}` and `apt-daily-upgrade.service` were stopped on 2026-11-17; `uptime-kuma` (PID `1014841`) and `apt-check` (PID `2941229`) remained in `D` state pending a clean reboot or `uptime-kuma` teardown.

**State verified 2026-11-26 (HB-117).** Rebooted 2026-11-19 00:12 UTC; load 0.6, zram 357–445 MiB of 952 MiB, no process in `D`. In place: the `apt-daily-upgrade` limits drop-in and `mem_limit` on the compose containers. `apt-daily-upgrade.timer` (06:00 + up to 60 min) and `hl-uptime-kuma-backup.timer` (04:45) are active again; the snapshot took 3 to 27 min between 11-22 and 11-26 while `kuma.db` grew to 521 MB. `vm.swappiness` is set to 60. `ntfy` and `uptime-kuma` still run here and no dead-man's switch exists. Over the previous 7 days Prometheus saw `node_load1 > 8` for 65 min. `changedetection` has been `Exited (137)` since 2026-11-22 08:08 UTC (cause not established; `OOMKilled=false`). `/var/run/reboot-required` is present.

**Kuma snapshot timer disabled 2026-11-28 (owner approved, HB-117 and HB-135).** `systemctl disable --now hl-uptime-kuma-backup.timer`; read back `disabled` and `inactive`. The 2026-11-28 04:45 UTC run had succeeded (04:45:08 to 04:47:00) and `config-backup` at 08:00 UTC finished `OK ybytu` in 53 s. No fresh Uptime Kuma snapshot is taken on this host while the timer is off; the existing files were not touched. Rollback: `sudo systemctl enable --now hl-uptime-kuma-backup.timer`. Where this section says above that the timer is active, that was the state on 2026-11-26.

**Load alert added 2026-11-28 (HB-117, decision 2).** Prometheus on `kavure` now has `SmallHostLoadHigh` (`node_load1 > 8` for 10 min, this host only); details and rollback in [`../services/monitoring.md`](../services/monitoring.md). It is delivered through `ntfy` on this host, so it does not replace the external dead-man's switch. Still not done from decision 2: moving `ntfy` off this host, the dead-man's switch; `vm.swappiness` below 60 was **done on 2026-12-04** (see below).

**`changedetection` restarted 2026-11-27 (owner approved).** Probable cause of the 11-22 exit: an autoheal restart was aborted while the VM was under memory pressure (the stop took longer than the request timeout), and an API stop is not revived by `unless-stopped`; inference from the dockerd journal, autoheal's own log is gone. Started with `docker start changedetection`; `:8082` answered HTTP 200 (rollback `docker stop changedetection`). It can recur: longer health-check and autoheal timeouts and an alert for exited containers are not in place.

## `vm.swappiness` lowered to 10 (2026-12-04, HB-117)

**Value: 60 → 10.** Before, `sysctl vm.swappiness` read `60`, defined at `/etc/sysctl.d/99-homelab-vm.conf:2`. After, it reads `10`, defined at **`/etc/sysctl.d/99-homelab-swappiness.conf` line 9** (file created 2026-12-04).

**Why 10 and not 60 or 0.** (1) The recorded decision (HB-117, item 2) requires a value **below 60**; 60 is the kernel default and assumes anonymous memory competes with page cache on equal terms. (2) This box has 952 MiB of RAM and an anonymous working set larger than it: at 22:05 UTC `AnonPages` was 136 MiB resident while zram held **728 MiB** of compressed anon (76 % of its 952 MiB), so swap is not optional here — the question is only what gets evicted first. At 60 the kernel kept pushing anon into a zram with 224 MiB left instead of dropping the 283 MiB of reclaimable `Cached` + 31 MiB `SReclaimable`. (3) 10 makes page cache the first reclaim target and keeps swap for genuinely cold pages, which is the conventional choice for a zram-backed small host; 0 was rejected because it effectively disables anon reclaim and turns a cache spike into an OOM on a box that has already taken two global OOM kills (HB-117).

**Ordering trap avoided.** `sysctl.d` applies files in lexicographic order, so a file named `99-homelab-swappiness.conf` sorts **before** `99-homelab-vm.conf` (`s` < `v`) and its value would have been silently overwritten. The single line `vm.swappiness = 60` was therefore deleted from `99-homelab-vm.conf` with `sd` — one owner per key — leaving `vm.page-cluster=0`, `vm.watermark_scale_factor=100` and `vm.min_free_kbytes=32768` untouched. Backup of the original: `/root/ybytu-sysctl-backup-20261204/99-homelab-vm.conf` (sha256 `fdfc48dd…`); applied with `sysctl --system`, the same command `systemd-sysctl.service` runs at boot, and read back `10`. Rollback: `sudo sd '^vm\.swappiness = 10$' 'vm.swappiness = 60' /etc/sysctl.d/99-homelab-swappiness.conf && sudo sysctl --system`. `ybyra` still runs 60, so the "VM sysctl file" row of [`../guides/cloud-pair-policy.md`](../guides/cloud-pair-policy.md) is now stale for this host.

**Measured effect: not isolable in this window, and that is the finding.** The host was already reclaiming hard before the change (`vmstat 1 3` at 22:05 UTC, sw=60: `si` 3332/5552/11256, `so` 1164/0/11764 pages/s, PSI memory `full avg10 9.47`), and it degraded *during* the measurement window for reasons that are not the knob: `watchtower` was running its daily image check (`docker manifest inspect louislam/uptime-kuma:1`, 22:11 UTC), ~360 `logind` sessions had accumulated, and `tailscaled` had grown from 6 to **28** `be-child` processes (119 → 148 MiB). Numbers actually read:

| | before, 22:04 UTC (sw=60) | after, 22:27 UTC (sw=10) |
|---|---|---|
| `free -h` | used 650 MiB, free 121 MiB, buff/cache 310 MiB, **available 301 MiB** | used 683 MiB, free 104 MiB, buff/cache 293 MiB, **available 268 MiB** |
| swap used | 684 MiB | 922 MiB |
| swap rate (60 s) | `si` 3332–11256 / `so` 1164–11764 pages/s | `si` 1986 / `so` 2052 pages/s, `pgmajfault` 2110/s |
| PSI memory | `some 12.70` / `full 9.47` | `some 73.86` / `full 62.87` |
| zram0 | 662 MiB / 952 MiB (70 %) | 906 MiB / 952 MiB (95 %) |
| load1 | 3.24 | 23–30 |

A three-arm live A/B (10/30/60, 45 s each, same load) gave swap-out 2247 / 1541 / 2252 pages/s — the spread is inside the noise of a box whose load moved 3 → 30 in the same period, so **no arm is proven better**. The honest statement is that swappiness did not fix this host: the churn is an anonymous working set larger than 952 MiB plus session residue, and the durable verdict needs a quiet window. What the window *did* establish is that swappiness is a secondary knob here — it neither caused nor stopped the reclaim storm, which was already running at 60.

**Top memory, 22:27 UTC** (`ps -eo rss,comm` summed per command): `tailscaled` 148 MiB over 28 processes (each SSH session leaves a `be-child ssh` + `ssh-monitor` pair), `bash` 40 MiB, `docker` 31 MiB, `sshd` 29 MiB, `multipathd` 27 MiB. Containers were all modest — `uptime-kuma` 37 MiB, `glances` 19 MiB, `promtail` 15 MiB, `adguardhome` 11 MiB, `changedetection` **9 MiB** (innocent; nothing was killed).

**`oom_score_adj` of the critical pair is 0.** `ntfy` 0 (`oom_score` 668) and `uptime-kuma` 0 (666); only `adguardhome` carries `-500` (352). On a host that reached 906/952 MiB of zram the notifier therefore loses the global OOM race to every sibling container. It is a compose field and only lands on a recreate, which this change was not allowed to do: **queue item**, not done.

**Recurrence of HB-138 (same visit).** The literal `systemctl list-units 'ssh-session-*.scope'` matches **0** on this host; the residue lives in `session-*.scope` — 5 units `loaded failed`, cleared with `sudo systemctl reset-failed 'session-*.scope'`, after which `systemctl --failed` returned **0**. The lingering-session count (~360, state `closing`) is logind bookkeeping that `reset-failed` cannot reach and that no session-scope fix removes.

## Failed session scopes (HB-138, 2026-11-28)

**Cause (journal, 2026-11-28 07:33 UTC, systemd 255):** a short non-interactive SSH command arrives while the
`ubuntu` user manager is not running. The new session scope is ordered after `user@1001.service`, which took
about 2.5 s to start; the command had already exited, so systemd logged `PID ... vanished before we could move
it to target cgroup`, `No PIDs left to attach to the scope's control group, refusing` and marked the scope
`Failed with result 'resources'`. A failed unit stays listed until it is reset. 128 such lines were counted
from 2026-11-26 00:00 UTC; 302 failed units on 2026-11-28 11:52 UTC, all session scopes.

**Fix (2026-11-28 ~11:53 UTC):** `sudo loginctl enable-linger ubuntu` keeps the user manager running
([loginctl(1)](https://www.freedesktop.org/software/systemd/man/latest/loginctl.html)); it used about 2 MB at
start. Then `sudo systemctl reset-failed 'session-*.scope'` cleared the state (journal untouched). Checked: 8
short SSH commands added no failed unit; the failed list was empty afterwards. **Acceptance met 2026-12-04:** `systemctl --failed` on ybytu returns **0** units — six days after the fix, so the session-scope cause is closed. Rollback: `sudo loginctl disable-linger ubuntu`. Interim check
2026-11-28 12:07 UTC: `Linger=yes`, no failed unit.

## 1,666 dead sessions: PID 1 stopped signalling logind (fixed 2026-12-10)

**Symptom.** `loginctl list-sessions` listed 1,666 sessions, all but one `closing` or `opening`, with a dead
leader and no cgroup; `systemd-logind` held about one pidfd per dead session. All came from Tailscale SSH
(`Service=tailscaled`), almost all from psicopompo's automated polls. Tailscale only creates them.

**Cause (measured 2026-12-10).** PID 1 had no D-Bus subscriber: `busctl monitor` saw **zero** systemd signals
while a probe scope ran here, and the normal `UnitRemoved`/`JobRemoved` stream on ybyra. logind learns that a
session scope ended only from those signals and subscribes only when it starts. Normal `Removed session` lines
stop after 2026-12-03 23:19 UTC, during a memory thrash with D-Bus `Connection timed out` errors; the oldest
dead sessions date from that window. The exact event that dropped the subscription is **not verified**.

**Fix.** `systemctl restart systemd-logind` (22:11 UTC): 1,666 sessions to 1 in 20 s, signals back, 10 of 10 test
logins removed. No process, container or `tailscaled` restart. Then `systemctl reset-failed 'session-*.scope'`.

**Guard (both cloud hosts).** `hl-logind-guard.timer` (hourly) runs `/usr/local/bin/hl-logind-guard`, which
restarts logind when 50 or more `closing` sessions have no cgroup. Replayed on the saved broken state it reports
1,665 stale; on the live hosts, 0. Source: `MNEMOCINE-OPS/provisioning/`. Rollback:
`sudo systemctl disable --now hl-logind-guard.timer; sudo rm /usr/local/bin/hl-logind-guard /etc/systemd/system/hl-logind-guard.{service,timer}; sudo systemctl daemon-reload`.

**CPU pressure is mostly something else.** The `glances` container (`--cpus=0.25`, HB-163) showed `cpu.pressure
some avg300=19` and over 900,000 throttled periods, so host CPU `some` does not reach zero after this fix.

## Recurrence 2026-11-28: scheduled upgrade starved the VM (HB-117)

**What happened.** `apt-daily-upgrade.timer` fired at 16:25:02 UTC, inside its configured window (drop-in
`20-window.conf`, 16:00 + up to 30 min, HB-130). `node_load1` went from 1.4 to 14 within five minutes and stayed
between 14 and 20; disk reads went from about 15 to 50 MB/s, free swap from about 335 to 95-210 MiB, I/O pressure
(`some`) was 99 % and queries to AdGuard here timed out intermittently. The only package (`python3-jwt`) was
installed by 16:40:03 (`All upgrades installed`), but the unit was still `activating` at 17:05 with the main
process in `D` state. The unit's own memory limit was not reached (`memory.events`: `high 0`, `oom 0`) while its
I/O pressure `full` was about 77 %: the limits drop-in bounds the unit but did not protect the host. No leftover
agent process, `journalctl` scan or backup run was found; the Kuma snapshot timer was still disabled.

**Mitigation (17:05:29 UTC).** `systemctl stop --no-block apt-daily-upgrade.service apt-daily.service`, with no
`dpkg` process running. Load 9.6 after 15 s, 2.5 at 17:07:38 and 1.2 at 17:08:40 UTC; `dpkg --audit` returned
nothing; all containers read `healthy` at 17:09 (several were `unhealthy` during the stall). The other resolver
answered every query of the verification run in 1-3 ms and the one sent at the start of the diagnosis. No reboot,
no container restart, nothing deleted. Rollback: `sudo systemctl start apt-daily-upgrade.service` (the timer was
not touched and fires again on 2026-11-29 in the same window). `apt-daily.service` reads `failed`; it was already
listed as failed earlier in the day.

**Still open.** The next scheduled run can repeat this. Even before the upgrade the VM showed about 1,100 major
page faults per second, so the memory margin is the underlying limit. Options, none applied: move `ntfy` and
`uptime-kuma` off this host; run upgrades only in an attended window (disable the timer); add `RuntimeMaxSec=` to
the upgrade unit only after checking how it behaves in the middle of a `dpkg` run.

## The real bottleneck is memory pressure, not a leak (2026-12-04)

Measured under load: `AnonPages` **103 MB** resident against **725 MB in swap**, `Committed_AS` at 86 % of
`CommitLimit`, `kswapd0` as the top CPU consumer and PSI `full avg60` at **35 %** — a third of all task time
parked waiting for memory. Containers account for ~101 MB of working set, so they are not the cause; the
weight is 368 tasks, ~106 live sessions, five `tailscaled` processes and 84 MB of unreclaimable slab.
Consequences seen in the same window: ntfy answered a poll in 73 s, `apt-daily` blew its
`TimeoutStartSec`, and session scopes died with "No PIDs left to attach" (HB-138).

**Probing rule:** `ls`/`du` inside `/srv/backup-configs` (autofs → NFS) blocks the whole SSH command and
drives the host past load 20 with tasks in D-state. Read local files only — `systemctl show`,
`/proc/loadavg`, `/proc/pressure/memory` — and touch the mirror only once the NAS looks healthy.

## Shared policy with ybyra (2026-11-29)

ybytu and ybyra follow one policy and automatic upgrades stay enabled: see
[`../guides/cloud-pair-policy.md`](../guides/cloud-pair-policy.md) (parity table, role differences, rollback).
Changed here 2026-11-29: `autoheal` had been `exited` since 11-27 21:51 UTC and was started (read `healthy`);
`/etc/docker/daemon.json` with ybyra's log rotation was written and validated, and counts from the next daemon
start. The 11-29 upgrade run (16:22:14 to 16:23:30 UTC) finished with `Result=success`; `apt-daily.service` hit its
30 min limit that day and the day before.

## Parity with ybyra (verified 2026-12-04, HB-145)

| Item | ybytu | ybyra | Status |
|---|---|---|---|
| OS / kernel | Ubuntu 24.04.5 LTS, `7.0.0-1016-oracle` | same | `equal` |
| Shape | 2 vCPU (EPYC 7551), 952 MiB RAM | same | `equal` |
| Root disk | 48 GB, 19 GB used (39%) | 48 GB, 12 GB used (25%) | `role` |
| Swap | 4 GB `/swapfile` prio 1 + 952.3 MiB zram prio 5 | 4 GB `/swapfile` prio 10 + 768 MiB zram prio 100 | `role` |
| zram | 952.3 MiB `lzo-rle`, 686 MiB data / 204 MiB compressed | 768 MiB `lz4`, 432 MiB / 142 MiB | `role` |
| Rust-first toolset | `rg fd bat eza sd delta dust procs ouch tokei btm duf hexyl hyperfine zoxide vnstat` | same without `tokei btm vnstat`; `xh` absent on both | `equal` (tokei/btm/vnstat `role`) |
| watchtower | `--interval 86400`, no cleanup | 03:00 daily, cleanup on, timeout 30s | `role` |

**Toolset.** ybyra installed today, from noble, `ripgrep 14.1.0`, `fd-find 9.0.0`, `bat 0.24.0` (as
`batcat` plus a `bat` symlink), `eza 0.18.2`, `sd 1.0.0`, `git-delta 0.16.5`, `duf 0.8.1`, `hexyl 0.8.0`,
`hyperfine 1.18.0` and `zoxide 0.9.3`, and copied the static `dust 1.2.6`, `procs 0.14.12` and `ouch 0.8.3`
binaries from this host, identical SHA-256 on both ends. `tokei 15.0.0` and `btm` stay here only: the tokei
copy stalled while this host was under memory pressure (5 m 35 s, then broken pipe) and the partial file was
removed there. Nothing was changed on this host.

**Role differences, not drift.** This host runs the larger zram (`952.3 MiB`, 1:1 of RAM, `lzo-rle`,
`zram-config 0.8`) and held 686 MiB of data at 72% of the device in the same window, while ybyra's 768 MiB
`lz4` (432 MiB, 56%) trades ratio for CPU on the node that terminates public ingress; swappiness moved to 10
here the same day, so both figures are a snapshot, not a steady state. watchtower here keeps the upstream
default of a 24 h interval with no cleanup, which this 39%-full disk supports; ybyra schedules 03:00 with
cleanup on to protect its re-provisioned 48 GB boot volume. Neither difference needs to be equalised.

## Incident 2026-11-29 about 16:56-17:05 UTC: unresponsive after read-only probes

**Seen.** About 16:58 UTC SSH timed out at the banner and three of three DNS queries failed (reported by a second
agent); `ybyra` showed high memory pressure at the same time. At 16:59 DNS answered 3 of 3 and SSH answered with load
18 and memory pressure `full` near 33 %.

**Probable cause (not proven).** The host was already short of memory (load about 3 at 16:54). An agent's parity probe,
16:55-16:58, then ran package and unit listings, a five-day `journalctl` query for one unit (against the rule below)
and `docker info`, which stayed behind after its SSH timeout, waiting on a CLI plugin. A `hl-container-metrics` run
that started at 16:56 was stuck in `docker ps`; that unit had no start timeout. Other SSH sessions were open too.

**Mitigation (about 17:01-17:02).** Ended the left-over `docker info` processes and stopped
`hl-container-metrics.timer` and its run. Load 5.1 at 17:05, 0.9 at 17:08, 0.45 at 17:11; DNS 3 of 3 on each
one-per-minute probe from 16:59 to 17:11 and again at 17:14. No reboot, no Docker or resolver restart.

**Resolved 2026-12-02 (HB-146).** The run is bounded to 90 s and the timer is active again — see *Deployed 2026-12-02* below.

## Deployed 2026-12-02 (HB-144, HB-146)

Repository commit 31d70e1 deployed from `provisioning/systemd/hosts/ybytu/` (identical to `ybyra`):

- `apt-daily.service.d/20-limits.conf` installed (45 min start bound, 192M high / 256M max, CPU 50 %, Nice 19,
  IOWeight 50). The legacy `50-limits.conf` was byte-equivalent in values but sorts after `20-limits.conf`; it was
  moved to `50-limits.conf.prev-hb144` so the repo file is authoritative (copy in `/root/hb144-hb146-20261202/`).
- `hl-container-metrics.service.d/20-timeout.conf` installed (`TimeoutStartSec=90s`).
- `daemon-reload` run; `hl-container-metrics.timer` restarted with `enable --now`.

Verified live 2026-12-02 22:04 UTC: `TimeoutStartUSec=1min 30s`, `hl-container-metrics.timer` `active`/`enabled`,
`apt-daily.timer` and `apt-daily-upgrade.timer` `enabled`; one real `systemctl start hl-container-metrics.service`
finished `Result=success`, `ExecMainStatus=0`, 22:04:32 → 22:04:39 UTC (7 s). Automatic upgrades stayed enabled;
HB-144 stays open only for seven days of `Result=success`. Rollback: restore `50-limits.conf.prev-hb144`, remove the
two new drop-ins, `daemon-reload`.

**Repository side verified 2026-12-04 (HB-146):** both drop-ins are in `origin/main` at `31d70e1` (PR #43) and the
live files match byte for byte (`sha256 bbd2325a…` on `ybytu` and `ybyra`); `TimeoutStartUSec=1min 30s` and an
active timer on both, last runs about 20 s (`2026-12-04 22:08/22:10 UTC`). The local checkout of MNEMOCINE-OPS was
49 commits behind `origin/main`, which is why `provisioning/systemd/hosts/` looked absent — the gap was the clone,
not the repository. What is left of HB-146 is the seven-day parity test, not the units.

Reported, not deleted: stray `apt-daily.service.d/20-limits.conf.prev-py2` left by the PY2 pass in this directory.

## Collector budgets read on this host (2026-12-04, GB-202)

The collectors on this host now carry a declared ceiling in
[`../network/collector-budgets.txt`](../network/collector-budgets.txt) (`*` rows apply to ybytu and
ybyra alike) and `stenio hostops collector-budget` reads it against the live state:

| Collector | Declared ceiling | Read 2026-12-04 (UTC) | Verdict |
|---|---|---|---|
| `hl-container-metrics.service` | 25 % CPU, 64 MiB | `CPUQuotaPerSecUSec=infinity`, `CPUWeight=[not set]`, `MemoryMax=infinity` | unbounded: no cgroup cap of any kind |
| `node-exporter` (container) | 10 % CPU, 48 MiB | `12.22 %`, `17 MiB / 48 MiB` | CPU above the ceiling at the sample (one `docker stats` window) |
| `promtail` (container) | 10 % CPU, 96 MiB | `1.60 %`, `8.9 MiB / 96 MiB` | inside |
| `uptime-kuma` (not a collector) | — | `37.61 %`, `39 MiB / 192 MiB` | out of scope of this rule |

Six findings in total on 2026-12-04 (3 declared rows checked, 1 disabled collector noted).

Three more collectors run here with **no row at all** in the budget file — `hl-health-metrics`,
`hl-netwatch-metrics` and `hl-smart-metrics` (all `static`, i.e. timer-driven at that sample). Their
ceilings are unread; the rows have to be written with a measurement before the check can hold them.
`hl-autopilot-metrics` is `disabled` and inactive (one of the dead unit copies below), so the probe
prints it as a note and never as a finding.

Read with `systemctl show --property=CPUQuotaPerSecUSec,CPUWeight,MemoryMax` and
`docker stats --no-stream`, run from psicopompo while the load was 0.25 (the usual load rules
below still apply: one light command at a time). The rows above are the *state found*, not the
fix: no cap was applied to `hl-container-metrics.service` in this pass. The host does not accept
`ssh edu@` over the tailnet — the probe needs an ssh alias or the `ubuntu` user.

## Incident 2026-12-06: the io writer was the registry poll, not a container log (HB-163)

Filed as **HB-163** on 2026-12-06. This section first carried `HB-117`, which is the 2026-11-06
host-thrash and notifier-co-location row; the cause measured here — the registry poll's one `systemctl
show` per unit — is a different subject, so it owns its own row and `HB-117` keeps only the older
incident. The heading was corrected the same day the row was opened, and no other document had cited it
under the old id.

The 2026-12-05 stall (load 16.6-19.5, PSI `io full avg300` **57.9 %**, `node-exporter up=0` for
21:34-21:37 UTC, ssh and TCP 22/3002/8083 timing out in bursts while every container still reported
`running`, one OOM kill on 12-04) had never been attributed because `ps` and `journalctl` hang on the
box. It was attributed here by reading `/proc` only.

**Nothing on this host was writing a large log.** The biggest container log is `uptime-kuma` at
**15.7 MB** and `/etc/docker/daemon.json` already caps every container at `max-size: 10m, max-file: 3`
(read: `docker inspect --format '{{.LogPath}}'` + `stat` over all ten containers; `journalctl
--disk-usage` = **465 MB**). The write volume is real but it comes from **process churn, not payload**:
`/proc/1/io` `write_bytes` = **116.1 GB** since boot, the highest on the machine, and systemd writes
almost nothing except unit and session state transitions.

**The writer is the Stenio registry poll from psicopompo.** `governance/stenio/sources.toml:131-145`
declares two `ybytu` sources over `transport = "ssh"`: `docker ps --format '{{.Names}}'` and a
`systemd_units` command that lists every active service and then runs **one `systemctl show` per
unit**. `journalctl --since "-20 min"` (bounded, per the rule below) showed **27 `Started
session-*.scope — Session of User ubuntu`** in twenty minutes, i.e. one inbound inventory session
every ~44 s, each creating a systemd scope, a PAM session and a fork storm. Measured on the host with
67 active services: the loop is **3.20 s wall / 0.773 s sys** per poll against **1.41 s wall /
0.037 s sys** for a single-`systemctl` bulk read — 67 forks where 3 would do.

**Why that becomes I/O pressure rather than CPU:** the machine has **952 MB** of RAM,
`Committed_AS` **4.53 GB** and `zram0` **456 MB of 975 MB in use**. During the stall there were
**zero processes in D-state** and `pgscan_direct`/`pgsteal_direct` were frozen — so nothing was blocked
on a disk write; the kernel was reclaiming all the time and every fork had to find pages. `pswpout`
ran at **1.0-3.7 k pages/s** sampled live. The I/O pressure is memory exhaustion wearing an I/O mask.

**Throttled the collectors, never the alert path** (`ntfy`, `adguardhome`, `uptime-kuma` untouched,
all `healthy` before and after):

| What | Change | Rollback |
|---|---|---|
| `hl-netwatch-metrics.timer` | `OnUnitInactiveSec` 15 s → **60 s**, `AccuracySec` 5 s (each run forks 6 x `ping -c 3` + `ethtool -S` + `tailscale status --json`) | remove `/etc/systemd/system/hl-netwatch-metrics.timer.d/50-throttle.conf`, `daemon-reload`, restart timer |
| `hl-netwatch-metrics`, `hl-container-metrics`, `hl-health-metrics` services | `Nice=19`, `IOSchedulingClass=idle`, `IOSchedulingPriority=7`, `CPUQuota=15 %` | remove the three `*.service.d/50-throttle.conf`, `daemon-reload` |
| `hl-netwatch-metrics.service` (2026-12-06) | `MemoryMax=64M` appended to `50-throttle.conf` — the GB-202 row `* unit hl-netwatch-metrics 25 64` needs a memory cap to read (measured peak 20 MiB, worst host 17 % of a core) | remove the `MemoryMax=` line, `daemon-reload` |
| `user-1001.slice` (the inbound `ubuntu` inventory shells) | `CPUQuota=40 %` | remove `/etc/systemd/system/user-1001.slice.d/50-poller-cap.conf`, `daemon-reload` |
| `glances` container | `docker update --cpus=0.25` (was unbounded, sampled at 64 % of a core during a scrape) | `docker update --cpus=0 glances` |

`IOSchedulingClass` is **not honoured on a slice** by this systemd (`set-property` answers `Unknown
assignment`, and `systemctl show` reports it empty after the drop-in is loaded), so the poller cap is a
CPU ceiling only — recorded here rather than silently assumed.

**Measured before/after** (same host, `/proc/pressure`, quiet ten-minute window before the second read):

| Metric | 2026-12-06 17:50 UTC (before) | 2026-12-06 18:28 UTC (after) |
|---|---|---|
| `io some avg300` | 56.37 | **36.31** |
| `io full avg300` | 17.26 | **7.55** |
| `io full avg10` | 15.32 | **6.92** |
| `memory full avg300` | 22.81 | **12.38** |
| load average (1 min) | 10.03 | **1.80** |
| inbound `ubuntu` sessions | 27 per 20 min | 7 per 10 min |
| `ntfy` `/alerts` | 200 | **200** |

Full stalls (`io full`) more than halved and load fell from 10 to 1.8, but this is **mitigation, not a
cure**: `pswpout` was still ~3.7 k pages/s at the second reading, because 952 MB cannot hold a 4.5 GB
commitment. Two further items are left for the owner rather than changed unilaterally:

Both items were closed on **2026-12-06**, with the measurement kept rather than only the outcome.

- **`sources.toml` per-unit loop → one bulk call — FIXED 2026-12-06.** The poll forked `systemctl show`
  once per unit (67 services → 70 `execve`); the manifest now runs one
  `systemctl show -p Id,FragmentPath,ActiveState --type=service --state=active "*"` per host. Measured on
  this host in the same minute: **5.77 s wall / 1.37 s sys / 70 `execve`** before,
  **0.41–0.80 s wall / 0.01–0.02 s sys / 2 `execve`** after (`/usr/bin/time -f '%e %S'`,
  `strace -f -c -e trace=execve,clone`). The bulk form sets three traps, all measured, all covered by
  new parser tests: it prints `Id=`/`FragmentPath=` blocks instead of `unit<TAB>path`; it keeps
  systemd's `\x2d` escape in a generated unit name (`systemd-fsck@dev-disk-by\x2dlabel-…`), which is
  identity and not an encoding to decode; and `--state=active` also admits a unit still `activating`
  (`user@0.service` on ybyra mid-login, absent from `list-units`), so the selector asks for
  `ActiveState` and the parser keeps `active` only. Parity proof: both captured outputs of all six
  sources (psicopompo system + user, kavure, ybyra, ybytu, kuaray) parse to identical entity sets —
  71/71, 71/71, 67/67, 77/77, 81/81, 41/41 — and `stenio --reconcile` still reports the same six
  findings. Rollback: restore the `while read` command in the six `systemd_units` sources of
  `governance/stenio/sources.toml` (the parser accepts both shapes, so no engine revert is needed).
- **`glances` healthcheck — FIXED 2026-12-06.** The probe called `GET /api/4/status`, which answers
  **HTTP 404** on the 5.x image while the container is serving; `autoheal` restarted it every
  2m30s–3m50s (18:17:51, 18:21:39, 18:24:25, 18:29:02, 18:32:53, 18:35:36, 18:39:15, 18:42:04 UTC).
  `/home/ubuntu/glances/docker-compose.yml` now probes `GET /api/5/all/limits` (**200**) with
  `start_period: 40s` — the same fix kuaray received. After the recreate: `State.Health.Status=healthy`,
  `FailingStreak=0`, every probe `ExitCode=0`, and **zero** `autoheal` lines in the following 26
  minutes. The recreate reset the compose-external `--cpus=0.25`, so it was re-applied
  (`docker update --cpus=0.25 glances`, `NanoCpus=250000000` verified). Backup
  `docker-compose.yml.bak-20261206-healthcheck`; `docker compose config --quiet` passed before the
  recreate. Rollback: `cd /home/ubuntu/glances && cp docker-compose.yml.bak-20261206-healthcheck docker-compose.yml && docker compose up -d --pull never`.

**Stenio opportunity (2026-12-06, rite 8).** The fork count was measured by hand because no rule reads
the shape of a `[[source]]` command. Proposed row — title `OPS-POLL-NO-PER-UNIT-FORK`, evidence "the
`sources.toml` poll ran `systemctl show` once per unit: 67 forks, 5.77 s wall / 1.37 s sys on ybytu
against 0.41–0.80 s / 0.01–0.02 s for one bulk call; ~4000 forks/hour across five hosts, found only by
measurement", desired "a rule refuses a per-entity subprocess loop in a source command (`while read`
with a command substitution, or a pipe into `xargs` feeding one process per line) and names the bulk
form", acceptance "reports on a fixture with the old while-read command, silent on the bulk form, no
host needed". `stenio opportunity add` could not file it: the ledger is unreachable from this profile —
`/home/edu/.config/stenio/hub-remote.toml` holds `token = <redacted>` (a redaction placeholder in place
of the token, TOML parse error at line 2), so `stenio hub status` and `opportunity add` both refuse.

## Do not scan the whole journal on this host

On 2026-11-28 from about 09:13 to 09:21 UTC, unbounded `journalctl | rg` scans run by an agent starved this
VM (load about 19, I/O pressure about 97 %, one AdGuard query from `psicopompo` timed out). It recovered by
09:24 after the processes were killed. Always bound a query with `--since` of minutes or `-n`, add a unit
filter, and run one at a time.

## RAM relief 2026-12-04: `changedetection` and `glances` removed (−178 MiB of peak)

> **Reversed the same day by the fleet policy (owner, 2026-12-04, later that evening): "every installed
> service must be running; only zomboid and minecraft are knowingly stopped."** Outcome:
> **`glances` is back on this host** (`docker compose up -d` in `/home/ubuntu/glances`, 200 on
> `100.115.253.109:61208`, peak 61.4 MB) because a host telemetry agent only works on its own host, and
> **`changedetection` did not come back here** — it was **migrated to kavure** (`100.124.146.77:8082`,
> `/srv/data/ops/changedetection`, its 125.3 MB peak against 5.5 GB available there) so this 952 MB box
> keeps the headroom the section below fought for. The text below stays as the measurement record; the
> rollback line for `changedetection` is now **superseded** — restoring it *here* would run a second
> instance against the same ntfy topic.

The 2026-12-04 measurement put the host at 390 MB in normal regime but **1001 MB in the simultaneous worst
case against 952 MB of RAM**, with page-cache starvation (PSI io full 40 %, memory full 32 %, cpu full 0) and the
~170 MB/s NFS `rsync` writing on top. Two containers with measured peaks left; `watchtower` stayed (see below).

| Container | Measured peak (`memory.peak`) | Action | Rollback |
|---|---|---|---|
| `changedetection` | 125.3 MB (119.5 MiB) | `docker compose down` in `/home/ubuntu/homelab/changedetection`; **data kept** | `cd /home/ubuntu/homelab/changedetection && sudo docker compose up -d` |
| `glances` | 61.4 MB (58.6 MiB) | `docker compose -f docker-compose.yml down` in `/home/ubuntu/glances` | `cd /home/ubuntu/glances && sudo docker compose -f docker-compose.yml up -d` |
| `watchtower` | 25.1 MB (23.9 MiB) | **kept** — it is the only updater of this host's containers | n/a |

**Why `watchtower` stayed.** The kavure watchtower cannot reach this host: `/srv/data/ops/docker-compose.yml`
mounts only kavure's local `/var/run/docker.sock` and sets no `DOCKER_HOST`, so it updates kavure containers only.
The ybytu instance scans every local container (last sessions: `Scanned=10`, `Scanned=9`) and did update
`adguardhome` on 2026-12-03 00:20 UTC (`docker logs watchtower`: `Found new adguard/adguardhome:latest`, then
`Stopping /adguardhome`). Removing it would have left `adguardhome`, `ntfy` and `uptime-kuma` unmanaged, so the
23.9 MiB peak is the price of keeping the high-risk containers patched.

**Data left in place (not deleted).** `/home/ubuntu/homelab/changedetection/data`, 62 MB, watcher definitions and
`changedetection-0-55-*.json` included; `docker compose down` removed the container and its network only. The
`glances` container had no volume. Compose backups: `compose.yml.bak-20261204-ram` (changedetection),
`docker-compose.yml.bak-20261204-ram` plus `compose.yml.bak-20261204-ram` (glances) — hashes equal to the
originals before the change.

**Measured before/after** (ybytu, UTC; the second window overlapped a separate `dockerproxy-guard` deployment at
23:34:15 and the NFS `rsync`, so PSI io is not a clean control):

| Metric | Before 23:25:13 | After, four samples 23:34–23:57 |
|---|---|---|
| `free -m` used / available | 633 / 319 MB | 537–605 / 347–414 MB |
| swap used | 721 MB | 453–554 MB |
| PSI memory `full avg10` | 47.24 | 19.10 (23:34, quiet) → 44.40 (23:56, rsync storm) |
| PSI io `some avg10` | 94.49 | 66.08 (23:34) → 99.06 (23:56, rsync still writing) |
| load1 | 13.70 | 4.24 (23:34) → 17.41 (23:56) |
| worst-case peak budget | 1001 MB | ≈ 814 MB (827 MB with `dockerproxy-guard`) |

The `rsync` window dominates PSI: memory and io pressure fall on the same host with or without the two
containers, so the stable gain is the peak budget (−178 MiB) and the ~+60 MB of `available` measured at equal
workload; `docker stats` itself began timing out during the 23:56 storm, which is the symptom this relief targets.

**Monitors adjusted / still open.** Homepage on kavure no longer lists the two tiles: `Glances` and
`Changedetection` were removed from the `Ybytu (Cloud Borda)` group in
`/srv/data/homepage/config/services.yaml` (backup `services.yaml.bak-20261204-ram`); the running container kept the
old copy from memory because the watcher missed the rename, so it was restarted and the rendered page now shows
no `ybytu:61208` or `ybytu:8082` links. **Uptime Kuma still has
monitors #137 `Glances (Ybytu)` and #139 `Changedetection (Ybytu)` active** (300 s interval, notification
`ntfy (silent)`); Kuma 1.23.17 exposes no API key and restarting it is forbidden, so they must be paused in the
Kuma UI — until then they report DOWN and emit notifications.

## Dead unit copies removed 2026-12-04 (registry truth audit)

`systemd-analyze verify` was reading 33 lines on this host, most of them `Command /usr/local/bin/<x> is not executable`: the VPS received a copy of the psicopompo unit set without the payloads. Sixteen files went to `/root/units-ybytu-backup-20261204/` (`MANIFEST.sha256`, 16 entries verified with `sha256sum -c`) before removal: `hl-miracena-backup`, `hl-valheim-backup`, `hl-scryfall-mirror`, `hl-nfs-container-recover`, `hl-zomboid-backup` and `hl-zomboid-restart` (service+timer each), and the bare services `hl-unbound-status`, `hl-zomboid-health`, `hl-minecraft-status`, `kuaray-canary`. Each job runs on its own host — `hl-miracena-backup` on **kuaray** (05:35, last run 2026-12-04 05:35), `hl-valheim-backup` on **kavure** (05:30, last 05:30:09), `hl-scryfall-mirror` on **kavure** (03:00, last 03:00:03), `hl-nfs-container-recover` on **kavure** (2 min, last 2026-12-04 20:33), the three status endpoints on **kavure** (boot oneshots, last 2026-11-15 20:01), `kuaray-canary` on **kuaray** (last 2026-11-27 02:24) — and none of them ever executed here (`journalctl -u` empty for the unit's whole life).

**Kept on purpose:** `hl-uptime-kuma-backup` — its binary *does* exist here and it ran on 2026-11-28 04:45 (535 683 072-byte snapshot). The timer is disabled, superseded by `hl-kuma-backup` on psicopompo (VACUUM INTO over the tailnet, last run 2026-12-04 17:45); it is left in place because removing a unit whose payload is present is a different decision.

**Still open (HB queue, filed as a finding):** 24 units per VPS whose `ExecStart` binary is absent — `hl-access-audit`, `hl-adguard-probe`, `hl-agentic-ai-backup`, `hl-arandu-sync`, `hl-arm-hunt`, `hl-arm-hunt-watchdog`, `hl-autopilot` (+ engage/learn/metrics), `hl-backlog-report`, `hl-ceduardorodrig-docs-sync`, `hl-configs-git-push`, `hl-container-check`, `hl-dns-watchdog`, `hl-infer`, `hl-mnemocine-docs-sync`, `hl-rclone-gdrive-backup`, `hl-restic-configs-backup`, `hl-restic-configs-check`, `hl-scryfall-prefetch`, `hl-smart-metrics`, `hl-sops-store-guard`, `hl-valheim-restart`, `hl-zomboid-restart`. They are inert (`disabled`, no timer, zero executions) but they keep `verify` red and hide a real regression. Prove the current state with `systemd-analyze verify /etc/systemd/system/hl-*.service /etc/systemd/system/hl-*.timer | grep -c 'not executable'` → 24 on both VPS (26 `verify` lines on ybytu, 24 on ybyra; the difference is the two pre-existing `syncthing@.service` warnings). ybyra's identical set went to `/root/units-ybyra-backup-20261204/` (18 entries).

**Also measured the same day:** `hl-container-metrics.service` is intermittently killed by its own 30 s timeout (`Result=timeout`, 19–39 timeouts per 6 h against 138–161 successes; `docker ps -a` measured 23.9 s at load 19–21). First timeout 2026-12-03 23:53, so it predates this cleanup and is a memory/IO-pressure symptom, not a unit defect.

## Backup & Storage Mounts

- **NFS Mounts:** Configuration backups export to NAS mirror on psicopompo using soft mounts (`soft,timeo=30,retrans=2` with `nofail`).
- **Local Config Mirroring:** `config-backup` runs daily at 05:00, pushing compose stacks and AdGuard configurations to NAS and Git.

## See Also

- [`services/adguard-home.md`](../services/adguard-home.md) — AdGuard Home configuration and filter rules
- [`services/homepage.md`](../services/homepage.md) — Homelab application portal configuration
- [`guides/oracle-oci-cli.md`](../guides/oracle-oci-cli.md) — OCI CLI remote instance management
- [`guides/cloud-pair-policy.md`](../guides/cloud-pair-policy.md) — shared policy with ybyra

## Security Baseline (2026-10-13)

- **SSH (OpenSSH)**: **key-only** — `PasswordAuthentication no` + `KbdInteractiveAuthentication no` (drop-in `/etc/ssh/sshd_config.d/00-homelab.conf`). Port `:22` is reachable from the **public internet**, but only by **key** (the ~34,000 brute-force attempts in 30 days all failed: `passwordauth no`, `kbdinteractive no`, `permitemptypasswords no`).
- **fail2ban** (1.0.2, active): `sshd` jail (`mode = aggressive`, `bantime 1h`, `findtime 10m`, `maxretry 5`). **`ignoreip` includes the tailnet (`100.64.0.0/10`)** — normal access goes through it and it must **never** be banned.
- **Normal access**: **Tailscale SSH** over the tailnet (does not use OpenSSH). Detail: [`../network/tailscale.md`](../network/tailscale.md).
- **Compromise review (13/10)**: **no signs** — all successful logins use the **same owner key** (from the Brazilian ISP), with no unusual users/keys/units/cron/outbound connections.

### Firewall & Docker NAT Persistence (`netfilter-persistent`)

Unlike the UFW-managed nodes (`kavure`, `kuaray`), `ybytu` uses native `iptables` managed by `netfilter-persistent` (`/etc/iptables/rules.v4`).

**Mandatory protocol when changing firewall rules on `ybytu`:**
1. **Host-mode services:** Containers with `network_mode: host` (`homepage:3001`, `uptime-kuma:3002`, `glances:61208`) **must not have DNAT rules** in the `nat/DOCKER` chain. If they exist, they hijack Tailnet traffic to dead bridge IPs (`No route to host`).
2. **Mandatory audit before saving:** Never run `sudo netfilter-persistent save` blindly. Run first:
   ```bash
   sudo iptables -t nat -S DOCKER
   ```
   Validate that every destination IP matches an active container (`docker inspect`). Remove any residue with `sudo iptables -t nat -D DOCKER <regra>`.
3. **Safe persistence:**
   ```bash
   sudo cp /etc/iptables/rules.v4 /etc/iptables/rules.v4.bak-$(date +%Y%m%d)
   sudo netfilter-persistent save
   ```
See details and recovery history in [`../guides/homelab-traps-2026-10.md`](../guides/homelab-traps-2026-10.md#11-a-zombie-dnat-rule-steals-a-host-port-that-a-host-networked-container-is-listening-on).

