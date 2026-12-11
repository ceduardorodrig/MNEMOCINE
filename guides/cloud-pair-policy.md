---
tags: [homelab, server, ybytu, ybyra, monitoring]
pending: [HB-144, HB-145]
---

# Cloud pair policy (ybytu and ybyra)

## Permanent rule

Owner, 2026-11-29 (translated): ybytu and ybyra must be treated with exactly the same policy, and automatic upgrades
are not to be disabled.

- Every setting, limit, alert, timer or hardening goes to **both** hosts in the same change, or the difference is
  recorded here with the role that justifies it.
- Automatic upgrades (apt/unattended-upgrades and its timers, Tailscale auto-update, Watchtower) **stay enabled**.
  Bound or reschedule them; do not switch them off.

## Parity table (read live 2026-11-29 16:23-17:14 UTC)

| Setting | ybytu | ybyra | Status |
|---|---|---|---|
| apt periodic and unattended-upgrades configuration, holds | same files | same files | equal (ybyra has one extra snapd hook) |
| `apt-daily` / `apt-daily-upgrade` timers | enabled, 14:00 +1 h / 16:00 +30 min UTC | same | equal since 2026-11-29 |
| `apt-daily-upgrade.service` limits (192M high, 256M max, CPU 50 %, Nice 19, IOWeight 50) | yes | yes | equal since 2026-11-29 |
| `apt-daily.service` limits (same as the upgrade unit, plus a 45 min start timeout) | yes; repo drop-in `20-limits.conf` deployed 2026-12-02 | yes; same drop-in deployed 2026-12-02 | equal (HB-144); seven-day `Result=success` observation window open |
| `hl-config-backup.service` limits, `BWLIMIT=600`, resolver guard | yes | yes | equal since 2026-11-29 |
| Docker unit drop-in (order after remote mounts, stop timeout 30 s) | yes | yes | equal since 2026-11-29 (ordering counts from the next boot) |
| Docker log rotation (`json-file`, 10 MB, 3 files) | written, read at the next daemon start | yes | converging |
| Memory limits: glances 64M, node-exporter 48M, dockerproxy 32M, promtail 96M | yes | yes (no OOM kill after recreation) | equal since 2026-11-29 |
| Collector budgets, `*` rows in `mnemocine/network/collector-budgets.txt` (GB-202) | hl-container-metrics 25 %/64 MiB, node-exporter 10 %/48 MiB, promtail 10 %/96 MiB, hl-netwatch-metrics 25 %/64 MiB (2026-12-06) | one row each, no `ybyra` override; every host caps the netwatch unit (`CPUQuota=`/`MemoryMax=`) | equal since 2026-12-04, netwatch since 2026-12-06; read by `stenio hostops collector-budget --host H` |
| autoheal running (same environment) | yes (was exited since 11-27, started 11-29) | yes | equal |
| Watchtower | every 24 h from container start, no cleanup | compose project, daily 03:00 America/Sao_Paulo, cleanup, 30 s timeout | role, accepted 2026-12-04 (HB-145): cleanup protects the re-provisioned 48 GB volume; both update every 24 h. Owner step 4 withdrawn |
| Health and container metrics timers | active (restarted 2026-12-02 22:04 UTC), 90 s run bound | active, 90 s run bound | equal since 2026-12-02 (HB-146) |
| netwatch, DNAT audit, etckeeper push, weekly hygiene, config-backup timers | yes | yes | equal |
| Alerts `SmallHostLoadHigh` (both) and `CloudPairContainerExited` | in the repository change | in the repository change | merged and deployed 2026-12-02 (commit 31d70e1) |
| User lingering for the admin user | yes | yes | equal since 2026-11-29 |
| VM sysctl file (swappiness 60, page-cluster 0, watermark 100, min free 32 MB) | same | same | equal |
| zram | zram-config, 952 MB, lzo-rle, priority 5 | zram-generator, `min(ram, 768)`, lz4, priority 100 | role, accepted 2026-12-04 (HB-145): lz4 spends less CPU on the edge, lzo-rle buys ratio where the host swaps harder; both keep zram above the swap file. Owner step 3 withdrawn |
| Disk swap file | 4 GB, `pri=10,nofail` in fstab (live priority 1 until reboot) | 4 GB, `pri=10,nofail` | equal in fstab since 2026-11-29 17:13 UTC |
| SSH daemon policy, fail2ban jail, journald defaults | same | same | equal |
| Tailscale (SSH on, auto-update on) | plus exit node | no exit node | role |
| Stenio binary on the host | none | none | equal |
| Command-line tools (bat, duf, eza, fd, delta, hexyl, hyperfine, rg, sd, zoxide, dust, procs, ouch) | installed | installed 2026-12-04 (HB-145) | equal since 2026-12-04; `tokei`, `btm` and `vnstat` only here (role); `xh` absent on both |
| snapd and the cloud vendor agent (snap) | not installed | installed, about 9 MB resident | open: owner decision |

## Differences justified by role

- **ybytu:** DNS resolver (AdGuard, with its memory limit and OOM priority), notification and uptime services, change
  detection, tailnet exit node (forwarding sysctls, UDP GRO unit), Wake-on-LAN relay.
- **ybyra:** Swarm worker and public edge (nginx, tunnel, analytics; limits come from the stack), web root in its
  backup sources.
- Host firewall rules follow the services of each host; changes to them are proposed to the owner, never applied by a
  parity pass.

## Upgrades without starving a 1 GB host

Automatic upgrades stay on.

1. Done 2026-11-29: 4 GB disk swap file on both, same fstab entry (`pri=10,nofail`), below zram (priority 100 once
   `ybytu` uses the same zram tool; until its next reboot the live priorities there are zram 5, file 1).
2. Done 2026-11-29, deployed from the repository 2026-12-02 (commit 31d70e1): one `apt-daily.service` drop-in on both
   (`20-limits.conf`: `MemoryHigh=192M`, `MemoryMax=256M`, `CPUQuota=50%`, `Nice=19`, `IOWeight=50`,
   `TimeoutStartSec=45min`). The upgrade unit has the same resource values and no start timeout, so a package install
   is never killed by one. The seven-day `Result=success` observation is still open (HB-144).
3. Withdrawn 2026-12-04 (HB-145): the hosts keep their own zram — `ybytu` `zram-config` 952 MB `lzo-rle` priority 5,
   `ybyra` `zram-size = min(ram, 768)` `lz4` priority 100 — a role difference, not drift. Both keep zram above the
   disk swap ([zram-generator](https://github.com/systemd/zram-generator/blob/main/man/zram-generator.conf.md),
   [swapon(8)](https://man7.org/linux/man-pages/man8/swapon.8.html)). Measured use: 686 MB on `ybytu`, 432 MB on `ybyra`.
4. Withdrawn 2026-12-04 (HB-145): watchtower stays different by role — `ybytu` `--interval 86400` with defaults,
   `ybyra` the 03:00 compose project with cleanup.
5. Keep the apt windows away from the backup windows (done).
6. Move the notification and uptime services to a host that they do not watch (HB-117).
7. Open decision, snapd: `ybyra` runs it for the cloud vendor agent; `ybytu` has none. Removing it deletes data,
   disabling it stops snap refresh (an automatic upgrade), adding it costs memory on the resolver.

### Next reboot check (both hosts)

`swapon --show=NAME,SIZE,PRIO` (the zram device above the 4G swap file on both: `ybytu` 952M 5 / 4G 1, `ybyra` 768M 100
/ 4G 10), `cat /sys/block/zram0/comp_algorithm` (`[lzo-rle]` on `ybytu`, `[lz4]` on `ybyra`), `systemctl is-enabled
zram-config` on `ybytu` (disabled), and the apt and metrics timers active. No reboot was made.

## Applying and checking

- Source of truth: the operations repository, `provisioning/systemd/hosts/<host>/`, the timer sets in
  `install-homelab-tools.sh` and `provisioning/prometheus/alerts.yml`.
- `provisioning/tests/cloud-pair-parity-test.sh` fails on an undeclared difference between the two hosts in drop-ins,
  timer sets or alert expressions. It does not read the live hosts.
- `stenio verify-host` with `[[parity.unit_timeouts]]` (GB-315) reads the live effective `TimeoutStartUSec`/
  `TimeoutStopUSec` and names the `file:line` that set it: the main unit and every drop-in are merged in
  lexicographic order (last wins, `systemd.unit(5)`), and the manager default is named when no file sets it.
  `docker.service` with `min_stop_secs = 30` is the documented case; removing the timeout drop-in turns it red.
- Changing a timer window with `daemon-reload` and a timer restart can start the apt run at once (`Persistent=true`).
- Live checks must be light: one command at a time, with a timeout, no unbounded journal query, and not while
  `apt-daily-upgrade` is running. On `ybytu` also no journal query over days and no `docker info`.
- Owner steps that were not applied by an agent run one host at a time, with a load check before each step.

### Load seen while applying (2026-11-29)

ybyra's one-minute load went from about 0.5 to about 12 between 16:30 and 16:43 UTC: both apt runs started at once,
four containers were recreated and the log shipper read its files again. It read 6.9 at 16:45 with all containers
healthy. One `hl-container-metrics` run took 16 s and 5.5 s of CPU at 16:44 on ybyra; if the load stays high, lengthen
that timer on **both** hosts.

## Deployed 2026-12-02 (HB-144, HB-146)

Commit 31d70e1 of `MNEMOCINE-OPS` was deployed from the repository to both hosts. Files installed byte-for-byte from
`provisioning/systemd/hosts/<host>/`:

- `apt-daily.service.d/20-limits.conf` (new on both; supersedes the legacy `50-limits.conf`, which is byte-equivalent
  in values but sorts later and would silently override future edits — moved to `50-limits.conf.prev-hb144`, copy
  kept in `/root/hb144-hb146-20261202/`).
- `hl-container-metrics.service.d/20-timeout.conf` (`TimeoutStartSec=90s`, new on both).
- `apt-daily-upgrade.service.d/50-limits.conf` and both timer `20-window.conf` already matched the repository.

`systemctl daemon-reload` on both; `hl-container-metrics.timer` restarted with `enable --now` on `ybytu` and confirmed
active on `ybyra`.

Verification (2026-12-02 22:04 UTC):

```
$ systemctl show hl-container-metrics.service -p TimeoutStartUSec   # ybytu, ybyra
TimeoutStartUSec=1min 30s
$ systemctl is-active hl-container-metrics.timer                     # ybytu, ybyra
active
$ systemctl is-enabled apt-daily.timer apt-daily-upgrade.timer       # ybytu, ybyra
enabled
enabled
$ systemctl start hl-container-metrics.service                       # one real run per host
ybytu: Result=success ExecMainStatus=0, 22:04:32 -> 22:04:39 UTC (7 s)
ybyra: Result=success ExecMainStatus=0, 22:04:42 -> 22:05:07 UTC (25 s)
$ provisioning/tests/cloud-pair-parity-test.sh
cloud-pair-parity-test: PASS tests=11 failed=0
```

Not deleted: the stray `apt-daily.service.d/20-limits.conf.prev-py2` on `ybytu` (left by the PY2 pass) and
`apt-daily-upgrade.service.d/limits.conf.prev-py1` on `ybyra`; both are reported and kept as rollback residue.

## Rollback of the 2026-11-29 changes

Replaced files are kept in `/root/py1-prev-20261129/` on ybyra.

- ybyra drop-ins: move aside `apt-daily.timer.d/20-window.conf`, `apt-daily-upgrade.timer.d/20-window.conf`,
  `apt-daily-upgrade.service.d/50-limits.conf`, `hl-config-backup.service.d/20-limits.conf` and
  `docker.service.d/nfs-ordering.conf` under `/etc/systemd/system/`, rename `limits.conf.prev-py1` back to
  `limits.conf`, then `sudo systemctl daemon-reload` and restart the two apt timers.
- ybyra backup settings: `sudo cp -p /root/py1-prev-20261129/config-backup.conf /etc/config-backup.conf`.
- ybyra metrics: `sudo systemctl disable --now hl-health-metrics.timer hl-container-metrics.timer`.
- ybyra lingering: `sudo loginctl disable-linger ubuntu`.
- ybyra containers: in the project folder, `cp -p compose.yml.prev-py1 compose.yml && docker compose up -d`.
- ybytu: move `/etc/docker/daemon.json` aside; `docker stop autoheal`.

Second pass, 2026-11-29 17:12-17:14 UTC (previous files end in `.prev-py2`):

- both: move aside `apt-daily.service.d/50-limits.conf`; on `ybytu` also rename `20-limits.conf.prev-py2` back to
  `20-limits.conf`; then `sudo systemctl daemon-reload`.
- both: `sudo cp -p /etc/fstab.prev-py2 /etc/fstab && sudo systemctl daemon-reload`.

## See also

- [`../servers/ybytu.md`](../servers/ybytu.md) and [`../servers/ybyra.md`](../servers/ybyra.md)
