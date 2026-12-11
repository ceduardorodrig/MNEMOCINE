---
tags: [homelab, recovery, checklist, backup, psicopompo, sops, swarm, docker, tailscale, storage, server]
pending: [HB-065]
---

# psicopompo — From-Zero Rebuild Runbook

> **Scope.** Step-by-step rebuild of `psicopompo` after a total host loss. It is the executable
> counterpart of the dependency matrix in [`psicopompo-loss.md`](psicopompo-loss.md) (the *what stops,
> what survives* analysis) and fills the §3 sketch of [`disaster-recovery.md`](disaster-recovery.md).
> Drafted **2026-10-30** (closes the documentation half of HB-065). Both documented gaps were closed
> **2026-11-03** with live data: the storage/`fstab` layout (§2.1) and the systemd units (§2.6 — installed by
> the same installer with `--units` since MNEMOCINE-OPS PR #24/#25).
>
> **Paper verification 2026-11-26 (read-only on the live host, not a rebuild):** the §2.1 UUIDs match
> `/etc/fstab`; the five §3 health stamps are dated 2026-11-26; the SOPS store decrypts; `nfs-server`, `docker`
> and `hl-infer` are enabled; `daemon.json` has no `live-restore`. Two defects found: the §2.3 export list was
> incomplete (fixed) and `inject-secrets.sh` had no backup (fixed 2026-11-27, §2.4).
>
> **Status of this document: written from the documented design and read-only inspection of the
> live host; it has never been executed end to end.** Steps marked **⚠️ unverified** have not been
> proven in a drill. A runbook that has not been rehearsed is a hypothesis — run it in the
> monthly recovery drill ([`../backups/backup-rituals.md`](../backups/backup-rituals.md)) and
> correct this file with what actually happened.
>
> **Tabletop drill 2026-12-04:** every executable step was re-checked against the live host —
> [`psicopompo-rebuild-drill.md`](psicopompo-rebuild-drill.md) records 54 steps (34 VALID, 8 STALE,
> 5 BROKEN, 7 UNTESTABLE) and the ranked list of what blocks execution. The drill corrects the text;
> it does not replace a real rebuild.

## Read first

The pre-rebuild risk list is a private note: `governance/security-findings-20261210.md` in the vault. Read it before touching a disk.

## 0. Before you start

Keep a copy of this file outside psicopompo: it is also in the public `ceduardorodrig/MNEMOCINE` repository under `recovery/` (the published copy can lag the vault). Commands are meant for `fish`, the shell on psicopompo.

**What must be in your hands:** the GitHub login, the Tailscale login, a USB stick of 8 GB or more, and at least one way to get an age key (kavure alive, or the Google login plus the escrow passphrase, or the KeePass file plus its master password).

| Check | Why |
|---|---|
| You can decrypt the SOPS store from a surviving key: **kavure** (`/home/kavure/.config/sops/age/keys.txt`, 2nd recipient since 2026-10-13) **or** the cold copy (KeePass entry `Mnemocine · SOPS age key (cold)`, DB mirrored to `ybytu`) | Without an age key the master secrets cannot be recovered — see [`psicopompo-loss.md`](psicopompo-loss.md) §2 G1 (resolved). |
| `rclone about gdrive:` works from a live host, **or** the NAS disks survived | Decides which restore source in §3 you use. |
| You know whether `/mnt/BACKUP` (the NAS disk) survived | Branch point in §3. |

**Never** put a secret value in this file, in a chat, or in a shell history. Secrets move only through
the SOPS store ([`../guides/secrets-centralizados.md`](../guides/secrets-centralizados.md)).

## 1. What psicopompo is (so you know what you are rebuilding)

Facts from [`../servers/psicopompo.md`](../servers/psicopompo.md) and the live host (2026-10-30):

- **OS:** CachyOS (Arch), shell `fish`; user `edu` (uid 1000) with `NOPASSWD` sudoers (`/etc/sudoers.d/99-edu-homelab`).
- **Storage:** `/mnt/NVME_PCI` (Btrfs, work disk), `/mnt/HDD_SATA` (Btrfs), **`/mnt/BACKUP`** (Btrfs, the NAS root).
- **NAS:** native `nfsd` exporting `/mnt/BACKUP/*` over the **tailnet** to kuaray (`100.94.209.99`) and kavure (`100.124.146.77`), `all_squash` to uid/gid 1000. Source of truth: `/etc/exports`.
- **Swarm:** a **worker** of the swarm managed by **kavure**, with no node labels (`docker node inspect Psicopompo` on kavure → `{}`, 2026-12-10). Nothing structural is lost with the worker.
- **GPU:** RTX 5050, NVIDIA open kernel modules (`linux-cachyos-bore-nvidia-open`, `pacman -Qq`, 2026-12-10), ReBAR via kernel command line.
- **Hardware:** Dell Precision 3630 Tower (`hostnamectl`, 2026-12-10).
- **Operational layer:** the `hl-*` systemd units (26 enabled timers on 2026-12-10) and the scripts in `/usr/local/bin`, sourced from the `MNEMOCINE-OPS` repository (`provisioning/`).

## 2. Rebuild order

```
install OS ─▶ data disks ─▶ packages + Tailscale ─▶ age key ─▶ restore source ─▶ repos + files ─▶
NFS exports ─▶ secrets ─▶ Docker/Swarm ─▶ ops layer (MNEMOCINE-OPS) ─▶ backup circuit ─▶ verify
```

Do the sections in this order: 2.0, 2.1, 2.4 steps 1-3 (age key), 2.2, 2.2b, 2.3, 2.4 step 4, 2.5, 2.6, 3, 4. Each stage ends with a **Verify** line; do not continue on a failed one.

### 2.0 Blank disk to a booted CachyOS

1. Download the desktop ISO from `https://mirror.cachyos.org/ISO/` or `cachyos.org/download`, then check it with `sha256sum -c <iso>.sha256` and `gpg --verify <iso>.sig <iso>` (key `882D CFE4 8E20 51D4 8E25 62AB F3B6 0748 8DB3 5A47`). Source: <https://wiki.cachyos.org/cachyos_basic/download/> (read 2026-12-10).
2. Write it to USB (balenaEtcher, Ventoy or `dd`). Source: <https://wiki.cachyos.org/installation/installation_prepare/>.
3. In firmware: UEFI mode, Secure Boot and CSM disabled. Source: <https://wiki.cachyos.org/installation/installation_on_root/>.
4. **Unplug or do not touch the surviving data disks, above all the NAS disk (label `BACKUP`).** In the installer choose manual partitioning on the system disk only (originally the Kingston 500 GB NVMe).
5. Create the ESP: 4096 MiB or more, FAT32, mount `/boot`, flag `boot`, bootloader **Limine** (the live host runs `limine`). Create `/` on the rest as Btrfs; the installer's default subvolumes are the same seven as in the table below (<https://wiki.cachyos.org/installation/filesystem/>).
6. Create the user `edu` as the first user (it must get uid 1000, the NFS `anonuid`) and set the hostname to `Psicopompo`.

**Verify:** after reboot, `id -u edu` prints `1000` and `findmnt -no FSTYPE /` prints `btrfs`.

### 2.1 Data disks, packages and Tailscale

1. Mount the data filesystems using the table below; if a disk survived, reuse it as-is and take the UUID from `sudo blkid` (do not reformat). Add the lines to `/etc/fstab`, then `sudo systemctl daemon-reload; and sudo mount -a`.
2. Install the packages the later stages call (each name verified with `pacman -Qqo` on the live host, 2026-12-10; this is the recovery minimum, not the full desktop):

   ```fish
   sudo pacman -S --needed nfs-utils docker docker-compose nvidia-container-toolkit tailscale sops age restic rclone git github-cli rsync syncthing snapper etckeeper openssh ufw gnupg rust zenity jq fd ripgrep bat eza sd git-delta xh keepassxc smartmontools
   ```

3. Join the tailnet **by account login**: `sudo systemctl enable --now tailscaled; and sudo tailscale up`. The ACL is GitOps in `MNEMOCINE-ACL` and is **not** touched by a host rebuild. If tags are needed, see [`../guides/tailnet-tagging.md`](../guides/tailnet-tagging.md).
4. **Give the new host the old address `100.82.51.112`.** It is hard-coded in the `/etc/fstab` of kavure, kuaray, ybytu and ybyra and in the registry, node-exporter, glances and ComfyUI compose files (`rg -l 100.82.51.112 /mnt/BACKUP/configs-homelab`). In the Tailscale admin console remove the dead machine, then edit the new machine's IPv4 address (<https://tailscale.com/docs/reference/ip-pool>, listed as beta; **not verified** on this tailnet).

**Verify:** `tailscale ip -4` prints `100.82.51.112`, `tailscale status` shows kavure and kuaray, and `findmnt /mnt/BACKUP /mnt/NVME_PCI` lists both.

#### Verified storage layout (2026-11-03, re-checked 2026-12-10)

Root filesystem is one partition with Btrfs subvolumes; the four data disks are Btrfs mounted at the top level (`subvolid 5`), so a rebuild only needs the mount. `/mnt/NVME_PCI` is one filesystem over **two** partitions, `nvme1n1p5` and `nvme1n1p1`, the second holding no data (`btrfs filesystem show`, 2026-12-10); a single partition is enough when recreating it. `nofail` on every data mount is deliberate: a missing disk must not block boot.

| Mount | Device | UUID | Subvolume | Options |
|---|---|---|---|---|
| `/boot` | ESP | `0D9A-9026` | — | `vfat umask=0077` |
| `/` | `nvme0n1p2` | `ffc60b3e-2f31-47bb-b51e-4eb785af8647` | `@` | `noatime,compress=zstd:1` |
| `/home` | same | same | `@home` | same |
| `/root` | same | same | `@root` | same |
| `/srv` | same | same | `@srv` | same |
| `/var/cache` | same | same | `@cache` | same |
| `/var/tmp` | same | same | `@tmp` | same |
| `/var/log` | same | same | `@log` | same |
| `/tmp` | tmpfs | — | — | `mode=1777` |
| `/mnt/NVME_PCI` | `nvme1n1p5` | `315290c7-7556-4a5f-ac6c-cc4d79d56c20` | top level | `nofail,noatime,compress=zstd` |
| `/mnt/BACKUP` | `sda1` | `3cccdf84-6549-46c4-8f1c-d302a20b6584` | top level | `nofail,noatime,compress=zstd` |
| `/mnt/HDD_SATA` | `sdc1` | `1866df07-62b5-467c-8771-99af2fb8eae4` | top level | `nofail,noatime,compress=zstd` |
| `/mnt/SSD_SATA` | — | `2f59eee5-8bd6-4cd8-8ee4-96618b6c7541` | top level | `nofail` |
| `/mnt/SSD_SATA/scryfall-mirror` | same | same | `@scryfall` | `compress=zstd:3,ssd,noatime,discard=async` |

UUIDs change if a filesystem is recreated; with a surviving disk, mount it and read the real UUID
with `blkid` instead of copying the one above.

### 2.2 Restore source (branch on `/mnt/BACKUP`)

| Situation | Action |
|---|---|
| **NAS disk survived** | Mount it at `/mnt/BACKUP`; skip the download. |
| **NAS disk lost** | Format the replacement disk as Btrfs, mount it at `/mnt/BACKUP`, create the remote with `rclone config` (name `gdrive`, type `drive`, browser login; or reuse the values of `RCLONE_GDRIVE_*` from the SOPS store), then `rclone copy "gdrive:BACKUP MNEMOCINE" /mnt/BACKUP --dry-run` and again without the flag. Use `copy`, not `sync`: it never deletes. The full restore is **not verified**; listing the remote works (2026-12-10). |
| **Google Drive unreachable and NAS lost** | What is left: GitHub (`MNEMOCINE-OPS`, `MNEMOCINE-CONFIGS` as of 2026-12-04) and the vault on kuaray at `/home/kuaray/agentic-ai`. kavure and kuaray only **mount** the NAS; they hold no copy of it. |

**Verify:** `eza /mnt/BACKUP` shows `configs-homelab`, `agentic-ai-server-psicopompo`, `repos` and `secrets-escrow`, and `restic -r /mnt/BACKUP/repos/restic/configs --insecure-no-password snapshots --latest 1` lists a snapshot (on 2026-12-10: `945e9904`, 05:40, 81.567 GiB).

If a file in the mirror is damaged, take it from restic history into a scratch directory, never onto `/`: `restic -r /mnt/BACKUP/repos/restic/configs --insecure-no-password restore latest --target /home/edu/restore --include /mnt/BACKUP/configs-homelab/psicopompo` (**not verified**, no restore was run).

### 2.2b Repositories and files

Authenticate once with `gh auth login`, then clone in this order. Clone fresh; the mirror holds working files without `.git`.

| Order | Repository (`ceduardorodrig/…`) | Clone to | Needed for |
|---|---|---|---|
| 1 | `MNEMOCINE-OPS` (private) | `/mnt/NVME_PCI/homelab/mnemocine-ops` | tools, systemd units, `inject-secrets` |
| 2 | `SUMAENIMA-HUB` (private) | `/mnt/NVME_PCI/homelab/sumaenimahub/sumaenima-hub` and `…/sumaenimahub/arandu-sync-src` | GPU stack compose, `hl-arandu-sync` |
| 3 | `KURURU-TAB3LITE-LINUX` (public) | `/mnt/NVME_PCI/homelab/kururu-tab3lite-linux` | source of the Wake-on-LAN relay |
| 4 | `MNEMOCINE-CONFIGS` (private) | `/home/edu/restore/configs` | **only** if neither the NAS disk nor Drive is available |

`MNEMOCINE-ACL` is not needed to rebuild a host. All other projects can be cloned afterwards.

Restore the vault first, with the commands in [`disaster-recovery.md`](disaster-recovery.md) §3 step 4 (source `/mnt/BACKUP/agentic-ai-server-psicopompo/agentic-ai`, destination `/mnt/NVME_PCI/agentic-ai`). Then the files from the mirror:

```fish
set M /mnt/BACKUP/configs-homelab/psicopompo
mkdir -p /home/edu/homelab /home/edu/.config/rclone /home/edu/restore
for p in comfyui dockerproxy glances node-exporter promtail registry
    rsync -a $M/homelab/$p /home/edu/homelab/
end
rsync -a $M/homelab/autoheal $M/homelab/watchtower /mnt/NVME_PCI/homelab/
rsync -a $M/rclone/ /home/edu/.config/rclone/
git clone /mnt/BACKUP/repos/git/etckeeper-psicopompo.git /home/edu/restore/etc
```

`/home/edu/restore/etc` is the old `/etc` (last commit 2026-12-09). Copy single files from it, never the whole tree: `docker/daemon.json`, `default/limine` (kernel parameters, including the NVIDIA ones), `sudoers.d/99-edu-homelab`, `wol-relay.env`, `systemd/system/hl-wol-relay.service` and its `.d/`, `systemd/system/hl-arandu-sync.service.d/hub-repo.conf`. The same golden files are under `$M/golden/etc/`. After editing `default/limine`, regenerate the boot entries as the CachyOS Limine documentation describes (**not verified**). Scripts that were in `/usr/local/bin` are under `$M/bin/`; the installer in §2.6 replaces the versioned ones.

Syncthing: `$M/syncthing/` holds `cert.pem` and `key.pem` (the device identity) but no current `config.xml`. With Syncthing stopped, copy the two files to `~/.local/state/syncthing/`, start it, and re-add the folders per [`../services/syncthing.md`](../services/syncthing.md) (**not verified**).

**Verify:** `test -f /mnt/NVME_PCI/agentic-ai/AGENTS.md; and echo OK` and `eza /home/edu/homelab` lists the six projects.

### 2.3 NFS exports

1. Restore `/etc/exports` (from `configs-homelab/psicopompo` or the etckeeper repo). The NAS mirror copy is `configs-homelab/psicopompo/golden/etc/exports`. Live set on 2026-11-26 (`exportfs -s`): `/mnt/BACKUP/{media/music,media/books,configs-homelab,repos/git}`, `/mnt/BACKUP/{sumaenima,zomboid,minecraft,n8n,valheim,monitoring,miracena}-server-kavure` and `/mnt/SSD_SATA/scryfall-mirror`, scoped to tailnet addresses.
2. `sudo exportfs -arv`, then `sudo systemctl enable --now nfs-server`.
3. Client mounts must keep `soft` (never `hard` — see [`../AGENTS.md`](../AGENTS.md)).

**Verify:** `sudo exportfs -v` lists the paths, and `ssh kavure@kavure findmnt -no SOURCE,FSTYPE /srv/backup-configs` prints `100.82.51.112:/mnt/BACKUP/configs-homelab nfs4`.

### 2.4 Secrets

1. Get an age key onto the new host, using the first source that works.

   | Source | Command | State |
   |---|---|---|
   | kavure alive | `mkdir -p ~/.config/sops/age; and scp -p kavure@kavure:.config/sops/age/keys.txt ~/.config/sops/age/keys.txt` | key file present, `0600` (checked 2026-12-10); copy **not verified** |
   | Escrow file (NAS or Drive) | `rclone copy "gdrive:BACKUP MNEMOCINE/secrets-escrow" /home/edu/restore/escrow` (skip if the NAS survived: `/mnt/BACKUP/secrets-escrow`), then `mkdir -p ~/.config/sops/age; and gpg --output ~/.config/sops/age/keys.txt --decrypt /home/edu/restore/escrow/age-keys-2026-11-23.gpg; and chmod 600 ~/.config/sops/age/keys.txt` | file present on both; `age-keys-escrow.sh verify` passed 2026-11-23; this restore **not verified** |
   | KeePass | Fetch `AlgoAqui.kdbx` from `ybytu:/home/ubuntu/keepass/`, kuaray `~/Default/`, or `secrets-escrow/keepass/`; open it and save the attachment of `Mnemocine · SOPS age key (cold)` to the same path, mode `0600` | database present in those places; **attachment not verified** |

2. Get the store (ciphertext) if the vault is not restored yet: kavure `~/.config/mnemocine/secrets.enc.env`, kuaray `~/agentic-ai/mnemocine/secrets.enc.env`, or Drive `BACKUP MNEMOCINE/agentic-ai-server-psicopompo/agentic-ai/mnemocine/secrets.enc.env`.
3. **Verify** (prints a line count, never a value): `sops -d /mnt/NVME_PCI/agentic-ai/mnemocine/secrets.enc.env | wc -l` (174 on 2026-12-06). A rebuilt host can keep the restored key; if you generate a new one, update **both** copies of the rules and verify the recipient count, per [`../guides/secrets-centralizados.md`](../guides/secrets-centralizados.md) (HB-072).
4. After the repositories are cloned, repopulate per-service credentials: `/mnt/NVME_PCI/homelab/mnemocine-ops/provisioning/scripts/inject-secrets --dry-run`, then without the flag (on `origin/main` at `31d70e1`; the real injection is **not verified**). It needs `sops`, the age key and SSH to the targets. Fallback by hand: the table in [`../guides/secrets-centralizados.md`](../guides/secrets-centralizados.md).

### 2.5 Docker and Swarm

1. Restore `/etc/docker/daemon.json` from `/home/edu/restore/etc/docker/daemon.json` (it sets `data-root` to `/mnt/NVME_PCI/docker-data` and the NVIDIA runtime). **Do not** add `"live-restore": true` (breaks Swarm — [`../AGENTS.md`](../AGENTS.md)). Then `sudo systemctl enable --now docker; and sudo usermod -aG docker edu` and log in again.
2. On **kavure** (manager): `docker node rm --force Psicopompo`, then `docker swarm join-token worker` and run the printed command on the new host. No node label is needed.
3. Recreate the registry credentials and key, which are not backed up, per [`../guides/docker-registry.md`](../guides/docker-registry.md). Registry images lived in `/mnt/NVME_PCI/registry`; if that disk was lost, rebuild and push them.
4. Start the registry first, then the rest: `cd /home/edu/homelab/registry; and docker compose up -d`, and the same in each of the other project directories plus `/mnt/NVME_PCI/homelab/autoheal` and `…/watchtower`. The GPU stack is `sumaenima-hub/provisioning/stacks/gpu.yml`.

**Verify:** `ssh kavure@kavure docker node ls` shows `Psicopompo Ready Active`, and `docker ps --filter health=unhealthy -q` prints nothing.

### 2.6 Operational layer — `MNEMOCINE-OPS`

Without this layer there are **no timers** and the backup circuit does not exist.

**Before `--units`:** it enables the backup timers. Make sure §2.2 is complete, because the off-site job runs `rclone sync` from `/mnt/BACKUP` and would mirror a half-restored disk over Google Drive. Disable it and the Git push right after installing, and re-enable them only after §3: `sudo systemctl disable --now hl-rclone-gdrive-backup.timer hl-configs-git-push.timer`.

**Three timers are missing from `origin/main`** (checked 2026-12-10, `31d70e1`): `HOST_TIMERS[psicopompo]` lists 23, the live host has 26 enabled. The fix (commit `4a39aca`) exists only in a local branch, `hb-133/units-dropins`, on the old disk. Until it is pushed, enable `hl-kuma-backup.timer`, `hl-lesson-harvest.timer` and `hl-ntfy-metrics.timer` by hand; their unit files are in `/home/edu/restore/etc/systemd/system/`.

```bash
cd /mnt/NVME_PCI/homelab/mnemocine-ops/provisioning/scripts
./install-homelab-tools.sh --list      # what exists and where
./install-homelab-tools.sh --check     # what is out of sync
./install-homelab-tools.sh --all       # install the tools (Rust tools are compiled on psicopompo, the build node)
```

Then install the **systemd units** with the same installer (`--units`, MNEMOCINE-OPS PR #24; the
timer set per host is `HOST_TIMERS` inside the script):

```bash
./install-homelab-tools.sh --host psicopompo --units     # run it after --all
```

It copies every `provisioning/systemd/*.{service,timer}`, runs `daemon-reload` and enables the
host's timers. A unit that already exists with other content is kept and reported as `DIFFERS`
(exit 1); read the difference before using `--force-units`, which saves `<unit>.bak-<time>` first.
PR #25 (merged 2026-11-26) added the psicopompo drop-ins (`provisioning/systemd/hosts/psicopompo/`),
versioned `hl-access-audit` and `hl-docker-prune` and added `hl-dnat-audit`: `HOST_TIMERS[psicopompo]`
lists 23 timers. Reconciled on 2026-11-27: `--units --force-units` overwrote four reviewed units (backups
`.bak-20261127022849` and `.prev-i1`), enabled `hl-dnat-audit.timer`, and a second `--units` run reported
`PASS unchanged=90 differs=0 timers=23`.

Not covered by the installer: the drop-in `hl-arandu-sync.service.d/hub-repo.conf` (points at the
Arandu source clone) and `hl-wol-relay.service`, which belongs to `KURURU-TAB3LITE-LINUX`.
`hl-infer.service` is installed but must be enabled by hand (it is a service, not a timer).

Restore both from `/home/edu/restore/etc` (§2.2b). The relay also needs `/etc/wol-relay.env` and its binary: `/usr/local/bin/wol-relay` is a symlink to `kururu-wake`, so copy that script from the mirror `bin/` or install it from the Kururu repository, then `sudo systemctl daemon-reload; and sudo systemctl enable --now hl-wol-relay hl-infer`.

**Verify:** `systemctl list-unit-files 'hl-*.timer' --state=enabled --no-legend | wc -l` prints `26` (24 while the two timers above are still disabled), and `systemctl is-active hl-wol-relay hl-infer nfs-server docker` prints `active` four times.

## 3. Restarting the backup circuit — strict order

All backup units use `RequiresMountsFor=/mnt/BACKUP`, so the NAS mount comes first. Start them **manually once, in this order**, and check the health stamp after each:

| # | Step | Unit / command | Health stamp (`/srv/health/…`) |
|---|---|---|---|
| 1 | NAS mounted | `findmnt /mnt/BACKUP` | — |
| 2 | Config mirror | `hl-config-backup.service` | `config-backup-psicopompo-last-ok` |
| 3 | Git push of configs | `hl-configs-git-push.service` | `configs-git-push-last-ok` |
| 4 | Restic | `hl-restic-configs-backup.service` | `restic-configs-last-ok` |
| 5 | etckeeper push | `hl-etckeeper-push.service` | — (check the bare repo's HEAD date) |
| 6 | Vault mirror | `hl-agentic-ai-backup.service` | `agentic-ai-backup-last-ok` |
| 7 | Off-site (**last**, it uploads everything above) | `hl-rclone-gdrive-backup.service` | `rclone-gdrive-last-ok` |

Do **not** start the off-site job (7) before the earlier ones succeed — it would mirror a half-restored NAS to Google Drive and could overwrite the only off-box copy. Always `--dry-run` the first rclone run after a rebuild.

## 4. Post-rebuild verification

Run these from **another host** where possible (test as the end user — [`../../governance/multi-agent-workflow.md`](../../governance/multi-agent-workflow.md)):

- [ ] `tailscale status` shows psicopompo online; `tailscale ping psicopompo` answers.
- [ ] From kavure/kuaray: the NFS mounts are `nfs` and writable as uid 1000.
- [ ] `docker node ls` (on kavure) shows psicopompo `Ready`.
- [ ] `docker ps` on psicopompo: containers `healthy`; the registry answers on `100.82.51.112:5000`.
- [ ] Every stamp in §3 is **younger than 26 h** and Prometheus's `BackupNotRun` is not firing for psicopompo.
- [ ] `stenio --health` reports the backup chain **Intact**.
- [ ] Vault: `/mnt/NVME_PCI/agentic-ai` is present and `stenio --scope homelab` passes (0 errors).
- [ ] Off-site: `rclone about gdrive:` works and `rclone-gdrive-last-ok` is fresh.
- [ ] Update this file and [`../servers/psicopompo.md`](../servers/psicopompo.md) with everything that differed from the plan.

## 5. Known gaps in this runbook

| Gap | Tracked as |
|---|---|
| ~~Btrfs subvolume layout and `fstab` of psicopompo are not recorded in the vault~~ — **closed 2026-11-03**: §2.1 records the verified layout | — |
| ~~Whether `install-homelab-tools.sh` installs/enables the units~~ — **closed 2026-11-03**: `--units` installs them (§2.6, MNEMOCINE-OPS PR #24/#25) | — |
| ~~`inject-secrets.sh` (and its `.py`) unversioned and not mirrored~~ — **closed 2026-11-27**: ported to `MNEMOCINE-OPS` `provisioning/scripts/inject-secrets` (§2.4); never exercised against remote hosts | HB-065 |
| No second, independent freshness witness for the off-site pipeline | HB-066 |
| No failover for the NFS exports (rebuild is the only path) | HB-067 |
| Items in the private risk note (2026-12-10) | not yet filed |
| Steps marked **not verified**: ISO install, Tailscale address change, Drive restore, restic restore, key restore from escrow or KeePass, Limine regeneration, Syncthing identity restore, Swarm rejoin | HB-065 |
| **The runbook was never executed** — the only remaining blocker to closing HB-065 | run it in a recovery drill |

## References

- [`psicopompo-loss.md`](psicopompo-loss.md) — dependency matrix and ranked gaps this runbook answers
- [`disaster-recovery.md`](disaster-recovery.md) — unified DR manual (§3 links here)
- [`../servers/psicopompo.md`](../servers/psicopompo.md) — host manifest
- [`../backups/config-backup.md`](../backups/config-backup.md) · [`../backups/backup-rituals.md`](../backups/backup-rituals.md)
- [`../guides/secrets-centralizados.md`](../guides/secrets-centralizados.md)
