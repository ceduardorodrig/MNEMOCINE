---
tags: [homelab, server, psicopompo, gaming, docker, storage, power, gpu, nvidia, rebar]
pending: [HB-121, HB-139, HB-152]
---

# psicopompo

**Role:** Primary host — physical local workstation and build node  
**Default Shell:** fish (`/bin/fish`) — zsh and bash also available  

## Hardware Specifications

| Component | Specification |
|---|---|
| **OS** | CachyOS Linux (Arch-based rolling distribution) |
| **Kernel** | 7.0.11-1-cachyos-bore |
| **CPU** | Intel Xeon E-2246G @ 3.60 GHz — 6C/12T |
| **GPU** | NVIDIA GeForce RTX 5050 |
| **RAM** | 46 GB (ZRAM: 46.9 GB zstd compressed RAM) |
| **OS Disk** | 462 GB NVMe (Kingston NV3) — `/dev/nvme1n1p2` |
| **PCIe Work Disk** | 1.8 TB NVMe (Kingston NV2) — `/mnt/NVME_PCI` — Btrfs array |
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

> **External drive (HB-001, resolved 12/10; reconnected 2026-11-17):** the `EXPANSION-2TB` (Seagate `ST2000LM007-1R8174`, serial `ZDZ6D6X9`) is a **USB external** previously connected for staging and quarantined since 12/09. On 2026-11-17 it was found reconnected as `/dev/sdf` (unmounted, `25,320` reallocated, `32` pending, `32` uncorrectable sectors) and silenced in Alertmanager for 30 days (`89fae8ed-3550-4a6e-bb39-936cfe66f788`) until physically unplugged. Current internal disks: `sda`/`sdc` (1 TB HDDs), `sdb` (480 GB SSD), `nvme0n1` (1.8 TB), `nvme1n1` (465 GB).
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

- **Saver (retired 2026-11-09, kept as history):** `~/.config/systemd/user/hypr-session-save.service` (oneshot, `PartOf=`/`After=graphical-session.target`) runs `~/.local/bin/hypr-session-save`, which reads `hyprctl clients -j`, drops system classes (noctalia, portals, polkit, hyprlock), maps `class` to an executable and writes `~/.config/hypr/saved-session.json` as `[{workspace, cmd}]` — **one entry per app, no pid, geometry or floating state**. It refuses an *empty* list, and since 2026-11-09 it also refuses a save that would leave fewer than half of the current entries.
- **Restorer:** `~/.config/hypr/config/autostart.lua` (`restore_saved_session()`, called from `hl.on("hyprland.start")`) parses `{workspace, cmd, class?}` (preserving `\"`/`\\` unescaping and backward compatibility), registers named `hl.window_rule` handles (`session_restore_*`, top-level `workspace = target_ws .. " silent"`, with `title = "negative:^(Launching\\.{3})$"` for `steam`, skipping permanent `windowrules.lua` gaming classes and falling back to `[workspace N silent] uwsm app -- <cmd>` when `class` is absent, plus `m.enabled` check for `PF-*` secondary monitors), and disables them after 60s via `hl.timer(..., { timeout = 60000, type = "oneshot" })`. Updated 2026-11-21 alongside `uwsm app -- noctalia` so all restored apps and Noctalia enter `app.slice` scopes for `hyprland-focused-booster` and `launch_apps_as_systemd_services` (`HB-128`), and updated 2026-12-03 (`HB-121`) for `hl.window_rule` workspace placement. Purely Lua at start — no service, no timer.
- **Guard (2026-11-09, owner decision: keep the automatic save).** `hypr-session-save` now refuses a save that would replace N entries with fewer than half of them, prints `hypr-session-save: refused to replace N entries with M …` to the journal and exits 0 (a guard, not a failure); `--accept-shrink` forces a legitimate big shrink. Every accepted save first copies the previous file to `saved-session.json.prev`, so one bad save is always one command away from undo. Verified both ways in a throwaway `HOME`: 10→4 refused with the file untouched, 10→4 with `--accept-shrink` accepted with `prev: 10`; the unit itself ran green (`Result=success`, `ExecMainStatus=0`). Timer re-enabled (`systemctl --user enable --now hypr-session-save.timer`).
- **Consequence to keep in mind:** with the periodic save on, the file mirrors what is open **when it fires** — it is a snapshot of reality, not a wish list. Today it holds `gale@3, kitty@1, steam@3, zen-browser@1`; the richer six-entry set survives at `saved-session.json.prev` and in the 05:00 mirror.
- **Incident 2026-11-08 (HB-120, resolved 2026-11-09):** the periodic trigger `hypr-session-save.timer` (`OnCalendar=*:0/2`, `Persistent=true`) had already been replaced by the `hyprland.shutdown` hook in `autostart.lua`, but it was still enabled, so at 14:38:02 it saved a degraded one-window session over the real six-entry list. The four crashed starts at 13:41–13:42 did **not** write the file (`hyprctl` had no socket, the script exits early) — the timer did. **Fixed:** timer stopped and disabled 2026-11-08; `saved-session.json` restored from `/mnt/BACKUP/configs-homelab/psicopompo/hypr/saved-session.json` (6 entries) with the damaged copy kept as `saved-session.json.bak-20261108`. Rollback: `systemctl --user enable --now hypr-session-save.timer` — done on 2026-11-09, now that the shrink guard exists.

- **Incident 2026-11-09 (self-inflicted, no data lost):** an agent cleaning up after a subagent that had launched a nested compositor deleted `/run/user/1000/hypr/` — the **live** session's IPC tree. The desktop kept drawing and `wayland-1` survived, so nothing looked wrong, but `hyprctl` and the event socket died for the rest of that session (status bar live state and any `hyprctl`-based script included) and the sockets cannot be re-bound without a relogin. Rule recorded in the agent runbook: never touch that tree for an instance you did not create; identify the live signature via `hyprctl instances` or a session process's `HYPRLAND_INSTANCE_SIGNATURE`. Fixed by the next login.
- **Cutover to the event-sourced tracker (done 2026-11-09):** the replacement is a Rust daemon that listens to `$XDG_RUNTIME_DIR/hypr/<sig>/.socket2.sock` and keeps `saved-session.json` continuously current, writing on **every** window event (no debounce, so the file has no temporal gap; no timer, no shutdown hook, so a crash or a power cut leaves the last real state). It has to be validated against a **live** socket, so the order is: reboot → log into Hyprland → run it with `--dry-run` and compare against `hyprctl clients` → enable `hypr-session-track.service` and disable `hypr-session-save.timer`. **Done on 2026-11-09:** the `hl.on("hyprland.shutdown")` hook was removed from `autostart.lua` (backup `autostart.lua.bak-20261109`, `luac -p` clean) — it never fired on SIGTERM/reboot and could not have completed inside the 50 ms Lua callback watchdog anyway (GB-239); until the daemon is enabled the periodic guarded timer is the only writer.

- **Hyprland 0.57.2 (released 2026-11-09, tag `11cbc6c5`) — does not fix our defects, does not break the tracker.** Verified independently by hashing the files at both tags: `PropRefresher.cpp` (the unguarded `g_pInputManager->setKeyboardLayout()` behind the 2026-11-08 abort) and `helpers/SystemInfo.cpp` (`--systeminfo` core) are **byte-identical** between v0.57.1 and v0.57.2, and so is `src/ipc/s2/Unix.cpp` — the event layer the session tracker parses is unchanged, and workspace payloads stay addressable. No `hl.*` removals and no new required keys; the one Lua behaviour change (window-destroy callbacks now receive a possibly-expired window ref) does not touch our config, which uses `fullscreen_state` in **window rules**, not `window.destroy` handlers. What 0.57.2 does change is unrelated: the expired-Lua-window crash fix, keybind modifier remap, XDG-activation urgent tokens, two config limits — and **realtime scheduling removed entirely** (`gainRealTime()` gone, `HYPRLAND_NO_RT` now inert), which is a deliberate upstream call worth knowing on a workstation before upgrading. Decision: upgrade is optional and must be its own change (revalidate the session afterwards), never stacked on another change. **Status 2026-11-09: the package is installed (`0.57.2-1.1`, 14:50:14) but NOT running** — the live compositor is still 0.57.1 (`hyprctl version` → `0.57.1`, commit `acc1aa0b`, pid 4060 started 14:49:23). It takes effect at the next boot, so when troubleshooting anything on this host, check `hyprctl version` (running) and not `Hyprland --version` (the binary on disk).

## Maximum Performance & Energy Configuration (2026-10-03)

- **PCIe Maximum Throughput:** Power management locked at maximum throughput (`pcie_aspm=off pci=noaer`), eliminating PCIe state transition latency during CUDA and 3D rendering.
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
| node-exporter | `prom/node-exporter` | `100.82.51.112:9100` | System metrics collection for Prometheus |
| glances | `nicolargo/glances:latest` | `127.0.0.1:61208` + `100.82.51.112:61208` | Resource monitoring |
| dockerproxy | `tecnativa/docker-socket-proxy:latest` | `127.0.0.1:2375` + `100.82.51.112:2375` | Secure socket gateway for Homepage |
| watchtower | `containrrr/watchtower:latest` | — | Automated container image updater |
| autoheal | `willfarrell/autoheal:latest` | — | Restarts unhealthy containers automatically |

> **Correction (2026-10-13):** `comfyui` was missing from this table and the bind cells for
> `glances` / `dockerproxy` claimed `0.0.0.0`. Verified live (`docker ps` + `ss -tlnp`): both bind
> **loopback + the Tailscale IP** only, and the node's full container set is exactly
> `steniorec`, `comfyui`, `registry`, `promtail`, `node-exporter`, `glances`, `dockerproxy`,
> `watchtower`, `autoheal`.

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

## Stenio shared work ledger: move from kavure (GB-511, prepared 2026-11-29)

**Discarded by the owner on 2026-11-29: the ledger stays on [`kavure`](kavure.md).** Verified the same day: `kavure` serves it, every client points to it, and this host has no ledger unit, account or data. Reasons: `kavure` is also always on, the move would add a system account here and put the ledger on the machine where agents run, for little gain. Owner commands for the ledger run from this host over SSH (`GB-510`). The prepared cutover script was set aside and never completed a run.
- **Before the next engine release:** merge the engine change that adds the local rollout target (STENIO-SENTINEL pull request 56).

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
- [`guides/hyprland-noctalia-guide.md`](../guides/hyprland-noctalia-guide.md) — Wayland desktop environment manual
- [`network/nfs.md`](../network/nfs.md) — NFSv4 storage exports
