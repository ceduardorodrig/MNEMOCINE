---
tags: [homelab, recovery, backup, checklist]
---

# Disaster Recovery — Mnemocine

> **Unified** recovery playbook (supersedes legacy `*-disaster-recovery.md` and `playbook.md` documents).  
> **Restoration Sources:** Central NAS Mirror · restic · GitHub Private Mirror `mnemocine` · rclone→Drive · etckeeper · snapper · Syncthing.  
> **Golden Rule:** A backup that has never been restored does not exist → **monthly drills** (`backups/backup-rituals.md`).

> **Executable rewrite — 2026-12-06.** Every command below carries one of three marks:
> **`proved 2026-12-06`** (run read-only or with `--dry-run`, from psicopompo, that day),
> **`unproven`** (the path exists, but the write needs a real restore) or **`owner-only`**
> (console/ISO access, a private credential or private-key material). The rewrite itself was
> read-only: nothing was restored, Syncthing was not stopped, and `/mnt/BACKUP` was only read.
>
> **Re-executed 2026-12-06, 19:00–19:10.** Every mark below was run again from psicopompo and now
> carries the number it produced that time. Where a count drifted from the first rewrite it says so.

## 1. Restoration Sources

| Source | Target Restored | Location |
|---|---|---|
| **Central NAS Mirror** | Configurations and Docker Compose stacks across all nodes | `/mnt/BACKUP/configs-homelab/{host}/` |
| **restic** | Versioned configuration history + Obsidian vault | `/mnt/BACKUP/repos/restic/configs` (`--insecure-no-password`) |
| **git GitHub `MNEMOCINE-CONFIGS`** | Declarative configuration history (daily push of the NAS mirror) | Private repository `ceduardorodrig/MNEMOCINE-CONFIGS` (`MNEMOCINE` is the **public** documentation repo) |
| **rclone → Google Drive** | **Off-Site Storage** — Full mirror of `/mnt/BACKUP` | `BACKUP MNEMOCINE` directory |
| **etckeeper** | System `/etc` configurations per node | Bare git repositories at `/mnt/BACKUP/repos/git/etckeeper-{host}.git` |
| **snapper** | Btrfs timeline snapshots on psicopompo | Configs `nvme`/`backup`/`hdd`/`root` |
| **Syncthing** | Vault + `backup` mirror | kuaray (receive-only) |

## 2. Generic Host Recovery Procedure

Run on the host being rebuilt, as `{user}`; use `sudo` only where shown. `{host}` is the hostname.

1. **OS Installation & Container Engine Setup** (see host role in Section 4). **owner-only** — console/ISO, no command.
2. **Restore Configurations & Compose Files.**

   ```bash
   git clone https://github.com/ceduardorodrig/MNEMOCINE-CONFIGS "/home/{user}/homelab"
   ```
   **owner-only** — the repository is private (`gh repo view … --json visibility` → `"PRIVATE"`, 2026-12-06); it needs the owner's GitHub credential. Without it, copy `configs-homelab/{host}/` from the NAS mirror instead (Section 3.2).

   ```bash
   sudo git clone --no-checkout /srv/backup-gitrepos/etckeeper-{host}.git /root/etckeeper-{host}
   sudo git -C /root/etckeeper-{host} --work-tree=/etc checkout -f
   ```
   Clone path **proved 2026-12-06** (re-run 19:03 on kuaray and on the NAS side): `/srv/backup-gitrepos` is the nfs4 mount of `100.82.51.112:/mnt/BACKUP/repos/git`, it holds `etckeeper-{kavure,kuaray,psicopompo,ybyra,ybytu}.git` (the same five also sit at `/mnt/BACKUP/repos/git/` on psicopompo), the repository is bare (`rev-parse --is-bare-repository` → `true`) and its tree lists `/etc` entries (`.etckeeper`, `ImageMagick-7`, `NetworkManager` — corrected: not `ImageMagick-6`). The `checkout -f` mechanics are **proved 2026-12-06**: the same command with `--work-tree=<scratch>` and `-c core.bare=false` exited 0 and materialised 2,047 files. Checkout **into `/etc` is unproven** — it overwrites tracked files, leaves untracked ones in place, and needs a rebuilt host.
3. **Launch Containers:**

   ```bash
   for d in /home/{user}/homelab/*/; do (cd "$d" && docker compose up -d); done
   ```
   **proved 2026-12-06** (`bash -n` exit 0, and `docker compose config -q` exited 0 in all six `/home/edu/homelab/*/` stacks). Starting the stacks is **unproven** — it creates and replaces containers.
4. **Restore Persistent Volumes:**

   ```bash
   restic -r /mnt/BACKUP/repos/restic/configs --insecure-no-password snapshots --latest 1
   sudo restic -r /mnt/BACKUP/repos/restic/configs --insecure-no-password restore latest --target /
   ```
   The snapshot listing is **proved 2026-12-06** (re-run 19:05: 2 snapshots; latest `43d427d0`, 2026-12-06 05:40, paths `agentic-ai-server-psicopompo`, `configs-homelab`, `secrets-escrow`, 71.729 GiB). `restore latest --dry-run` is **proved 2026-12-06** (exit 0; it would restore 114.054 files/dirs, 71.729 GiB in 5 s and wrote nothing — the target directory was never created). The restore itself is **unproven**: it writes the filesystem, so only a drill that writes into a scratch target and compares proves it. Off-box NFS targets are mounted by their own units — nothing to restore.
5. **Verify Operational Health** (Section 5).

## 3. Order of Recovery (Cross-Node Dependencies)

> **psicopompo RESTORED FIRST** — Operates as the Tailnet NAS / central backup repository. Remaining nodes depend on its NFS exports.

### Total Loss of Psicopompo (Including `/mnt/BACKUP`)
> **Step-by-step rebuild (order, NFS, Swarm, ops layer, backup-circuit restart, verification):**
> [`psicopompo-rebuild.md`](psicopompo-rebuild.md) (2026-10-30, completed from a blank disk 2026-12-10; never rehearsed yet). Read its **single points of failure** section first. The sketch below is the summary.

The recovery path pivots to **rclone off-site storage** (Google Drive `BACKUP MNEMOCINE`):

1. **Rebuild psicopompo** (OS + NFS daemons + Docker). **owner-only** — console/ISO; full procedure in [`psicopompo-rebuild.md`](psicopompo-rebuild.md).
2. **Retrieve the off-site backup:**

   ```bash
   rclone about gdrive:
   rclone sync "gdrive:BACKUP MNEMOCINE" /mnt/BACKUP
   ```
   `rclone about` **proved 2026-12-06** (re-run 19:05: 5 TiB total, 1.449 TiB used, 3.152 TiB free, 800.602 MiB trashed, 409.359 GiB other). The `sync` is **unproven** — it writes `/mnt/BACKUP` and needs the GDrive remote.
3. **Re-export NFS shares:**

   ```bash
   sudo install -m 644 /mnt/BACKUP/configs-homelab/psicopompo/golden/etc/exports /etc/exports
   sudo exportfs -arv
   ```
   The golden file is byte-identical to the live `/etc/exports` (`diff -q` → exit 0, **proved 2026-12-06**, re-checked 19:05); `sudo exportfs -v` printed the live table (media, `configs-homelab`, `repos/git`, game servers). `exportfs -arv` is **unproven** — it changes kernel state.
4. **Restore the Obsidian vault.** The backup is the source, the live path is the destination, and `--delete` makes them identical. The exclusions are the ones `agentic-ai-backup` applies (`/usr/local/bin/agentic-ai-backup`, lines 14–17), so the count compares like with like. Run the `systemctl --user` lines as the vault's owner (`edu`); `sudo` only for `rsync`, which restores ownership.

   ```bash
   set -euo pipefail
   SRC=/mnt/BACKUP/agentic-ai-server-psicopompo/agentic-ai
   DST=/mnt/NVME_PCI/agentic-ai
   EXC=(--exclude .smart-env --exclude '.SMART CHATS' --exclude .venv --exclude .stversions \
        --exclude .git --exclude node_modules --exclude .cache --exclude .obsidian/workspace.json)

   systemctl --user stop syncthing
   test "$(systemctl --user is-active syncthing)" = inactive || { echo "syncthing still active"; exit 1; }
   sudo rsync -aHAX --delete --numeric-ids "${EXC[@]}" "$SRC"/ "$DST"/

   # file-count check against the source (portable find: the rebuilt host may not have fd yet)
   count() { find "$1" -type f -not -path '*/.smart-env/*' -not -path '*/.SMART CHATS/*' \
       -not -path '*/.venv/*' -not -path '*/.stversions/*' -not -path '*/.git/*' \
       -not -path '*/node_modules/*' -not -path '*/.cache/*' \
       -not -path '*/.obsidian/workspace.json' | wc -l; }
   src=$(count "$SRC"); dst=$(count "$DST")
   test "$src" -eq "$dst" && echo "vault OK: $src files" || { echo "MISMATCH src=$src dst=$dst"; exit 1; }

   systemctl --user start syncthing
   ```
   **proved 2026-12-06** by dry run (re-run 19:02, 6,4 s): `rsync -an --delete --stats …` exited 0 and reported `Number of files: 64.143 (reg: 60.706, dir: 3.437)`, 1,044 to create (1.040 reg + 4 dir) and 1,092 to delete (1.078 reg + 14 dir), 51.778.057.722 B on the source — it reads both sides and would reconcile today's 60.744-file vault to the backup's 60.706. (The first run of the day counted 60.743 files and 1.090 deletions; the vault grows while agents work because `.gate-audit/` — 18 entries at 19:06 — lives inside it and the exclude list does not cover it.) The `stop` was **not** run (forbidden): `syncthing.service` is a **user** unit (`FragmentPath=/usr/lib/systemd/user/syncthing.service`, `enabled`, `active`, MainPID 1080) and no system-level `syncthing.service` exists; the inactivity guard `test "$(systemctl --user is-active syncthing)" = inactive` **would fail today** — correctly, it only passes after a real stop. The write is **unproven**.
   ⚠️ `--delete` removes everything created after the last backup. Run this only on the rebuilt host, and leave Syncthing stopped until the count passes. If `rsync` or the count fails, `set -e` leaves Syncthing stopped by design — fix the cause and rerun; do not start it over a mismatched vault.
5. **Restore the credentials — only after the vault exists.** The SOPS store is `mnemocine/secrets.enc.env` *inside the vault* (30,062 B, **proved 2026-12-06**), so step 4 must finish first: the injector reads that exact path. When psicopompo is the host lost, the surviving age key is **kavure's** (`/home/kavure/.config/sops/age/keys.txt`, 189 B, `0600 kavure`; **2nd recipient since 2026-10-13**; `sops` and `age` installed there — all checked 2026-12-06, re-checked 19:06: `stat` → `189 600 kavure`, both binaries present).

   ```bash
   # 5a. the age key, from kavure — private-key material, owner-only
   ssh kavure 'sudo cat /home/kavure/.config/sops/age/keys.txt' \
     | (umask 077; mkdir -p ~/.config/sops/age; cat > ~/.config/sops/age/keys.txt)

   # 5b. the store is in the restored vault; prove it decrypts without printing a value
   cd /mnt/NVME_PCI/agentic-ai
   sops -d mnemocine/secrets.enc.env | wc -l

   # 5c. the versioned injector (private repo MNEMOCINE-OPS), dry run first
   git clone https://github.com/ceduardorodrig/MNEMOCINE-OPS /home/edu/homelab/mnemocine-ops
   /home/edu/homelab/mnemocine-ops/provisioning/scripts/inject-secrets --dry-run
   /home/edu/homelab/mnemocine-ops/provisioning/scripts/inject-secrets
   ```
   5a **owner-only** (moves the private key; it must never reach a terminal, a log or a chat). 5b **proved 2026-12-06** (`sops -d … | wc -l` → `174`, exit 0; re-run 19:04 → `174` again; store 30.062 B). Agents: the gate allows `sops -d … | wc -l` but denies a bare `sops -d …` and any redirect to a file (`GATE-SECRET`) — keep the pipe, print no value. 5c path **proved**: `git ls-tree origin/main` lists `provisioning/scripts/inject-secrets` (blob `e745e3c`; landed in `e2032a9`, PR #30; `origin/main` at `31d70e1`, 2026-12-02). `--dry-run` **proved 2026-12-06** (re-run 19:04 from the existing checkout `/mnt/NVME_PCI/homelab/mnemocine-ops-hb133`, worktree identical to `origin/main`): exit 0, printed `== kuaray ==`, `== kavure ==`, `== ybytu ==`, `== psicopompo ==`, no value; 2 targets would change (`transmission` `rpc-password`, rclone `token`), the rest `UNCHANGED`. Two findings from that run: the page's clone path `/home/edu/homelab/mnemocine-ops` does not exist on psicopompo (the clone is **owner-only**, private repo); and both **ybytu** CrowdSec files report `MISSING` — that host no longer has `homelab/crowdsec/config/` where the tool expects it, so those two entries restore nothing until the path is fixed (owner's call). The real injection is **unproven**. The retired `/mnt/NVME_PCI/secrets/inject-secrets.sh` (2026-09-29) still exists on this disk but is not the canonical tool and dies with the host it sits on — do not use it. Run as `edu`, not root: the rclone target is `~edu/.config/rclone/rclone.conf`, and remote hosts are reached over `ssh -o BatchMode=yes`.

   ⚠️ If **both** hosts are lost, the cold copy is the only path: the key is an attachment in the KeePass entry `Mnemocine · SOPS age key (cold)` and the KeePass DB is mirrored to ybytu — recorded as closed 2026-10-13 in [`psicopompo-loss.md`](psicopompo-loss.md) §2 G1 (not re-verified here).

> ⚠️ If Google Drive is unreachable: **Recover via etckeeper and client mirrors** (`/mnt/BACKUP/configs-homelab/*` is the sole surviving mirror — prioritize `psicopompo`, `kavure`, and `kuaray`).

## 4. Node Roles & Specific Restore Tasks

| Host | Node Role | Specific Recovery Focus |
|---|---|---|
| **psicopompo** | NAS/NFS, Obsidian vault, GPU inference workers, build node | Btrfs subvolumes (snapper `nvme`/`backup`), restic, rclone off-site |
| **kavure** | Game servers (Zomboid/Minecraft/Valheim), Swarm sae-core, HA, Pi-hole, Navidrome, Calibre, AioStreams, Comet, Homepage | Composes in `/srv/data/*/compose.yml`; game saves via NFS off-box; media libraries via NFS; Homepage on `:3003` |
| **kuaray** | *arr stack (Lidarr, Prowlarr, Transmission, slskd, Soularr, FlareSolverr), Miracena stack, Syncthing, Vert | Composes in `/home/kuaray/homelab/*/compose.yml`; Miracena PostgreSQL/MariaDB dumps via NFS |

> **Post-Restore Secret Injection (28/08/2026; path corrected 2026-12-06):** API keys for the *arr stack and `secrets.yaml` for Home Assistant reside in the **SOPS store**. After the vault is restored (§3.4) and the age key is in place (§3.5), run `provisioning/scripts/inject-secrets [--dry-run] [--host NAME]` from a clone of the private `MNEMOCINE-OPS` repository — **not** the retired `/mnt/NVME_PCI/secrets/inject-secrets.sh`. Verified 2026-12-06 (re-run 19:04): the file is on `origin/main` (blob `e745e3c`, landed `e2032a9`, PR #30) and `--dry-run` exits 0 printing no value — with the two ybytu CrowdSec targets now `MISSING` (see §3.5). See `guides/secrets-centralizados.md` (which still names the old script; this page is authoritative for recovery).

| Host | Node Role | Specific Recovery Focus |
|---|---|---|
| **ybytu** | DNS (AdGuard), Uptime Kuma, ntfy, changedetection | Composes in `/home/ubuntu/homelab/*/` |
| **ybyra** | Primary Public Edge (sae-edge) | Compose `/home/ubuntu/docker-compose.ybyra.yml` |

## 5. Post-Restore Verification Checklist

Every line is a command; the mark says whether it was executed on 2026-12-06.

- **Containers:** `docker ps --format '{{.Names}}\t{{.Status}}'` — every row `Up … (healthy)`. **proved 2026-12-06** (10 rows; `glances` was `health: starting`, a transient state; `docker ps --filter health=unhealthy` → 0).
- **Homepage:** `curl -fsS -o /dev/null -w '%{http_code}\n' http://kavure:3003/` → `200`. **proved 2026-12-06**. *(Was `http://ybytu:3001`: no Homepage container runs on ybytu and nothing listens on 3001; the dashboard runs on **kavure**, `homepage 100.124.146.77:3003->3000/tcp`.)*
- **DNS — Pi-hole (kavure):** `dig +short @100.124.146.77 google.com` → an A record. **proved 2026-12-06** → `172.217.28.174`.
- **DNS — AdGuard (ybytu):** `dig +short @100.115.253.109 google.com` → **owner-only**: red on 2026-12-06 (`communications error … timed out` from psicopompo; AdGuard may be bound to the LAN only). The check stays; whether it must answer on the tailnet is the owner's call.
- **Client config mount:** `ssh kavure 'findmnt -n -o SOURCE,FSTYPE /srv/backup-configs'`, same on kuaray → `100.82.51.112:/mnt/BACKUP/configs-homelab nfs4`. **proved 2026-12-06** on both. *(Was `df /mnt/BACKUP`: kuaray has no `/mnt/BACKUP` — `df: No such file or directory` — and kavure resolves it to `/`, a false pass. `/mnt/BACKUP` is the NAS path; clients mount the export at `/srv/backup-configs`.)*
- **Obsidian vault:** `test -f /mnt/NVME_PCI/agentic-ai/AGENTS.md && echo OK` → `OK`. **proved 2026-12-06**; the file-count parity from §3.4 is the real acceptance.
- **Off-site pipeline:** `fd --changed-within 24h -t f '^rclone-gdrive-last-ok$' /srv/health` → path printed. **proved 2026-12-06** (mtime 08:19; `hl-rclone-gdrive-backup.service` → `Result=success`). *(The stamp is a 0-byte file — freshness is its mtime, not a timestamp inside it.)*

## 6. Maintenance Rituals

- **Monthly Recovery Drill:** restore 1 configuration from restic + 1 from git (see `backups/backup-rituals.md`). The snapshot listing is **proved 2026-12-06**; the drill restore into a scratch directory is **unproven**.
- **Off-Site Quota Audit:** `rclone about gdrive:` **proved 2026-12-06** (1.449 TiB of 5 TiB used) + the `fd --changed-within 24h …` freshness line from Section 5.
- **Snapper Audit:** `sudo snapper -c nvme list` **proved 2026-12-06** (re-run 19:06; timeline snapshots advancing: 17:00, 18:00, 18:01 — snapshot `5688`).
- **Service migration:** update this document whenever services move across hosts (canonical AGENTS.md rule). **owner-only** — a documentation decision, no command.
