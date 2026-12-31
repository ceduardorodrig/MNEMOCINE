---
tags: [homelab, backup, config, docker, compose]
pending: [HB-130, HB-133, HB-135, HB-136, GB-551, HB-153, GB-590, GB-605, GB-609, GB-646, GB-809]
---

# Canonical Configuration Backup — `config-backup`

> **2026-12-31:** Hyprland and the `hyprland-focused-booster` fork were removed from psicopompo; Umbriel is the desktop (see [hyprland-removal-plan](../guides/hyprland-removal-plan.md)). Hyprland details below are history.

> **2026-12-31:** `.secret-baseline` of the mirror gained `psicopompo/homelab/mnemocine-ops-hb165/provisioning/tests/{configs-git-push-test.sh,inject-secrets-test.sh}` (reviewed: fake fixtures, approved by the owner); the push passed (`3039d721`). Remove both lines when the HB-165 worktree goes.

> Central mirror of CONFIGURATIONS across all hosts on the NAS (psicopompo `/mnt/BACKUP/configs-homelab`).
> Born from the CasaOS incident (08/08/2026): configurations for ~12 containers were lost without backups because **neither source code nor mirrors existed**.

## Architecture

```
Each Host (05:00) → /usr/local/bin/config-backup (systemd timer hl-config-backup.timer)
  0. ROOT GUARD (10/08): `id -u` != 0 → aborts BEFORE rsync/ntfy
  1. TCP port 2049 probe (NAS reachable check) — fail-fast
  2. destination filesystem guard (2026-12-04): `findmnt -T <dest>` must report `DEST_FSTYPE`
     (`nfs4` on clients, `btrfs` on the NAS) — a missing mount aborts before rsync
  3. rsync -a --delete --delete-excluded --no-o --no-g -x  (mirror only; sources are read-only)
  4. Golden files (Compose files + selected /etc) → <dest>/golden/
  5. ntfy /backup (failure=high, success=low) + health file /srv/health/
      → Mirror stored at /mnt/BACKUP/configs-homelab/{host}/
         ├─ git → Private GitHub repository mnemocine (05:55)
         ├─ restic → /mnt/BACKUP/repos/restic/configs (05:40, retention 14d/8w/6m)
         └─ snapper (config `backup`) — prevents accidental mirror deletions
```

**Mirror layout — map before counting a gap (measured 2026-12-04).** The mirror is not a copy of the
absolute tree: `kavure`'s `/srv/data/` lands as `<host>/data/`, not `<host>/srv/data/`, and the
`/srv/data/miracena/` stack is not mirrored at all. Comparing live absolute paths against the mirror
without that rule produced 25 false "absent" findings and hid the one real gap. Freshness also does not
come from file mtimes: `rsync -a` preserves the source mtime, so the only real copy stamp is
`<host>/golden/`, which is rewritten without `-p` on every run — its mtime is when the copy happened.
Read it before trusting the mirror when a host's SSH is slow.

**Standardized Schedule (05:00–06:00 BRT window; cloud VPS: `ybytu` at 08:00 UTC, `ybyra` at 05:00 UTC = 02:00 BRT, outside the window — measured 2026-12-04):**

| Time | Job |
|---|---|
| 04:00 | zomboid-panel autobackup (kavure, internal ZCP, `onlyWhenOnline=true`) |
| 04:40 / 04:45 | **homelab-docs-sync (psicopompo)** — Publishes documentation repositories from vault: curriculum-vitae (04:40) and `MNEMOCINE` (04:45) (see [`docs-sync.md`](docs-sync.md)) |
| 04:55 | **noctalia-config-export (psicopompo, user)** — `noctalia config export` → `~/.config/noctalia/export/merged-config.toml` (effective layer: declarative + GUI overrides). **Targeted subfolder by design** — Noctalia only auto-loads `*.toml` files from the root config directory |
| 05:00 | config-backup (all nodes) + ZCP daily mandatory restart (kavure, internal ZCP scheduler) |
| 05:15 | zomboid-backup (kavure) |
| 05:20 | agentic-ai-backup (psicopompo) |
| 05:40 | restic-configs-backup |
| 05:55 | etckeeper-push + configs-git-push |
| Sun 06:00 | restic check |

> **Desktop Idle Policy Note (24/09/2026, atualizado 21/10/2026):** Override file `~/.local/state/noctalia/settings.toml` houses desktop idle management (screen lock 900s; display sleep disabled while unlocked and 60s when locked; suspend disabled; pre-action fade desativado em 0s para evitar apagão visual antes do lock). Mirrored alongside `~/.config/noctalia`; `merged-config.toml` is strictly a generated export artifact and must not be edited directly.  
>  
> **⚠️ Config Collision Bug Fix (06/10/2026):** `merged-config.toml` was relocated to `~/.config/noctalia/export/` (subfolder). It previously resided in the config root, where Noctalia evaluated it as a top-level layer (alphabetical order, last write wins) — overriding manual edits in `config.toml` and freezing settings. Subfolders are ignored during startup, keeping the exported snapshot safely versioned without polluting active runtime. Details in [`../guides/hyprland-noctalia-guide.md`](../guides/hyprland-noctalia-guide.md).

## Components

| Component | Location |
|---|---|
| Script | `/usr/local/bin/config-backup` (identical across nodes) |
| Host Configuration | `/etc/config-backup.conf` (`SRC_DIRS`, `EXCLUDES`, `GOLDEN_FILES`, `MOUNT`, `HOST`, `POST_CMD`, optional `DEST_FSTYPE`) |
| NFS Exports | `/mnt/BACKUP/configs-homelab` (rw, all_squash, anonuid=1000) + `/mnt/BACKUP/repos/git` |
| Client Mounts | `/srv/backup-configs` (configs), `/srv/backup-gitrepos` (bare git) — fstab `nofail` |
| Schedule | Systemd timer `hl-config-backup.timer` (05:00, `Persistent=true`) — migrated from cron 10/08 |
| **Git Push Auth (GitHub)** | `hl-configs-git-push.service` runs as `User=edu`; uses git credential store (`~/.git-credentials`, permissions 0600, owner `edu`) with PAT scoped to private repository `MNEMOCINE`. Token **NEVER** stored in plaintext — managed in **sops store** as `GH_PUSH_TOKEN` (`guides/secrets-centralizados.md`). Canonized 21/09/2026. |
| **Git Push Guards (19/10/2026)** | `configs-git-push` carries three safeguards: (a) **size guard** — aborts *before* committing (ntfy `high` + `OnFailure`) when any indexed blob exceeds **95 MB**, because GitHub refuses files >100 MB and rejects the **whole push**; (b) **health stamp** `/srv/health/configs-git-push-last-ok` on every successful run; (c) **diagnostics** — the raw `git push` output goes to the unit's journald log instead of `/dev/null`. Heavy artefacts stay **out of git** through the mirror's `.gitignore` while remaining in the NAS mirror, restic and Google Drive. |

> **Root Privilege Guard (10/08/2026):** The script **must execute as root** (systemd timer runs as root). Unprivileged manual invocations abort immediately (`exit 1` without rsync or ntfy dispatch) — preventing false failure alerts. To run manually: `sudo /usr/local/bin/config-backup`.

> **Dry run (HB-137, MNEMOCINE-OPS PR #39, installed on all five hosts 2026-11-28).** `sudo config-backup --dry-run` lists what a run would copy or delete (`rsync --dry-run --itemize-changes` plus the golden files). It writes no file and no health stamp, sends no notification, writes no journal entry and skips `POST_CMD`; any other argument exits 2 before anything runs. It still walks the NFS mirror and probes the resolvers, so treat it as load on a small host. Verified: `--check` PASS and `--bogus` exit 2 on each host; one dry run on `psicopompo` exited 0 with the health stamp and log unchanged and no journal entry. Rollback per host: `sudo cp -p /usr/local/bin/config-backup.prev-hl2 /usr/local/bin/config-backup`.

> **Destination filesystem guard (2026-12-04, `config-backup` and `etckeeper-push`).** The old failsafe was a TCP probe plus `[ -d "$REMOTE" ]`: with the NFS mount absent, `$DEST` is an ordinary local directory, rsync writes the whole mirror onto the client disk and the run still ends `config-backup OK` — the off-host copy silently stops existing. Both scripts now ask the kernel which filesystem holds the destination before writing: `findmnt -T <path> -o FSTYPE --noheading` must equal `DEST_FSTYPE` (`nfs4` on the four clients, `btrfs` on psicopompo; default derived from `CHECK_NAS`, overridable in `/etc/config-backup.conf`). On an `x-systemd.automount` path `findmnt` prints two lines (`autofs`, then `nfs4`), so the guard reads the **last** one — the rule already recorded in [`../AGENTS.md`](../AGENTS.md):169. A mismatch calls `fail()`: ntfy `high` + journal, exit 1, before rsync or any golden file. `etckeeper-push` uses the same test on `/srv/backup-gitrepos` (the git destination) before `git push`.
>
> **Proof, 2026-12-04 (installed on all five hosts; md5 `3e376e11…` and `bb802b25…`).** On kuaray, `--dry-run` against the live mount printed `destination OK: /srv/backup-configs is nfs4`, exited 0 and wrote no `cb-probe` directory. The same script with a `/tmp` fixture whose `MOUNT` was a local `ext4` directory printed `FAIL cb-local destination /tmp/cb-fixture/backup-configs is 'ext4', expected nfs4 — aborted before rsync`, exited 1 and left **0 files**. psicopompo accepted `btrfs`; kuaray, kavure, ybytu and ybyra accepted `nfs4` (one probe each, exit 0). Rollback per host: `sudo cp -p /usr/local/bin/config-backup.bak-20261204-fs /usr/local/bin/config-backup; sudo cp -p /usr/local/bin/etckeeper-push.bak-20261204-fs /usr/local/bin/etckeeper-push`.


| Health Stamp | `/srv/health/config-backup-{host}-last-ok` |
| Health Stamp (git push, 19/10/2026) | `/srv/health/configs-git-push-last-ok` — touched on every successful run (including "no changes"); feeds `homelab_backup_last_ok_seconds{job="configs-git-push"}` → Grafana `BackupNotRun` (>26h). See the incident below |

> **Health stamps are empty on purpose (HB-010, verified 2026-11-26).** The scripts only `touch` them: **the mtime is the signal, the content is always empty** (`eza -l /srv/health/` shows size 0 for every stamp, which is normal and not a failure). Check one with `stat -c '%y' /srv/health/<job>-last-ok`; `health-files-metrics.sh` exports the mtime as `homelab_backup_last_ok_seconds`.

> **Host mount dependency in the units (HB-009, MNEMOCINE-OPS PR #25, installed on psicopompo 2026-11-27).** Verified that day: psicopompo `--units` PASS with the drop-ins loaded; the live units on kavure, kuaray and ybytu have no mount line and ybyra mounts only its own `/srv/backup-*` paths (those remote units were not overwritten and still `DIFFERS` from the repo). `hl-config-backup.service` and `hl-etckeeper-push.service` are one generic unit with no mount line; only psicopompo adds `RequiresMountsFor=/mnt/BACKUP` through `provisioning/systemd/hosts/psicopompo/<unit>.d/10-nas-mount.conf`, installed by `install-homelab-tools.sh --host psicopompo --units`. Clients reach the NAS through `x-systemd.automount` and the script's own reachability probe.

> **Drift pass, 2026-11-27.** The `config-backup` script on kavure, kuaray, ybytu and ybyra was one older revision (`67b6f43`) differing only in comments; the repository version is installed (`--check` PASS, rollback `/usr/local/bin/config-backup.prev-o1`). Units that differed **only in comments** were refreshed one by one, never with `--units` (rollback `<unit>.prev-o1`): `config-backup`, `etckeeper-push` and `notify-backup-failure@` services on kavure, kuaray and ybytu, plus `hl-autopilot.service` and `hl-scryfall-prefetch.{service,timer}` on kavure.
> **Kept on purpose, do not run `--force-units` there:** the live unit is right and the repository unit is generic. kavure: `Environment=` bind addresses of `minecraft-status`, `unbound-status`, `zomboid-health`; `ExecStartPost=touch` stamps of `n8n-backup`, `scryfall-mirror`; `TimeoutStartSec=1200` of `valheim-backup`. ybytu: UTC calendar times of the `config-backup` and `etckeeper-push` timers. ybyra: `RequiresMountsFor=/srv/backup-*` in both services. These need host drop-ins in the repository.
>
> **Declared as drop-ins, 2026-12-06 (HB-133, branch `hb-133/units-dropins`).** The warning above is retired: kavure's bind addresses (`50-bind-address.conf` on `hl-minecraft-status`, `hl-unbound-status`, `hl-zomboid-health`), its Valheim ceiling (`50-timeout.conf`) and ybytu's UTC calendar (`50-utc-calendar.conf` on both timers) now live under `provisioning/systemd/hosts/<host>/`, so `--force-units` no longer drops anything. The `ExecStartPost` stamps of `n8n-backup` and `scryfall-mirror` went into the shared units instead — they are a fix, not a host delta. Measured against `origin/main` (the checkout at `778e326` under-counted the repo): psicopompo 2→0, kavure 13→0, kuaray 0→0, ybytu 2→0 differing units; `install-homelab-tools.sh --host <h> --units` prints `units: PASS … differs=0` on all four and a second run prints `installed=0`. Seventeen whole units that only one host runs (`hl-kuma-backup`, `hl-lesson-harvest`, `hl-ntfy-metrics`, `hl-autopilot-watchdog`, `hl-autopilot-alert@`, `hl-nic-power-tuning`, `hl-miracena-restore-verify`, `hl-miracena-egress-guard`, `hl-timeshift-hourly`, `hl-tailscale-gro`, `hl-wol-dispatcher`) moved out of the machines into the same tree, and the six timers they carry entered `HOST_TIMERS`, so a rebuild now enables the timer set the host actually runs.

> **etckeeper-push failed silently for 116 days — cause and fix, 2026-12-04.** Measured that day: the four bare repositories under `/mnt/BACKUP/repos/git/etckeeper-*.git` had their tip frozen on 2026-08-09/10, while `hl-etckeeper-push.service` ran every day at 05:55, finished `Deactivated successfully` and wrote `push <host> ok` to the journal. The script ended with `git push origin "$BR" >/dev/null 2>&1 || true` followed by `exit 0`, so no error ever reached the journal and the unit could not fail.
> **Cause (reproduced, not inferred):** systemd system units run with `HOME` set to the **empty string** — `sudo systemd-run --wait --pipe --unit=probe-home-etc /bin/sh -c 'echo HOME=$HOME'` printed `HOME=` on psicopompo. With an empty `HOME`, `git config --global --add safe.directory "$REMOTE"` dies with `fatal: $HOME not set` (masked by the same `|| true`) and every later git call reads `/.gitconfig`; the bare repositories are owned by `edu:edu` while the unit runs as root, so the push aborted with `fatal: detected dubious ownership in repository at '/mnt/BACKUP/repos/git/etckeeper-psicopompo.git'` (git 2.56.1). Manual runs never showed it because `sudo` supplies `HOME=/root`, where the global exception was already present.
> **The non-fast-forward hypothesis was wrong.** `merge-base --is-ancestor <nas-tip> HEAD` returned 0 on psicopompo (`758711f`), kavure (`16d4a08`) and kuaray (`dfefc96`) — all three had been fast-forwards all along. Only **ybyra** truly diverged, and for a different reason: its `/etc` repository was recreated on 2026-10-08 (root commit `8336a81`), the NAS still held the previous install of 2026-08-09/10 (`b107626`, 2 commits, still owned by the `ubuntu` user), and the host had **no `origin` remote at all** — the real error there was `fatal: 'origin' does not appear to be a git repository`.
> **Script fix** (`provisioning/scripts/etckeeper-push`, installed on the four hosts, md5 `6974411e…`): `export HOME="${HOME:-/root}"`; `-c "safe.directory=$REMOTE"` on the push and on the tip read; no `|| true` around the push; `die()` writes the full git stderr to the journal and exits 1; a post-push check asserts that the NAS tip equals the local `HEAD`; `etckeeper commit` still tolerates the normal `nothing to commit` and fails on anything else. Rollback per host: `sudo cp -p /usr/local/bin/etckeeper-push.bak-20261204-etc /usr/local/bin/etckeeper-push`.
> **ybyra history.** `git remote add origin /srv/backup-gitrepos/etckeeper-ybyra.git`, then a real merge join instead of a force push: `git merge --allow-unrelated-histories -s ours --no-edit refs/remotes/origin/master` → merge commit `0df262a` (tree is the live `/etc`, both lineages kept). `git push --force` would have been legitimate for a pure mirror and was the first option, but the governance gate denies force push and history rewrite to agents (`GATE-HISTORY`, "allowed instead: a new commit"), so nothing was destroyed and the mirror became fast-forwardable again.
> **Proof, 2026-12-04 20:16–20:22 BRT:** `psicopompo 8591d74`, `kavure 748de35`, `kuaray 6be8198`, `ybyra 0df262a` — each NAS tip identical to that host's `HEAD`, each written today by `systemctl start hl-etckeeper-push.service` with exit 0 and a journal line carrying the sha.

> **Failed runs and a DNS outage, 2026-11-27.** On `ybytu` (952 MiB RAM) both runs of the day failed and starved the host: a manual verification run at 07:32 UTC (stopped by hand at 07:49) and the 08:00 UTC timer (failed 08:24, `close failed ... .kuma.snapshot ... Input/output error`, kernel `nfs: server 100.82.51.112 not responding`). Prometheus shows `homelab_adguard_probe_ok=0` and the node target down for most of both windows, so AdGuard and ntfy were unreachable for long stretches; the last good mirror of `ybytu` was 2026-11-26 (recovered: `golden/etc` 2026-12-04 05:03 BRT and stamp `config-backup-ybytu-last-ok` 08:03 UTC, measured 2026-12-04; only `kuma.snapshot` stays frozen at 2026-11-26, HB-135). A failed run of the same kind happened on 11-22. On `kavure`, manual runs at 04:21 and 04:32 BRT failed or were stopped after about 2 GB of Valheim server files changed (same `Input/output error`; load reached 30 and Pi-hole timed out for a short while); the 05:00 run succeeded. **Do not start these backups by hand on `ybytu`.** Likely cause (inference): large files over a `soft,timeo=30,retrans=2` NFS mount.

> **Run log re-read 2026-12-06 (HB-130).** `hl-config-backup.service` on `ybytu` reads: **12-01
> 08:00 OK, 12-02 08:01 OK, 12-03 08:02 OK, 12-04 08:03 OK, 12-05 08:15 FAILED** (`rsync
> interrupted: resolver 100.124.146.77 stopped answering`, `FAIL ybytu aborted`, systemd
> `Failed with result 'exit-code'`), **12-06 08:20 Finished** (no failure line). The seven-day
> window the acceptance asks for therefore restarted on 2026-12-06 at **1 of 7**; one bad morning
> still breaks the run, so the resolver guard is the leg to fix, not the schedule. `kavure` finished
> its own run on 12-05 at 05:09:58 and on 12-06 without an abort.

## Load Bounds (HB-130, 2026-11-27, MNEMOCINE-OPS PR #34)

**What a run costs (measured 2026-11-27):** on `ybytu` the daily bulk is one file, `uptime-kuma/kuma.snapshot` (525 MB, rewritten at 04:45). The old `kuma.db.bak-*` copies (380 MB) are unchanged, so rsync does not resend them; they stay in the mirror and are **not** excluded. On `kavure` a normal delta was about 258 MB; a Valheim update adds about 2 GB of server files.

**Script revision `68349e6f…` is installed on all five hosts** (`ybytu` and `kavure` first; `psicopompo`, `kuaray` and `ybyra` later the same day, `--check` PASS on each). The per-host bounds below exist **only on `ybytu` and `kavure`**: the repository defines no limits drop-in for the other three and their `config-backup.conf` sets none of the new keys, so the script defaults apply (`BWLIMIT` 8000 KiB/s on `kuaray` and `ybyra`, unlimited on `psicopompo`; no resolver guard). Dry runs with the installed rsync arguments ended with status 0 on the three; one bounded run on `psicopompo` (`systemd-run`, 10 min timeout) succeeded in under 5 s. First timer run on `kuaray` and `ybyra` with this revision: not yet observed. Rollback on those three: `sudo cp -p /usr/local/bin/config-backup.prev-o3 /usr/local/bin/config-backup`.


| Bound | `ybytu` | `kavure` |
|---|---|---|
| `BWLIMIT` (rsync, KiB/s) | 600 | 2000 (8000 until 2026-11-28) |
| `GUARD_RESOLVERS` (rsync stops after 2 failed probes, no retry, ntfy) | AdGuard + Pi-hole | AdGuard + Pi-hole |
| Drop-in `hl-config-backup.service.d/20-limits.conf` (`CPUQuota`, `MemoryHigh`/`Max`, `TimeoutStartSec`) | 25 %, 96/192 MB, 40 min | 50 %, 384/768 MB, 30 min |
| `KEEP_EXCLUDED` (not copied, mirrored copy **not** deleted) | **`uptime-kuma/kuma.snapshot` (temporary, see below)** | Valheim server files under `data/valheim/data/` (Steam app 896660, reinstalled by SteamCMD); `BepInEx` and `.staging` are still copied; `valheim/backups` (2026-12-08) |

The consequence of the guard: if either resolver is down, the backup does not run and says so.

- **Rollback (each host):** `sudo cp -p /usr/local/bin/config-backup.prev-o2 /usr/local/bin/config-backup; sudo cp -p /etc/config-backup.conf.prev-o2 /etc/config-backup.conf; sudo rm /etc/systemd/system/hl-config-backup.service.d/20-limits.conf; sudo systemctl daemon-reload`.
- **NFS timeout not changed.** The mandatory `fstab` options in [`../AGENTS.md`](../AGENTS.md) are `soft,timeo=30,retrans=2`; `nfs(5)` gives 600 deciseconds as the TCP default and says a higher `retrans` may mitigate the corruption risk of `soft`. Raising it is an owner decision.

- **Verification, 2026-11-27 (`systemd-run`, same limits, both resolvers probed from `psicopompo`):** `kavure` succeeded in 86 s with no failed probe. `ybytu` **with** the snapshot at 1500 KiB/s failed the test: load reached 20, CPU steal 1.0 to 1.4 of 2 vCPUs, one AdGuard probe from `psicopompo` failed after 248 s and the run was stopped (memory available stayed above 300 MB, so the likely limit is CPU spent by `tailscaled`; inference). `ybytu` **without** the snapshot succeeded in about 2 minutes or less with no failed probe.
- **Open gap: the Uptime Kuma database is not leaving `ybytu`.** `kuma.snapshot` is still written locally at 04:45 UTC (journal, 2026-11-27); the mirrored copy is the one of 2026-11-26 and is protected. The `config-backup` health stamp does **not** show this gap. Options (HB-130): compress the snapshot at source before it is mirrored (changes the restore format), send it by a separate throttled path, or shrink the Kuma history. Restore the old behaviour with `/etc/config-backup.conf.prev-o2-snapshot` (not safe on this host as measured).
- **Compression at source measured, not enabled (2026-11-27 evening, HB-135, MNEMOCINE-OPS PR #38 kept as draft).** Bounded transient units with both resolvers probed from `psicopompo`: `zstd -3 --rsyncable` took the 525 MB snapshot to 130 MB in 84 s (16 s CPU, `CPUQuota=20%`), 0 failed probes; the transfer of that file to the NAS at 600 KiB/s took 217 s, 0 failed probes. The end-to-end run of the snapshot unit with the new script (21:49 UTC) then **failed the criterion**: external probes of the resolvers failed while the existing, unbounded `sqlite3 .backup` step was running (before compression started at 21:51), load reached about 23, and the unit was stopped at 21:52. The local Prometheus metric `homelab_adguard_probe_ok` recorded no failure in that window. The host is back on the previous script and configuration. The 04:45 UTC timer still runs the same backup step.
- **One current off-host copy exists:** `kuma.snapshot.zst` (made from the 04:45 UTC snapshot of 2026-11-27) is in the `ybytu` mirror; on `psicopompo` it decompressed and `PRAGMA quick_check` returned `ok` (50 monitors). The same file stays at the source path so the daily mirror run keeps it without resending it (size and modification time are identical on both sides, checked 2026-11-27, so rsync has nothing to resend; confirm after the next run). It is **not refreshed**. The mirror `.gitignore` keeps it out of GitHub (file above 95 MB).
- **Bounded sqlite step tested, failed, not installed (2026-11-28 01:58 UTC, MNEMOCINE-OPS PR #38, draft).** The whole new script ran as a transient unit on throwaway paths: each heavy step with `CPUQuota=20%`, `MemoryHigh=64M`, `MemoryMax=160M` and 4 MB/s read and write (`io.max` confirmed on the host), and `.backup` inside one read transaction (without it, every Kuma write restarts a slow copy). Both resolvers were probed from `psicopompo`: 0 failed in the 90 s baseline, then one AdGuard probe failed 129 s after start, with about 452 MB of the copy written; the local probes on `ybytu` had not failed. The units were killed 18 s after the failure (the on-host watcher lagged behind its heartbeat queue), the test files removed, and 30 later rounds against both resolvers had 0 failures. The host already showed memory pressure before the test (`/proc/pressure/memory` `some avg60` about 13 to 24 %), so the cause is not isolated. The installed script and timer are unchanged.

### Valheim world archives leave the copy, stay in the mirror (2026-12-08, `kavure`)

`/etc/config-backup.conf:92` gained one line inside `KEEP_EXCLUDED`, `"valheim/backups"`; the rest of the file is byte-identical to `/etc/config-backup.conf.prev-20261208` (md5 `b3793da4…`, `bash -n` clean).
**What and why:** `/srv/data/valheim/backups` holds 1.5 GB of locally produced world archives (94 MB each, one every four hours — `du -sh` 1.5G, 16 files on 2026-12-08), so the 05:00 run resent them daily over the tailnet and they are the likely bulk of the "about 94 MB each, several per day" load noted in §`kavure` abort of 2026-11-28 above; they are regenerated on the host and already travel inside `valheim/saves/`.
It sits in `KEEP_EXCLUDED`, **not** `EXCLUDES`, on purpose: `run_rsync` carries `--delete-excluded`, so an `EXCLUDES` entry would delete the 1.6 GB already mirrored at `/srv/backup-configs/kavure/data/valheim/backups`; the `P` filters of `KEEP_EXCLUDED` (`/usr/local/bin/config-backup:128-136`) stop the copy and protect the existing mirror copy. Owner decision: exclude from the copy, delete nothing.
**Proof, 2026-12-08:** `config-backup --dry-run` → rc=0, 568 lines, `0` occurrences of `valheim/backups` (neither transfer nor `*deleting`), 229 `*deleting` lines all under `data/ops/` and `data/valheim/saves/`, and `du -sh` unchanged at 1.5G source / 1.6G mirror. Rollback: `ssh root@kavure 'cp -p /etc/config-backup.conf.prev-20261208 /etc/config-backup.conf'`; nothing has to be restored in the mirror, because nothing there was removed.

### `kavure` abort of 2026-11-28 and the lower rate (HB-130)

**What the journals and Prometheus show (read 2026-11-28; times in UTC, 05:00 local = 08:00 UTC):**

- The schedules overlap by design, but the overlap does not explain this failure. `ybytu` finished its run at
  08:00:54 and `psicopompo` finished at 08:01:16; `kavure` lost its connections from about 08:01:49. The
  `ybytu` load stayed below 4 in that window. The failed manual run on `kavure` of 11-27 04:21 local, with no
  `ybytu` run at that time, shows the same signature (Swarm peers lost, `netcheck: UDP is blocked`).
- `kavure` stalled itself: it was sending up to about 7.5 MB/s to the NAS (NFS inside the tailnet), then
  load reached 30, memory pressure `full` reached 0.86 with about 5.6 GB available, `tailscaled` dropped
  packets on `tailscale0`, one of its rebind steps took 69 s, and the NFS mount reported `not responding`.
  The guard probes the resolvers from `kavure`, so "resolver down" was a symptom of this stall. The
  `homelab_adguard_probe_ok` metric is also measured from `kavure`. The mechanism of the stall is **not
  established**.
- Most of that day's new data was probably the Valheim local backups (about 94 MB each, several per day;
  inferred from file times, HB-136).

**Change (2026-11-28 09:06 UTC):** `BWLIMIT` on `kavure` lowered from 8000 to **2000** KiB/s in
`/etc/config-backup.conf`. Schedules are unchanged. Rollback:
`sudo cp -p /etc/config-backup.conf.prev-hl1 /etc/config-backup.conf`.

**Test run (09:08:55 to 09:12:43 UTC, the installed unit, guard active, plus a first-failure watcher on
`kavure`):** success in 3 min 48 s, 110 probe rounds of both resolvers from `psicopompo` and 15 after the run
with 0 failures, memory pressure 0, no lost peers; the health stamp is current and the 05:00 pre-update
archive that the aborted run missed is in the mirror. The amount sent (roughly 400 MB, from interface
counters) was smaller than a full day of changes, so **this does not reproduce the failing load**.

**Acceptance still pending:** 7 days of successful timer runs with no resolver probe failure in the backup
window, counted from the 2026-11-29 runs. The `ybytu` Uptime Kuma gap above is also still open (HB-135).

**2026-12-05 — the window broke on day 7, at the resolver guard.** `ybytu` finished on 12-01 08:00:45,
12-02 08:01:05, 12-03 08:02:16 and 12-04 08:03:09, then aborted at 08:15:23 on 12-05 with
`config-backup FAILED (ybytu)` / `rsync interrupted: resolver 100.124.146.77 stopped answering`, the log line
`FAIL ybytu aborted, resolver 100.124.146.77 down` and `Failed with result 'exit-code'` (journal,
`hl-config-backup.service`). `kavure` itself finished its run at 05:09:58 the same morning, so the host was
up: what stopped answering from `ybytu` was the tailnet path to it. Seven consecutive successes do not exist;
the count restarts after the resolver path is fixed (HB-130).

### `apt-daily` on `ybytu` (same day)

`apt-daily.service` (`unattended-upgrade --download-only`, started 11:04:52 UTC) thrashed the host for more than 35 minutes and AdGuard failed most probes until it was stopped (about 11:45 UTC). It started during agent work on the host (a `daemon-reload` as trigger is not ruled out). Now installed from MNEMOCINE-OPS PRs #35/#36: `apt-daily.service.d/20-limits.conf` (CPU and memory bounds, 30 min timeout), timers `apt-daily` 14:00 UTC + 1 h and `apt-daily-upgrade` 16:00 UTC + 30 min (`20-window.conf`); `apt-daily-upgrade` keeps its existing `50-limits.conf` (HB-117/118). First bounded `apt-daily` run: 14:54 UTC, 57 s. Rollback: remove `20-limits.conf` and the two `20-window.conf`, then `daemon-reload`.

## Incident: Agent Scratch in the Mirror (HB-142, psicopompo, opened 2026-11-29, resolved 2026-12-04)

Agent work directories under `/mnt/NVME_PCI/homelab` were copied into the mirror, so the GitHub push failed from 2026-11-27 and the Google Drive sync on 2026-11-28 (state below verified 2026-11-29, about 00:15 to 00:35). **Resolved 2026-12-04:** both off-site copies are green, the mirror and its history carry no `.agents-work` path, and the remote scratch is gone (measured below).

- **Mirror.** `.agents-work` is in `EXCLUDES` of `/etc/config-backup.conf` (previous file kept as `.bak-20261129-hb142`). A real run at 00:10 removed the mirrored copy (25373 files); the originals are in place and snapper `backup` snapshot 5315 holds the previous mirror. The mirror index and `origin/main` contain no `.agents-work` path. Keeping that removal or restoring the copy is an owner decision.
- **Secret guard.** The only finding was a run report line that maps one environment variable name to another (no value). The source line was reworded. The 05:00 run copies it (a dry run lists it and no deletion); until then `stenio secrets-guard` on the mirror still reports it. A manual copy into the mirror was refused by the command gate and was not forced.
- **GitHub.** Green since 2026-11-29: one push a day from 29/11 to 04/12 (`b031e9f9` … `2aac8255`), each finishing without failure, health stamp `/srv/health/configs-git-push-last-ok` at 2026-12-04 05:59. The last red run was 2026-11-28 05:59 (secret guard, then the 211–238 MB blobs); the last green before the incident was 2026-11-26 05:55.
- **Google Drive.** Drained by the unchanged `--max-delete 5000`: each 06:30 run moves up to 5000 objects to `gdrive:_deleted/<date>` and then exits with an error, until the backlog clears. That is what happened — 11-29 to 12-03 failed as estimated and the 2026-12-04 run finished OK at 09:28 (4052 server-side moves, 6.0 GiB; `/srv/health/rclone-gdrive-last-ok`). Measured 2026-12-04: `rclone size "gdrive:BACKUP MNEMOCINE/configs-homelab/psicopompo/homelab/.agents-work"` → `directory not found`, so the off-site copy carries no agent scratch.

**Owner decision, 2026-11-29:** keep the removal of the mirrored copy, and let Google Drive drain by itself with the limit unchanged, on condition that it is documented and the whole backup flow keeps us safe.

- **What protects the data meanwhile** (read 2026-11-29): `config-backup` last run 2026-11-28 succeeded; `restic-configs-backup` succeeded 2026-11-28 05:53; `agentic-ai-backup` succeeded 2026-11-28 05:20; snapper holds the `backup` timeline. The Drive script uses `rclone sync` with the default `--delete-after` (`rclone help flags`), so new and changed files are uploaded before the deletion step that stops at the limit; the 2026-11-28 run reported 20675 of 20675 transfers.
- **Reboots:** the three timers are enabled with `Persistent=true`, so a run missed while the machine was off starts after boot; the progress is on Drive. Each skipped day moves the estimate by about one day.
- **Blind spot until the drain ended (2026-12-04):** the job reported failure and wrote no health stamp every day. A failure was the expected one only if `/var/log/rclone-gdrive.log` showed no `ERROR` line other than `--max-delete threshold reached` and its summary lines. Anything else was a real fault. Command used: `sudo rg ERROR /var/log/rclone-gdrive.log | rg -v 'max-delete|failed to delete|Cancelling sync|retries|not deleting' | tail`.
- **Not tested:** no restore from restic or Drive was run for this incident.

## Sources by Host (Mirrored Assets)

**Environment lesson A — live path → mirror path (2026-12-04).** `/srv/data/` appears in the mirror as
`<host>/data/` (not `<host>/srv/data/`): rsync gets `/srv/data` as the transfer root, so the `srv` component
is dropped, and `<host>/homelab/` likewise mirrors `/home/<user>/homelab`. Mapping without this rule produced
25 false "missing compose" findings in one audit and hid the single real gap: the 16-container Miracena
stack runs at `/srv/data/miracena` on **kuaray**, whose `SRC_DIRS` cover only `/home/kuaray/docker` and
`/home/kuaray/homelab`, so `kuaray/data/` does not exist in the mirror at all (measured 2026-12-04: compose
working-dir labels group 16 running containers under that path, while the `kuaray` mirror holds only
`docker/`, `golden/` and `homelab/`). The trap is the name: `kavure/data/miracena/` does exist, but carries
one `README.md` saying the stack moved to kuaray, so a basename match looks like coverage. Derive
`<host>/<tail after the transfer root>` and confirm which host actually runs the stack.

> **Correction, same day (2026-12-04, HB-153):** the gap described above is closed — `/srv/data` is now in
> kuaray's `SRC_DIRS` and `kuaray/data/miracena/` exists in the mirror. The mapping rule stays valid; only the
> "not covered" conclusion is stale. Read the measured state in §HB-153 verification, not here.

**Environment lesson B — the mirror's only freshness stamp is `golden/` (2026-12-04).** Inside
`/mnt/BACKUP/configs-homelab/<host>/`, `golden/` is rewritten on every `config-backup` run with
`install -D -m 0644` (no `-p`, see `/usr/local/bin/config-backup`), so its timestamps are the real time of
the copy: the files and the subdirectory that receives them each run carry the run's clock (kavure
`golden/etc` → `2026-12-04 05:08` from `stat -c '%y'`, matching the 05:00 run). Everything else in the mirror
is written with `rsync -a`, which preserves the *source* mtime, so a mirrored tree can look months old while
being copied this morning. The top-level `golden/` entry itself only moves when a new source path appears
(kavure `golden/` still reads `2026-08-09` while `golden/etc` is current); read the deepest fresh subdirectory,
not the parent. This is the fallback stamp to use when the host's SSH hangs and the `/srv/health/…` file
cannot be read.

### Freshness audit — 2026-12-04 (HB-551)

Read per host: `restic snapshots --json` (one repository for the fleet, on psicopompo), `snapper -c <cfg> list
--columns date,type`, `stat -c %y /srv/health/*` and the deepest fresh directory under `<host>/golden/`. Window:
daily jobs ≤ 26 h; snapper `nvme`/`backup` hourly; mirrors at the 05:00 BRT run.

| Artefact | psicopompo | kuaray | ybytu | ybyra | kavure |
|---|---|---|---|---|---|
| mirror `golden/` (deepest, BRT) | 2026-12-04 05:00 | 05:00 | 05:03 | 02:02 (= 05:00 UTC) | 05:08 |
| freshest `-last-ok` stamp (BRT) | 05:53 restic | 05:35 miracena | 05:03 config | 02:02 config | 05:30 valheim |
| restic snapshot (BRT) | 2026-12-04 05:40, 37 daily snapshots | no restic | no restic | no restic | no restic |
| snapper `nvme` / `backup` (BRT) | 2026-12-04 19:01 / 19:01 | no snapper | no snapper | no snapper | no snapper |

All five mirrors, the restic chain and both snapper timelines are inside the window. **Outside it:** the ybytu
`kuma.snapshot` (2026-11-26, HB-135) and the Stenio hub backup (2026-11-27, see §Stenio Work Ledger Backup). Blind:
`hl-zomboid-backup.service` writes `/srv/health/zomboid-backup-last-ok` since 2026-12-19 (added during the ZCP All-in-One migration alongside an empty-source guard before `rsync --delete`, closing the historical Prometheus `BackupNotRun` blind spot).

| Host | SRC_DIRS | Primary Exclusions |
|---|---|---|
| psicopompo | `/home/edu/homelab` (**Service compose files** — first in list), `/mnt/NVME_PCI/homelab` (**Project roots**: sumaenimahub, transcribe, …), `/usr/local/bin`, syncthing state, **Desktop configs** (`~/.config/umbriel`, `~/.config/hypr-session-track`, `~/.config/noctalia`, `~/.config/environment.d`, `~/.config/steam-launch-options`, `~/.local/state/noctalia`, `~/.config/gtk-3.0`, `~/.config/gtk-4.0`, `~/.config/qt6ct`, **`~/.config/fish`** — shell config, 06/10/2026), **Dominium Prism Instance** (`~/.local/share/PrismLauncher/instances/Dominium` — modpack source of truth: mods/config/loader, ~484 MB), **PCSX2** (`~/.config/PCSX2` — inis, memory cards, savestates; 01/11/2026), rclone, wallpapers. **GOLDEN FILES:** `/var/lib/noctalia-greeter/greeter.toml`, `/etc/greetd/config.toml`, `/etc/systemd/sleep.conf.d/60-freeze.conf`, `/etc/systemd/system/tailscaled-wait.service`, `/etc/systemd/system/nfs-server.service.d/10-tailscaled-wait.conf`, `/etc/smartd.conf`, `/etc/sudoers.d/99-edu-homelab`, `/etc/ufw/user{,6}.rules`, `~/.gtkrc-2.0`, **`~/.ssh/config`** (SSH host configuration without private keys), fstab, exports, pacman, snapper configs. | `ollama`, `index-v2`, `*.log`, **`target`** (Rust build artifacts), **Noctalia runtime state** (`clipboard`, `notification_history*`, `recently_used.json`, `usage_counts.json`, `wallpaper_shuffle.json`, `plugin-cache`, `community-*`), **Prism personal cache** (`minecraft/Distant_Horizons_server_data`, `saves`, `logs`, `crash-reports`, `screenshots`), **PCSX2 game disc images** (`*.iso`, `*.chd`, `*.cso`) |
| kavure | `/srv/data`, `/home/kavure/homelab/sumaenima-socialmedia-autopilot` (engine source, 2026-10-19), `/home/kavure/autopilot/tenants/sumaenima` (tenant: packs + config + `var/`, 2026-10-21) | `zomboid/data`, `zomboid/pz-server`, `zomboid/pz-servers`, `zomboid/panel-data`, `zomboid/panel-logs`, `zomboid/build/source`, `zomboid/build/source.rollback` (updated 2026-12-19 for ZCP All-in-One; mirrors `zomboid/build/ctx/docker-compose.yml` only), `sumaenimahub/SUMAENIMA-HUB`, `volumes`, `backup`, `aiostreams/anime-database`, **`minecraft/minecraftserver \[dominium\]/MINECRAFT SERVER`**, **`minecraft/minecraftserver \[dominium\]/crafty`**, **`minecraft/minecraftserver \[dominium\]/DOMINIUM-MODPACK`**, `minecraft/offbox`, `minecraft/pre-update` (06/10/2026 — tooling in `minecraft/minecraftserver [dominium]/` is mirrored). **GOLDEN FILES (updated 2026-12-19):** fstab + **`/etc/unbound/unbound.conf.d/mnemocine.conf`** + **`/etc/sysctl.d/99-unbound.conf`** (recursive unbound config) + systemd units (`/etc/systemd/system/hl-*.{service,timer}`, excluding retired `hl-zomboid-restart.{service,timer}`, plus `hl-minecraft-status.service` and `hl-unbound-status.service`). Systemd units are treated as configuration by homelab standards. |
| kuaray | `/home/kuaray/docker`, `/home/kuaray/homelab`, **`/srv/data`** (Miracena production stack, HB-153, 2026-12-04) | Generic exclusions + `miracena/_quarantine`, `miracena/offbox/daily` (HB-153) + `miracena/nginx-proxy-manager/data/keys.json`, `miracena/wordpress/html/wp-admin`, `miracena/wordpress/html/wp-includes` (HB-160) |
| ybytu | `/home/ubuntu/homelab` | Generic exclusions |
| ybyra | `/home/ubuntu/homelab`, `docker-compose.ybyra.yml` | `*.tar.gz`/`*.zip`/`*.tgz`/`*.tar` |

**HB-153 — the kuaray production stack is mirrored (2026-12-04).** `/srv/data` was added to `SRC_DIRS` in
kuaray's `/etc/config-backup.conf`, so the 16-container Miracena stack that runs from `/srv/data/miracena`
now reaches the mirror as `kuaray/data/miracena/` (the layout kavure already had). `/srv/data` and not
`/srv/data/miracena`, because rsync uses each `SRC_DIRS` entry as a transfer root: the finer path would land
as `kuaray/miracena/` and break the `<host>/data/` rule of the lesson above. `/srv/data` holds nothing else
on this host (`ls /srv/data` → `miracena` only), so the blast radius is the stack itself.

| Check (2026-12-04) | Result |
|---|---|
| live compose, kuaray `/srv/data/miracena/docker-compose.yml` | `fab479e47129ae904e3506d17547bbd0794d641c521d55542224abd31868e1c5`, 5912 B |
| mirrored compose, `/mnt/BACKUP/configs-homelab/kuaray/data/miracena/docker-compose.yml` | same hash, 5912 B |
| subtree | 3064 files, 68.8 MiB of payload by `du -sb` (the `77 MB` seen earlier is `dust`/disk blocks, not payload; live side 485.5 MiB — closure in §HB-153 verification) |
| `*.db`, `*.db-wal`, `*.db-shm` in the subtree | **0** — the script's own excludes (HB-551) are untouched; proved with throwaway `probe-hb153.db` and `probe-hb153.db-wal` in the source, which the dry run never listed |
| `.env` at the stack root | not mirrored (global exact-basename rule) |

`EXCLUDES` gained `miracena/_quarantine` (321 MB of quarantined archives, including mariadb dumps marked
contaminated) and `miracena/offbox/daily` (131 MB of daily SQL dumps). They are data, not configuration: they
were 10,854 of the 14,256 entries the dry run planned, and everything landed in the mirror also reaches restic
and the GitHub push.

How it was seeded. `GATE-BACKUP` denies `config-backup` without `--dry-run` inside an agent session (the rule
exists because an unattended run once dropped 25,373 mirrored files), so the sanctioned evidence is the dry
run: 3402 entries, `data/miracena/docker-compose.yml` listed as new. The one-shot seed was an additive
`rsync -a --no-o --no-g -x --bwlimit=8000` from `/srv/data/miracena/` to the destination with the script's
exclude list and **no `--delete`** — `stenio gate check --command` returned `allow` — 72,144,455 bytes in
248 s. The 05:00 timer maintains the subtree from now on; its first run (with `--delete-excluded`) is the
remaining acceptance.

Content note: `nginx-proxy-manager/data/database.sqlite` and `env/*.env` are inside the subtree (the global
rule drops the exact basename `.env` only, see GB-285 above). They stay in the NAS mirror and restic by
design; the `configs-git-push` secret guard is the barrier for GitHub.

Rollback: `ssh root@kuaray 'cp -p /root/config-backup.conf.bak-20261204 /etc/config-backup.conf'`. Removing
the directory from `SRC_DIRS` does **not** remove the mirrored copy — rsync only prunes inside the roots it
is given — so also `rm -rf /srv/backup-configs/kuaray/data` on kuaray (or take the subtree back from snapper
`backup` if the content is wanted).

**HB-160 — the WordPress core and `keys.json` leave the mirror (2026-12-04).** The HB-153 subtree turned the
05:55 `configs-git-push` red. Replaying the push in a scratch index (a copy of `.git/index` exported as
`GIT_INDEX_FILE`, `git add -A`, the real index untouched) ran `stenio secrets-guard --repo
/mnt/BACKUP/configs-homelab --baseline .secret-baseline --scope mirror` → **31 `SEC-PLAINTEXT-SECRET`, rc=1**.
Two different causes, two different fixes:

| Cause | Findings | Fix | What is lost |
|---|---|---|---|
| `nginx-proxy-manager/data/keys.json` (2186 B, 0644) — the NPM **RSA private key** that signs UI sessions | 1 (`keys.json:2`) | out of the mirror (`EXCLUDES`) and out of git (`.gitignore`) | nothing irreplaceable: NPM regenerates the pair on start and **every logged-in UI session is invalidated once**. The live copy stays at `/srv/data/miracena/nginx-proxy-manager/data/keys.json`, and the restic snapshots taken before the next 05:00 run still hold the mirrored one until retention (14 d/8 w/6 m) prunes it; a rebuild from the mirror alone starts with fresh keys |
| `wordpress/html/wp-admin` (9.1 MB) + `wp-includes` (46.5 MB) — stock WordPress core | 28 (8 + 20) | out of the mirror and out of git | the third-party code, **80.2 % of the `kuaray/data` payload** (57.8 of 72.1 MiB). A restore from the mirror alone no longer carries the core: re-fetch the same WordPress version from the image or wordpress.org. `wp-config.php`, `wp-content/` (themes, uploads, the client's plugins) and every compose stay |

`wp-content/plugins/akismet` (2 findings, 428 K) ships **inside** the core bundle and was kept: both hits are
bare option and array-key *names* used as labels in the plugin's own admin form, with no credential value
attached, so the two paths went to `.secret-baseline` with `count=1` — one new hit in either file fails the
push again.

Applied, each file with a `.bak-20261204-keys` copy beside it:

- kuaray `/etc/config-backup.conf` — one `EXCLUDES` line, now also
  `miracena/nginx-proxy-manager/data/keys.json`, `miracena/wordpress/html/wp-admin`,
  `miracena/wordpress/html/wp-includes`.
- mirror `.gitignore` — the same three paths under `kuaray/data/miracena/…` (defence in depth: a hand copy of
  the subtree cannot walk back into git).
- mirror `.secret-baseline` — the two Akismet paths, `count=1` each.

Proof, same day. `sudo config-backup --dry-run` on kuaray → rc=0, **2922 deletions, every one inside the three
paths** (590 `wp-admin/`, 2331 `wp-includes/`, 1 `keys.json`) and none elsewhere; 1125 transfers, the mtime
settling of the hand-made HB-153 seed. The guard replay afterwards, same scratch index: **rc=0,
`files=9585 fails=0 tracked-ignored-harmless=14 baseline=17`** (was 31 fails over 12,246 files). Largest staged
blob 93.4 MB (`psicopompo/Dominium/minecraft/mods/better-end-21.0.11.jar`), under the 95 MB size guard;
`origin/main` == `HEAD` (`2aac8255`), so the 05:55 run has nothing to replay and commits the 365 new files
under `kuaray/data/`.

Not done, deliberately: nothing was deleted by hand (the removal is the next 05:00 run's `--delete-excluded`),
nothing was committed and nothing was pushed. The mirror's `.gitignore` and `.secret-baseline` were **appended**
to, never rewritten: `GATE-DESTROY` denies an in-place overwrite of a file under `/mnt/BACKUP` inside an agent
session, and the append is the shape the gate allows.

### HB-153 verification — 2026-12-04, measured after the seed

Read-only pass on kuaray (`sudo`), mirror at `/srv/backup-configs/kuaray/data/miracena`; nothing was edited on
this run (the conf and the script were backed up as `.bak-20261204-hb153` and left byte-identical).

| Check | Command → result |
|---|---|
| compose hash, live × mirror | `sha256sum` both sides → `fab479e47129ae904e3506d17547bbd0794d641c521d55542224abd31868e1c5` on both, 5912 B |
| per-file parity (the script's own exclude list applied to the live side) | 3064 files on each side; `comm` on the sorted name lists → **0 only live, 0 only mirror**; `join` on sizes → **0 size mismatches** |
| payload | `du -sb` → live `/srv/data/miracena` 485.5 MiB, mirror 68.8 MiB (68.8 MiB of file payload on each side once the script's excludes are applied to the live list) |
| the 485.5 vs 68.8 gap | closed exactly: `_quarantine` 292.5 MiB + `offbox/daily` 122.0 MiB (both declared in `EXCLUDES`) + 2.2 MiB of files dropped by the script's own basename rules (`nginx-proxy-manager/data/logs/*.log` 2.3 MB, `.env` 1741 B, `frappe/.env` 320 B). 292.5 + 122.0 + 2.2 = 416.7 = the delta. `offbox/archive` is empty (0 B), so no third directory is being dropped silently |
| nothing else heavy is missing | the only per-directory delta left is the same 2.2 MiB of logs (`nginx-proxy-manager` 2.9 MiB live vs 0.7 MiB mirrored); `wordpress`, `npm-pre-2.17.1-20261127`, `env`, `frappe`, `postgres`, `tailscale` match to the byte |
| dry run | `sudo config-backup --dry-run` → 3634 lines, `*deleting` lines **0**, every `data/miracena/*` entry carries `>f..t` (timestamp only, content already equal) |
| last real run | journal `config-backup` → `OK kuaray` 2026-12-04 05:00:58, stamp `/srv/health/config-backup-kuaray-last-ok` mtime 05:00:58; timer `hl-config-backup.timer` next 2026-12-05 05:00 |
| provenance of the 18:50 timestamps | there is **no** journal entry at 18:50, so the provenance of the subtree is the manual seed, not a `config-backup` run: its files carry the copy time, while the 05:00 rsync preserves source mtimes to the nanosecond (`/home/kuaray/docker/syncthing` identical on both sides). Consequence: after the first real run the subtree will carry *source* mtimes (the compose will read 2026-11-28) — `data/` never indicates freshness, `golden/` does (lesson B) |

**`.env` decision.** The stack root `.env` (1741 B, mode 0600, DB password and app secrets) is **not** in the
mirror: the script's `--exclude '.env'` matches the exact basename. What *is* in the mirror in clear is the
`env/` directory (`n8n.env`, `stenio.env`, `tunnel.env`, `wordpress.env`, `stenio.env.prev-o5`) plus
`frappe/.env.bak-20261106`, all with secret-shaped keys (`STENIO_MCP_TOKEN`, `TS_AUTH_KEY`,
`WORDPRESS_DB_PASSWORD`, DB credentials). That is the documented owner decision of 2026-11-23 (GB-285): the NAS
mirror keeps `*.env` because it is the only copy outside a git remote, and the barrier is the GitHub side —
`git check-ignore` confirms `.gitignore:3:*.env` and `*.bak*` cover all six files, so they are never staged.

**Blocker found by this pass (not fixed, owner decision).** `nginx-proxy-manager/data/keys.json` (2186 B, mode
0644, owner `edu`) holds an **RSA private key in clear** under `"key"`. It is not git-ignored and not in
`.secret-baseline`. Simulated the 05:55 push in a scratch repo (mirror `.gitignore` + `.secret-baseline`, the
subtree copied in, `git add -A` → 3026 staged) and ran the guard exactly as `configs-git-push` does:
`stenio secrets-guard --repo . --baseline .secret-baseline --scope mirror` → **31 × SEC-PLAINTEXT-SECRET,
rc=1**, of which 26 are stock WordPress core files under `wp-admin/` and `wp-includes/` (they carry
`$wp_password`-shaped placeholders) and one is that private key. So the `2026-12-05 05:55` push aborts — no
leak reaches GitHub, but the push goes red every day until this is decided.

Proposal, not applied (needs the owner, it touches `EXCLUDES` and the mirror `.gitignore`): exclude
`miracena/nginx-proxy-manager/data/keys.json` (NPM regenerates it; only existing sessions are lost),
`miracena/wordpress/html/wp-admin` and `miracena/wordpress/html/wp-includes` — re-downloadable core, 8.0 MiB and
46.5 MiB, 80 % of the mirrored payload — keeping `wp-content/` and `wp-config.php`. That would take the subtree
from 68.8 MiB to about 14 MiB, drop the guard findings from 31 to 0 and keep the 05:55 push green.

> **Autopilot engine + tenant (2026-10-21, HB-079):** kavure mirrors the **engine**
> (`/home/kavure/homelab/sumaenima-socialmedia-autopilot`, source; `target/` excluded) and the
> **tenant** (`/home/kavure/autopilot/tenants/sumaenima`: personas, config and `var/`, **185
> files**). The four `10-kavure.conf` drop-ins now carry `AUTOPILOT_TENANT_DIR` and
> `AUTOPILOT_SECRETS`; they and the units are golden files. On psicopompo, `golden/` keeps
> `ollama-tailnet.socket`, `ollama-tailnet.service` and `ollama.service.d/10-models.conf`. The
> tenant is the single writer; the old engine `var/` is frozen for rollback.

**Global Exclusions (Secrets — NEVER mirrored):** `.env`, `secrets.yaml`, `slskd.yml`, `passwd`, `config.xml` (API keys), **`htpasswd`**, **`registry.key`** (registry certificates, 07/10/2026), `*.db`, `*.log`, `*.lock`, `.venv`, `node_modules`, `.git`, `.cache`, `.stversions`. Secrets reside strictly in the **sops/age vault** (`/mnt/NVME_PCI/secrets/`), synchronized encrypted via Syncthing.

**Correction (23/11/2026, GB-285, second instance of the same shape after 29/09/2026):** the claim above was false for `*.env`. rsync's `--exclude '.env'` and the mirror `.gitignore` entry `.env` match the **exact basename only**, so `n8n.env`, `searxng.env` and `zomboid.env` (kavure, copied on 30/10/2026), `transmission.env` and `winboat.env` reached the private GitHub repo `MNEMOCINE-CONFIGS` in clear (a mod web-config password too). Two layers now exist and must not be confused:
- **NAS mirror (`/mnt/BACKUP/configs-homelab`, restic, snapper):** deliberately keeps these files. The mirror is the only copy of anything outside a git remote, so excluding them would lose them. Their values also live in the sops store (`N8N_DB_PASSWORD`, `N8N_BASIC_AUTH_PASSWORD`, `SEARXNG_SECRET`, `ZOMBOID_RCONPASSWORD`, `WINBOAT_PASSWORD`, `TRANSMISSION_ENV_PASS`, `DOMINIUM_RESOURCEFUL_WEB_PASSWORD`; compared by machine against the files, same values, nothing printed).
- **GitHub (`MNEMOCINE-CONFIGS`):** `*.env` is now in the mirror `.gitignore`, the 6 files were removed from the index (`git rm --cached`, the files stay on the NAS) and `configs-git-push` has a **secret guard** (source `provisioning/scripts/configs-git-push` in `MNEMOCINE-OPS`): it is one call to **`stenio secrets-guard --repo … --baseline .secret-baseline --scope mirror`** (engine 4.40.0, since 23/11/2026; it was a shell guard with the same rules until PR 14). It aborts the push with ntfy `high` when a tracked path is credential-shaped (`*.env` except `*.env.example`, `*.pem`, `*.key`, `id_*`, `*.kdbx`, `*.p12`, `*.pfx`, `*.ovpn`, `htpasswd`), when `SEC-PLAINTEXT-SECRET` is reported in a tracked path outside `.secret-baseline` (reviewed placeholders and password hashes), or when a credential-shaped file is tracked although ignored; exit 2 (the guard itself failed, for example a missing binary) also aborts. It prints **paths and line numbers only**: the stenio JSON `snippet` field could hold the secret itself and 4.40.0 now masks it. Tested by `provisioning/tests/configs-git-push-test.sh` (9 cases, fake secret, in `MNEMOCINE-OPS`); run for real on 23/11/2026 (push `2231e794` with the shell guard, `sem mudanças` with the engine guard).
- **Not done (owner decision, 23/11/2026):** no rotation, and the old values remain in the history of the private repo (commits since 30/10/2026). `stenio --history` measures it; a history purge or rotation stays open in GB-285.
- **Rollback:** `sudo install -m 755 /usr/local/bin/configs-git-push.prev-shellguard /usr/local/bin/configs-git-push` (the shell-guard version, one step back), or `…/configs-git-push.prev` for the pre-guard 70-line script as it ran until 23/11/2026 (it was never in git, so that copy is the only one). Reverting the `MNEMOCINE-OPS` PR alone would restore the older 18-line version, which lacks the size guard: do not.

**`mnemocine/` Excluded on Psicopompo (30/09/2026):** `/mnt/NVME_PCI/homelab/mnemocine` is a **derived mirror** — `homelab-docs-sync` copies from vault `agentic-ai/mnemocine` and publishes to public GitHub repository `MNEMOCINE`. The private backup circuit does not require a second redundant copy of documentation. See [`docs-sync.md`](docs-sync.md).

**Dependency Manifests of Git Clones Excluded on Psicopompo (21/11/2026, owner-approved):** the mirror becomes the private repo `MNEMOCINE-CONFIGS`, so copies of `package-lock.json` / `Cargo.toml` taken from project clones raised **false/duplicate Dependabot alerts** (#31-#43 on `psicopompo/homelab/sumaenimahub/sumaenima-hub/app/frontend-v2/package-lock.json`, #37-#39 on `psicopompo/homelab/mcmojave-cursor-unified/Cargo.toml`); the real sources are GitHub repos with their own Dependabot.
- **What:** `/etc/config-backup.conf` `EXCLUDES` gained **per-clone, root-anchored** patterns (`/homelab/<clone>/…`, relative to the transfer root of `/mnt/NVME_PCI/homelab`; rsync anchors a leading `/` to the transfer root and `**` crosses directories — [rsync(1) include/exclude rules](https://download.samba.org/pub/rsync/rsync.1)) for `Cargo.toml` and `package-lock.json` in `hyprland-focused-booster`, `kururu-tab3lite-linux`, `mcmojave-cursor-unified`, `valheim-path-tracing`, `with-smooth-motion`, `sumaenimahub/sumaenima-hub`, plus nine explicit `mnemocine-ops/provisioning/*/Cargo.toml`. `Cargo.lock` was already dropped by the global `*.lock`. Dry-run proof: exactly **27** files leave the mirror, nothing else changes.
- **Why not global:** the mirror is the **only copy** of anything outside a git remote, so a global `Cargo.toml`/`package-lock.json` exclude was refused. Only clones with a GitHub remote of the owner, tracked + unmodified files and no unpushed commit touching them qualify. **Kept in the mirror on purpose:** `mnemocine-ops/provisioning/hypr-session-track/Cargo.{toml,lock}` (unpushed local commit), `sumaenima-socialmedia-autopilot` (no remote), `steam-launch-options` (not a git repo). Remote refs were read without `git fetch` and may be stale.
- **Effect:** `--delete-excluded` removes the 27 files from `/mnt/BACKUP/configs-homelab/psicopompo/homelab/` at the next 05:00 run; the 05:55 `configs-git-push` then commits the deletions to `MNEMOCINE-CONFIGS`, and GitHub closes the alerts automatically once the manifests are gone from the default branch (history stays in git and restic).
- **Rollback:** `sudo cp -p /etc/config-backup.conf.bak-20261121 /etc/config-backup.conf` (removable once validated); the files return to the mirror at the next run. New crates or clones are **not** covered automatically: add an anchored line per clone after checking the remote is pushed.

**Duplicate Basenames Handling (07/10/2026):** `/home/edu/homelab` (service compose files) and `/mnt/NVME_PCI/homelab` (projects) both map to destination `psicopompo/homelab/`. `rsync` resolves **duplicate paths preserving the FIRST specified source** — `/home/edu/homelab` is specified first, ensuring modern compose files with healthchecks take precedence. Registry secrets (`htpasswd`, `registry.key`) remain excluded; public certificates (`registry.crt`) are mirrored.

## Onboarding a New Service or Node

1. On node: Create/verify compose file in `/home/{user}/homelab/{service}/`.
2. Add directory to `SRC_DIRS` in `/etc/config-backup.conf` (and `EXCLUDES` for heavy data).
3. Validate compose syntax: `docker compose config --quiet`.
4. Trigger manual run: `sudo /usr/local/bin/config-backup` → verify files on NAS + `git log` / `restic snapshots`.
5. Document additions in vault.

## Stenio Work Ledger Backup (psicopompo, verified 2026-11-27)

The shared work ledger (`~/.local/state/stenio/hub.db`) has its own user timer, separate from
`config-backup`: `stenio-hub-backup.timer` (daily 04:30, `Persistent=true`; units in
`~/.config/systemd/user/`). It runs `stenio hub backup --out /mnt/BACKUP/stenio-hub --keep 30`
(online snapshot plus JSONL event export, restore-tested in a local scratch directory) and then
`stenio hub backup --check`. `stenio hub status` shows `backup stale` after 26 hours.

- Restore: stop agent sessions, move `hub.db`, `hub.db-wal` and `hub.db-shm` aside, copy the
  newest `hub-*.db` to `~/.local/state/stenio/hub.db`, run `stenio hub audit`.
- Disable: `systemctl --user disable --now stenio-hub-backup.timer`.

> **Measured 2026-12-04 (HB-551): the unit is not running.** `systemctl --user list-timers 'stenio-hub*'` lists
> none; `stenio-hub-backup.timer` is `disabled` and `inactive (dead)` (`systemctl --user status`), and the newest
> artefact in `/mnt/BACKUP/stenio-hub/` is `hub-20261127T211150324Z.db` (2026-11-27 18:11) — 7 days old, with no
> `/srv/health/` stamp. The paragraph above describes the intended unit, not the current state.
> The ledger itself moved to `kavure` on 2026-11-27 (`/srv/data/stenio-hub/`, served by `stenio-hub.service`);
> §What the ledger backup carries off-host below covers that host.

### What the ledger backup carries off-host (2026-12-04)

`config-backup` dropped every `*.db` with one rule, and that rule is right for exactly half of the ledger
files. Measured on `kavure`: the live ledger `state/hub.db` (3.8 MB, open for writes) and the 15 `hub-*.db` in
`backup/` (3.5 MB each; one is a 74 KB empty file a diagnostic run left, GB-598) both end in `.db`, so the
mirror received only `latest.snapshot` — the
byte copy the 04:30 timer writes — and one bad night of that timer froze the off-host copy at 2026-12-02 with
9,413 events against 11,001 live. The script now separates the two cases (`/usr/local/bin/config-backup`,
`run_rsync`):

| Source path (inside the transfer) | Travels | Why |
|---|---|---|
| `stenio-hub/backup/hub-<UTC>.db` + `.events.jsonl` | **yes** | `hub backup` writes it with `VACUUM INTO` and `chmod 0600`, then restores and audits a copy: a closed single-file database with no `-wal`/`-shm` beside it |
| `stenio-hub/backup/latest.snapshot` | yes | byte copy of the newest proven snapshot (it already travelled) |
| `stenio-hub/backup/stenio-<version>` | yes | the binary the snapshot's schema needs; a schema-2 restore without a 5.8.1 binary has nothing to open the file |
| `stenio-hub/state/hub.db`, `hub.db-wal`, `hub.db-shm` | **no** | the ledger is open for writing. Measured: `PRAGMA journal_mode` is `wal`, and a copy of the `.db` alone taken while another connection holds the WAL came back with **no table at all** — 500 committed rows lived entirely in the 24 KB `-wal`. rsync takes no SQLite read transaction, so the copy is stale at best and torn at worst |
| `stenio-hub/state/hub.db.bak-*`, `hub.db.schema2-*` | **no** | same shape: a full copy of the ledger sitting in `state/`, recoverable from a proven snapshot; copying it adds bytes and risk for nothing |
| `stenio-hub/state/hub.db.backup.json` | yes | the 81 B receipt (`at`, `file`) that `hub status` reads |

Rules as installed (order matters — the include must precede the generic exclude):

```
        --include 'stenio-hub/backup/hub-*.db' \
        --include 'stenio-hub/state/hub.db.backup.json' \
        --exclude 'stenio-hub/state/hub.db*' \
        --exclude '*.db' --exclude '*.db-wal' --exclude '*.db-shm' \
```

Unanchored on purpose. rsync copies each `SRC_DIRS` entry as `<dest>/<basename>`, so `/srv/data` arrives as
`data/…`; the first attempt anchored them (`/stenio-hub/…`) and matched nothing — the dry run still listed no
`.db` at all. The mirror's `.gitignore` already carries `*.db`, so the snapshots stay on the NAS and in restic
and never enter the GitHub mirror.

Cost, measured after the first copy: 15 `hub-*.db` + 15 exports + the engine binary = 132 MiB in
`/mnt/BACKUP/configs-homelab/kavure/data/stenio-hub/backup/` (`du -sb` 138,646,987 B, three stale exports
included — the next run prunes them); a day adds one snapshot (3.5 MB) and its export
(5.6 MB), and `--delete-excluded` removes the ones `--keep 14` pruned at the source.

**Proof, 2026-12-04 22:2x BRT.** `sudo config-backup --dry-run` on `kavure` lists 15
`data/stenio-hub/backup/hub-*.db` as `>f+++++++++` and no `state/hub.db*`. The copy itself came from the
sanctioned additive seed (`rsync -a` of `backup/` only; `GATE-BACKUP` denies a full run to an agent session):
`hub-20261205T003805015Z.db` has sha256 `c703205a…` on **both** sides and `wc -l` of its `.events.jsonl` is
**11,001** on both sides, against 11,317 events in the live ledger an hour later — a point-in-time snapshot,
not a gap. The next 05:00 timer run is the acceptance for the mirror keeping the set current by itself.

**Alert criterion.** The off-host copy is healthy only while its newest snapshot is younger than 26 h **and**
holds an event count within one day's growth of the live ledger. A copy that trails the live ledger by more
than a day, or a `latest.snapshot` older than 26 h, is an **alert**, not a note. Nothing enforces it today:
`BackupNotRun` reads `/srv/health/*` and `stenio-hub-backup.service` writes no stamp, so a failed restore test
produces only the unit's `OnFailure` ntfy. Filed as GB-646.

**Why the 2026-12-03 and 2026-12-04 04:30 runs failed — not this script, and not the ledger file.**
`hub backup` restores every snapshot it writes and runs the full `hub audit` on the copy, and the audit includes
`grant::audit`: every grant's signer must still be enrolled and active in `/etc/stenio-hub/owner-signers.toml`
(`governance/stenio/src/hub/signers.rs:277`). Grant `c444b36f…` was signed with credential `AcOgpo2g…`
(signer `phone-pira-nuya-2026-12`), which the TOML did not carry as active, so every snapshot failed the audit
and was deleted, `latest.snapshot` was never rewritten and the mirror stayed at 2026-12-02. The defect was the
signer file: after it was corrected at 19:41 the runs of 19:44 and 19:45 answered `restore_test: audit ok`.
Full analysis and the empty-snapshot trap in [`../stenio-troubleshooting.md`](../stenio-troubleshooting.md) §14.

## Proven Restorable — Uptime Kuma dump (2026-12-04)

**Verdict, with the date: the `hl-kuma-backup.timer` artifact of 2026-12-04 restores on its own.** `/mnt/BACKUP/monitoring/kuma/kuma-20261204.db` (558,305,280 bytes, written 17:52 BRT by `VACUUM INTO` on `ybytu`) was copied to `/tmp/kuma-restore/`; the copy has the same sha256 as the source (`adb73e2c…`) and opens with no `-wal`/`-shm` sidecar, which is the property `VACUUM INTO` is chosen for. Counts were read from the copy and from the live database (`ybytu:/home/ubuntu/homelab/uptime-kuma/data/kuma.db`, opened with `-readonly`, never written):

| Table | Restored copy (`/tmp/kuma-restore`) | Live (`ybytu`) |
|---|---|---|
| `monitor` | 50 | 50 |
| `notification` | 3 | 3 |
| `monitor_notification` | 50 | 50 |

`PRAGMA quick_check` returned `ok` on the copy, 21 tables are present, and the notification profiles are `ntfy (alerts)`, `ntfy (urgent)` and `ntfy (silent)`. The count alone would not prove much, so the monitor set was compared as content: `select id||'|'||name||'|'||type from monitor order by id` hashed to `3f1139cb…` on both sides — the restored dump carries the same 50 monitors, with the same ids, names and types, as the running instance.

- **Rotation proved 2026-12-04, same script, default `KEEP`.** A sandbox destination (`KUMA_DEST=/tmp/kuma-rot`) was seeded with 13 recent dailies plus two fakes dated 2020 (`kuma-20200101.db`, `kuma-20200102.db`); the run ended with 14 files, both 2020 files deleted and the 14 newest kept. That is `KEEP=14` as coded, not as documented. The real destination holds one file today, so its rotation branch has nothing to delete yet.
- **Deviation, declared.** That run took its source from a synthetic one-table database (`KUMA_DB=/tmp/kuma-rot-src.db`) instead of producing a second full dump: `ybytu` has 952 MiB RAM and the 600 MB `VACUUM INTO` is exactly the step that starved it on 2026-11-27 (see Load Bounds). The rotation branch does not depend on the payload, and the real dump had already been proved above.
- **Not proved.** A restore in place into the running container (it was not stopped; nothing was written to the live database), and the timer firing unattended — `systemctl list-timers` showed `next 2026-12-05 04:51`, so the proof is of the artifact and the script, not of tomorrow's run. Script source of truth: [`../scripts/kuma-backup.sh`](../scripts/kuma-backup.sh), installed as `/usr/local/bin/kuma-backup.sh`.

## What the `kuaray` timeshift snapshot does not contain (2026-12-04)

`kuaray` keeps one rsync-mode snapshot, `2026-12-04_13-21-30` — 11 GiB on disk, `info.json` `snapshot_size` 14,141,815,954 bytes over 694,988 files, and `timeshift --list` reports `1 snapshots, 161.7 GB free` on `/dev/sda2`. It is an **operating-system** snapshot: `/etc` (23 M), `/usr`, `/boot`, `/opt`, `/root` and `/home` (3.5 G, caches excluded). The data the homelab serves is outside it, by the `exclude` array in `/etc/timeshift/timeshift.json`:

| Path | Inside the snapshot | Live size on `kuaray` (2026-12-04) | What a restore from it alone loses |
|---|---|---|---|
| `/srv` | directory exists, **0 entries** | 24.5 G — `backup-configs` 24 G, `data` 531 M (Miracena stack), `backup-gitrepos` 8.1 M, `health` | the mirrored configs, the git bundles and the health stamps |
| `/var/lib/docker` | 0 entries | 30 G (volumes 2.0 G) | every container and volume: Miracena Frappe, prowlarr, lidarr, transmission, stenio |
| `/var/lib/containerd` | 0 entries | 26 G | image layers |
| `/DATA` | 0 entries | 0 bytes of files (36 K of empty directory entries) | documents, gallery and the Syncthing staging tree — the tree is there and hollow |
| `/mnt`, `/media` | 0 entries | NAS and removable mounts | — |
| `/var/log/journal`, `/tmp`, `/var/tmp`, `/var/cache`, `/snap`, `/**/*.log.gz`, `/home/*/.cache` | excluded | — | journal history from before the snapshot |

The trap is the shape of the exclusion: timeshift recreates the directories and leaves them empty (`sudo test -e` passes; `find -maxdepth 1 -mindepth 1 | wc -l` returns 0), so a restore followed by `ls /srv` looks successful while `/srv` is empty. Treat the snapshot as an OS rollback, never as a service backup: those paths are covered by `config-backup` → NAS mirror, restic and Syncthing — **including** `kuaray:/srv/data/miracena`, which since HB-153 (2026-12-04) is inside the `/srv/data` entry of kuaray's `SRC_DIRS` and reaches the mirror as `kuaray/data/miracena/` (parity measured 2026-12-04: 3064 files, 68.8 MiB of payload, compose hash equal on both sides). The snapshot still does not close that gap; `config-backup` now does, subject to the push blocker recorded in §HB-153 verification.

- Evidence: `sqlite3 -readonly …/kuma-20261204.db 'select count(*) …'` and `tailscale ssh root@ybytu 'sqlite3 -readonly …/kuma.db …'` → 50 / 3 / 50 both sides (2026-12-04); `sudo timeshift --list` on `kuaray` → `1 snapshots, 161.7 GB free`; `sudo du -sh /srv/* /DATA/* /var/lib/docker /var/lib/containerd` → the sizes above; `cat /etc/timeshift/timeshift.json` → the `exclude` list quoted.

## Restoration Procedures

- **Direct NAS Mirror:** Copy from `/mnt/BACKUP/configs-homelab/{host}/` back to destination host.
- **Incremental Historical Revisions:** `restic -r /mnt/BACKUP/repos/restic/configs --insecure-no-password snapshots` + `restore`.
- **Mirror Anti-Deletion Snapshots:** `sudo snapper -c backup list` (btrfs snapshots of the mirror itself).
- **System Configuration (`/etc`):** `git --git-dir=/srv/backup-gitrepos/etckeeper-{host}.git log` (NAS) or locally via `git -C /etc log`.

## Incident: Stale NFS File Handle via Dead Automount (08/10/2026 — ybyra)

**Symptom:** `config-backup` on **ybyra** failing since **27/09/2026** (ntfy alert "config-backup FAILED (ybyra)"), with NAS mirror frozen. `rsync` logged:

```
rsync: [Receiver] ERROR: cannot stat destination "/srv/backup-configs/ybyra/": Stale file handle (116)
```

**Root Cause:** Unit `srv-backup\x2dconfigs.automount` was in an **`inactive (dead)` state since 28/08** (post-reboot). Mount served from an obsolete kernel state with legacy options (`hard,timeo=600`) — breaking when the NFS server invalidated the handle.

**Remediation (Per Host):**

```bash
U=$(systemd-escape -p --suffix=automount /srv/backup-configs)
umount -l /srv/backup-configs
systemctl daemon-reload
systemctl restart "$U"
ls /srv/backup-configs        # Retriggers automount
```

Also audited `/srv/backup-gitrepos` on ybyra and ybytu. Post-fix: Backup succeeded and git push resumed cleanly.

> ⚠️ **Key Takeaway:** `x-systemd.automount` can transition to a dead state post-reboot while the mount continues serving stale cached handles. A `hard` mount where `soft` was specified indicates an improperly reconstructed automount. Quick fleet check:  
> `findmnt -rn -t nfs4 -o OPTIONS | grep -c hard` (Expected output: **0** across all nodes).

## Incident: Silent GitHub Push Failure (16–19/10/2026 — psicopompo)

**Symptom:** none — which is the whole problem. Grafana stayed green, no ntfy message arrived, and the private GitHub mirror (`MNEMOCINE-CONFIGS`) had been frozen at commit `06c3b26f` (16/10) for **three days**.

**Root cause:** the daily commit of 17/10 picked up `ybytu/homelab/uptime-kuma/kuma.snapshot` — an Uptime Kuma database dump that grows daily (**106 → 134 MB**). GitHub refuses any file >100 MB and rejects the **entire push**, so the runs of 17, 18 and 19/10 all exited `status=1` ("push FALHOU") at 05:55.

**Why nobody knew — three blind spots, all closed:**

| Blind spot | Fix (2026-10-19) |
|---|---|
| `git push origin main >/dev/null 2>&1` discarded the error | the git output now goes to journald (`logger`) and its last lines are embedded in the ntfy alert |
| **No health stamp** → `BackupNotRun` (>26 h) never watched this job | stamp `/srv/health/configs-git-push-last-ok` on every successful run → `homelab_backup_last_ok_seconds{job="configs-git-push"}`; the rule `(time() - homelab_backup_last_ok_seconds) > 26 * 3600` has **no job filter** (verified against Prometheus on kavure), so new jobs are covered automatically |
| **No `OnFailure=`** → a failed *run* produced no signal at all | `OnFailure=notify-backup-failure@%n.service` on the unit (ntfy `high`) |

**Remediation:** `kuma.snapshot` was added to the mirror's `.gitignore` (heavy runtime dumps belong to the NAS mirror + restic + Google Drive, not to git); the three never-pushed commits were folded into a single `auto:` commit (`git reset --soft origin/main` → `git rm --cached` → commit) and pushed — the remote is back in sync (`8cb2e96c`). The size guard makes a recurrence loud instead of silent. **Preserved on disk:** the snapshot itself (134 MB, at `ybytu/homelab/uptime-kuma/`) and the pre-rewrite commits (reachable through the mirror's `git reflog`) — nothing was deleted to fix the push.

**Lesson:** an off-site copy that fails *silently* is worse than no off-site copy, because recovery is planned around it. Every job in the backup chain needs **both** a freshness stamp and an `OnFailure` alert.

## Security & Operational Safeguards

- `--delete-excluded`: Guarantees the mirror exactly matches desired declarative state (prevents secret leaks or obsolete config accumulation).
- Host source files are **strictly read-only**; the backup daemon never alters or removes files on client nodes.
- `-x` prevents crossing filesystem boundaries (prevents accidentally traversing massive NFS shares).

## 2026-12-10: Miracena restore set, `ybytu` database copy, blocked GitHub push (HB-153, HB-130)

**kuaray (HB-153).** `/etc/config-backup.conf` now adds to `GOLDEN_FILES` the three Miracena scripts (`/usr/local/sbin/miracena-egress-guard.sh`, `/usr/local/bin/miracena-backup`, `/usr/local/bin/miracena-restore-verify`) and the five `hl-miracena-*` units, and a `POST_CMD` writes `golden/srv/data/miracena/env-keys.txt`: the **key names** of the six `.env` files plus the values of `MIRACENA_IMAGE_TAG` and `MIRACENA_PUBLIC_URL`. Measured 2026-12-10: unit run `Result=success`, compose sha256 equal live and mirrored, `docker compose config -q` returns 0 on a copy of both mirrored files with dummy values. The image `miracena/frappe:<tag>` is local to kuaray and is rebuilt from the same tag of the platform repository. The restore on a clean host has still not been performed. Rollback: `ssh kuaray sudo cp -p /etc/config-backup.conf.bak-20261210-hb153 /etc/config-backup.conf`.

**ybytu (HB-130).** The 2026-12-05 abort coincided with the first run after `uptime-kuma/kuma.db.T1-20261204` (600,416,256 B, a hand-made database copy) appeared in the source tree: it matched neither `*.db` nor the two `EXCLUDES`, and at `BWLIMIT=600` needs about 16 minutes (inference from size and run times: 15 min aborted on 12-05, 20 min completed on 12-06). `/etc/config-backup.conf` now has `KEEP_EXCLUDED+=("kuma.db.*")`, so such copies are not sent and nothing already mirrored is deleted. Timer runs succeeded on 12-06 to 12-10 with `homelab_adguard_probe_ok` never failing inside the run windows (Prometheus, 60 s steps): 5 of 7. Verified with `--dry-run` only; the first real run with the change is the 2026-12-11 08:00 UTC timer. Rollback: `ssh ybytu sudo cp -p /etc/config-backup.conf.bak-20261210-hb130 /etc/config-backup.conf`. Open observation: `loginctl list-sessions` showed about 1,630 sessions on that host, the sampled ones `tailscaled` sessions in state `closing`.

**GitHub push (psicopompo).** `hl-configs-git-push` failed from 2026-12-05 to 2026-12-10, on the last days at the size guard on that 573 MB copy. There were no unpushed commits, so no history was rewritten. The mirror `.gitignore` gained `kuma.db.*`, `*.env.*` (except `*.env.example`), the Miracena `wp-config.php`, `clients.toml.pre-rot`, new Steam `localconfig.vdf` copies and two temporary git worktrees (`mnemocine-ops-hb133`, `sb008-sweep`, whose files tripped the secret guard). All stay on the NAS. Push `ab9b1b01` succeeded 2026-12-10 18:55.

### Four compose projects added to the mirror (2026-12-10, HB-153)

`GOLDEN_FILES` gained the compose file only (never the `.env` beside it) of `aiostreams` and `comet` on kavure and of `glances` on ybytu. `winboat` on psicopompo has a literal password in its compose, so a function chained into `POST_CMD` writes a redacted copy, `psicopompo/golden/home/edu/.winboat/docker-compose.redacted.yml`. Proof 2026-12-10: sha256 equal live and mirrored for both kavure files after a real run, and a real psicopompo unit run produced the redacted file; ybytu was checked with `--dry-run` only, its copy arrives with the next timer run. The kavure proof run used a temporary conf that held back four subtrees with pending rotations, so it deleted nothing and did not touch the health stamp. Rollback: restore `/etc/config-backup.conf.bak-20261210-compose` (kavure, ybytu) or `/etc/config-backup.conf.bak-20261210-winboat` (psicopompo).
