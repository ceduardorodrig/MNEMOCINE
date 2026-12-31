---
tags: [homelab, server, psicopompo, gaming, docker, storage, power, gpu, nvidia, rebar]
pending: [HB-121, HB-139, HB-152, GB-610, HB-161]
---

# psicopompo

> **2026-12-31:** Hyprland and the `hyprland-focused-booster` fork were removed from psicopompo; Umbriel is the desktop (see [hyprland-removal-plan](../guides/hyprland-removal-plan.md)). Hyprland details below are history.

**Role:** Primary host — physical local workstation and build node  
**Default Shell:** fish (`/bin/fish`) — zsh and bash also available  

## Hardware Specifications

| Component | Specification |
|---|---|
| **OS** | CachyOS Linux (Arch-based rolling distribution) |
| **Kernel** | 7.3.7-2-cachyos-bore (verified 2026-12-04, `uname -r`) |
| **CPU** | Intel Xeon E-2246G @ 3.60 GHz — 6C/12T |
| **GPU** | NVIDIA GeForce RTX 5050 |
| **RAM** | 46 GB (ZRAM: 46.9 GB zstd compressed RAM) |
| **PSU** | Dazz ROP 550 W (`63000001` / OEM `DZ-550`), ATX `140×150×86 mm`, 80 Plus Bronze (CLEAResult-registered under Rio Branco/Dazz, 2020-11-24), active PFC, 100–240 V, `+12 V` **41 A / 492 W** (`Imin` 0.6 A), `+3.3 V` / `+5 V` 18 A each (**95 W** combined, group-regulated signature), protections `UVP/OVP/OPP/SCP` (no `OCP`/`OTP` in manual), 2× PCIe 6+2-pin daisy-chained on 1 cable (owner manual verified 2026-12-15; [KaBuM listing](https://www.kabum.com.br/produto/196349/fonte-dazz-rop-atx-550w-80-plus-bronze-pfc-ativo)). |
| **Power limits** | CPU PL1 80 W / PL2 112 W (read 2026-12-13, `/sys/class/powercap/intel-rapl:0/constraint_{0,1}_power_limit_uw`); GPU 130 W (`nvidia-smi`, default = max). Idle read 2026-12-13: CPU package ≈ 37 W, GPU ≈ 36 W. No wall-power measurement exists; Prometheus `rapl` collector reports 0 on this host. |
| **OS Disk** | 465,8 GB NVMe (Kingston NV3, `SNV3S500G`) — `/dev/nvme0n1p2` is `/` (verified 2026-12-04, `lsblk -dno NAME,SIZE,MODEL` + `findmnt /`) |
| **PCIe Work Disk** | 1,8 TB NVMe (Kingston NV2, `SNV2S2000G`) — `/dev/nvme1n1p5` → `/mnt/NVME_PCI` — Btrfs array |
| **SATA SSD** | 448 GB (Kingston A400) — `/mnt/SSD_SATA` |
| **Scryfall Mirror SSD** | `/mnt/SSD_SATA/scryfall-mirror` — Bulk JSON and high-res card cache for Arandu, exported via NFS to kavure |
| **SATA HDD** | 932 GB (Seagate 1 TB) — `/mnt/HDD_SATA` (Btrfs) |
| **SATA HDD (Backup)** | 932 GB (1 TB) — `/mnt/BACKUP` (Btrfs NAS root) |
| **MicroSD** | 116 GB — `/dev/sdd1` — exFAT |
| **Swap** | 46.9 GB pure ZRAM (zstd, priority 100) — zero disk swap wear |
| **Tailscale IP** | 100.82.51.112 |
| **Tailscale DNS** | psicopompo.chimaera-heptatonic.ts.net |
| **Network** | Intel I219-LM Gigabit Ethernet |
| **MTU (PPPoE)** | **1492** (NetworkManager) configured 2026-10-07 to eliminate MTU mismatch drops across WAN. **Effective UDP ceiling is 1464 B** (`1492 − 20 IPv4 − 8 UDP`): any application that needs a 1472-byte UDP payload is unsatisfiable on this host regardless of route, and `tailscale0` sits at 1280 giving a 1233-byte QUIC budget (see [`../network/mtu-pppoe.md`](../network/mtu-pppoe.md) and HB-122) |

> **External drive (HB-001, resolved 12/10; reconnected 2026-11-17):** the `EXPANSION-2TB` (Seagate `ST2000LM007-1R8174`, serial `ZDZ6D6X9`) is a **USB external** previously connected for staging and quarantined since 12/09. On 2026-11-17 it was found reconnected as `/dev/sdf` (unmounted, `25,320` reallocated, `32` pending, `32` uncorrectable sectors) and silenced in Alertmanager for 30 days (`89fae8ed-3550-4a6e-bb39-936cfe66f788`) until physically unplugged. Current internal disks (verified 2026-12-04, `lsblk -dno NAME,SIZE,MODEL`): `sda`/`sdc` (1 TB HDDs), `sdb` (480 GB SSD), `nvme0n1` (465,8 GB, `SNV3S500G` — **the OS disk**, `/` on `nvme0n1p2`), `nvme1n1` (1,8 TB, `SNV2S2000G` — `/mnt/NVME_PCI`).
>
> **Container health monitoring (2026-11-16):** `/etc/hl-container-check.conf` explicitly lists the permanent containers (`registry`, `steniorec`, `dockerproxy`, `autoheal`, `glances`, `watchtower`, `node-exporter`, `promtail`), excluding on-demand `comfyui` and `WinBoat`, preventing fallback to `registry`-only checks.

> **Stray `NVME_PCI/NVME_PCI` directory (HB-024, resolved 12/10):** an **empty** duplicated path `/mnt/NVME_PCI/NVME_PCI/docker-data/volumes/sumaenimahub_umami_data/_data` existed since **2026-09-28**. Root cause: the `SUMAENIMA-HUB` `scripts/deploy-swarm.sh` guard ran `mkdir -p "$NVME_UMAMI"` **inside** a helper container that already mounted the host `/mnt/NVME_PCI` at `/mnt` — so the host path was re-prefixed (doubled) on the host. The directory was **removed** (no container, volume or compose referenced it) and the script now **re-roots** the path (`$NVME_REL`).

## GPU / NVIDIA Architecture — ReBAR & DDC/CI

> **GPU:** NVIDIA GeForce RTX 5050 (proprietary driver). The Dell OEM BIOS disables ReBAR toggle, but the Linux kernel enforces it dynamically.

### Resizable BAR (ReBAR) Implementation
- **Kernel Command Line Activation:** `nvidia.NVreg_EnableResizableBar=1` in `/etc/default/limine` → regenerates `limine.conf` across boot targets.
- **Verification Commands:**
  - `grep EnableResizableBar /proc/driver/nvidia/params` $\rightarrow$ reports `1`
  - `lspci -vvv -s 01:00.0` $\rightarrow$ reports `Region 1: Memory at ... [size=8G]` (64-bit prefetchable)

### Audio Pipeline: GB207 HDMI Audio Disablement
The NVIDIA proprietary driver spawns 6 duplicate HDMI audio sinks for a single display. WirePlumber disables the redundant GB207 controller via `~/.config/wireplumber/wireplumber.conf.d/51-disable-gb207.conf` (`device.disabled = true` on `alsa_card.pci-0000_01_00.1`), preserving built-in analog audio, Bluetooth headphones, and Punktfunk virtual outputs.

### Zen Browser hardware video decoding on NVIDIA (measured 2026-12-13)
Zen 1.25.1b (Firefox 161 base) decoded video in software (CPU package 77–87 °C while playing) until the Vulkan Video path was forced on. **Working configuration, with the RDD sandbox left ON:**
- `media.hardware-video-decoding-vulkan.enabled = true` (set in `about:config`, stored in `prefs.js`).
- `media.hardware-video-decoding-vulkan.force-enabled = true` and `media.hardware-video-decoding-vulkan.direct-export.enabled = true` (appended to the profile `user.js`, `~/.config/zen/gr4aacr8.Default (release)/user.js`). `force-enabled` is the one that matters: without it `about:support` → Decision Log reports `HARDWARE_VIDEO_DECODING_VULKAN` as `FEATURE_FAILURE_VIDEO_DECODING_VULKAN_TEST_FAILED` and the log says `Vulkan FFmpeg decoder disabled`. Whether `direct-export` is also required was **not isolated**.
- Result (`MOZ_LOG=FFmpegVideo:5`): `Vulkan FFmpeg init successful`, `IsHardwareAccelerated=true` for VP9 and AV1; `nvidia-smi dmon -s u` decoder column 4–7 %; CPU package 57 °C, no new `package_throttle_count` events.
- **Why the VA-API route was dropped:** with `libva-nvidia-driver` the log shows `Failed to create VA-API device context` while the RDD sandbox is on; it only worked with `MOZ_DISABLE_RDD_SANDBOX=1`, which Mozilla developers advise against (Bugzilla 1743926) — not needed with Vulkan. Intel iHD (`MOZ_DRM_DEVICE=/dev/dri/renderD128`) never started VA-API in Zen and the UHD P630 has no AV1 decode (`vainfo`).
- Stack facts: NVIDIA driver 620.85.02, FFmpeg 9.1 (`pacman -Q ffmpeg`), Vulkan video decode extensions present on the RTX 5050. If a Zen or driver update brings back `Vulkan FFmpeg decoder disabled`, check `about:support` → Graphics → Decision Log first.

### Bleeding-Edge Bluetooth Stack Tuning (2026-11-02)
To guarantee seamless multi-device coexistence without preemption or pairing lockups across Wayland/Hyprland (Noctalia shell), `/etc/bluetooth/main.conf` was tuned and canonized into `/etc/config-backup.conf` (`GOLDEN_FILES` mirrored to NAS):
- **`MultiProfile = multiple`**: Enables simultaneous Multi-Profile Multiple-Devices (MPMD) configurations, preventing concurrent audio devices (e.g. JBL Flip 6 speaker + JBL Tune 770NC headset + Xbox Wireless Controller) from preempting or resetting each other's A2DP/HFP endpoints.
- **`FastConnectable = true`**: Activates page scan parameter acceleration to cut reconnect latency from ~3s to sub-second.
- **`AlwaysPairable = true` & `PairableTimeout = 0`**: Prevents the adapter from dropping into `Pairable: no` when no DE pairing agent is running, enabling instant headless/Noctalia pairing.
- **`JustWorksRepairing = always`**: Automatically authorizes BLE Just-Works repair handshakes for keyless peripherals without blocking on absent desktop confirmation dialogues.
- **`Experimental = true` & `KernelExperimental = true`**: Enables official BlueZ `BatteryProvider` D-Bus export alongside CachyOS kernel experimental features: Simultaneous Central & Peripheral roles, and Bluetooth Quality Report (BQR) link monitoring.
- **`AutoEnable = true`**: Guarantees default powered state across boots and resumes.
- **PipeWire Codec Suite**: Native SPA modules active for LDAC, AAC, AptX, AptX HD/LL, Opus, FastStream, and SBC-XQ.

## Primary Roles & Services

- **Tailnet NAS (NFSv4):** Exports `/mnt/BACKUP/media/music` and `/media/books` + `/mnt/BACKUP/sumaenima-server-kavure` to kuaray and kavure (see [`network/nfs.md`](../network/nfs.md)).
- **Workstation & Gaming Host:** Hyprland Wayland environment with native scrolling layout; games executed locally; dedicated multiplayer servers offloaded to kavure.
- **Sumænimá GPU Inference & Build Node:** Runs local AI transcription (`steniorec` with Whisper in Rust + CUDA) and standalone GPU vision/audio services. Sole authorized container build node.

## Wayland Session — Hyprland Lua Configuration (2026-11-08)

Hyprland 0.56+ reads a Lua config tree: `~/.config/hypr/hyprland.lua` `require()`s
`~/.config/hypr/config/{animations,autostart,colors,decorations,variables,environment,inputs,binds,misc,monitors,windowrules,workspaces}.lua`
plus the HyprMod-generated `~/.config/hypr/hyprland-gui.lua`. Session start is owned by
`greetd` → `/usr/bin/start-hyprland` (uwsm, `wayland-wm@hyprland.desktop.service`).

**Failure fixed here (HB-119).** On 2026-11-08 the session aborted four times in a row
(`SIGABRT`, `coredumpctl list`) at `CConfigManager::postConfigReload` →
`Config::Supplementary::CPropRefresher::executeScheduledRefreshImmediately` →
`CInputManager::setKeyboardLayout`, and greetd fell back to a Plasma session. The trigger was
`hl.exec_scheduled_prop_refresh_immediately()` at the end of `sync_secondary_workspaces()` in
`config/workspaces.lua`: that file runs the function at top level (and again from its
`config.reloaded` handler, which fires inside `postConfigReload`, i.e. during
`CCompositor::initManagers`, before any input device exists), so a prop refresh that touches
keyboard layouts ran against a half-initialised input manager: `PropRefresher.cpp` calls
`g_pInputManager->setKeyboardLayout()` with no null guard (every sibling branch checks its
pointer) and `CCompositor::initManagers` builds the ConfigManager (`Compositor.cpp:678`) before
the InputManager (`:737`), so the forced refresh dereferences a null `g_pInputManager` — the
crash handler turns that SIGSEGV into the SIGABRT seen in `coredumpctl`. The block is still
unguarded on `main`, so there is no version to upgrade to and no downgrade that helps. Hyprland
already executes one
scheduled prop refresh at the end of the event, so the explicit call was redundant on the load
path and the statement was removed. Backup of the previous file:
`~/.config/hypr/config/workspaces.lua.bak-20261108`. **Confirmed in the real session:** the
owner logged in from the greeter at **14:09:33** and the compositor has run since with no
coredump at all (`loginctl show-session 4 -p Desktop` → `Hyprland`;
`coredumpctl list --since "2026-11-08 14:09"` → none). HB-119 archived 2026-11-08.

**Diagnostic recipe (reusable).** `Hyprland -c <cfg>` runs nested inside the current Wayland
session and reproduces start-up aborts with the crash report in `~/.cache/hyprland/` — this is
what made bisecting the `require()` list possible (`coredumpctl list` alone only shows the
stack). `Hyprland --verify-config` and `--systeminfo` are **not** usable as health checks on
0.57.1-1.1: both dump core on their own (destructor and `Helpers::SystemInfo::getSystemInfo`
respectively).

### Session save / restore

**Current (2026-11-09): `hl-hypr-session-track.service`.** A Rust daemon in
`MNEMOCINE-OPS/provisioning/hypr-session-track` (commits `07158e9`, `972cfcc`) keeps
`saved-session.json` exact by reading `$XDG_RUNTIME_DIR/hypr/<sig>/.socket2.sock`: every
`openwindow` / `closewindow` / `movewindow` / workspace event is applied to an in-memory map and,
when the resulting list differs from what was last written, the file is replaced atomically
(temp + rename) with the previous version kept as `.prev`. No timer, no polling and no shutdown
hook — so a crash or a power cut leaves the last true state, which is the entire point. Verified
on the live session: **2 760 kB RSS, 1 thread, zero CPU ticks**; the bash+jq timer it replaced
spent 40 ms of CPU per run, 720 runs a day. Event payloads were read from the v0.57.1 source
(`Window.cpp:1434`): `openwindow` carries the workspace **addressable** name, while the wiki still
documents a display name. Commands: `systemctl --user status hl-hypr-session-track.service`,
`journalctl --user -u hl-hypr-session-track.service -f`, `hypr-session-track --once` (print the
list), `--write` (repair a stale file immediately), `--dry-run` (log instead of write).
**Retired 2026-11-09:** `hypr-session-save.service`, `hypr-session-save.timer` and the
`~/.local/bin/hypr-session-save` script were moved to
`~/.local/state/hypr-session-save-retired-20261109/` (timer disabled first, `daemon-reload`
afterwards). Rollback: move them back, `systemctl --user daemon-reload && systemctl --user enable
--now hypr-session-save.timer`, then disable the daemon unit.

**Observation window, interim reading 2026-11-26 (HB-121, day 17 of about 28):** the user unit is
`enabled` and active, `NRestarts=0` in the current boot; the journal shows it starting again after
each of the 7 reboots since 11-09 (13th, 14th twice, 15th, 18th, 21st, 24th). `coredumpctl` lists no
Hyprland crash after the install, so the crashed-session case is **not yet exercised**. Whether each
restore brought back the right set is not logged (owner observation needed). **Fixed 2026-12-03 (`HB-121`):**
AppImage resolution (`/.mount_` rejected in `is_sandbox`, resolved via `/proc/<pid>/environ` `APPIMAGE=` + `cmdline` args) now writes `/home/edu/.local/bin/SCSKiller-x86_64.AppImage` instead of `/tmp/.mount_SCSKil*`; `Entry` now persists `"class"` after `"cmd"` (preferring launcher `class` over `steam_app_*` on dedupe); and a 30s `BootSettleGuard` prevents `seeded 0 window(s)` from clobbering `saved-session.json` and `.prev` during boot. The tracker source commits are still
only local (`mnemocine-ops` `main`, ahead of `origin`).

**Stremio failed to reopen at boot, fixed 2026-12-03 (HB-152 tracks the repo gate).** `/usr/bin/stremio`
is a bash wrapper that exports `SERVER_PATH=/usr/share/stremio/server.js`, `LC_NUMERIC=C`,
`ANV_DEBUG`, `GSK_RENDERER=opengl` and `GSETTINGS_SCHEMA_DIR` before it execs
`/usr/lib/stremio/stremio`. The tracker saved `/proc/<pid>/cmdline` verbatim
(`/usr/lib/stremio/stremio`), so at boot `uwsm app -- /usr/lib/stremio/stremio` exited after 717 ms
for lack of `SERVER_PATH`. Two layers now cover it: (a) `com.stremio.Stremio = stremio` in the
`[class_commands]` section of `~/.config/hypr-session-track/config.conf`; (b) a desktop-entry
fallback in `src/lib.rs` (`resolve_desktop_command_in`): when `argv[0]`/`exe` is under `/usr/lib*`
or `/opt`, the command becomes the `Exec=` of the `.desktop` entry whose file stem is the window
class (else whose `StartupWMClass` matches), with `%u`/`%f` types dropped and `Terminal=true` /
`DBusActivatable=true` entries refused; `/usr/bin` and user paths are never rewritten. Verified on
the live session with the `[class_commands]` line temporarily commented out: `--write` still wrote
`"cmd": "stremio"`, then the line was restored. `/usr/local/bin/hypr-session-track` was rebuilt and
reinstalled (the previous install ran a `target/release` build older than its sources) and
`hl-hypr-session-track.service` restarted. `stenio gate` on the repo rejects it on `GOV-AGENT-LAWS`
(no `AGENTS.md` at the root) → `HB-152`; writing that file needs owner consent.

**Licence migrated to GPL-3.0-only, 2026-12-04 (`HB-121`).** The standalone public repository
`HYPR-SESSION-TRACK` (checkout `/mnt/NVME_PCI/homelab/hypr-session-track`) had shipped as MIT, which
[`licensing-policy.md`](../../governance/licensing-policy.md) §2 bans for public tools. PR #3 (merge
`96ed083`, merged on green CI by the engine with `stenio hub merge`) replaced `LICENSE` with the full GNU
GPL v3 text (674 lines, sha256 `605e9047…`, byte-identical to the copies shipped by
`with-smooth-motion`, `mcmojave-cursor-unified` and `mnemocine`), set `license = "GPL-3.0-only"` in
`Cargo.toml`, and stated the licence in the README badge and section. Verified after the merge:
`gh api repos/ceduardorodrig/HYPR-SESSION-TRACK --jq .license.spdx_id` → `GPL-3.0`, and the remote
`LICENSE` hashes to `605e9047…`. Rollback: `git revert -m 1 96ed083` on a new branch, merged with
`stenio hub merge`.

**CI on `main` had been red since #2; fixed in the same PR (`40e4507`).**
`desktop_entry_replaces_a_usr_lib_binary_but_not_a_usr_bin_one` wrote `/usr/lib/stremio/stremio` as
`argv[0]` and depended on the host having Stremio installed, because `launchable()` stats the path: on the
runner the desktop-entry branch was never reached and the assertion compared the class with the expected
command. `resolve_command_full` now takes an injectable existence probe next to the injectable
desktop-entry search path, and the test supplies it. Proof both ways: the pre-PR copy of the test fails and
the new one passes under `bwrap --dev-bind / / --tmpfs /usr/lib/stremio cargo test --lib desktop_entry`;
28/28 tests green locally.

**`HB-152` premise re-measured 2026-12-04:** `stenio --path .` (v5.8.1) reports **zero violations** on both
`hypr-session-track` and `hyprland-focused-booster`, so `GOV-AGENT-LAWS` no longer reproduced and the row's evidence looked stale. **Superseded 2026-12-06 (engine 5.10.1):** `stenio --path . --gate` on both checkouts now exits 1 with `[GOV-AGENT-LAWS] AGENTS.md:1: AGENTS.md not found in repository root`, so the gate error reproduces again and `HB-152` is live; an `AGENTS.md` is the owner's call, not a gate error. The merged branch
`chore/gpl-3.0-only` was deleted from GitHub by the owner the same day (`GATE-HISTORY` and `GATE-SELF` refuse
ref deletion and the override for agents; verified after: `gh api …/branches` lists only `main`,
`docs/uppercase-repo-url` and `feat/desktop-exec-resolution`).

- **Saver (retired 2026-11-09, kept as history):** `~/.config/systemd/user/hypr-session-save.service` (oneshot, `PartOf=`/`After=graphical-session.target`) runs `~/.local/bin/hypr-session-save`, which reads `hyprctl clients -j`, drops system classes (noctalia, portals, polkit, hyprlock), maps `class` to an executable and writes `~/.config/hypr/saved-session.json` as `[{workspace, cmd}]` — **one entry per app, no pid, geometry or floating state**. It refuses an *empty* list, and since 2026-11-09 it also refuses a save that would leave fewer than half of the current entries.
- **Restorer:** `~/.config/hypr/config/autostart.lua` (`restore_saved_session()`, called from `hl.on("hyprland.start")`) parses `{workspace, cmd, class?}` (preserving `\"`/`\\` unescaping and backward compatibility), registers named `hl.window_rule` handles (`session_restore_*`, top-level `workspace = target_ws .. " silent"`, with `title = "negative:^(Launching\\.{3})$"` for `steam`, skipping permanent `windowrules.lua` gaming classes and falling back to `[workspace N silent] uwsm app -- <cmd>` when `class` is absent, plus `m.enabled` check for `PF-*` secondary monitors), and disables them after 60s via `hl.timer(..., { timeout = 60000, type = "oneshot" })`. Updated 2026-11-21 alongside `uwsm app -- noctalia` so all restored apps and Noctalia enter `app.slice` scopes for `hyprland-focused-booster` and `launch_apps_as_systemd_services` (`HB-128`), and updated 2026-12-03 (`HB-121`) for `hl.window_rule` workspace placement. Purely Lua at start — no service, no timer.
- **Guard (2026-11-09, owner decision: keep the automatic save).** `hypr-session-save` now refuses a save that would replace N entries with fewer than half of them, prints `hypr-session-save: refused to replace N entries with M …` to the journal and exits 0 (a guard, not a failure); `--accept-shrink` forces a legitimate big shrink. Every accepted save first copies the previous file to `saved-session.json.prev`, so one bad save is always one command away from undo. Verified both ways in a throwaway `HOME`: 10→4 refused with the file untouched, 10→4 with `--accept-shrink` accepted with `prev: 10`; the unit itself ran green (`Result=success`, `ExecMainStatus=0`). Timer re-enabled (`systemctl --user enable --now hypr-session-save.timer`).
- **Consequence to keep in mind:** with the periodic save on, the file mirrors what is open **when it fires** — it is a snapshot of reality, not a wish list. Today it holds `gale@3, kitty@1, steam@3, zen-browser@1`; the richer six-entry set survives at `saved-session.json.prev` and in the 05:00 mirror.
- **Incident 2026-11-08 (HB-120, resolved 2026-11-09):** the periodic trigger `hypr-session-save.timer` (`OnCalendar=*:0/2`, `Persistent=true`) had already been replaced by the `hyprland.shutdown` hook in `autostart.lua`, but it was still enabled, so at 14:38:02 it saved a degraded one-window session over the real six-entry list. The four crashed starts at 13:41–13:42 did **not** write the file (`hyprctl` had no socket, the script exits early) — the timer did. **Fixed:** timer stopped and disabled 2026-11-08; `saved-session.json` restored from `/mnt/BACKUP/configs-homelab/psicopompo/hypr/saved-session.json` (6 entries) with the damaged copy kept as `saved-session.json.bak-20261108`. Rollback: `systemctl --user enable --now hypr-session-save.timer` — done on 2026-11-09, now that the shrink guard exists.

- **Incident 2026-11-09 (self-inflicted, no data lost):** an agent cleaning up after a subagent that had launched a nested compositor deleted `/run/user/1000/hypr/` — the **live** session's IPC tree. The desktop kept drawing and `wayland-1` survived, so nothing looked wrong, but `hyprctl` and the event socket died for the rest of that session (status bar live state and any `hyprctl`-based script included) and the sockets cannot be re-bound without a relogin. Rule recorded in the agent runbook: never touch that tree for an instance you did not create; identify the live signature via `hyprctl instances` or a session process's `HYPRLAND_INSTANCE_SIGNATURE`. Fixed by the next login.
- **Cutover to the event-sourced tracker (done 2026-11-09):** the replacement is a Rust daemon that listens to `$XDG_RUNTIME_DIR/hypr/<sig>/.socket2.sock` and keeps `saved-session.json` continuously current, writing on **every** window event (no debounce, so the file has no temporal gap; no timer, no shutdown hook, so a crash or a power cut leaves the last real state). It has to be validated against a **live** socket, so the order is: reboot → log into Hyprland → run it with `--dry-run` and compare against `hyprctl clients` → enable `hypr-session-track.service` and disable `hypr-session-save.timer`. **Done on 2026-11-09:** the `hl.on("hyprland.shutdown")` hook was removed from `autostart.lua` (backup `autostart.lua.bak-20261109`, `luac -p` clean) — it never fired on SIGTERM/reboot and could not have completed inside the 50 ms Lua callback watchdog anyway (GB-239); until the daemon is enabled the periodic guarded timer is the only writer.

- **Hyprland 0.57.2 (released 2026-11-09, tag `11cbc6c5`) — does not fix our defects, does not break the tracker.** Verified independently by hashing the files at both tags: `PropRefresher.cpp` (the unguarded `g_pInputManager->setKeyboardLayout()` behind the 2026-11-08 abort) and `helpers/SystemInfo.cpp` (`--systeminfo` core) are **byte-identical** between v0.57.1 and v0.57.2, and so is `src/ipc/s2/Unix.cpp` — the event layer the session tracker parses is unchanged, and workspace payloads stay addressable. No `hl.*` removals and no new required keys; the one Lua behaviour change (window-destroy callbacks now receive a possibly-expired window ref) does not touch our config, which uses `fullscreen_state` in **window rules**, not `window.destroy` handlers. What 0.57.2 does change is unrelated: the expired-Lua-window crash fix, keybind modifier remap, XDG-activation urgent tokens, two config limits — and **realtime scheduling removed entirely** (`gainRealTime()` gone, `HYPRLAND_NO_RT` now inert), which is a deliberate upstream call worth knowing on a workstation before upgrading. Decision: upgrade is optional and must be its own change (revalidate the session afterwards), never stacked on another change. **Status 2026-11-09: the package is installed (`0.57.2-1.1`, 14:50:14) but NOT running** — the live compositor is still 0.57.1 (`hyprctl version` → `0.57.1`, commit `acc1aa0b`, pid 4060 started 14:49:23). It takes effect at the next boot, so when troubleshooting anything on this host, check `hyprctl version` (running) and not `Hyprland --version` (the binary on disk).

## `hl-sftp-mount` timer never fired (2026-12-06)

> **Verdict:** the unit was `active (running)` and armed, and it scheduled nothing. `hl-sftp-mount.service` carried `RemainAfterExit=yes`, so after the first run it stayed `active (exited)` for the rest of the boot; `OnUnitActiveSec=5m` needs a deactivation to count from, so `systemctl --user list-timers` answered `Trigger: n/a` with the last run on **2026-12-03 20:44** — the "recover every 5 min" declared in [`network/remote-access.md`](../network/remote-access.md) and [`services-catalog.md`](../services-catalog.md) never happened.

**Fix (minimal, one token):** `RemainAfterExit=yes` → `RemainAfterExit=no` in `~/.config/systemd/user/hl-sftp-mount.service`; the timer was left untouched. With `Type=oneshot` and no `RemainAfterExit`, each run ends `inactive (dead)` and `OnUnitActiveSec=5m` has its reference point. Keeping the mount idempotent is the script's job, not the unit's: `homelab-sftp-mount.sh` returns early when `gio mount -l` already lists `sftp://<host>/`, so a 5-minute cadence is one `gio` listing and never remounts a live share. Removing `RemainAfterExit` was preferred over `OnUnitInactiveSec` because it also makes the unit's state truthful — the mount helper is not a service that stays up.

| Check | Command | Result |
|---|---|---|
| Before | `systemctl --user list-timers hl-sftp-mount.timer --all` | `NEXT -  LEFT -  LAST Thu 2026-12-03 20:44:05` |
| Before | `systemctl --user show hl-sftp-mount.service -p ActiveState -p SubState` | `active` / `exited` |
| Verify syntax | `systemd-analyze --user verify hl-sftp-mount.service hl-sftp-mount.timer` | rc=0 |
| Apply | `daemon-reload`, stop the stale `active (exited)` state, `restart hl-sftp-mount.timer` | rc=0 |
| After — real run | `list-timers` → `LAST Sun 2026-12-06 14:51:27`; `show -p Result -p ExecMainStatus` | `success`, `0` |
| After — next trigger | `list-timers` → `NEXT Sun 2026-12-06 14:56:27`, second run 14:56:29, third 15:01:30 (`NEXT 15:06:30`) | fires every 5 min, `inactive (dead)` between runs |
| After — journal | `journalctl --user -u hl-sftp-mount.service --since "14:45"` | `Starting…` / `Finished…` pairs, no failure |

**Backup:** `~/.config/systemd/user/hl-sftp-mount.service.bak-20261206` (plus `.timer.bak-20261206`, untouched — the timer needed no change). **Rollback:** restore the `.bak-20261206` service file, `systemctl --user daemon-reload && systemctl --user restart hl-sftp-mount.timer`. Nothing else was restarted; the desktop session was not touched.

## Maximum Performance & Energy Configuration (2026-10-03)

- **PCIe Maximum Throughput:** Power management locked at maximum throughput (`pcie_aspm=off`), eliminating PCIe state transition latency during CUDA and 3D rendering.
- **`pci=noaer` removed (2026-12-15):** it had been set alongside `pcie_aspm=off`, but it only silences PCIe Advanced Error Reporting and does nothing for throughput; no recorded reason for it exists. Trigger: a GPU freeze while running GTA through the Vodka launcher (previous boot, 15:39:00) logged `NVRM: intermapRegisterDmaMapping` / `gpu_vaspace.c` assertions, and with AER off a PCIe link fault could be neither confirmed nor ruled out. Source of truth is `KERNEL_CMDLINE[default]` in `/etc/default/limine` (backup `/etc/default/limine.bak-20261215`), applied with `sudo limine-update`; the 3 live entries in `/boot/limine.conf` are clean, old snapshot entries still carry the parameter and age out. Takes effect on the next boot. **Verify after reboot:** `cat /proc/cmdline` must not contain `noaer`, and `sudo dmesg | rg -i aer` shows whether firmware grants the OS AER control. **Rollback:** restore the `.bak-20261215` file and run `sudo limine-update`. Do not re-add `noaer` without recording the AER error it hides.
- **ACPI Sleep States Disabled:** Hardware quirks in Dell Precision 3630 PCH thermal sensors prompted disabling S3 and S4 states in systemd (`AllowSuspend=no`, `AllowHibernation=no`). Host operates via 8-second fast boots and graceful clean power-offs.
- **Disk Swap Eliminated:** `/swap/swapfile` purged (+48 GB free space); memory swap handled entirely in RAM via ZRAM.

## Wake-on-LAN Verification (2026-10-02)

The host awakens from S5 power-off via magic packets dispatched by kavure or kururu within 54 seconds. Configuration persisted via NetworkManager (`802-3-ethernet.wake-on-lan magic`) and `wol@eno1`. Local WOL relay operates on `127.0.0.1:9096` exposed across the Tailnet via `tailscale serve`.

## Docker Swarm — GPU Worker Role

Operates as a Swarm worker (`role=gpu`) attached to the `sae-net` overlay network orchestrated by kavure (Swarm Manager).

| Container | Image | Ports | Responsibility |
|---|---|---|---|
| steniorec | `sumaenima-server:cuda` | `127.0.0.1:9090` + `100.82.51.112:9090` | Whisper transcription daemon in Rust + CUDA |
| comfyui | `obeliks/comfyui:master-cu130` | `127.0.0.1:8188` + `100.82.51.112:8188` | Diffusion image generation (batch GPU consumer, started on demand under an `image_gen` lease) |
| registry | `registry:3` | `127.0.0.1:5000` + `100.82.51.112:5000` | Private TLS-authenticated image registry for cluster deployment |
| promtail | `grafana/promtail` | `127.0.0.1:9080` (health) | Log scraping agent forwarding to Loki on kavure |
| node-exporter | `prom/node-exporter:v1.9.0` | `100.82.51.112:9100` | System metrics collection for Prometheus |
| glances | `nicolargo/glances:ubuntu-latest-full` | `127.0.0.1:61208` + `100.82.51.112:61208` | Resource monitoring |
| dockerproxy | `tecnativa/docker-socket-proxy:latest` | `127.0.0.1:2375` + `100.82.51.112:2375` | Secure socket gateway for Homepage |
| watchtower | `containrrr/watchtower:latest` | — | Automated container image updater |
| autoheal | `willfarrell/autoheal:latest` | — | Restarts unhealthy containers automatically |

> **Correction (2026-10-13):** `comfyui` was missing from this table and the bind cells for
> `glances` / `dockerproxy` claimed `0.0.0.0`. Verified live (`docker ps` + `ss -tlnp`): both bind
> **loopback + the Tailscale IP** only, and the node's full container set is exactly
> `steniorec`, `comfyui`, `registry`, `promtail`, `node-exporter`, `glances`, `dockerproxy`,
> `watchtower`, `autoheal`.
>
> **Re-verified 2026-12-04:** the eight containers running are `steniorec`, `registry`, `promtail`,
> `node-exporter`, `glances`, `dockerproxy`, `watchtower` and `autoheal` (plus the stopped on-demand
> `comfyui` and `WinBoat`); `glances` runs `nicolargo/glances:ubuntu-latest-full` and `node-exporter`
> `prom/node-exporter:v1.9.0`.

### Native & User Services (no container)

| Service | How | Port(s) + bind | Purpose |
|---|---|---|---|
| `hl-infer` | native systemd | `127.0.0.1:9095` + `100.82.51.112:9095` | Centralized GPU inference gateway (VRAM leases, fixed windows) — see [`services/hl-infer.md`](../services/hl-infer.md) |
| `ollama` | native systemd | `127.0.0.1:11434` + `100.82.51.112:11434` (`ollama-tailnet` kernel forwarder) | Local LLM runtime (leased through `hl-infer`); the forwarder gives the autopilot on **kavure** the local fallback without leaving loopback. Re-enabled 2026-10-19 (it had been stopped since 13:05). **2026-11-06 — the forwarder never survived a boot:** `ollama-tailnet.socket` is `enabled` but was `inactive/dead` since the 2026-11-03 boot, because `WantedBy=sockets.target` + `After=network-online.target tailscaled.service` is an ordering cycle (both targets sit after `basic.target`, which comes after `sockets.target`), and systemd deleted the start job — `systemd-analyze verify basic.target` reproduced it. Fix: both ordering directives are gone (the pull-in `Wants=tailscaled.service` survives — `Wants=` never orders, per `man 5 systemd.unit`), and the socket now carries `FreeBind=yes`, so it binds `100.82.51.112:11434` before Tailscale configures the address (`man 5 systemd.socket` recommends exactly this for a fixed-IP listen). Verified live: socket `active`, proxyd `active` via socket activation, `kavure → http://psicopompo:11434/api/tags` = **HTTP 200**, and `systemd-analyze verify basic.target` reports no cycle. Golden file `/mnt/BACKUP/configs-homelab/psicopompo/golden/etc/systemd/system/ollama-tailnet.socket` updated with the same sha256. Guard: GB-171 (Stenio) |
| `sumaenima-gpu` | native systemd | — | GPU worker supervisor (Rust) that boot-orders and revives `steniorec` |
| `libvirtd` + `dnsmasq` | native systemd | `192.168.122.1:53` (`virbr0`) | KVM hypervisor + NAT DNS/DHCP for the isolated guest network |
| `waydroid-container` | native systemd | — | Android-in-container runtime |
| `nfsd` / `rpcbind` / `rpc.mountd` | native systemd | `100.82.51.112:2049`, `111`, `20048` | NFSv4 NAS exports (`/mnt/BACKUP`) |
| `hl-wol-relay` | native systemd | `0.0.0.0:9096` (UFW: `192.168.3.55` and `192.168.3.41` on the LAN, any on `tailscale0`) | WoL relay and emergency shutdown receiver — the LAN leg is what keeps it reachable when the WAN is down (HB-074, verified 2026-11-04) |
| `syncthing` | **user** systemd (`edu`) | `127.0.0.1:8384` + tailnet `8384` + `22000` | Vault P2P synchronization |
| `punktfunk-host` | **user** systemd (`edu`) | `0.0.0.0:47990` (ufw-scoped) + `9777/udp` | Low-latency game/desktop streaming host |
| `punktfunk-web` | **user** systemd (`edu`) | `0.0.0.0:47992` (ufw-scoped) | Punktfunk management web console |
| `punktfunk-scripting` | **user** systemd (`edu`) | `0.0.0.0:47993` (ufw-scoped) | Punktfunk plugin/script runner |

> **Autopilot moved (2026-10-19, HB-076):** the social-media engine's four timers now run on
> `kavure`. psicopompo remains the **dev/build host** and the **GPU fallback** (`hl-infer` + the
> `ollama-tailnet` forwarder). See [`../services/autopilot.md`](../services/autopilot.md).

> **Note on `live-restore`:** Strictly removed from `daemon.json` on 2026-10-02 due to fundamental incompatibility with Docker Swarm mode. See [`AGENTS.md`](../AGENTS.md).

## Orphan DNS watchdog units removed from this host (2026-12-04)

> **Verdict (2026-12-04):** `hl-dns-watchdog.service|.timer` and `hl-adguard-probe.service|.timer` were copies of units that only make sense on [`kavure`](kavure.md) — the binaries they execute exist there, not here. They were backed up and removed from this host; `kavure` remains the single authority for both alarms.

**What was wrong.** The four files appeared in `/etc/systemd/system/` on 2026-11-27 02:28 (file mtime), copied without their binaries: `systemd-analyze verify` answered `Command /usr/local/bin/dns-watchdog is not executable: No such file or directory`, and the same for `adguard-probe.sh`. Neither timer was ever enabled or started here — both were `disabled`/`inactive`, absent from `systemctl list-timers --all`, and `journalctl -u` returned `No entries` for both, so they produced **0 failed starts** on this host: not a failing alarm, a fake one that could never run.

**Why that still mattered.** Whoever lists this host's units concludes the DNS alarm exists here — or, reading the opposite way, that it does not exist at all — while the real alarm runs on `kavure` every 2 minutes (712 `hl-dns-watchdog` and 702 `hl-adguard-probe` service runs in the 24 h before 2026-12-04 20:07, all `Result=success`). That is the failure mode recorded as GB-592 (`governance/backlog.md:320`).

What was checked before and after the removal:

| Step | Command | Result |
|---|---|---|
| Ownership | `rg -l -e dns-watchdog -e adguard-probe /etc/systemd/system/` | only the four files themselves; no drop-in, no `.wants` link |
| Other copies | `fd -HI dns-watch /etc/systemd /usr/lib/systemd /run/systemd; fd -HI adguard /etc/systemd /usr/lib/systemd /run/systemd` | only the same four |
| Backup | `cp -a` into `/root/units-psicopompo-backup-20261204/` (mode 0700) | 4 files with original mtime, `SHA256SUMS` verified after removal, `README.txt` with the restore line |
| Removal | `systemctl disable --now` on both timers, `rm` the 4 units, `systemctl daemon-reload` | rc=0 |
| After | `systemctl --failed`; `systemd-analyze verify` on the local unit set; `ls /etc/systemd/system/hl-{dns-watchdog,adguard-probe}*` | 0 failed units; no reference to the four; `No such file or directory` |

- **Authority stays on `kavure`:** both timers `enabled`/`active` since 2026-11-15 19:12:09 (`systemctl show … ActiveEnterTimestamp`), with `/usr/local/bin/dns-watchdog` (579 KB, 2026-10-08) and `/usr/local/bin/adguard-probe.sh` (2026-11-27) present. Nothing there was enabled, disabled or restarted — read-only checks only.
- **Restore is not automatic:** this host's golden snapshot `/mnt/BACKUP/configs-homelab/psicopompo/golden/etc/systemd/system/` never contained the four, so a restore does not bring them back; the deployable copies live in `MNEMOCINE-OPS/provisioning/systemd/`.
- **Rule:** a unit that restarts `unbound` or probes AdGuard runs on the host that owns the target and its binary. A second copy elsewhere is drift, never redundancy.

## The other 12 missing-`ExecStart` units — classified (2026-12-04)

> **Verdict (2026-12-04):** the 12 units left pending by the section above were each traced to the host that owns them. **10 are live jobs running elsewhere** (dead local copies, backed up and removed), **1 is obsolete** under a renamed successor (`hl-uptime-kuma-backup` → `hl-kuma-backup` on this host, removed), and **1 is a real job that runs nowhere** — `hl-zomboid-restart`, deliberately kept and reported. Nothing was enabled, started, restarted or stopped on any other host; all remote checks were read-only.

| Unit (this host) | Class | Real owner / where it runs | Last real execution (proof) | Action here |
|---|---|---|---|---|
| `hl-miracena-backup` | A | **kuaray** — `/usr/local/bin/miracena-backup` present, timer `active` | 2026-12-04 05:35:00 → 05:35:11, `Result=success`; `/srv/health/miracena-backup-last-ok` written 05:35:11; `/srv/data/miracena/offbox/daily/postgres-n8n-2026-12-04.sql.gz` | backed up + removed |
| `hl-nfs-container-recover` | A | **kavure** — binary present, timer `active` (every 2 min) | 2026-12-04 20:19:17, `Result=success` | backed up + removed |
| `hl-scryfall-mirror` | A | **kavure** — binary present, timer `active` (03:00) | 2026-12-04 03:00:03 → 03:01:52, `Result=success` | backed up + removed |
| `hl-scryfall-prefetch` | A | **kavure** — binary present, timer `active` (02:00) | 2026-12-04 02:02:30 → 02:05:06, `Result=success` | backed up + removed |
| `hl-unbound-status` | A | **kavure** — `active (running)` since 2026-11-15 19:12:13, listening `100.124.146.77:9097` | `curl :9097/health` → **200** | backed up + removed |
| `hl-valheim-backup` | A | **kavure** — binary present (root-only), timer `active` (05:30) | 2026-12-04 05:30:09 → 05:30:22; health file 05:30:22; `/srv/data/valheim/offbox/daily/worlds_local/Fimbulvetr` touched 05:00 | backed up + removed |
| `hl-valheim-restart` | A | **kavure** — binary present, timer `active` (05:00) | 2026-12-04 05:00:03 → 05:00:14, log `valheim-restart OK` | backed up + removed |
| `hl-zomboid-health` | A | **kavure** — `active (running)` since 2026-11-15 20:01:38, `100.124.146.77:9098` | `curl :9098/health` → **503** (server alive, game down by design) | backed up + removed |
| `hl-minecraft-status` | A | **kavure** — `active (running)` since 2026-11-15 20:01:38, `100.124.146.77:9095` | `curl :9095/health` → **503** (server alive, game down) | backed up + removed |
| `kuaray-canary` | A | **kuaray** — binary present, `enabled`, `active (running)` since 2026-11-27 02:24:55 | `/var/log/kuaray-canary.log` line `2026-12-04T20:25:32`, 1.3 MB, one sample per 10 s | backed up + removed |
| `hl-uptime-kuma-backup` | C | **superseded** — replaced by `hl-kuma-backup` on this host (`ExecStart=/usr/local/bin/kuma-backup.sh`, 04:50) | successor ran 2026-12-04 17:45 → 17:52: `/mnt/BACKUP/monitoring/kuma/kuma-20261204.db`, 558 305 280 B, 50 monitors | backed up + removed |
| `hl-zomboid-restart` | **B** | **nowhere** — binary exists only on `kavure`, where the timer is `disabled`/`inactive`; no timer on kuaray, ybytu or ybyra | 2026-08-26 17:00:04 (`/var/log/zomboid-restart.log`, last entry), i.e. **100 days** before 2026-12-04 | **kept** |

### Class B — `hl-zomboid-restart` does not run anywhere

The unit exists in five places and is armed in none: `disabled` here and on `kavure`, `disabled` on `ybytu` and `ybyra`, `static` (no `[Install]` effect) on `kuaray`, which has no binary either. `systemctl list-timers --all` on all five hosts returns no `hl-zomboid-restart.timer`, and `journalctl -u hl-zomboid-restart --since "90 days ago"` is empty on `kavure` — the script's own log is the only trace, ending at `[2026-08-26 17:00:04] === restart solicitado ===` / `[2026-08-26 17:03:50] servidor pronto (~115s)`. That timestamp is the same day the game was stopped for good (`services/zomboid/project-zomboid.md:137`: "the game has been stopped since 26/08/2026"), which is why nothing has broken: there is no server to restart.

What the silence costs today: **no world-backup hole** — the panel keeps writing `/srv/data/zomboid/data/backups/pzserver_2026-12-04T00-00-05-162.zip` (252 MB, daily 00:00) and `hl-zomboid-backup` mirrors it to the NAS at 05:15, last successful 2026-12-04 05:15. What it does cost is a **stale promise**: `mnemocine/automations/schedules.json:262-312` still declares four restarts a day (`05/11/17/23`, `"enabled": true`) on `kavure`. Whoever starts the server again will inherit a schedule that never fires and a registry that says it does. The cheap fix, when the game comes back, is `systemctl enable --now hl-zomboid-restart.timer` on `kavure` — not a new unit, and not a copy here.

### Evidence collected before removing the 11

| Check | Command | Result |
|---|---|---|
| Binary absent here | `for b in …; do [ -e /usr/local/bin/$b ]` | all 12 missing on this host |
| Never armed here | `systemctl is-enabled` + `systemctl list-units --all 'hl-*'` | all `disabled`, none loaded, none in `list-timers --all`, `journalctl -u` → `No entries` |
| No drop-in or `.wants` link | `fd -t l . /etc/systemd/system -d 2` + `ls /etc/systemd/system/*.wants/` | only `hl-kuma-backup.timer` (the successor), nothing for the 12 |
| Owner host has the binary | `[ -e /usr/local/bin/… ]` on each of kuaray / ybytu / kavure / ybyra | kuaray: 2 of 12; kavure: 10 of 12; ybytu: 1 of 12; ybyra: 0 |
| No provisioning source | `rg -l … provisioning/` in `MNEMOCINE-OPS` and `HQ2/repo` | no unit file for any of the 12 — these were hand-copied host files, so the backup below is the only copy |
| Backup | `cp -a` into `/root/units-psicopompo-backup-20261204/` (0700) + `MANIFEST.sha256` | 18 files (11 services + 7 timers) with original mtime |
| Removal | `rm` the 18 files, `systemctl daemon-reload` | rc=0; `systemctl --failed` → empty |
| After | same presence loop as above | 11 `GONE`, `hl-zomboid-restart` `PRESENT` (intentional) |

- **Restore:** `for f in /root/units-psicopompo-backup-20261204/hl-*.{service,timer} kuaray-canary.service; do sudo cp -a "$f" /etc/systemd/system/; done && sudo systemctl daemon-reload` — the units are inert here (binaries absent), so restoring them only recreates the drift.
- **`hl-uptime-kuma-backup` caveat:** the retired chain on `ybytu` produced its last snapshot on 2026-11-28 04:47 UTC (`journalctl -u hl-uptime-kuma-backup`: `snapshot: 535683072 bytes`); the new chain on this host starts at `kuma-20261204.db`. **2026-11-29 → 2026-12-03 has no Kuma snapshot** — five days recoverable only from the live container, nothing lost but nothing protected either. `services/uptime-kuma.md:19` records the switch; the gap is worth a line there.
- **`ybytu` and `ybyra` still carry dead copies** of these units (`static`/`disabled`, no timer, no binary except `uptime-kuma-backup` on `ybytu`). Out of scope here and untouched: pruning them is the same exercise on those hosts.


## Timer parity: declared vs live (HB-161, 2026-12-06)

> **Verdict:** `mnemocine/automations/schedules.json` declares **28 `systemd-timer` jobs for this host** and **all 28 are `enabled` and loaded**, with every `ExecStart` binary present — **0 missing** by the HB-161 definition. The defects are elsewhere: **18 timers installed here are declared nowhere** (all `disabled`; 11 of them landed at 17:42:04 today) and **2 rows disagree on schedule**, one of them only visible against `MNEMOCINE-OPS/provisioning/systemd/`. The engine rule that should catch this (`RULE-REGISTRY-TIMER-PARITY`) still answers `No explanation found` (`stenio 5.10.1`, `stenio --explain RULE-REGISTRY-TIMER-PARITY`), so this run was the manual sweep again — rule and fixture proposed in [`governance/proposals/timer-parity-20261206.md`](../../governance/proposals/timer-parity-20261206.md).

| Measurement (`systemctl`, read-only) | Count |
|---|---|
| Declared in `schedules.json` (`type: systemd-timer`, `host: psicopompo`, `enabled: true`) | **28** |
| Declared + `is-enabled` = `enabled` | **28** |
| Declared + missing on this host | **0** |
| Installed `hl-*.timer` (33 at 17:20 → 44 at 17:55) + declared nowhere | **18** (all `disabled`; 11 written at 17:42:04) |
| Schedule disagreements | **2** |
| Enabled timers absent from the rebuild manifest `HOST_TIMERS[psicopompo]` | **3** (manifest names 23, host runs 26: `hl-kuma-backup`, `hl-lesson-harvest`, `hl-ntfy-metrics`) |

Seven of the eighteen are the dead copies this page already explains: `hl-autopilot{,-engage,-learn,-metrics}` (moved to `kavure`, 2026-10-19), `hl-monitoring-backup`, `hl-n8n-backup` (n8n runs on `kuaray`) and `hl-sumaenima-backup`. The other eleven arrived **at 17:42:04 today**, after this page had recorded them as removed on 2026-12-04: `hl-dns-watchdog`, `hl-adguard-probe`, `hl-miracena-backup`, `hl-scryfall-mirror`, `hl-scryfall-prefetch`, `hl-valheim-backup`, `hl-valheim-restart`, `hl-zomboid-backup`, `hl-zomboid-restart`, `hl-nfs-container-recover` and `hl-uptime-kuma-backup`, with their services — 28 files in one write, twenty minutes into this measurement. None was enabled, none started, and ten of them point at a `/usr/local/bin` path that does not exist here.

```sh
sudo -n find /etc/systemd/system -maxdepth 1 -name 'hl-*' \
  -newermt '2026-12-06 17:40' ! -newermt '2026-12-06 17:50' | wc -l   # 28
systemctl list-unit-files --type=timer --no-legend --no-pager | rg -c '^hl-'   # 44 (was 33 at 17:20)
```

That is the drift re-creating itself, and it is why the proposal grades an armed-but-undeclared timer `ERROR` but a disabled one `WARN` — eighteen ERRORs would be noise, whereas a silent pass would have hidden this entirely.

**The two real disagreements.**

| Unit | Declared | Live | Where the mistake is |
|---|---|---|---|
| `snapper-cleanup.timer` | `diário` (`schedules.json`) | `OnBootSec=10min` + `OnUnitActiveSec=1h` (`systemctl cat`), `list-timers` repeats hourly | registry: the cleanup runs **24× more often than the file says** |
| `hl-arm-hunt-watchdog.timer` | `0 * * * *` and installed `OnCalendar=hourly` | hourly, `NEXT 18:00` / `LAST 17:00` | `MNEMOCINE-OPS/provisioning/systemd/hl-arm-hunt-watchdog.timer` still says `*-*-* 09:00:00` — a rebuild from the repo would restore the daily watchdog |

Two further rows carry a schedule the machine cannot compare at all (`snapper-timeline` *"a cada hora"*, `hl-netwatch-metrics` *"every 15s"*); the second is the dangerous one, because the provisioning file hides the `OnUnitInactiveSec=15s` repeat and either file read alone looks like a one-shot at boot. `systemd-analyze calendar '*:0/5'` and `'*-*-* *:00/5:00'` both normalise to `*-*-* *:00/5:00`, so the comparison must use the normalised form — three metric timers would otherwise be reported as drift every run.

**The rebuild angle, which is the expensive one.** `HOST_TIMERS[psicopompo]` in `MNEMOCINE-OPS/provisioning/scripts/install-homelab-tools.sh:148` names 23 timers while the host runs 26 enabled `hl-*` ones; the three missing (`hl-kuma-backup`, `hl-lesson-harvest`, `hl-ntfy-metrics`) are exactly the Kuma snapshot, the daily lesson harvest and the ntfy metrics. The rebuild drill already reported 25 vs 23 on 2026-12-04 (two short), so the gap grew with `hl-lesson-harvest`. That manifest lives only on branch `hb-133/units-dropins` (`67b0bfa`); `main` (`778e326`) has no `HOST_TIMERS` block at all.

```sh
python3 -c "import json;d=json.load(open('mnemocine/automations/schedules.json'));print(len([j for j in d['jobs'] if j['host']=='psicopompo' and j['type']=='systemd-timer']))"   # 28
```


## systemd units here start with an empty `HOME` (fleet audit, 2026-12-04)

> **Verdict:** this host owns **14 of the fleet's 26 protected unit/script pairs** that touch `HOME` — plus two that degrade harmlessly (`hl-restic-configs-check`, `hl-rclone-gdrive-backup`) — and none of them is broken. That is only because each carries `User=edu` (systemd then supplies `HOME=/home/edu` from `/etc/passwd`) or an explicit `Environment=HOME=…`. A unit **without** `User=` starts with `HOME` set to the empty string; `sudo -n systemd-run --wait --pipe -q /bin/sh -c 'echo HOME=[$HOME]'` answers `HOME=[]`. Full method, table and proof commands: [`guides/systemd-home-empty.md`](../guides/systemd-home-empty.md).

What it costs when a root unit forgets it, measured in a transient unit on 2026-12-04:

```sh
sudo -n systemd-run --wait --pipe -q /bin/sh -c 'echo HOME=[$HOME]; git config --global --get safe.directory; echo git_rc=$?'
# HOME=[]
# git_rc=128
# fatal: $HOME not set
```

That is exactly how `hl-etckeeper-push` failed for 116 days while the unit reported `success`; the script now exports `HOME="${HOME:-/root}"` on line 10 and fails loudly on every error path.

| Unit | Script | `HOME` use | Protected by |
|---|---|---|---|
| `hl-etckeeper-push` | `/usr/local/bin/etckeeper-push` | `git config --global`, bare-repo push | line 10 `export HOME="${HOME:-/root}"` |
| `hl-access-audit` | `mnemocine/security/audit-access-fleet.sh` | `$HOME/.ssh/authorized_keys` | `User=edu` |
| `hl-mnemocine-docs-sync`, `hl-ceduardorodrig-docs-sync` | `/usr/local/bin/homelab-docs-sync` | `$HOME/.local/state` log | `User=edu` |
| `hl-configs-git-push` | `/usr/local/bin/configs-git-push` | `git fetch/push` with edu's key | `User=edu` |
| `hl-kuma-backup` | `/usr/local/bin/kuma-backup.sh` | `scp` → `~/.ssh` | `User=edu` |
| `hl-sops-store-guard` | `/usr/local/bin/sops-store-guard` | `$HOME/.config/sops/age`, `$HOME/.local/state` | `User=edu` |
| `hl-autopilot`, `-engage`, `-learn`, `-metrics` | `/usr/local/bin/hl-autopilot` | `cargo`, `sops` | `User=edu` + `Environment=HOME=/home/edu` |
| `hl-restic-configs-backup` | `/usr/local/bin/restic-configs-backup` | `restic` cache | `Environment=HOME=/root XDG_CACHE_HOME=/root/.cache` |
| `hl-restic-configs-check` | `/usr/local/bin/restic-configs-check` | `restic` cache | **nothing** — degrades, does not fail: `unable to open cache … neither $XDG_CACHE_HOME nor $HOME are defined`, rc=0, check still runs |
| `hl-hygiene`, `hl-arm-hunt`, `hl-arandu-sync`, `hl-rclone-gdrive-backup` | — | only in comments, or absolute `--config` | `Environment=HOME=…` anyway |

Two things on this host are **not** `HOME` defects but look identical from the timer list: `hl-monitoring-backup`, `hl-n8n-backup` and `hl-sumaenima-backup` execute scripts that no longer exist here (the unit never starts, so it reports `success`).

Rule for the next unit created here: if it runs as root and its script touches `$HOME`, `~`, `git`, `ssh`, `restic`, `sops` or `cargo`, add `Environment=HOME=/root` to the unit or `export HOME="${HOME:-/root}"` as the first executable line of the script.

## Stenio shared work ledger: move from kavure (GB-511, prepared 2026-11-29)

**Discarded by the owner on 2026-11-29: the ledger stays on [`kavure`](kavure.md).** Verified the same day: `kavure` serves it, every client points to it, and this host has no ledger unit, account or data. Reasons: `kavure` is also always on, the move would add a system account here and put the ledger on the machine where agents run, for little gain. Owner commands for the ledger run from this host over SSH (`GB-510`). The prepared cutover script was set aside and never completed a run.
- **Before the next engine release:** merge the engine change that adds the local rollout target (STENIO-SENTINEL pull request 56).

## Greeter appearance sync: what fires every 5 minutes (2026-12-04)

The `pkexec ... /usr/bin/noctalia-greeter-apply-appearance --sync /run/user/1000/noctalia-greeter-sync` entry that repeats 12×/hour is **not** a systemd unit. `systemctl --user list-timers --all` lists only `noctalia-config-export.timer` (04:55 daily), `systemctl list-timers --all` has no noctalia entry, and `rg -rl 'noctalia-greeter-apply-appearance' /etc/systemd /usr/lib/systemd ~/.config/systemd` returns nothing. The chain is internal to the Noctalia shell: wallpaper automation every 300 s → wallpaper-change callback → greeter auto-sync → pkexec.

| Link | Evidence |
|---|---|
| Wallpaper automation, 300 s | `noctalia msg config-get wallpaper.automation` → `enabled = true`, `interval_seconds = 300`; file `~/.local/state/noctalia/settings.toml:1696-1698` |
| Wallpaper change → sync | `src/app/application_services.cpp:1120` — `scheduleGreeterAutoSync()` inside the wallpaper-change callback |
| Sync → pkexec | `src/shell/greeter/greeter_appearance_sync.cpp` — stages the tree, then escalates on the apply helper |
| Measured cadence | journal 20:47:59, 20:52:59, 20:57:58, 21:02:59 — Δ ≈ 300 s; the staged `sync.toml` hash changes every cycle and `[wallpaper.last]` flips to a new file |

Trap: `~/.config/noctalia/config.toml:33` says `[shell.greeter_sync] auto_sync = false`, but the shell merges the state-dir overlay last (`src/config/config_service.cpp:618-623`) and `~/.local/state/noctalia/settings.toml:1662-1663` sets `auto_sync = true`. `noctalia msg config-get shell.greeter_sync.auto_sync` returns `true`: the `config.toml` line is dead config.

Binary provenance: `/usr/bin/noctalia-greeter-apply-appearance` belongs to `noctalia-greeter 1.7.2-1.1` (repo `cachyos-extra-v3`, CachyOS packager, validated by signature; upstream `extra 1.7.2-1`). `pacman -Qkk noctalia-greeter` → `32 total files, 0 altered files`; `pacman -Qkk noctalia` → `159 total files, 0 altered files`. It is a stripped ELF PIE, `BuildID sha1 2dfefa4c5c424e902a1e7cd0113a7e660626926c`, not modified locally.

Why root: `--sync` copies the staged tree into `/var/lib/noctalia-greeter` and **chowns** it to the greetd session user — dir `0750 greeter:greeter`, files `0644 greeter:greeter` (verified with `sudo stat`). Upstream `noctalia-greeter/src/greeter/appearance_sync.h:67`: "Root only: chown synced state dir, sync.toml, and wallpaper files to the greetd session user." `/etc/greetd/config.toml` is only read (mtime unchanged since 2026-09-22).

Polkit: the action is `org.noctalia.greeter.sync-appearance` (`/usr/share/polkit-1/actions/org.noctalia.greeter.apply-appearance.policy`, `allow_active = auth_admin`, pins `exec.path` and `argv1 = --sync`). A rule already exists — `/etc/polkit-1/rules.d/49-noctalia-greeter-passwordless-sync.rules`, dated 2026-09-22, generated by the package's passwordless-sync setup and owned by no package. It matches: `sudo -n pkcheck -a org.noctalia.greeter.sync-appearance -p 5184 -d program /usr/bin/noctalia-greeter-apply-appearance -d user root` → `polkit.result=yes`. Journal precision shows ~0.5 ms between the PAM session open and "Executing command" on every cycle, so no authentication dialog is raised on this path. If a password is ever requested, the cause is the rule's `subject.active` condition failing (inactive logind session, another VT/seat), not the action defaults.

Cost: each cycle re-stages the whole wallpaper set — `du -sh /run/user/1000/noctalia-greeter-sync` = 115 MB — so 12 copies/hour ≈ 1.4 GB/h written to tmpfs and again to `/var/lib` while the session is up.

Recommendation: keep the polkit rule (it already removes the password) and do not add a second one; cut the cadence instead. Raise `~/.local/state/noctalia/settings.toml:1698` to `interval_seconds = 1800` (two syncs/hour, ~230 MB/h) or disable wallpaper automation if rotation is not wanted. If the greeter should only follow explicit changes, set `auto_sync = false` in the **state** `settings.toml`, never in `config.toml`. Option (b) (system root service) removes pkexec but keeps the 115 MB/cycle; option (d) (off) freezes the greeter wallpaper.

Sources:
- `systemctl --user list-timers --all` → only `noctalia-config-export.timer`
- `noctalia msg config-get wallpaper.automation` → `enabled = true`, `interval_seconds = 300`
- `pacman -Qo /usr/bin/noctalia-greeter-apply-appearance` → `noctalia-greeter 1.7.2-1.1`
- `pkaction --action-id org.noctalia.greeter.sync-appearance --verbose` → `implicit active: auth_admin`, exec path + argv1 annotations
- upstream `noctalia` and `noctalia-greeter` sources at `main` / `ed365d2` (2026-12-02)

## Antigravity CLI `brain` lives on the HDD (2026-12-15)

Upstream issue [google-antigravity/antigravity-cli#1641](https://github.com/google-antigravity/antigravity-cli/issues/1641): `agy` 1.5.30 rewrites the whole `task-N.log` about once per second while a command prints, so writes grow with the square of the run time. Measured here on 2026-12-15: 1989 task logs (largest 25 MB) under `~/.gemini/antigravity-cli/brain`, on `nvme1` (Kingston SNV3S 500 GB, 11% wear, 39.9 TB written). `agy` has no setting to cap or disable task-log persistence (`agy --help`, `settings.json`).

Mitigation applied: `~/.gemini/antigravity-cli/brain` is now a symlink to `/mnt/HDD_SATA/agent-state/antigravity-cli/brain` (copy verified: 49529 files, 1739780247 bytes on both sides; `agy conversations list` still shows 637 conversations). Proven with a live session on 2026-12-15 20:08: 148 files new or changed on the HDD, 0 in `brain.old-nvme` (the pre-move folder, kept until the owner removes it). `conversations/` (the databases) stays on the NVMe and the live session keeps `-wal` files open there (upstream #1486); the `agy` process wrote 5.9 MB in a 10 s sample, all targets combined.

Rollback: stop `agy`, `rm ~/.gemini/antigravity-cli/brain`, `mv ~/.gemini/antigravity-cli/brain.old-nvme ~/.gemini/antigravity-cli/brain`.

## Pacman Mirrors & Package Management Policy (2026-10-26)

- **Root Cause & Diagnosis:**
  - `cachyos-rate-mirrors` ranks mirrors purely by ping/speed using a small test file. For Brazilian connections, it places `cdn77.cachyos.org` at #1 due to its São Paulo edge (POP).
  - However, CDN77 suffers from known upstream sync lags and URL normalization bugs on `.sig` signature files containing special characters such as `+` (e.g. `gcc-16.2.1+r23...`), returning **HTTP 404**.
  - Subsequent mirrors ranked as fallback (e.g. `mirror.krfoss.org`) triggered Cloudflare Bot Challenges (**HTTP 403 Forbidden**), causing `pacman` to abort the transaction.
  - The background timer `cachyos-rate-mirrors.timer` was running weekly, periodically overwriting manual fixes and reintroducing the broken order.

- **Canonical Configuration Applied:**
  - **Mirrorlists:** `/etc/pacman.d/cachyos-mirrorlist` and `/etc/pacman.d/cachyos-v3-mirrorlist` (backups at `*.bak`).
  - **Tier-1 Primary Mirrors (Cloudflare Anycast, ~20ms in SP, instant upstream build sync):**
    ```ini
    Server = https://us.cachyos.org/repo/$arch_v3/$repo
    Server = https://at.cachyos.org/repo/$arch_v3/$repo
    ```
  - **Systemd Masking:**
    ```bash
    sudo systemctl stop cachyos-rate-mirrors.timer
    sudo systemctl mask cachyos-rate-mirrors.timer
    sudo systemctl mask cachyos-rate-mirrors.service
    ```

- **Operational Rules:**
  - Avoid running `rate-mirrors cachyos` or clicking "Rank Mirrors" in CachyOS Hello during routine maintenance.
  - If unmasking is ever required: `sudo systemctl unmask cachyos-rate-mirrors.timer && sudo systemctl enable --now cachyos-rate-mirrors.timer`.

## See Also

- [`servers/psicopompo-gaming.md`](psicopompo-gaming.md) — Steam on Linux gaming guide
- [`guides/systemd-home-empty.md`](../guides/systemd-home-empty.md) — why systemd units here start with an empty `HOME`, and the 2026-12-04 fleet audit
- [`guides/hyprland-noctalia-guide.md`](../guides/hyprland-noctalia-guide.md) — Wayland desktop environment manual
- [`network/nfs.md`](../network/nfs.md) — NFSv4 storage exports
