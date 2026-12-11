---
tags: [homelab, docs]
---

# systemd system units start with an empty `HOME` — fleet audit

> **Verdict (2026-12-04, 20:30–21:00 −03, five hosts, 516 units):** a system unit that does not declare `User=` starts with `HOME` **set to the empty string**, so every consumer of `$HOME`, `~`, `git config --global`, `restic` or `ssh` without `-i` runs blind — and, unlike a missing binary, it usually exits `0`.
> After the fix landed today in `/usr/local/bin/etckeeper-push` (line 10, identical SHA-256 on all five hosts) **no script in the fleet is broken by this class**: 26 unit/script pairs that do touch `HOME` are protected by `User=`, by `Environment=HOME=…` or by an absolute path, and 84 have no functional `HOME` use at all.
> The audit did expose two adjacent failures that produce the same symptom (a job that never runs while the unit reports `success`): **26 units carry `User=edu` on four hosts where that account does not exist**, and **three psicopompo units execute scripts that are not installed**.

## 1. The measurement

`systemctl` and `systemd-run` were used with `sudo -n` (NOPASSWD on psicopompo); without it polkit opens a password dialog on the owner's desktop session and fails.

| Host | systemd | Units inspected | `HOME` in a default system unit |
|---|---|---|---|
| psicopompo | 262 (262.2-1-arch) | 70 | `[]` |
| kavure | 255 (255.4-1ubuntu8.18) | 127 | `[]` |
| kuaray | 255 (255.4-1ubuntu8.19) | 85 | `[]` |
| ybyra | 255 (255.4-1ubuntu8.18) | 121 | `[]` |
| ybytu | 255 (255.4-1ubuntu8.18) | 113 | `[]` |

The proof command, run on each host, brackets the value so the empty string is visible:

```sh
sudo -n systemd-run --wait --pipe -q /bin/sh -c 'echo ROOT-DEFAULT HOME=[$HOME] XDG=[$XDG_CONFIG_HOME]'
# ROOT-DEFAULT HOME=[] XDG=[]
```

`HOME` is not "unset": it exists and is empty. `${HOME:-/root}` therefore still repairs it (empty counts as unset for `:-`), which is why the guard in `etckeeper-push` works.

## 2. It is `User=` that gives a unit a `HOME` — nothing else

The same command with an explicit user or an explicit `Environment=` restores it:

```sh
sudo -n systemd-run --wait --pipe -q -p User=edu    /bin/sh -c 'echo USER-EQ-EDU HOME=[$HOME]'
#   USER-EQ-EDU HOME=[/home/edu]
sudo -n systemd-run --wait --pipe -q -p User=root   /bin/sh -c 'echo USER-EQ-ROOT HOME=[$HOME]'
#   USER-EQ-ROOT HOME=[/root]
sudo -n systemd-run --wait --pipe -q -p Environment=HOME=/root /bin/sh -c 'echo ENV-HOME HOME=[$HOME]'
#   ENV-HOME HOME=[/root]
```

Measured on the non-root accounts that exist on each host: `User=kavure` → `HOME=[/home/kavure]`, `User=kuaray` → `HOME=[/home/kuaray]`, `User=ubuntu` → `HOME=[/home/ubuntu]`, `User=ollama` on psicopompo → `HOME=[/var/lib/ollama]`.
Consequence: **a unit that runs as root without `Environment=HOME=` is the only unit that starts blind.** `User=root` written out explicitly also fixes it — the empty case is the *absence* of the directive, not the choice of root.

What the failure looks like, measured on psicopompo:

```sh
sudo -n systemd-run --wait --pipe -q /bin/sh -c 'echo HOME=[$HOME]; /usr/bin/git config --global --get safe.directory; echo git_rc=$?'
# HOME=[]
# git_rc=128
# fatal: $HOME not set
```

With the guard that `etckeeper-push` now carries on line 10:

```sh
sudo -n systemd-run --wait --pipe -q /bin/sh -c 'export HOME="${HOME:-/root}"; echo HOME=[$HOME]; /usr/bin/git config --global --get safe.directory; echo git_rc=$?'
# HOME=[/root]
# /mnt/BACKUP/repos/git/etckeeper-psicopompo.git
# git_rc=0
```

## 3. How the audit was run

```sh
# 1) every unit that can run: enabled services + services triggered by an enabled timer + anything installed in /etc
for u in $(systemctl list-unit-files --type=service --state=enabled --no-legend | awk '{print $1}'); do systemctl show -p Id -p FragmentPath -p DropInPaths -p ExecStart -p Environment -p EnvironmentFile -p User "$u"; done

# 2) keep ExecStart whose first token is not a compiled binary, copy the scripts, then grep them
rg -n '\$\{?HOME|git config --global|~/|\.netrc|\.ssh|cargo |npm |gh |restic |rclone |sops |ssh ' <script>
```

207 distinct `host → script` targets were extracted: 101 exist as text, 12 are compiled binaries (out of scope), 94 do not exist on that host.
`EnvironmentFile=` and timers were checked too: no timer carries an `ExecStart`, no unit file calls `systemd-run`, no `Environment=HOME=` is set empty and no unit uses `SetLoginEnvironment=no`/`UnsetEnvironment=HOME` — so the only empty-`HOME` units are plain root units.

## 4. The fleet table

Class **(a)** breaks under systemd; **(b)** harmless (`HOME` only in a comment, or no functional use); **(c)** already protected. `—` means not auditable: the script is not installed on that host.

| Host | Unit | Script | Uses `HOME`? | Class | Proof |
|---|---|---|---|---|---|
| all five | `hl-etckeeper-push` | `/usr/local/bin/etckeeper-push` | yes — `$HOME` + `git config --global` | **c** (fixed today) | line 10 `export HOME="${HOME:-/root}"`; `git` returns `fatal: $HOME not set` (rc 128) without it and the entry `/mnt/BACKUP/repos/git/etckeeper-psicopompo.git` (rc 0) with it; kavure ran it at 2026-12-04 20:16:16 → `push kavure ok 748de352…` |
| psicopompo | `hl-access-audit` | `mnemocine/security/audit-access-fleet.sh` | yes — `$HOME/.ssh/authorized_keys` | **c** | `User=edu` → `HOME=[/home/edu]` |
| psicopompo | `hl-mnemocine-docs-sync`, `hl-ceduardorodrig-docs-sync` | `/usr/local/bin/homelab-docs-sync` | yes — `$HOME/.local/state` for the log | **c** | `User=edu` |
| psicopompo | `hl-configs-git-push` | `/usr/local/bin/configs-git-push` | yes — `git fetch/push` over edu's key | **c** | `User=edu`; the script's own line 20 says the credential lives in edu's `HOME` |
| psicopompo | `hl-kuma-backup` | `/usr/local/bin/kuma-backup.sh` | yes — `scp` resolves `~/.ssh` | **c** | `User=edu` |
| psicopompo | `hl-sops-store-guard` | `/usr/local/bin/sops-store-guard` | yes — `$HOME/.config/sops/age`, `$HOME/.local/state`, `restic ls` | **c** | `User=edu` |
| psicopompo | `hl-arandu-sync` | `/usr/local/bin/hl-arandu-sync` | `~` only in a comment (line 47) | **b** | `User=edu` besides |
| psicopompo | `hl-autopilot`, `-engage`, `-learn`, `-metrics` | `/usr/local/bin/hl-autopilot` | yes — `cargo`, `sops` | **c** | `User=edu` + `Environment=HOME=/home/edu` |
| psicopompo | `hl-restic-configs-backup` | `/usr/local/bin/restic-configs-backup` | yes — `restic` cache | **c** | `Environment=HOME=/root XDG_CACHE_HOME=/root/.cache` |
| psicopompo | `hl-restic-configs-check` | `/usr/local/bin/restic-configs-check` | yes — `restic` cache | **b** (degrades) | `env -i PATH=/usr/bin:/bin restic … snapshots` → `unable to open cache: … neither $XDG_CACHE_HOME nor $HOME are defined`, **rc=0**; the check still runs uncached — `/var/log/restic-check.log`, 2026-11-29 06:00, `no errors were found` |
| psicopompo | `hl-rclone-gdrive-backup` | `/usr/local/bin/rclone-gdrive-backup` | no — both calls pass `--config /home/edu/.config/rclone/rclone.conf` | **b** | absolute config, no `~` |
| psicopompo | `hl-hygiene` | `/usr/local/bin/hl-hygiene` | no — `cargo`/`node_modules` there are directory names | **b** | `Environment=HOME=/root` anyway |
| psicopompo | `hl-arm-hunt`, `hl-arm-hunt-watchdog` | `/usr/local/bin/arm-hunt` | `~/.oci/config` only in the header comment | **b** | `Environment=HOME=/home/edu` |
| kavure | `hl-autopilot`, `-engage`, `-learn`, `-metrics` | `/usr/local/bin/hl-autopilot` | yes — `cargo`, `sops` | **c** | `User=kavure` + drop-in `10-kavure.conf` `Environment=HOME=/home/kavure` |
| kavure | `hl-autopilot-watchdog` | `/usr/local/bin/hl-autopilot-watchdog` | no | **b** | `Environment=HOME=/root` |
| kavure, kuaray, ybyra, ybytu | `hl-hygiene` | `/usr/local/bin/hl-hygiene` | no | **b** | `Environment=HOME=/root` |
| kavure, kuaray, ybyra, ybytu | `hl-restic-configs-backup` | `/usr/local/bin/restic-configs-backup` | yes — `restic` cache | **c** | `Environment=HOME=/root` |
| kavure, kuaray, ybyra, ybytu | `hl-miracena-backup` | `/usr/local/bin/miracena-backup` | yes — `rsync`, `docker exec` into the NPM container | **c** | `Environment=HOME=/root XDG_CACHE_HOME=/root/.cache` |
| kuaray | `hl-miracena-restore-verify` | `/usr/local/bin/miracena-restore-verify` | yes | **c** | `Environment=HOME=/root` |
| kavure, kuaray, ybyra, ybytu | `hl-container-metrics`, `hl-dnat-audit`, `hl-nfs-container-recover`, `hl-valheim-restart`, `hl-sumaenima-backup` | various | no — `docker` CLI only | **b** | `docker ps/inspect` do not read `~/.docker` for these verbs |
| psicopompo | `hl-monitoring-backup`, `hl-n8n-backup`, `hl-sumaenima-backup` | `/usr/local/bin/monitoring-backup`, `n8n-backup`, `sumaenima-backup` | — | **—** | scripts absent on the host (`tar` → `Cannot stat`); the unit would fail 203/EXEC |

Counted over the 207 targets: **class (a) = 0**, class (b) = 84 unit/script pairs, class (c) = 26, compiled = 12, script absent = the rest.
Two root-only scripts that `tar` could not read (mode 0700) were inspected with `sudo -n grep`: `health-files-metrics.sh` (kuaray, ybytu, kavure) and `miracena-egress-guard.sh` (kuaray) — neither touches `HOME`.

## 5. Why `etckeeper-push` was the only victim, and why it lied

The script pushed for 116 days into `>/dev/null 2>&1 || true` and ended with `exit 0`, so `systemd` recorded `success` while `git` was dying at `git config --global` with `fatal: $HOME not set`.
Two independent defects had to line up: the empty `HOME`, and the swallowed exit status. The current file fixes both — the `export` at line 10 and `die()` on every failure path, including a tip comparison against the bare repo.
The five copies are byte-identical (`sha256sum /usr/local/bin/etckeeper-push` → `35fa5decf88e2c8cbc4f29e15617329967b234b3f2ea50685cb69fc8ea832f98` on psicopompo, kavure, kuaray, ybyra, ybytu), so the fix is not drifting per host.

## 6. Two adjacent failures the same audit exposed

| Finding | Evidence | Effect |
|---|---|---|
| **26 units run as `User=edu` on hosts without that account** — kavure 6, ybyra 10, ybytu 10 (`hl-access-audit`, `hl-arandu-sync`, `hl-configs-git-push`, `hl-mnemocine-docs-sync`, `hl-ceduardorodrig-docs-sync`, `hl-sops-store-guard`, `hl-autopilot*`) | `getent passwd edu` → only psicopompo has it (uid 1000) | each would fail with status 217/USER the moment a timer is armed; today they are `inactive`, `Result=success`, no timer — dormant, not running |
| **94 `host → script` targets do not exist on the host that declares them** | `for f in …; do [ -e "$f" ]` | the unit reports `success` only because it never started; the first trigger is a hard 203/EXEC |

Both are "the unit exists, the job does not", which is the same lie as the 116-day push: silence is not success.
Tracked as **GB-619** (`governance/backlog.md`): make `stenio --scope homelab` report, per host, every unit whose `ExecStart` path or `User=` does not exist instead of leaving it to a manual sweep like this one.

## 7. Rules for the next unit

- A root unit that runs a script touching `HOME`, `~`, `git`, `ssh`, `restic`, `sops` or `cargo` **must** carry `Environment=HOME=/root` — or the script must `export HOME="${HOME:-/root}"` as its first executable line.
- Prefer `User=<account>` over `root` when the job needs a real home: `systemd` then supplies `HOME` from `/etc/passwd` and the unit stays honest.
- Never silence a job with `|| true` / `>/dev/null 2>&1` on the failure path; a backup that cannot prove it ran must exit non-zero.
- A `User=` naming an account that does not exist on the host is drift, not a default: check `getent passwd <user>` before copying a unit to another host.
- Prove any new unit with `sudo -n systemd-run --wait --pipe -q /bin/sh -c 'echo HOME=[$HOME]'` before arming the timer.

## 8. See also

- [`../servers/psicopompo.md`](../servers/psicopompo.md) — the host with 26 of the 28 `HOME`-touching unit/script pairs.
- [`../servers/kavure.md`](../servers/kavure.md) — `User=kavure` + drop-in `HOME=/home/kavure` pattern.
- [`../backups/`](../backups/) — the backup chain that the 116-day `etckeeper-push` silence left unverified.
