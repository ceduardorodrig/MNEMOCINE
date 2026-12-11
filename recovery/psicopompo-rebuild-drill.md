---
tags: [homelab, recovery, psicopompo, drill]
pending: [HB-065]
---

# psicopompo — Tabletop Drill of the Rebuild Runbook

> **What this is.** A desk rehearsal of [`psicopompo-rebuild.md`](psicopompo-rebuild.md) against the
> live host, on **2026-12-04**, read-only: no install, no restart, no file moved, no secret decrypted.
> Every command, path, package, unit and UUID in the runbook was checked against psicopompo itself or
> against a read-only query to kavure. It answers the open question of HB-065 — *is this runbook still
> executable?* — and does **not** close it: only a rebuild on real hardware does that.

> **Result.** 54 verifiable steps: **34 VALID, 8 STALE, 5 BROKEN, 7 UNTESTABLE**. The rebuild order
> itself is sound (disks, exports, restore source, secrets, Swarm, ops layer, backup circuit all still
> match the host). What fails is at the edges: one secrets step points at a file that does not exist on
> the only host that can decrypt it, one Swarm label the runbook asserts is gone, one acceptance check
> that is red on a healthy host, and a timer list that would silently drop two live backups after a
> rebuild.

## Verdict key

| Verdict | Meaning |
|---|---|
| **VALID** | Command, file, unit or value is true on the host today; the step would run as written. |
| **STALE** | Executable but the text is out of date (count, path convention, client list, premise). Running it reproduces an older world. |
| **BROKEN** | The step cannot succeed as written: the file, path, command or asserted state does not exist today. |
| **UNTESTABLE** | Only provable on a new host, on the manager, or by a destructive or interactive action a tabletop cannot take. |

## Method and limits

Read-only inspection: `findmnt`, `blkid`, `systemctl show`, `exportfs -s`, `docker node inspect`, `ssh kavure`, `rg`/`fd` over the MNEMOCINE-OPS clone and its `origin/main`, `gh repo view`, `rclone lsd/about`.
Network reads were limited to listing `gdrive:` and one `tailscale ping`.
No package was installed, no unit restarted, no mount exercised, no write attempted on any client.
The SOPS store was **not** decrypted: `sops -d` is blocked for agents by the `GATE-SECRET` gate, so the decrypt step is verified only up to "the key and the ciphertext are where the runbook says".
Prometheus could not be queried (`100.124.146.77:9090` refused), which is why the alert half of §4 is UNTESTABLE rather than VALID.

## 0. Before you start

| # | Step | Verdict | Evidence |
|---|---|---|---|
| S01 | Age key on kavure: `/home/kavure/.config/sops/age/keys.txt` | VALID | `ssh kavure stat` → `600 kavure /home/kavure/.config/sops/age/keys.txt`. |
| S02 | Cold age key (KeePass `Mnemocine · SOPS age key (cold)`, DB on ybytu) | UNTESTABLE | Human artifact; nothing machine-readable to assert. |
| S03 | `rclone about gdrive:` works, or the NAS disks survived | VALID | `rclone listremotes` → `gdrive:`; `rclone about gdrive:` → 5 TiB total, 1.395 TiB used. |

## 1. What psicopompo is

| # | Step | Verdict | Evidence |
|---|---|---|---|
| S04 | CachyOS, `fish`, user `edu` uid 1000, `NOPASSWD` sudoers | VALID | `hostnamectl` → CachyOS, kernel 7.3.7; `getent passwd edu` → uid 1000, `/bin/fish`; `/etc/sudoers.d/99-edu-homelab:1` → `edu ALL=(ALL) NOPASSWD: ALL`. |
| S05 | Storage: `/mnt/NVME_PCI`, `/mnt/HDD_SATA`, `/mnt/BACKUP` | STALE | A **fourth** data filesystem exists: `/mnt/SSD_SATA` (`/dev/sdb1`, Btrfs, `@scryfall`), NFS-exported to kavure. §1 omits it although §2.1 lists it. |
| S06 | `nfsd` exports `/mnt/BACKUP/*` over the tailnet, `all_squash` uid/gid 1000 | STALE | `exportfs -s`: 12 paths with `anonuid=1000,anongid=1000,all_squash` confirmed, but the scope is no longer tailnet-only — `/etc/exports:36` exports `/mnt/BACKUP/miracena-server-kavure` to `192.168.3.200` — and clients grew to include ybytu `100.115.253.109` and ybyra `100.66.224.34`. |
| S07 | Swarm: a worker (`role=gpu`) managed by kavure | STALE | `docker info` → `Swarm: active`, `Is Manager: false` (worker confirmed); `docker node inspect Psicopompo --format '{{json .Spec.Labels}}'` → `{}` — the node carries **no** `role=gpu` label today. |
| S08 | RTX 5050, proprietary driver, ReBAR via kernel command line | VALID | `nvidia-smi` → GeForce RTX 5050, 620.85.02; `/proc/cmdline` → `nvidia.NVreg_EnableResizableBar=1`. |
| S09 | ~49 `hl-*` units and the `/usr/local/bin` scripts | STALE | 91 `hl-*` unit files, 52 units loaded, 25 enabled timers, 76 entries in `/usr/local/bin` (verified 2026-12-04, `ls /usr/local/bin | wc -l` → `76`). "~49" is two generations old. |

## 2.1 OS, disks and Tailscale

| # | Step | Verdict | Evidence |
|---|---|---|---|
| S10 | Install CachyOS, create `edu` uid 1000, recreate the sudoers rule | UNTESTABLE | Installer path; provable only on a new host. |
| S11 | `/boot` ESP `0D9A-9026`, `vfat umask=0077` | VALID | `blkid /dev/nvme0n1p1` → `UUID="0D9A-9026" TYPE="vfat"`; `findmnt /boot` → `fmask=0077,dmask=0077`. |
| S12 | Root subvolumes `@ @home @root @srv @cache @tmp @log` of `ffc60b3e-…` | VALID | `/etc/fstab:3-9` carry the same UUID and subvolume names; `findmnt` → `subvol=/@`, `/@home` on `nvme0n1p2`. |
| S13 | `/tmp` tmpfs `mode=1777` | VALID | `/etc/fstab:10` → `tmpfs /tmp tmpfs noatime,mode=1777`; `findmnt /tmp` → tmpfs. |
| S14 | "Recreate the **three** data filesystems" | STALE | Four exist (`/mnt/NVME_PCI`, `/mnt/BACKUP`, `/mnt/HDD_SATA`, `/mnt/SSD_SATA`) and the runbook's own table has four rows; only the prose says three. |
| S15 | `/mnt/SSD_SATA` + `@scryfall` (`compress=zstd:3,ssd,discard=async`) | VALID | `btrfs subvolume list /mnt/SSD_SATA` → `path @scryfall`; `/etc/fstab:18` matches. The table's Device cell is `—`; it is `/dev/sdb1`. |
| S16 | Join the tailnet by account login (`tailscale up`) | UNTESTABLE | Interactive login. |
| S17 | `tailscale status` shows kavure and kuaray before continuing | VALID | kavure `100.124.146.77` active, kuaray `100.94.209.99` active, psicopompo `100.82.51.112`. |
| S18 | Re-tag per `guides/tailnet-tagging.md`; ACL GitOps in `MNEMOCINE-ACL` | VALID | `mnemocine/guides/tailnet-tagging.md` exists; `gh repo view ceduardorodrig/MNEMOCINE-ACL` → pushed 2026-11-27. |

## 2.2 Restore source

| # | Step | Verdict | Evidence |
|---|---|---|---|
| S19 | NAS disk survived → mount at `/mnt/BACKUP`, skip the download | UNTESTABLE | Branch that only materialises on a new host. |
| S20 | `rclone sync "gdrive:BACKUP MNEMOCINE" /mnt/BACKUP` | VALID | `rclone lsd 'gdrive:BACKUP MNEMOCINE'` → 12 directories incl. `configs-homelab`, `agentic-ai-server-psicopompo`, `repos`, `media`. |
| S21 | Fallback: `configs-homelab/*` on clients + GitHub repos | VALID | `/mnt/BACKUP/configs-homelab/psicopompo` present; `gh auth status` → authenticated as ceduardorodrig. |

## 2.3 NFS exports

| # | Step | Verdict | Evidence |
|---|---|---|---|
| S22 | Restore `/etc/exports` from `configs-homelab/psicopompo/golden/etc/exports` | VALID | Golden copy, 2 605 B, refreshed 2026-12-04 05:00; `delta golden /etc/exports` → **no difference**. |
| S23 | `sudo exportfs -arv`, then enable and start `nfs-server` | VALID | `systemctl is-enabled/is-active nfs-server` → `enabled` / `active`; `exportfs -s` lists 12 paths. |
| S24 | Client mounts keep `soft`, never `hard` | VALID | `ssh kavure findmnt -no OPTIONS /srv/backup-configs` → `vers=4.2,…,soft,proto=tcp,timeo=30,…,clientaddr=100.124.146.77`. |
| S25 | Verify from a client: `findmnt -n -o FSTYPE /mnt/nas \| rg nfs` | BROKEN | `/mnt/nas` does not exist on kavure (`test -d /mnt/nas` → no). The real mountpoints are `/srv/backup-configs`, `/srv/backup-gitrepos`, `/srv/data/*`, all `nfs4` from `100.82.51.112`. |

## 2.4 Secrets

| # | Step | Verdict | Evidence |
|---|---|---|---|
| S26 | From a key-holding host: `sops -d mnemocine/secrets.enc.env >/dev/null && echo OK` | BROKEN | On kavure `sops` is installed but there is **no vault copy** (`test -d ~/agentic-ai` → no) and the runbook names no path to the store there. On psicopompo the pieces are right (`sops 3.13.3`, store 30 062 B, key `600 edu`) but the decrypt itself was blocked by `GATE-SECRET` and not executed. |
| S27 | Place the age key at `~/.config/sops/age/keys.txt` (`0600`, owner `edu`) | VALID | Live host: `stat -c '%a %U'` → `600 edu`. |
| S28 | Update both rules copies and verify the recipient count (HB-072) | VALID | `mnemocine/.sops.yaml` with 2 age recipients (psicopompo `age1fgqzpez…`, kavure `age1u2c35fk…`); `guides/secrets-centralizados.md` references HB-072. |
| S29 | `provisioning/scripts/inject-secrets --dry-run`, then for real | STALE | Exists in `origin/main` (`git ls-tree origin/main …` → `provisioning/scripts/inject-secrets`), **absent** from the working tree at `/mnt/NVME_PCI/homelab/mnemocine-ops` (clone 49 commits behind). Legacy copies remain at `/mnt/NVME_PCI/secrets/inject-secrets.{sh,py}`. |

## 2.5 Docker and Swarm

| # | Step | Verdict | Evidence |
|---|---|---|---|
| S30 | Install Docker; do **not** set `live-restore` | VALID | Docker 29.10.1; `/etc/docker/daemon.json` has `data-root`, the nvidia runtime and log-opts — no `live-restore`. |
| S31 | On kavure: `docker node rm Psicopompo`, rejoin with the worker token | UNTESTABLE | Destructive on the live manager. The node name `Psicopompo` is correct (`docker node ls` on kavure). |
| S32 | Re-label the node `role=gpu` ("the GPU services are constrained by that label") | BROKEN | `Spec.Labels` = `{}` and no service carries a `node.labels.role==gpu` constraint (`docker service ls` on kavure has no gpu/ollama/comfy/infer service). The step creates a label nothing consumes. |
| S33 | Restore compose projects to `/home/edu/homelab/*/`, registry `registry:3` first | VALID | 6 projects under `/home/edu/homelab/`; `docker ps` → `registry registry:3 Up 22 hours (healthy)`; `ss -ltn` → `100.82.51.112:5000`. |

## 2.6 Operational layer

| # | Step | Verdict | Evidence |
|---|---|---|---|
| S34 | `git clone https://github.com/ceduardorodrig/MNEMOCINE-OPS ~/homelab/mnemocine-ops` | VALID | Remote resolves, `gh auth status` authenticated; clone present at `/mnt/NVME_PCI/homelab/mnemocine-ops`. |
| S35 | `./install-homelab-tools.sh --list` | VALID | Flag documented in the `origin/main` usage block and handled by the argument parser. |
| S36 | `./install-homelab-tools.sh --check` | VALID | Flag handled by the same parser (`--check` alongside `--all` and `--host`). |
| S37 | `./install-homelab-tools.sh --all` (Rust compiled on psicopompo) | UNTESTABLE | Compiles and installs binaries; not a read-only check. |
| S38 | `--host psicopompo --units`; `HOST_TIMERS[psicopompo]` = 23 timers | STALE | The flag exists (`origin/main`, line 508) and `HOST_TIMERS[psicopompo]` declares exactly 23 names — but the host runs **25** enabled `hl-*.timer`: `hl-kuma-backup` and `hl-ntfy-metrics` are enabled and **not** declared, so a by-the-book rebuild drops them without a word. The quoted receipt `unchanged=90` also no longer matches the 75 unit files now in `provisioning/systemd/`. |
| S39 | Not covered by the installer: `hl-arandu-sync` drop-in, `hl-wol-relay`, `hl-infer` | STALE | Drop-in exists (`/etc/systemd/system/hl-arandu-sync.service.d/hub-repo.conf`); `hl-infer` is enabled. `hl-wol-relay.service` exists and is **enabled**, and the runbook gives neither its source nor a restore step. |

## 3. Backup circuit

| # | Step | Verdict | Evidence |
|---|---|---|---|
| S40 | NAS mounted — `findmnt /mnt/BACKUP` | VALID | `/dev/sda1 … subvolid=5` at `/mnt/BACKUP`. |
| S41 | `hl-config-backup.service` → `config-backup-psicopompo-last-ok` | VALID | Stamp 2026-12-04 05:00 (13.8 h); `RequiresMountsFor=/mnt/BACKUP` confirmed. |
| S42 | `hl-configs-git-push.service` → `configs-git-push-last-ok` | VALID | Stamp 2026-12-04 05:59 (12.8 h). |
| S43 | `hl-restic-configs-backup.service` → `restic-configs-last-ok` | VALID | Stamp 2026-12-04 05:53 (12.9 h). |
| S44 | `hl-etckeeper-push.service` — no stamp, check the bare repo HEAD | VALID | `/mnt/BACKUP/repos/git/etckeeper-psicopompo.git` present; unit enabled with `RequiresMountsFor=/mnt/BACKUP`. |
| S45 | `hl-agentic-ai-backup.service` → `agentic-ai-backup-last-ok` | VALID | Stamp 2026-12-04 05:20 (13.4 h); `/mnt/BACKUP/agentic-ai-server-psicopompo` present. |
| S46 | `hl-rclone-gdrive-backup.service` → `rclone-gdrive-last-ok`, off-site last | VALID | Stamp 2026-12-04 09:28 (9.3 h); `rclone about gdrive:` answers. |

## 4. Post-rebuild verification

| # | Step | Verdict | Evidence |
|---|---|---|---|
| S47 | `tailscale status` online; `tailscale ping psicopompo` answers | VALID | `ssh kavure tailscale ping -c 1 psicopompo` → `pong … in 3ms`. |
| S48 | From clients: NFS mounts are `nfs` and writable as uid 1000 | VALID | All 12 kavure mountpoints are `nfs4` with `soft`; server-side `all_squash` to 1000. Writability itself not exercised (read-only rule). |
| S49 | `docker node ls` shows psicopompo `Ready`, `role=gpu` | BROKEN | `docker node ls` on kavure → Psicopompo `Ready`; no `role=gpu` anywhere. The acceptance item fails on a correct live host. |
| S50 | `docker ps` healthy; registry answers on `100.82.51.112:5000` | VALID | 8/8 containers `Up … (healthy)`; `ss -ltn` → `100.82.51.112:5000`. |
| S51 | Every stamp younger than 26 h and Prometheus `BackupNotRun` silent | UNTESTABLE | All five stamps are < 14 h, but `100.124.146.77:9090/api/v1/alerts` is refused, so the alert half cannot be read from here. |
| S52 | `stenio --health` reports the backup chain **Intact** | VALID | "Backup Chain & NAS Integrity": every path `Intact`, `git push (GitHub) - SYNCED`. |
| S53 | Vault present and `stenio --scope homelab` passes (0 errors) | BROKEN | Vault present, but `stenio --scope homelab` → **`2 error(s), 186 warning(s)`**, e.g. `DOC-BACKLOG-OUTSIDE-ENGINE` at line 1 of the GB queue file (`backlog-archive.md`, under `governance/`). The acceptance item is red today for reasons unrelated to a rebuild. |
| S54 | Off-site: `rclone about gdrive:` works and the stamp is fresh | VALID | 5 TiB / 1.395 TiB used; stamp 2026-12-04 09:28. |

## What stops the runbook from being executable today

Ordered by severity — the first two would cost data, the rest cost time or credibility.

1. **The timer list was short of the live host — closed 2026-12-06 (HB-133).** `HOST_TIMERS[psicopompo]` in `install-homelab-tools.sh` named 23 timers while the host ran 26: `hl-kuma-backup.timer` (Uptime-Kuma database), `hl-lesson-harvest.timer` and `hl-ntfy-metrics.timer` were enabled and **undeclared**, so a rebuild that follows §2.6 finished "green" — `PASS unchanged=… differs=0 timers=23` — while three jobs that exist today were simply absent afterwards. The three units now live in `provisioning/systemd/hosts/psicopompo/`, the three timers are in `HOST_TIMERS`, and `--units` on the live host prints `timers=26`. Kavure (`hl-autopilot-watchdog`) and kuaray (`hl-miracena-restore-verify`, `hl-timeshift-hourly`) had the same gap and were closed with it.
2. **The secrets step cannot start where the runbook says.** §2.4.1 decrypts `mnemocine/secrets.enc.env` "on a host holding an age key (kavure)". Kavure has `sops` and the key, but no vault clone (`~/agentic-ai` does not exist) and no documented path to the store; the only reachable copy is on the host you just lost. Add the fetch (NAS `configs-homelab`, GitHub, or `gdrive:`) or state that the vault must be restored first.
3. **`role=gpu` is asserted as fact and is gone.** The node has no labels and no Swarm service is constrained by `node.labels.role==gpu`. §2.5.3 would add a label nobody reads, and §4's `docker node ls … role=gpu` check would fail on a *correct* rebuild — the worst kind of false negative in a recovery drill. Re-check whether the constraint was retired with the GPU services before keeping the step.
4. **The §4 gate `stenio --scope homelab` = 0 errors is unattainable today** (2 errors, one of them `DOC-BACKLOG-OUTSIDE-ENGINE` on the GB queue file). A rebuild would end with a red acceptance line caused by vault drift, not by the rebuild. Either fix the drift before the drill or split the check into "rebuild-owned" and "pre-existing".
5. **The client verification command points at a path no client mounts.** `/mnt/nas` does not exist on kavure; the mounts are `/srv/backup-configs`, `/srv/backup-gitrepos`, `/srv/data/*`. §2.3.3 as written proves nothing.
6. **`hl-wol-relay.service` has no restore path.** It exists and is enabled on psicopompo, and the runbook only says it "belongs to KURURU-TAB3LITE-LINUX". After a rebuild it is simply gone — and WoL is the only way back into a host that is off.
7. **The workstation clone of MNEMOCINE-OPS is 49 commits behind `origin/main`.** `--units`, `hosts/psicopompo/` and `inject-secrets` exist upstream but not in `/mnt/NVME_PCI/homelab/mnemocine-ops`. A drill run from this checkout fails at §2.4 and §2.6 for a reason that has nothing to do with the runbook; the runbook should say "clone fresh, do not reuse the checkout".
8. **The NFS export description is stale in two directions:** the client list grew (ybytu, ybyra) and the scope is not tailnet-only (`/etc/exports:36` exports to `192.168.3.200`). Restoring the golden file is safe — it is byte-identical to the live one — but the prose misdescribes what it restores.
9. **Counts and inventory lag the host:** "~49 `hl-*` units" (91 files / 52 loaded), "three data filesystems" (four), the `/mnt/SSD_SATA` row with a blank Device (it is `/dev/sdb1`), and the receipt `unchanged=90` (75 unit files today).
10. **The off-site freshness witness cannot be read from here.** Prometheus is not on `:9090` at kavure; §4's `BackupNotRun` half needs the real endpoint written down, otherwise the check silently degrades to "the stamp looked fresh".
11. **No agent can rehearse past §2.4.** `sops -d` is blocked by `GATE-SECRET` for autonomous workers, which is correct — but it means the drill is inherently a human-at-a-terminal procedure. The runbook should say so, or the monthly drill will keep being "read the document" instead of "run the document".

## What this drill changes in the runbook

The rebuild *order* survives contact with the host: OS and disks, restore source, exports, secrets, Swarm, ops layer and the seven-step backup circuit are all still true, and the golden `/etc/exports` is byte-identical to the live file. Six edits matter — the five defects above plus the `--units` count — and none of them requires redesigning the procedure, only correcting what it claims about today's host.

## Manual checks done by hand (Stenio opportunity)

Deterministic comparisons that no rule covers today, recorded for the engine as **GB-566** (`stenio opportunity add --dry-run`, not written to the queue): the enabled `hl-*.timer` set against `HOST_TIMERS[<host>]` in `install-homelab-tools.sh`. Evidence: 25 enabled, 23 declared, two names missing. Acceptance: a rebuild by the runbook restores every enabled timer, and the drift report names the missing ones.

Checks still performed manually, in order: `fstab`/`blkid` UUID parity; subvolume presence against the table; export list against the prose; `RequiresMountsFor` on the six backup units; health-stamp ages against the 26 h budget; `docker node inspect` labels against §2.5.3 and §4; `HOST_TIMERS` against `systemctl list-unit-files`; MNEMOCINE-OPS `origin/main` against the local checkout for the three files the runbook invokes.

## References

- [`psicopompo-rebuild.md`](psicopompo-rebuild.md) — the runbook under drill
- [`psicopompo-loss.md`](psicopompo-loss.md) — dependency matrix
- [`disaster-recovery.md`](disaster-recovery.md) — unified DR manual
- [`../backups/backup-rituals.md`](../backups/backup-rituals.md) — where the monthly drill lives
- [`../servers/psicopompo.md`](../servers/psicopompo.md) — host manifest
