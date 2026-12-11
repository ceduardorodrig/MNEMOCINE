---
tags: [homelab, network, storage, psicopompo]
---

# NFS — Psicopompo as Tailnet NAS Storage Provider

**psicopompo** serves shared media libraries (music, books) and backup staging volumes via **NFSv4** to services across the homelab tailnet. Applications run locally on their respective nodes (e.g. kuaray, kavure) and mount remote storage directly — eliminating redundant multi-node file duplication through Syncthing.

> **Canonical Off-Box Backup Standard via NFS:** Local host mounts to NAS target with structured failsafes (reachability tests, retry logic, strict timeout parameters, and ntfy notifications) — see [`backups/strategy.md`](../backups/strategy.md).

## Server Exports (psicopompo)

Configured via `nfs-utils` on psicopompo in `/etc/exports`:

```text
/mnt/BACKUP/media/music	100.94.209.99(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000) 100.124.146.77(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)
/mnt/BACKUP/media/books	100.94.209.99(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000) 100.124.146.77(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)
/mnt/BACKUP/sumaenima-server-kavure	100.124.146.77(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)
/mnt/BACKUP/zomboid-server-kavure	100.124.146.77(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)
/mnt/BACKUP/minecraft-server-kavure	100.124.146.77(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)
/mnt/BACKUP/valheim-server-kavure	100.124.146.77(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)
/mnt/BACKUP/miracena-server-kavure	100.94.209.99(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000) 192.168.3.200(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)
/mnt/BACKUP/configs-homelab	100.94.209.99(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000) 100.124.146.77(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000) 100.115.253.109(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000) 100.66.224.34(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)
/mnt/BACKUP/repos/git	100.94.209.99(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000) 100.124.146.77(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000) 100.115.253.109(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000) 100.66.224.34(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)
/mnt/SSD_SATA/scryfall-mirror	100.124.146.77(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)
/mnt/BACKUP/monitoring-server-kavure	100.124.146.77(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)
/mnt/BACKUP/n8n-server-kavure	100.124.146.77(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)
```

> **Verified 2026-12-04** against `sudo exportfs -s` on psicopompo: **12 exported paths, 21 client entries**, every path above present on disk under `/mnt/BACKUP` or `/mnt/SSD_SATA`. `n8n-server-kavure` was exported but missing from this block (its client mount was documented below) — added.

- **`async` (applied 2026-08-07):** Server acknowledges write operations immediately without waiting for disk synchronization — significantly accelerating remote backups and large imports. Converted from `sync` and reloaded via `exportfs -ra`. Minimal risk: datasets are duplicated in Syncthing (folder `backup`) alongside off-box snapshots.
- **`all_squash,anonuid=1000,anongid=1000`:** All remote client connections (including container root processes) write files under user `edu` (UID 1000, owner of the library). Client root cannot escalate privileges on the server.
- **Access restricted strictly to Tailnet IPs:** kuaray (`100.94.209.99`), kavure (`100.124.146.77`), ybytu (`100.115.253.109`), ybyra (`100.66.224.34`), and local wired LAN (`192.168.3.200`). To authorize a node, append its IP address and reload (`sudo exportfs -arv`).
- **Firewall Filtering (UFW):** Ports `2049/tcp` (NFSv4) and `111/tcp` (rpcbind) are opened only for explicitly whitelisted IP addresses.
- **Service Hardening (2026-09-20):** Drop-in `/etc/systemd/system/nfs-server.service.d/tailscale.conf` enforces `After=tailscaled.service network-online.target`, `Wants=tailscaled.service network-online.target`, `Restart=on-failure`, and `RestartSec=5s` to eliminate socket bind race conditions (`errno 99`) upon system reboot.

### Write scope per host — measured 2026-12-04 (design, not applied)

All 21 client entries carry the same options (`rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000`), so any of the four clients can write anywhere under `configs-homelab` and `repos/git` — into the very material a restore reads. The structural fix is one export per host, `rw` to the owner only. Three facts proven on throwaway exports under `/tmp` (nothing written to `/etc/exports`; `exportfs -o` / `exportfs -u` only):

1. **A nested export that is not a mount point is shadowed by the export covering its parent.** With `/tmp/exptest` exported `ro` to kuaray and `/tmp/exptest/x` exported `rw` to the same client, kuaray mounted the child, `findmnt` printed `rw`, and every write returned `Read-only file system`. Per-host `rw` sitting inside an exported parent therefore does not work.
2. **A child that is a bind mount is a real cross point.** `mount --bind` on the server made the owner's write succeed through the junction while the outsider got `Read-only file system` — the only shape that yields "rw for the owner, ro for the rest" in one tree.
3. **With no covering export at all, the outsider's mount answers `No such file or directory`** — the path does not exist in its pseudo-filesystem. Stricter and disclosure-free; the default for `configs-homelab`.

Loop check: `config-backup` copies with `rsync -a --delete --delete-excluded --no-o --no-g -x` (`/usr/local/bin/config-backup:116`), so it never descends into a mount inside a `SRC_DIRS` entry. Measured: kuaray's `/srv/data/miracena/offbox` (an NFS mount of `/mnt/BACKUP/miracena-server-kavure`, 3,726 entries / 131 MB) exists in the mirror as an **empty directory with 0 files** — residue of a run before `-x`; the contents are not copied, and the earlier claim that this path is inside the mirror stands corrected. There is no loop: the write target `configs-homelab/<host>` is not inside any `SRC_DIRS` entry on any host. The client mount point must remain `/srv/backup-configs/<host>` (which is already `DEST="$MOUNT/$HOST"`); mounting the per-host export at `/srv/backup-configs` with `HOST` unchanged would nest `<host>/<host>`.


## Client Mount Configuration (kuaray)

Installed package `nfs-common`; persistent mount configuration in `/etc/fstab`:

```text
100.82.51.112:/mnt/BACKUP/media/music /mnt/nas/media/music nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,x-systemd.idle-timeout=60s,nofail 0 0
100.82.51.112:/mnt/BACKUP/configs-homelab /srv/backup-configs nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,x-systemd.idle-timeout=60s,nofail 0 0
100.82.51.112:/mnt/BACKUP/repos/git /srv/backup-gitrepos nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,x-systemd.idle-timeout=60s,nofail 0 0
100.82.51.112:/mnt/BACKUP/miracena-server-kavure /srv/data/miracena/offbox nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
```

> **Canonical NFS Mount Rule for Tailnet Environments:**  
> Always specify **`soft,timeo=30,retrans=2`** and **`x-systemd.mount-timeout=10s`** (avoiding `idle-timeout` on continuous 24/7 Docker bind mounts) instead of `hard`. If the Tailscale VPN connection drops or a node reboots unexpectedly, the `hard` mount option causes unrecoverable kernel deadlocks (`hung_task_timeout` inside `nfs4_file_flush`), blocking host shutdowns indefinitely. With `soft` and short systemd timeouts, the kernel terminates pending I/O cleanly within seconds.  
> **Docker Service Drop-in:** Apply `/etc/systemd/system/docker.service.d/nfs-ordering.conf` (`After=remote-fs.target`, `TimeoutStopSec=30s`) on all Docker nodes.

> **Storage Decoupling (2026-08-28):**  
> Kuaray's music mount was relocated from `/mnt/storage/data/media/music` → `/mnt/nas/media/music` — **outside of the local physical HDD mountpoint** (`/mnt/storage`). Previously, a temporary HDD mount failure at boot concealed the NFS mountpoint and broke Lidarr's music library despite healthy NAS storage. Media access is now completely decoupled from local disk status.

> **Verified 2026-12-04** (`/etc/fstab` + `findmnt -t nfs,nfs4` on kuaray): the four mounts above match the live mount table, all `vers=4.2` and all `soft` — **no `hard` NFS mount exists on psicopompo, kuaray, kavure or ybyra** (ybytu was not reachable for this check). Three of them still carry `x-systemd.idle-timeout=60s` (music, configs-homelab, repos/git), which the rule above discourages for continuous 24/7 Docker bind mounts; the Lidarr music mount is one of those.

## Client Mount Configuration (kavure)

Persistent `/etc/fstab` on kavure:

```text
100.82.51.112:/mnt/BACKUP/zomboid-server-kavure /srv/data/zomboid/offbox nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
100.82.51.112:/mnt/BACKUP/sumaenima-server-kavure /srv/data/sumaenimahub/backup nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
100.82.51.112:/mnt/BACKUP/minecraft-server-kavure /srv/data/minecraft/offbox nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
100.82.51.112:/mnt/BACKUP/valheim-server-kavure /srv/data/valheim/offbox nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
100.82.51.112:/mnt/BACKUP/configs-homelab /srv/backup-configs nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
100.82.51.112:/mnt/BACKUP/repos/git /srv/backup-gitrepos nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
100.82.51.112:/mnt/BACKUP/media/music /srv/data/navidrome/music nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
100.82.51.112:/mnt/BACKUP/media/books /srv/data/media/books nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
100.82.51.112:/mnt/BACKUP/n8n-server-kavure /srv/data/n8n/offbox nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
# n8n-server-kavure mount removed 2026-10-09 (n8n consolidated into Miracena/kuaray), RE-ADDED 2026-10-09
# when the standalone Homelab n8n was reactivated on kavure (see services/n8n.md).
100.82.51.112:/mnt/SSD_SATA/scryfall-mirror /srv/data/scryfall-mirror nfs rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,x-systemd.idle-timeout=60s,nofail 0 0
100.82.51.112:/mnt/BACKUP/monitoring-server-kavure /srv/data/monitoring/offbox nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
```

> **kavure NFS Standard (2026-09-10):** All active mounts use `soft,timeo=30,retrans=2,nofail` + `x-systemd.mount-timeout=10s`. Mounts hosting 24/7 Docker volumes omit `idle-timeout` to eliminate systemd automount race conditions at shutdown. Only `scryfall-mirror` retains `idle-timeout=60s` due to intermittent batch usage.

- Utilized by `zomboid-backup` and `zomboid-update` — direct local mirror to NFS target without requiring SSH.
- `zomboid-backup` triggers `rsync -a --delete` from `/srv/data/zomboid/data/backups/` → `offbox/daily/`; `zomboid-update` archives snapshots into `offbox/archive/pre-update-<date>/`.

## What the config mirror copies out of the NFS tree (2026-12-04)

`/etc/config-backup.conf` now lists **`/srv/data` in `SRC_DIRS`** on both client nodes — kuaray `("/home/kuaray/docker" "/home/kuaray/homelab" "/srv/data")`, kavure `("/srv/data" "/home/kavure/homelab/sumaenima-socialmedia-autopilot" "/home/kavure/autopilot/tenants/sumaenima")` — and the 05:00 run copies that tree to `/mnt/BACKUP/configs-homelab/{host}/data`.

- This puts NFS-backed paths inside the mirror: kuaray's `/srv/data/miracena/offbox` is mount #4 above, and the only `EXCLUDES` on kuaray are `miracena/_quarantine` and `miracena/offbox/daily`. Copying a tree that is itself an NFS mount of `/mnt/BACKUP/miracena-server-kavure` does not create a second copy of that data — it stays on psicopompo.
- Evidence: `/mnt/BACKUP/configs-homelab/kuaray/data/miracena/docker-compose.yml` exists (written 2026-12-04 18:50) and `configs-homelab/kavure/data` mirrors kavure's `/srv/data`.
- HB-153 tracks the remaining gap (a restore from the mirror must recreate the 16 Miracena containers) in [`backups/config-backup.md`](../backups/config-backup.md).

## Client Mount Configuration (ybytu — Oracle Cloud)

`/etc/fstab` on ybytu:

```text
100.82.51.112:/mnt/BACKUP/configs-homelab /srv/backup-configs nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
100.82.51.112:/mnt/BACKUP/repos/git /srv/backup-gitrepos nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
```

## Client Mount Configuration (ybyra — Oracle Cloud Edge)

`/etc/fstab` on ybyra:

```text
100.82.51.112:/mnt/BACKUP/configs-homelab /srv/backup-configs nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
100.82.51.112:/mnt/BACKUP/repos/git /srv/backup-gitrepos nfs4 rw,soft,timeo=30,retrans=2,_netdev,x-systemd.automount,x-systemd.mount-timeout=10s,nofail 0 0
```

## Container Volume Bindings

Application containers map NFS mountpoints using standard directory binds without modifications to Docker Compose definitions:
- **Navidrome (kavure):** bind `/srv/data/navidrome/music → /music`
- **Calibre (kavure):** bind `/srv/data/media/books → /books`
- **Lidarr (kuaray):** bind `/mnt/nas/media/music → /data/media/music` (decoupled from local HDD). Local torrent staging remains bound at `/mnt/storage/data/torrents → /data/torrents`.

> ⚠️ **Container Bind Mounts Use `rprivate` Propagation:**  
> Mounts mounted on the host *after* container startup will not propagate inside the container namespace. If an NFS mount drops and is remounted, restart dependent containers (`docker restart lidarr navidrome`).

## Performance & Throughput Characteristics

- **Local NVMe/SSD write speed on psicopompo:** ~1 GB/s (Btrfs subvolume).
- **kuaray link (verified 2026-11-26):** wired `enp7s0` (`192.168.3.200`, 100 Mb/s full duplex) is the primary route; Wi-Fi `wlp6s0` is the backup (metric 600). The tailnet path to the NAS is direct over the LAN (`tailscale ping` via `192.168.3.100`, ping avg 0.89 ms).
- **Historical write speed from kuaray:** ~3.6 MB/s was measured while the host was on Wi-Fi only. It has not been re-measured on the wired link; the ceiling of that link is 100 Mb/s.
- While `async` improves transmission bursts, physical link saturation remains the limiting factor for batch rescans.
- **kavure Gigabit Link:** Kavure connects via physical Ethernet (`192.168.3.41`) with 0.17–0.28 ms local latency. Operating through the dedicated `IT-BLUE LE-4203` Gigabit switch, measured raw LAN throughput delivers **912 Mbps up / 858 Mbps down** (93% line rate saturation) — see [`topology.md`](topology.md).

## Boot-Race Mitigation (2026-09-22) — Tailscale Binding & tailscaled-wait

**Historical Issue:** `nfs-server` failed at startup with `rpc.nfsd: unable to bind AF_INET TCP socket: errno 99` because the explicit Tailscale IP bind (`host=100.82.51.112`, adhering to zero-trust rules prohibiting `0.0.0.0`) initialized before Tailscaled completed network negotiation.

**Resolution:**
1. Deployed `/usr/local/bin/tailscaled-wait.sh` and `/etc/systemd/system/tailscaled-wait.service` — pauses service dependencies until `tailscale status` confirms `BackendState=Running` (timeout 60s).
2. Service drop-in `/etc/systemd/system/nfs-server.service.d/10-tailscaled-wait.conf` enforces `After=tailscaled-wait.service` and `Wants=tailscaled-wait.service`.
3. Preserves strict Tailscale IP binding on `100.82.51.112` without exposing listening ports across LAN broadcast domains.
