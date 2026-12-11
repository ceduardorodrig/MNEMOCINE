---
tags: [homelab, log, working]
date: 2026-12-05
---

# Fleet verification — 2026-12-05

> [!summary] Para o Carlos Eduardo
> All five hosts answered: **93 of 97 containers are up**, and the four that are not are the two conscious exceptions plus three one-shot deploy containers, so the container layer is clean.
> **Eight real defects** remain, none of them "a service is stopped": a dying disk on kuaray (`/mnt/storage` unmounted since 2026-11-15), a restart loop on kuaray `glances`, two failed backups today (ybytu `config-backup`, psicopompo `configs-git-push`), the blocked documentation publish, and a ybytu that enters sustained I/O stall while still reporting healthy.
> The catalogue was **already reconciled by the engine** (0 REALITY-UNDECLARED, 0 DECLARATION-STALE); what did not match reality were three kuaray rows, now corrected.
> Nothing was started, stopped, installed or removed: every fix below is a command for you to run.

1. [[#1. Method|Method]]
2. [[#2. Verdict per host|Verdict per host]]
3. [[#3. Defects|Defects]]
4. [[#4. Non-defects|Non-defects]]
5. [[#5. Headroom|Headroom]]
6. [[#6. Catalogue reconciliation|Catalogue reconciliation]]
7. [[#7. What could not be observed|What could not be observed]]

## 1. Method

Read-only sweep on 2026-12-05 between 21:00 and 21:40 -03: `psicopompo` locally with `sudo -n`, the other four over `ssh root@<host>`, all five collectors in parallel.

Per host: `systemctl list-unit-files --state=enabled` crossed with `systemctl list-units --state=running,failed`; `docker ps -a` crossed with `docker ps`; `docker inspect` for the restart policy and health of every container; `free -m`, `df -h`, `zramctl`, `/proc/loadavg`, and the kernel journal for OOM kills and medium errors.

`systemctl --user` on psicopompo was read with `XDG_RUNTIME_DIR=/run/user/1000` because the root session has no user bus; the other hosts run no user units for these services.

## 2. Verdict per host

| host | enabled unit-files | running services | containers up / total | failed units | memory available | free on `/` |
|---|---|---|---|---|---|---|
| psicopompo | 76 | 44 | 10 / 11 | 5 (2 real, 3 transient) | 27.7 GB | 270 GB (42% used) |
| kavure | 129 | 33 | 32 / 32 | 0 | 5.3 GB | 71 GB (66% used) |
| kuaray | 96 | 39 | 31 / 34 | 2 | 2.9 GB | 151 GB (28% used) |
| ybytu | 90 | 29 | 10 / 10 | 1 | 326–338 MB (+4.5 GB swap free of 5.0) | 28 GB (42% used) |
| ybyra | 104 | 29 | 10 / 10 | 0 | 338 MB (+4.3 GB swap free of 4.8) | 36 GB (25% used) |

Every container that is up has a `restart: always`/`unless-stopped` policy except the Swarm tasks and the dockerproxy pairs, which are managed by Swarm or by `docker run` on purpose.

The services fixed earlier today are all confirmed up: `comfyui` (psicopompo, healthy, `100.82.51.112:8188`), `changedetection` (kavure, healthy, `100.124.146.77:8082`, HTTP 200), `glances` on all five hosts (running, but see defect D2 on kuaray), `autoheal` on all five, `samba-ad-dc` absent and `disabled` on kuaray, and all **50 Uptime Kuma monitors active with zero paused and zero with a down last heartbeat** when the database was read at 21:30 UTC, four minutes before ybytu entered the I/O stall described as D8.

## 3. Defects

| host | service | state | class | fix command | risk |
|---|---|---|---|---|---|
| kuaray | `/mnt/storage` (`sdb1`) | unmounted since 2026-11-15; `mnt-storage.mount` failed on dependency; `systemd-fsck@…c3a9e8fe…` failed exit 4 | defect — hardware: `sdb` returns `Medium Error … { UNC }`, `fsck` says `UNEXPECTED INCONSISTENCY; RUN fsck MANUALLY` | `sudo fsck -f -y /dev/sdb1` then `sudo systemctl reset-failed mnt-storage.mount systemd-fsck@dev-disk-by\\x2duuid-c3a9e8fe\\x2d5842\\x2d4398\\x2dbfc0\\x2de499f0102685.service && sudo mount /mnt/storage` | **high** — a disk with UNC medium errors can lose data on write; take a copy of what matters first, plan the replacement, do not run `fsck -y` blind |
| kuaray | `glances` | running but healthcheck never passes: `autoheal` recreates it every ~2m43s (21:08, 21:11, 21:13, 21:16, 21:19, 21:22, 21:24, 21:27 UTC) | defect — `glances:latest` moved to 5.x; the probe `GET /api/4/status` now answers 404 (`{"detail":"Not Found"}`), while `/api/5/all/limits` answers 200 | edit `/home/kuaray/homelab/glances/compose.yml`: `wget -q -O /dev/null http://127.0.0.1:61208/api/5/all/limits` (or pin `image: nicolargo/glances:4`), then `docker compose up -d glances` | low — healthcheck only; the service itself answers 200 on `:61208` |
| ybytu | `hl-config-backup.service` | failed today 2026-12-05 08:15 UTC: `rsync interrupted: resolver 100.124.146.77 stopped answering` | defect — today's config mirror from ybytu did not complete | `sudo systemctl start hl-config-backup.service` | low — writes only the mirror on the NAS; kavure `unbound` shows `NRestarts=0` since 2026-12-04 19:33, so the resolver was up and the probe hit the tailnet path, not the daemon |
| psicopompo | `hl-configs-git-push.service` | failed today 06:01 -03: `SEC-PLAINTEXT-SECRET` in `kavure/data/ops/changedetection/data/changedetection-0-5*.json` (8 hits), push blocked | defect — the changedetection datastore that moved to kavure entered the config mirror and the secrets guard refuses it | in the mirror repo: add `kavure/data/ops/changedetection/data/` to `.gitignore` and `git rm -r --cached kavure/data/ops/changedetection/data/`, then `sudo systemctl start hl-configs-git-push.service` | medium — nothing was pushed while the guard blocked, so no secret reached GitHub; the datastore configs should move to the sops store instead of the mirror |
| psicopompo | `hl-mnemocine-docs-sync.service` | failed today 04:45 -03: `StenioSentinel (scope homelab) barrou a publicação`, 189 errors in that run; re-measured **440 violations / 244 errors at 21:15 UTC and 228 / 35 at 21:55 UTC**, because a concurrent ACL workstream moved the two Python files into `acl-v3/archive/` while this sweep ran | defect — documentation publication blocked by pre-existing scope errors; the 21:55 residue is 31 `LANG-ENGLISH-REQUIRED`, 3 `HOMELAB-FRONTMATTER` (`acl-spec-v3.md`, `acl-spec-v4.md`, `acl-v5/README.md`) and 1 `SEC-PLAINTEXT-SECRET` (`governance/triage/20261204/triage-hb-mb-sb.md:145`) | no single command: `cd /mnt/NVME_PCI/agentic-ai && stenio --scope homelab` and work the classes in that order | medium — the sync stays blocked until the scope is clean; none of the residue is caused by today's changes or by this note (`--path` on both files below returns 0 errors) |
| psicopompo | `hl-sftp-mount.timer` | `active (running)` but `Trigger: n/a`, last run 2026-12-03 20:44 — the "recover every 5 min" never happens | defect — `OnUnitActiveSec=5m` against a service with `RemainAfterExit=yes`: the unit never becomes inactive, so the timer has nothing to schedule from | edit `/home/edu/.config/systemd/user/hl-sftp-mount.service`, remove `RemainAfterExit=yes`, then `systemctl --user daemon-reload && systemctl --user restart hl-sftp-mount.timer` | low — the mount script is idempotent; without `RemainAfterExit` it re-runs every 5 min and the unit reports `inactive (dead)` between runs |
| psicopompo, kuaray | `run-p3738840-i3741093`, `run-p3739245-i3726798`, `run-p3813854-i3814687` (psicopompo), `run-u24167` (kuaray) | failed transient units left by `systemd-run` probes from today's agent work (`run-u24167`: `status=217/USER`, `Failed to determine user credentials`) | defect — test artifacts, not services | `sudo systemctl reset-failed run-p3738840-i3741093 run-p3739245-i3726798 run-p3813854-i3814687` (psicopompo) and `sudo systemctl reset-failed run-u24167` (kuaray) | none — they disappear on reboot anyway |
| ybytu | whole host (no single unit) | load **16.6–19.5 on 2 vCPU**, PSI `io full avg300=57.9%`, `iowait` 62 M ticks against 192 M idle since boot; node-exporter scrape down 21:34–21:37 UTC, SSH and TCP 22/3002/8083 timing out in bursts, ICMP at 33% loss — while every container stayed `running` | defect — the 952 MB node is I/O-starved, not service-broken; `dockerproxy` and `apt-daily` are the visible candidates, the writer was not identified because `ps` and `journalctl` time out on the box | `ssh ybytu 'sudo iotop -o -b -n1'` and `sudo pidstat -d 1 5` to name the writer, then stagger `apt-daily`/`watchtower` timers and cap their I/O (`IOWeight`/`IOSchedulingClass=idle`); `docker image prune -af` frees the biggest read load | low for the commands, medium to leave it: the same pressure already caused an OOM kill on 2026-12-04 and aborted the backup on 2026-12-05 |

> [!warning] The kuaray disk is the only defect that can lose data
> `sdb` has been returning `Sense Key : Medium Error [current]` and `{ UNC }` since 2026-11-15, and `/etc/fstab` mounts it with `nofail,errors=continue`, so the host booted and nothing alarmed: every service looks healthy while the disk underneath is unreadable.
> Whoever reads this next should check what lived on `/mnt/storage` before touching `fsck`, because a forced repair writes to a disk that is already failing.

## 4. Non-defects

These are the stopped or inactive things that are **not** defects, with the reason each one is exempt.

| host | unit or container | state | why it is fine |
|---|---|---|---|
| psicopompo | `WinBoat` | `exited` (143), `restart: no` | on-demand Windows desktop, declared in the catalogue as on-demand; started by hand |
| kuaray | `miracena-frappe-configurator-1`, `miracena-frappe-create-site-1`, `miracena-frappe-migrate-1` | `exited (0)`, `restart: no` | one-shot deploy containers; the catalogue note at the end of the kuaray table documents them |
| kuaray | `cups`, `cups-browsed`, `avahi-daemon` | `active` / `enabled` | declared native rows; `avahi` binds `5353/udp` |
| kuaray | `smbd`, `nmbd`, `samba-ad-dc` | `disabled`, package present | retired 2026-10-15 and disabled 2026-12-04; no listener on `139`/`445` |
| kavure | `pz-server` (zomboid) | absent from `docker ps -a` | owner exception; `zomboid-stop` removes the container, `zomboid-panel` and `hl-zomboid-health` stay up |
| kavure | Minecraft (inside `crafty-controller`) | server `dominium` stopped, container healthy | owner exception — nobody is playing; the manager is up |
| kavure | `sae-edge_{proxy,tunnel,umami}-standby` | `0/0` replicas | dormant failover by design, declared |
| all | `cloud-init*`, `grub-common`, `grub-initrd-fallback`, `e2scrub_reap`, `snapd.*`, `pollinate`, `ua-*`, `systemd-pstore`, `secureboot-db`, `open-vm-tools`, `dmesg`, `getty@`, `networkd-dispatcher`, `apport-*`, `mdcheck_*`, `mdmonitor-oneshot`, `anacron`, `casper`, `mintsystem`, `gpu-manager`, `ssl-cert`, `vgauth`, `blueman-mechanism`, `nvmf-autoconnect` | `enabled` but inactive | Debian/Ubuntu multi-user and cloud-image oneshots: they ran and exited 0, or are inapplicable (VMware guest tools on OCI, `getty@` template with no instance, dbus or socket-activated) |

The OS-level daemons that run but are deliberately outside the catalogue's scope (`smartd`, `systemd-oomd`, `clamav-freshclam`, `scx_loader`, `ananicy-cpp`, `bpftune`, `dmemcg-booster-system`, `limine-snapper-sync`, `greetd`, `fail2ban`, `rsyslog`, `sysstat`, `udisks2`, `bluetooth`, `zramswap`) are host tuning and platform plumbing, not fleet services; `stenio --reconcile` agrees with that reading and reports 0 REALITY-UNDECLARED.

## 5. Headroom

| host | RAM total | available | swap in use | OOM kills (7 days) | verdict |
|---|---|---|---|---|---|
| ybytu | 952 MB | 326–338 MB | 550 MB of 5.0 GB | 1 — `dbus-daemon` killed 2026-12-04 16:04 during `apt-daily-upgrade` | critical: memory is tight *and* the disk stalls (PSI io full 58%), so the box drops SSH and scrapes while every container reports `running` |
| ybyra | 952 MB | 334–338 MB | 552 MB of 4.8 GB | 0 | tight but stable |
| kuaray | 5.8 GB | 2.9 GB | — | 0 | fine |
| kavure | 11.8 GB | 5.3 GB | — | 0 | fine, 66% disk is the number to watch |
| psicopompo | 48 GB | 27.7 GB | — | 0 | fine |

Both edge nodes lean on zram (`952 MB` on ybytu, `768 MB` on ybyra) and are already swapping ~550 MB, so "healthy" there means "healthy with 281 MB of slack".

## 6. Catalogue reconciliation

`stenio --reconcile` (5.9.0) reported **0 REALITY-UNDECLARED and 0 DECLARATION-STALE before this sweep and 0/0 after** the corrections below; its only findings are 2 pre-existing `POLICY-UNDERIVABLE` on the Tailscale policy (`ip: *`), which are not catalogue drift.

Three kuaray rows did not match reality and were corrected in [`services-catalog.md`](../services-catalog.md): `miracena-wordpress` claimed "retired 2026-10-31" while the container is up and serving `:8085`; `glances` said nothing about its healthcheck loop; and the section carried no note that `/mnt/storage` is unmounted.

Every other port and host in the catalogue was checked against `docker ps` and `ss` and matches, including `changedetection` (`100.124.146.77:8082` → container `5000`, HTTP 200) and the Homepage tile added today at 18:12, which points at that same URL.

## 7. What could not be observed

`kururu` (`100.127.188.45`) was not swept — it is the sixth host in the catalogue and outside this five-host pass; `stenio --reconcile` reports it as "declarations but no readable observation", so its rows are **unknown, not absent**.

`ybytu` was fully read at 21:20 UTC and then became intermittently unreadable: `docker ps`, `ps` and `journalctl` hang or time out, so its container list after 21:35 UTC is **unknown**, not verified — the 10/10 in the table is the 21:20 reading and the containers were still `running` on the last successful `docker ps`.

`stenio --reconcile` must be run as `edu`, never under `sudo`: under root it loses the user systemd bus and reports the six psicopompo user units (`syncthing`, `hl-sftp-mount`, `hl-rclone-mount`, `punktfunk-*`) as `DECLARATION-STALE` when they are running — the 6 findings I saw under `sudo` vanished in the `edu` run.

The tree changed under the sweep: `mnemocine/network/acl-v4/` and `acl-v5/` were being written by another agent during this window (files with mtime inside 21:15–21:55 UTC), which is why `stenio --scope homelab` moved from 440 to 228 violations without anyone fixing anything — the numbers in this note are readings with their timestamp, not a stable baseline.

The internal state of the Minecraft server inside `crafty-controller` was read from the container's file listing only; the game process itself was not queried.

The SMART attributes of kuaray `sdb` were not read (`smartctl` was not run), so the disk's health is evidenced by kernel medium errors, not by a SMART verdict.

## How to verify this worked

The sweep's claim is "what is running now, against what should be". One command, from psicopompo:

```fish
echo "== psicopompo"
sudo -n sh -c 'docker ps -q | wc -l; docker ps -aq | wc -l'
for h in kavure kuaray ybytu ybyra
    echo "== $h"
    ssh root@$h 'docker ps -q | wc -l; docker ps -aq | wc -l'
end
```

Expected (2026-12-06 18:58 -03): `10/11`, `32/32`, `27/34`, `10/10`, `10/10` — **89 up of 97**. That is four fewer than this note's 93 because the four kuaray media containers (`lidarr`, `slskd`, `transmission`, `soularr`) were stopped on purpose by [`kuaray-storage-20261206.md`](kuaray-storage-20261206.md) §7.1 step 4, not because they crashed: a stopped container is only a defect when the catalogue does not explain it.

A number here is a reading with a timestamp, not a baseline — the same sweep at 21:20 on 05-12 read 93/97 and `stenio --reconcile` has been 0/0 throughout.

## Sources

- `systemctl list-unit-files --state=enabled` + `systemctl list-units --state=running,failed` — all five hosts, 2026-12-05
- `docker ps -a --format '{{.Names}}\t{{.Status}}\t{{.Image}}'` and `docker inspect … '{{.HostConfig.RestartPolicy.Name}}'` — all five hosts
- `journalctl -u hl-configs-git-push.service`, `-u hl-mnemocine-docs-sync.service` (psicopompo), `-u hl-config-backup.service` (ybytu), `systemd-fsck@…` and `journalctl -k` (kuaray)
- `docker logs autoheal-autoheal-1` (kuaray) and `curl -o /dev/null -w '%{http_code}' http://100.94.209.99:61208/api/4/status` → `404`, `/api/5/all/limits` → `200`
- `sqlite3 -readonly kuma.db "select count(*) from monitor; …"` on ybytu → 50 monitors, 0 paused, 0 down
- `/home/edu/.cargo/bin/stenio --reconcile`, `--scope homelab`, `--path mnemocine/services-catalog.md`, version 5.9.0 at the sweep (`stenio --version` → `stenio 5.10.1` on 2026-12-06)
- `/srv/data/homepage/config/services.yaml` diff against `services.yaml.bak-20261205-tile` (kavure)
- Catalogue: [`mnemocine/services-catalog.md`](../services-catalog.md) · ports: [`mnemocine/network/ports.md`](../network/ports.md)
