---
tags: [homelab, server, ybytu, dns, monitoring, changedetection, ntfy]
pending: [HB-117, HB-138, HB-146]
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
| **RAM** | 954 MB (ZRAM swap: **952.3 MB**, `zram0` / `lzo-rle` — measured 2026-11-06: swap is **1:1 of RAM**; the `477 MB` previously written here was stale) |
| **Disk Storage** | 50 GB virtual block volume |
| **Tailscale IP** | 100.115.253.109 |
| **Tailscale DNS** | ybytu.chimaera-heptatonic.ts.net |
| **Network Interface** | Virtual network (`ens3`: 10.0.0.136/24, MTU 9000) |

## Core Operational Responsibilities

- **Tailnet Exit Node:** Configured exit node providing egress routing for mobile and remote devices.
- **Network-Wide Ad-Blocking DNS:** AdGuard Home container answering DNS requests across the mesh.
- **Central Portal Dashboard:** Homepage dashboard rendering homelab services and live container states.
- **Uptime Monitoring:** Uptime Kuma executing external HTTP and port probes.
- **Change Detection:** Changedetection.io monitoring upstream software repositories and document releases.
- **Push Notification Gateway:** Self-hosted ntfy instance receiving systemd and backup failure webhooks.

## Docker Workloads (Standalone Containers)

All workloads execute as Docker containers managed via Docker Compose:

| Container | Image | Ports | Responsibility |
|---|---|---|---|
| adguardhome | `adguard/adguardhome:latest` | `100.115.253.109:53`, `127.0.0.1:53`, `0.0.0.0:3000` | DNS server & admin panel (`mem_limit: 128m`, `oom_score_adj: -500`) |
| glances | `nicolargo/glances:latest` | `100.115.253.109:61208` | Node telemetry metrics (`mem_limit: 64m`) |
| dockerproxy | `tecnativa/docker-socket-proxy:latest` | `100.115.253.109:2375` | Secure socket gateway for Homepage |
| node-exporter | `prom/node-exporter:v1.9.0` | `0.0.0.0:9100` (nft → tailnet) | Host performance metrics for Prometheus |
| promtail | `grafana/promtail:3.2.0` | — | Log shipping agent forwarding to Loki on kavure |
| uptime-kuma | `louislam/uptime-kuma:latest` | `0.0.0.0:3002` (`host` net) | Service availability monitor |
| changedetection | `dgtlmoon/changedetection.io:latest` | `0.0.0.0:8082` | Web page alteration alerts |
| ntfy | `binwiederhier/ntfy:latest` | `100.115.253.109:8083` (tailnet only) | Push notification service |
| watchtower | `containrrr/watchtower:latest` | — | Automated container image updater |
| autoheal | `willfarrell/autoheal:latest` | — | Restarts unhealthy containers automatically |

> **Correction (2026-10-13):** `node-exporter` and `promtail` were missing from this table.
> Verified live: both run on ybytu (the node ships host metrics to Prometheus and logs to Loki).
> The `glances`/`dockerproxy` binds were also corrected to their real Tailscale-IP binds
> (they do not listen on `0.0.0.0`/`127.0.0.1` as previously written).
>
> **2026-11-18 (`HB-095` + VM tuning):** `homepage` was migrated to `kavure:3003` (retired on `ybytu`, compose backup at `/home/ubuntu/homelab/homepage/docker-compose.yml.bak-20261119-migrated`). Applied `/etc/sysctl.d/99-homelab-vm.conf` (`vm.page-cluster=0`, `vm.swappiness=60`, `vm.watermark_scale_factor=100`, `vm.min_free_kbytes=32768`) and `mem_limit` across the compose-managed containers (`256m` changedetection, `192m` uptime-kuma, `128m` adguardhome/ntfy, `96m` promtail, `64m` glances, `48m` node-exporter, `32m` dockerproxy; `autoheal` and `watchtower` run via `docker run`).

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

**Load alert added 2026-11-28 (HB-117, decision 2).** Prometheus on `kavure` now has `SmallHostLoadHigh` (`node_load1 > 8` for 10 min, this host only); details and rollback in [`../services/monitoring.md`](../services/monitoring.md). It is delivered through `ntfy` on this host, so it does not replace the external dead-man's switch. Still not done: `vm.swappiness` below 60 (value 60 read 2026-11-28), moving `ntfy` off this host, the dead-man's switch.

**`changedetection` restarted 2026-11-27 (owner approved).** Probable cause of the 11-22 exit: an autoheal restart was aborted while the VM was under memory pressure (the stop took longer than the request timeout), and an API stop is not revived by `unless-stopped`; inference from the dockerd journal, autoheal's own log is gone. Started with `docker start changedetection`; `:8082` answered HTTP 200 (rollback `docker stop changedetection`). It can recur: longer health-check and autoheal timeouts and an alert for exited containers are not in place.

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
short SSH commands added no failed unit; the failed list was empty afterwards. **Acceptance pending:** no
failed session scope 24 hours later. Rollback: `sudo loginctl disable-linger ubuntu`. Interim check
2026-11-28 12:07 UTC: `Linger=yes`, no failed unit.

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

## Shared policy with ybyra (2026-11-29)

ybytu and ybyra follow one policy and automatic upgrades stay enabled: see
[`../guides/cloud-pair-policy.md`](../guides/cloud-pair-policy.md) (parity table, role differences, rollback).
Changed here 2026-11-29: `autoheal` had been `exited` since 11-27 21:51 UTC and was started (read `healthy`);
`/etc/docker/daemon.json` with ybyra's log rotation was written and validated, and counts from the next daemon
start. The 11-29 upgrade run (16:22:14 to 16:23:30 UTC) finished with `Result=success`; `apt-daily.service` hit its
30 min limit that day and the day before.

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

Reported, not deleted: stray `apt-daily.service.d/20-limits.conf.prev-py2` left by the PY2 pass in this directory.

## Do not scan the whole journal on this host

On 2026-11-28 from about 09:13 to 09:21 UTC, unbounded `journalctl | rg` scans run by an agent starved this
VM (load about 19, I/O pressure about 97 %, one AdGuard query from `psicopompo` timed out). It recovered by
09:24 after the processes were killed. Always bound a query with `--since` of minutes or `-n`, add a unit
filter, and run one at a time.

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

