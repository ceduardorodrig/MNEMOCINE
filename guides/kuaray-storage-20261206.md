---
tags: [homelab, kuaray, storage, server, recovery, log]
date: 2026-12-06
pending: [GB-720]
---

# Kuaray storage: the disk is retired

> [!summary] For the owner
> You answered on 2026-12-06: *"disco morto né, achei que ele já tava aposentado sinceramente... serve só como cópia"*. This note turns that into an executable removal: the SMART verdict below confirms a dying drive and not a cabling or mount accident, and §5 lists every remaining reference so nothing breaks silently.
> **Nothing on it is unique** — the 340 GB was a receive-only mirror of `/mnt/BACKUP` on psicopompo, which is intact at 429 GB, and the 15 GB of torrents and Soulseek downloads are re-downloadable.
> No `fsck`, no rescue, no image: `fsck -y` is not proposed anywhere in this note, because repairing a directory block the drive cannot read destroys it.
> The work left is administrative and physical: one `fstab` line, five compose binds, one Syncthing folder, one unplug at a planned power-off. Rollback is four commands.
> **Executed 2026-12-06 (§7.1):** the `fstab` line, the four media binds and the Syncthing `backup` folder are done and measured, the vault folders still sync (`completion 100`). What is left is the `rm` of the empty stub — refused by the gate, so it is the owner's — and the unplug.

1. [[#1. Decision|Decision]]
2. [[#2. SMART verdict: the drive is dying, not miscalibrated|SMART verdict]]
3. [[#3. Timeline|Timeline]]
4. [[#4. What the read-only fsck says (evidence, not a plan)|Read-only fsck]]
5. [[#5. Everything that still references `/mnt/storage`|What still references it]]
6. [[#6. Why nothing on the disk is unique|Why nothing is unique]]
7. [[#7. Removal procedure|Removal procedure]]
8. [[#8. One-line corrections to make elsewhere|Corrections elsewhere]]
9. [[#9. What stays open|What stays open]]

## 1. Decision

| | |
|---|---|
| **Decision** | Retire `/dev/sdb` (`sdb1`, 1 TB Seagate ST1000LM024). No repair, no recovery attempt. |
| **Taken by** | Owner, 2026-12-06, in his own words: the disk is dead and was already considered retired; what it held "only serves as a copy". |
| **Basis** | 18 unrecoverable pending sectors stable for 21 days, 1 729 ATA errors, four self-tests ending in read failure, and a filesystem that fails at the same block it failed at on 2026-11-15. |
| **Not done** | Nothing was written to the disk during this investigation: `smartctl -a` and `fsck -n` only. The disk is still attached and still unmounted. |
| **Still to execute** | §7 (removal) and §8 (the one-line `fstab` change). Done 2026-12-06 for steps 1–7 and §8 — see §7.1. Remaining: §7 step 7's `rm` of the empty stub (the gate refused it) and step 8, the physical unplug. |

## 2. SMART verdict: the drive is dying, not miscalibrated

`smartctl -a /dev/sdb`, 2026-12-06 14:45 BRT, `smartmontools 7.4-2build1` already installed. Exit status 192 — bit 6 (error log has records) plus bit 7 (self-test log has errors); bit 3, "disk is failing", is **not** set, which is exactly why nobody was ever paged.

| Attribute | ID | Raw value | What it says |
|---|---|---|---|
| Reallocated_Sector_Ct | 5 | **0** | Not one spare sector was ever assigned. The drive has no remapping left to do |
| Current_Pending_Sector | 197 | **18** | 18 sectors read as unreadable, unchanged from 2026-11-27 to today |
| Offline_Uncorrectable | 198 | **0** | The 18 are not reclassified yet — they simply cannot be read or moved |
| UDMA_CRC_Error_Count | 199 | 59 | Cable-side noise, 0.03 % of the ATA error count — see the falsification below |
| ATA Error Count | — | **1 729** | 1 725 of them older than the five-record log window |
| Power_On_Hours | 9 | **21 941** | 2.50 years of continuous spin |
| Load_Cycle_Count | 193 | **202 499** | Heads parked 202 thousand times — the wear that kills 2.5" drives |
| Start_Stop_Count | 4 | 12 399 | — |
| Power_Cycle_Count | 12 | 4 972 | — |
| Temperature_Celsius | 194 | 39 °C now, max 51 | Within range; heat is not the cause |
| Raw_Read_Error_Rate | 1 | 11 981 | Vendor-encoded read retries |
| Multi_Zone_Error_Rate | 200 | 15 758 | Same family |
| Overall-health self-assessment | — | **PASSED** | Misleading, not reassuring: the thresholds ignore "reallocation failed" |

| Self-test log | Result | Hour | LBA |
|---|---|---|---|
| #1 Short offline | Completed without error | 18 116 | — |
| #2 Short offline | **Completed: read failure** | 18 116 | 1 229 023 997 |
| #3 Extended offline | Interrupted (host reset) | 18 116 | — |
| #4 Short offline | **Completed: read failure** | 18 116 | 1 229 023 994 |
| #5 Short offline | **Completed: read failure** | 18 115 | 1 229 023 993 |
| #6 / #7 Short offline | **Completed: read failure** | 18 115 | 1 229 023 992 |

The first stored failure is at hour 18 115; the disk now reads 21 941, a gap of 3 826 hours (about 159 days). The drive has been limping since roughly the end of June 2026, which is what the `MBR partition starting at LBA 2048` workaround in `fstab` was papering over.

**Why this is the platter and not the cable, the controller or a mount accident.** A cable or controller fault shows up as UDMA CRC errors and link resets at random addresses; here 59 CRC errors sit against 1 729 ATA errors, the link is trained at 6.0 Gb/s, and the failure lands on the *same* addresses every time: 1 229 023 992 to 997 in the self-tests at hour 18 115, 1 220 610 976 and 1 220 611 056 at the 2026-11-15 boot, and block 152 576 126 (sector 1 220 609 008) both in the boot-time `fsck` and again today — all inside the 62 % band of the platter. A mount "accident" is also excluded by the order of events in §3: the mount did not fail and take the filesystem down with it, the filesystem failed and the mount refused to start on a dependency.

**Why the disk still says PASSED.** Every threshold is expressed as "reallocated sectors above N". With `Reallocated_Sector_Ct` at 0 nothing is counted, and the drive's own message — `Unrecovered read error - auto reallocate failed` — is not a SMART attribute at all, it is a kernel log line. That gap is GB-706 in the governance backlog.

## 3. Timeline

The kernel ring buffer holds only the current boot (2026-11-25 07:58) and carries **zero** `sdb` lines, so the record was reconstructed from the `/var/log/kern.log` and `/var/log/syslog` rotations. Across the retained window there are **931 distinct seconds** with an `sdb` medium-error, `UNC` or I/O-error line, on three days only.

| When (BRT) | Event | Volume |
|---|---|---|
| ~2026-06-30 (hour 18 115) | First stored self-test read failure, LBA 1 229 023 992 | 4 tests |
| 2026-11-12 00:21:47 → 00:2x | The large burst: `Sense Key : Medium Error`, `error: { UNC }`, `Buffer I/O error on dev sdb` around sector 32 | 200 medium errors, 488 UNC lines, 892 distinct seconds |
| 2026-11-15 19:51:26 | Boot; `sdb` attaches, first reads fail with `Unrecovered read error - auto reallocate failed` | 30 records in 2 s |
| 2026-11-15 19:51:40 | `fsck`: `Error reading block 152576126` → `UNEXPECTED INCONSISTENCY; RUN fsck MANUALLY` → `exit status 4` → `Dependency failed for mnt-storage.mount` | 1 |
| 2026-11-17 00:34:13 | Syncthing sets the `backup` folder to `state: error`, `folder path missing` | 1 |
| 2026-11-15 → 2026-12-06 | `smartd` prints "18 Currently unreadable (pending) sectors" every 30 minutes; nothing consumes it | ~1 008 lines |
| 2026-12-06 14:45:43–50 | This investigation's `fsck -n` reproduces the failure at LBA 1 220 610 976 and 1 220 611 056 | 3 UNC events |

The 2026-12-06 entries are the only kernel errors in three weeks and they are mine — reading the disk is what produces them. Nothing has read the **data area** since 2026-11-15 (only `smartd`'s 30-minute SMART poll touches the device), which is also why the damage has not spread.

## 4. What the read-only fsck says (evidence, not a plan)

`fsck -n /dev/sdb1`, run 2026-12-06 14:46, exit **12** (e2fsck bit 4 "uncorrected errors" + bit 8 "operational error"):

```
storage contains a file system with errors, check forced.
Pass 1: Checking inodes, blocks, and sizes
Pass 2: Checking directory structure
Error reading block 152576126 (Input/output error) while reading directory block.  Ignore error? no
Error reading directory block 152576126 (inode 38144608): Input/output error
Continue? no
e2fsck: aborted
storage: ********** WARNING: Filesystem still has errors **********
```

| Point | Reading |
|---|---|
| Superblock | **Readable.** Primary superblock and the full inode/block bitmap (pass 1) came through; `blkid` still reports UUID `c3a9e8fe-5842-4398-bfc0-e499f0102685` |
| Where it stops | Pass 2, directory block 152 576 126 (byte ~625 GB, 62.5 % in, inode 38144608) — the same block the 2026-11-15 boot failed on |
| What that means | One directory's contents are unreadable; the rest of the tree was never walked, so a complete file list cannot be produced without mounting |
| Growth | None in 21 days: same block, same error, same failure point |

> [!info] Why this is the end of the forensic line
> Naming the files inside that directory would need a read-only mount (`mount -o ro,noload`) and a walk of 340 GB, which the owner has ruled out. The evidence that matters for the decision — the disk is failing physically, the content is a copy — is already in hand.

## 5. Everything that still references `/mnt/storage`

Nothing serves it to the network: `smbd` and `nfs-server` are inactive on kuaray (Samba retired 2026-10-15) and `/etc/exports` has no storage line. No other host mounts it — psicopompo's `/etc/fstab` has no kuaray entry. That leaves six local references, and **every one of them currently resolves to an empty directory on the SSD** (`/mnt/storage` holds 24 KiB and 0 files), which is why five containers report healthy while their storage is gone.

| # | Reference | Exact line | What happens today | If removed in the wrong order |
|---|---|---|---|---|
| 1 | `/etc/fstab:15` | `UUID=c3a9e8fe-5842-4398-bfc0-e499f0102685 /mnt/storage ext4 defaults,noatime,nofail,errors=continue 0 2` | **Before §7.1:** `mnt-storage.mount` inactive and `systemd-fsck@…c3a9e8fe…` failed; with the line commented the unit is not generated at all (2026-12-06) and `nofail` keeps the boot clean | Leaving it makes systemd attempt the mount again on the next boot and re-arm the failed fsck unit |
| 2 | `lidarr/compose.yml:22-23` | `/mnt/storage/data/torrents`, `/mnt/storage/data/downloads/soulseek` | Running; imports read an empty directory. **Music library is unaffected** (NFS `/mnt/nas/media/music`) | — |
| 3 | `transmission/compose.yml:24` | `/mnt/storage/data/torrents` | Running; a new download would land on the system SSD (152 GB free) | — |
| 4 | `slskd/compose.yml:22` | `/mnt/storage/data/downloads/soulseek` | Running, logged in to Soulseek; downloads land on the SSD | — |
| 5 | `soularr/compose.yml:25` | `/mnt/storage/data/downloads/soulseek` | Running; nothing to import | — |
| 6 | `syncthing/compose.yml:22` | `/mnt/storage:/mnt/storage` | `folder "backup"`: `state: error`, `folder path missing` since 2026-11-17; it still believes 340.4 GB is local and needs 76.1 GB it will never pull | **Do not stop Syncthing.** It also carries the vault (`/home/kuaray/agentic-ai`); remove only the one folder |
| 7 | `syncthing` config `<folder id="backup">` | path `/mnt/storage/backup`, `receiveonly` | Frozen since 2026-11-15 | Re-adding it later re-creates the error, not the data |
| 8 | `/etc/samba/smb.casa.conf:5` | `path = /mnt/storage` | Dead config: `smbd` inactive since 2026-10-15 | Harmless if left; a future Samba start would export an empty directory |

> [!warning] The ordering trap that caused this incident
> Docker creates a missing bind source as `root:root` and starts the container anyway. That is exactly how five services have been "running" against an empty SSD directory since 2026-11-15. Change or remove the compose binds **before** you delete `/mnt/storage`, or the stub comes back and the silence repeats.

## 6. Why nothing on the disk is unique

| Content | Size | Unique? |
|---|---|---|
| `/mnt/storage/backup` — Syncthing `backup`, **receive-only** | 340.4 GB local (global 368.8 GB) | **No.** Source is `/mnt/BACKUP` on psicopompo (`sendreceive`, folder id and device IDs match), 429 GB present and healthy |
| `/mnt/storage/data/torrents` | 2.2 GB at 2026-10-30 | **No.** Re-downloadable |
| `/mnt/storage/data/downloads/soulseek` | 13 GB at 2026-10-30 | **No.** Re-downloadable |
| `/mnt/storage/data/media/music` | — | **No.** Old NFS mountpoint; the library moved to `/mnt/nas/media/music` on 2026-08-28 and Lidarr reads it there |

Receive-only means the mirror never held a file the NAS never had, so there is no original work on this disk. The single theoretical exception is a file that the owner deleted **on the NAS between 2026-11-15 and today**, whose older copy the frozen mirror still holds — that is a pruned backup generation, not a source of truth, and it does not change the answer.

> [!tip] What the retirement actually costs
> Not data — a **copy**. `/mnt/BACKUP` is 429 GB on one disk (`/dev/sda1`, 50 % used) and kuaray's disk was its second copy. After the unplug that set is single-copy until the off-site in `backups/strategy.md` §Pending item 1 (rclone to Google Drive) exists.

## 7. Removal procedure

Run on kuaray, as root, in this order. Steps 1–7 are reversible; step 8 is the physical one.

```bash
# 1. keep a rollback copy of the only file that changes on the host
sudo cp -a /etc/fstab /etc/fstab.bak-20261206

# 2. comment the storage line with its reason (surgical, keeps the original text)
sudo sd '^(UUID=c3a9e8fe-5842-4398-bfc0-e499f0102685\s+/mnt/storage\s.*)$' \
  '# retired 2026-12-06, dying disk, see agentic-ai/mnemocine/guides/kuaray-storage-20261206.md\n#$1' /etc/fstab
delta /etc/fstab.bak-20261206 /etc/fstab

# 3. let systemd forget the failed units
sudo systemctl daemon-reload
sudo systemctl reset-failed 'systemd-fsck@dev-disk-by*x2duuid-c3a9e8fe*.service' mnt-storage.mount
systemctl --failed | rg c3a9e8fe || echo "no storage unit left failed"

# 4. stop the media chain, dependants first
cd /home/kuaray/homelab
docker compose -f soularr/compose.yml down
docker compose -f slskd/compose.yml down
docker compose -f transmission/compose.yml down
docker compose -f lidarr/compose.yml down

# 5. Syncthing: remove ONLY the backup folder, keep the vault folders
#    GUI http://127.0.0.1:8384 -> folder "backup" -> Remove (do not "delete files")
#    then drop line 22 (/mnt/storage:/mnt/storage) from syncthing/compose.yml
docker compose -f syncthing/compose.yml up -d
docker logs --tail 20 syncthing | rg -i "agentic-ai|folder"     # vault folders still listed

# 6. confirm the host is clean before touching hardware
systemctl --failed | rg -i "fsck|storage" || echo clean
lsblk -o NAME,MOUNTPOINT | rg sdb                                  # present, unmounted

# 7. leave /mnt/storage in place as an empty directory for one boot,
#    then remove it with the disk gone:  sudo rm -rf /mnt/storage

# 8. physical, at a planned power-off (kuaray has no battery — HB-113):
#    shut down, unplug SATA data + power, and inspect the cable end (59 CRC errors)
```

**Rollback (before step 8):**

```bash
sudo cp -a /etc/fstab.bak-20261206 /etc/fstab && sudo systemctl daemon-reload
cd /home/kuaray/homelab
docker compose -f lidarr/compose.yml up -d && docker compose -f transmission/compose.yml up -d \
  && docker compose -f slskd/compose.yml up -d && docker compose -f soularr/compose.yml up -d
# re-add the Syncthing folder "backup" at /mnt/storage/backup (it will return to state: error)
```

Rollback after step 8 means reconnecting the disk — and the mount will fail again for the same reason, which is the point of retiring it.

### 7.1 Execution record (2026-12-06, every line measured on kuaray)

Run in the order of §7, with the stub left in place: steps 1–7 of the procedure are done, step 7's `rm` and step 8 (physical) are not.

| Step | What was run | Proof taken | Rollback |
|---|---|---|---|
| 1 `fstab` | `cp -a /etc/fstab /etc/fstab.bak-20261206`; `sd` prefixed the UUID line with `# retired 2026-12-06: dying disk …` and commented the original text; `daemon-reload`; `reset-failed` on the fsck unit | `delta` shows only those two lines changed; `systemctl status mnt-storage.mount` → `Unit mnt-storage.mount could not be found` (no longer generated); `systemctl --failed` holds no `c3a9e8fe` unit; `findmnt --verify` exit 0 | `cp -a /etc/fstab.bak-20261206 /etc/fstab && systemctl daemon-reload` |
| 2 binds (before any deletion) | `mkdir -p /srv/media/{torrents,downloads/soulseek}` (1000:1000); `sd` on the four `compose.yml` (backups `compose.yml.bak-20261206-storage`); `docker compose config --quiet`; `up -d` | all four healthy after recreation; `docker inspect` mounts `/srv/media/…` and no `/mnt/storage`; line counts unchanged (26/29/25/28) | `cp compose.yml.bak-20261206-storage compose.yml` per project, then `up -d` |
| 3 Syncthing | `DELETE /rest/config/folders/backup` → HTTP 200; `sd` removed the `/mnt/storage:/mnt/storage` bind; `config --quiet`; one `up -d` (one restart, never a stop) | container healthy with mounts `/DATA`, `/agentic-ai`, `/default`, `/config`; `agentic-ai` `completion 100`, `needBytes 0`, `lastScan` 15:50:40, `localBytes` 1 677 914 863 → 1 677 915 645 over 20 s; psicopompo connected `192.168.3.100:22000` | restore `compose.yml.bak-20261206-storage` and re-add the folder in the GUI; it returns to `state: error` |
| 4 stop | `compose stop` soularr → slskd → transmission → lidarr | `Exited (143)` then `(0)`; `docker inspect` `Running=false`, policy `unless-stopped` | `up -d` per project |
| 5 stub | none — `rm` refused | `mountpoint /mnt/storage` → not a mountpoint, rc 32; `find` lists four empty dirs; no live container or unit names the path | — |

What the gate refused, verbatim: `stenio gate: unusable signer file, nothing in it is believed: /etc/stenio/owner-signers.toml: Permission denied (os error 13)` — returned for both `rm -rf /mnt/storage` and `rmdir /mnt/storage/data/torrents`, because the hook runs as `edu` and the signer file is `600 root:root` with `enforce = true`. That is a trust-anchor failure, not a judgement of this path, and no agent verb lifts it: the deletion stays with the owner (see §9).

Leftover: psicopompo still lists Kuaray under its own `backup` folder, so kuaray logs `INFO: Unexpected folder "backup" …` once per reconnect (`/rest/system/error` is `null`). `/mnt/BACKUP` reads 429 GB of 932 GB, unchanged.

## How to verify this worked

The outcome is "nothing live names the dead disk". One command, from psicopompo:

```fish
ssh root@kuaray 'rg -c "/mnt/storage" /home/kuaray/homelab -g "*.yml"; systemctl status mnt-storage.mount 2>&1 | head -1'
```

Expected (2026-12-06 19:00 -03): **no** line from `rg` (no compose bind left) and then `Unit mnt-storage.mount could not be found.` — the unit the commented `fstab` line used to generate is gone. `/etc/fstab` still carries the retirement comment and the commented UUID at lines 13–15 as the record; that is the intended state, not a miss.

The disk half is `ssh root@kuaray 'lsblk -o NAME,MOUNTPOINT | rg sdb'` → `sdb` present with an empty `MOUNTPOINT`, since the unplug is still the owner's step 8.

## 8. One-line corrections to make elsewhere

| File | Line | Change |
|---|---|---|
| `/etc/fstab` (kuaray) | 15 | Prefix the UUID line with `# retired 2026-12-06, dying disk, see …kuaray-storage-20261206.md` — step 2 above. **Done 2026-12-06** (`/etc/fstab.bak-20261206` holds the original) |
| `mnemocine/services-catalog.md` | 143 | Replace the warning with the retirement decision and this note as the reference. **Done 2026-12-06** — the warning keeps the verdict and adds the executed state |
| `mnemocine/servers/kuaray.md` | §Storage Architecture | Point the disk bullets at this note and record the 2026-12-06 decision. **Done 2026-12-06** — the hardware row, `sdb1`, the executed record and the psicopompo leftover |

## 9. What stays open

- [ ] **HB-155** — the fsck window reserved for Sunday 04:00 is moot; close it as superseded by this decision.
- [ ] **`rm` of the empty stub** — `sudo rm -rf /mnt/storage` on kuaray is the owner's: `GATE-DESTROY` refused it for the agent twice (`rm -rf`, then `rmdir`) because `/etc/stenio/owner-signers.toml` is `600 root:root` and the hook runs as `edu`. Nothing references the path any more, so it can wait for the unplug.
- [ ] **psicopompo's `backup` folder** still lists Kuaray under `Share With`; the only symptom is `INFO: Unexpected folder "backup"` once per reconnect. Removing Kuaray there silences it, leaving it means a replacement disk only needs `up -d`.
- [ ] **Replacement** — 1 TB 2.5" SATA if the second copy is wanted back; otherwise 932 GB less storage on kuaray. The media chain now writes to `/srv/media` on the SSD (151 GB free), which is where downloads land today anyway.
- [ ] **Off-site** — `/mnt/BACKUP` is single-copy after the unplug; rclone to Google Drive is the only thing that closes it.
- [ ] **GB-706** — the missing rule is why 1 008 smartd lines in 21 days raised nothing.

## Sources

- `ssh root@kuaray smartctl -a /dev/sdb` → attributes, self-test log, ATA error count, exit 192 (2026-12-06 14:45)
- `ssh root@kuaray fsck -n /dev/sdb1` → exit 12, block 152576126 (2026-12-06 14:46)
- `/var/log/syslog.3.gz` → `2026-11-15T19:51:40` `UNEXPECTED INCONSISTENCY`, `fsck failed with exit status 4`, `Dependency failed for mnt-storage.mount`
- `/var/log/kern.log{,.1,.2.gz,.3.gz,.4.gz}` → 931 distinct seconds with `sdb` medium/UNC records; `dmesg` for the current boot → 0
- `/etc/fstab:15` (was `:14` before the 2026-12-06 comment was inserted above it) → the `nofail,errors=continue` line quoted above
- `docker inspect` over all containers on kuaray → the five bind mounts in §5
- Syncthing API `/rest/db/status?folder=backup` on kuaray → `state: error`, `folder path missing`, 340.4 GB local / 368.8 GB global
- `/home/edu/.local/state/syncthing/config.xml:53` on psicopompo → `folder id="backup" path="/mnt/BACKUP" type="sendreceive"`
- [`../network/kuaray-decoupling-plan.md`](../network/kuaray-decoupling-plan.md) §3 H2 → the mirror is retired by decision of 2026-10-30
- [`../backups/strategy.md`](../backups/strategy.md) → `/mnt/BACKUP` is the canonical target; kuaray's disk is not a backup destination
- [`fleet-verification-20261205.md`](fleet-verification-20261205.md) D1 → the finding that started this; GB-706 in [`../../governance/backlog.md`](../../governance/backlog.md) → the missing rule

## Reactivation 2026-12-20

Owner decision: the music stack stopped in step 4 is back. `docker compose -f /home/kuaray/homelab/{lidarr,slskd,transmission}/compose.yml up -d` on kuaray; 15 s later all three reported `Up (healthy)` next to the still-running `prowlarr`, with 3.1 GiB of memory available. The binds already point at `/srv/media` (step 2), so nothing else changed. **Soularr stays stopped** until HB-059 (container to LAN egress) is resolved, because it is the one that reached `192.168.3.1:80`.
