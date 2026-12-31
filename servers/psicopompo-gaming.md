---
tags: [homelab, service, steam, gaming, server, psicopompo, tutorial]
pending: [HB-111, GB-277]
---

# psicopompo-gaming

> **2026-12-31:** Hyprland and the `hyprland-focused-booster` fork were removed from psicopompo; Umbriel is the desktop (see [hyprland-removal-plan](../guides/hyprland-removal-plan.md)). Hyprland details below are history.

Operational and tuning documentation for Steam gaming on Linux on `psicopompo`.

See also: [`servers/psicopompo.md`](psicopompo.md) · [`guides/hyprland-noctalia-guide.md`](../guides/hyprland-noctalia-guide.md)

---

## 🎮 Gaming Stack Architecture (psicopompo)

| Component | Specification | Functionality |
|---|---|---|
| GPU | NVIDIA GeForce RTX 5050 (Driver 615.71.09) | Dedicated 3D rendering, Ray Tracing, and DLSS |
| ReBAR | Active (`NVreg_EnableResizableBar=1`) | Resizable BAR memory mapping |
| Default Proton | `proton-cachyos-slr` | Optimized CachyOS system Proton runtime |
| GE-Proton | `GE-Proton` (weekly automated updates) | Compatibility runtime for heavy DX12/RTX titles |
| VRAM Booster | `dmemcg-booster` + `hyprland-focused-booster` | Cgroup v2 dynamic VRAM prioritization for focused window |
| Launcher Wrapper | `game-performance` | System performance profile lock and screensaver inhibitor |
| In-game Telemetry | `mangohud` (Toggle: Shift_R + F12) | Real-time FPS, frame timing, and thermal overlay |

> 🖥️ **Gaming Governance Audit:** Run `stenio --gaming` for automated validation of VRAM cgroup controllers, Hyprland scanout states, 36/36 launch options, DLSS environment flags, and shader disk cache size.

### Global Gaming Invariants (Canonized 2026-09-21)

| Layer | Target Scope | Status |
|---|---|---|
| **VRAM Priority** (`systemd-run --user --scope` + dmemcg) | **All 36 configured games** | ✅ Active across library |
| **Native Wayland** (`PROTON_ENABLE_WAYLAND=1`) | Proton titles | ✅ Active |
| **Direct Scanout** (`direct_scanout=2`, automatic for games) | 35 titles (36 when Valheim closes) | ✅ Sub-millisecond latency |
| **Smooth Motion** (`with-smooth-motion`) | Valheim (modular to any title) | ✅ Native without gamescope jitter |
| **Adaptive Scanout Wrapper** (`with-smooth-motion`) | Smooth Motion titles | ✅ Suspends scanout during play, restores on exit |
| **Global DLSS Upgrade** | DLSS titles on `proton-cachyos-slr` / `GE-Proton` (ignored by Valve `proton_experimental`) | ✅ Configured via `environment.d` |

## 🛠️ Declarative Steam Launch Configuration (`steam-launch-options`)

Declarative command-line manager controlling per-game Proton versions and launch options.

- **Binary:** `~/.local/bin/steam-launch-options`
- **Configuration:** `~/.config/steam-launch-options/{profiles,games}.toml`
- **Automation:** Systemd timer `steam-ge-update.timer` executes weekly to maintain upstream GE-Proton releases.

### Operations

```bash
steam-launch-options list       # Display titles, profiles, and configuration drift
steam-launch-options sync       # Apply all TOML profiles idempotently with backups
steam-launch-options apply 730  # Apply configuration for a specific App ID
steam-launch-options status     # Dry-run audit comparing TOML against active Steam VDFs
steam-launch-options discover   # Detect newly installed titles in library paths
steam-launch-options ge-update  # Pull and unpack latest GE-Proton release
```

> ⚠️ Steam must be closed when running `sync` or `apply` to prevent Steam from overwriting VDF files on exit.

### 🎯 Proton Version Assignment Policy

| Category | Target Proton Tool | Assigned Profile |
|---|---|---|
| **Default / Standard stack (incl. AAA & DX12)** | `proton-cachyos-slr` (Proton CachyOS — canonized 2026-11-21) | `vram`, `dx12`, or `rtx` |
| **Fallback / Specific compatibility** | `GE-Proton` (kept installed and updated as fallback) | `vram`, `dx12`, or `rtx` |
| **Online Multiplayer / Anti-Cheat específico** | `proton_experimental` | `vram` |

> 💡 **Valheim:** Segue o Proton padrão do sistema (`proton-cachyos-slr`). Anteriormente utilizava override para `proton_experimental`, mas o Proton CachyOS padrão provou entregar desempenho, frametime e estabilidade superiores com os mods via Gale/BepInEx e Wayland nativo.

### Global Environment Variables (`~/.config/environment.d/gaming.conf`)

- **Global DLSS Upgrade (`PROTON_DLSS_UPGRADE=1`, verified 2026-12-14):** Automatically downloads and injects the latest official non-dev `nvngx_dlss.dll`, `nvngx_dlssd.dll`, and `nvngx_dlssg.dll` into each game prefix (`drive_c/windows/system32/umu/`) from `https://loathingkernel.github.io/proton-upscalers/manifest.json` and enables `DXVK_NVAPI_DRS_SETTINGS` overrides (`WINE_UPSCALER_REPLACE=dlss`).
  - **⚠️ Proton Experimental caveat (verified 2026-12-14):** `PROTON_DLSS_UPGRADE` is implemented by `umu-protonfixes` (`protonfixes/upscalers.py`), which is bundled in **`proton-cachyos-slr`** (`/usr/share/steam/compatibilitytools.d/proton-cachyos-slr/proton:2592,2595`) and **`GE-Proton`** (`~/.local/share/Steam/compatibilitytools.d/GE-Proton11-17-x86_64/proton:2504,3188`), **not** in Valve's official **`Proton - Experimental`** (`~/.local/share/Steam/steamapps/common/Proton - Experimental/proton`, `experimental-11.0-20261209-x86_64` — zero matches for `PROTON_DLSS_UPGRADE`, `protonfixes`, or `upscalers`). Any DLSS title assigned to `proton_experimental` runs the game's bundled `nvngx_dlss.dll` without auto-upgrade.
  - **Upstream sources:** [CachyOS Gaming Wiki — Proton-CachyOS DLSS Upgrade](https://wiki.cachyos.org/configuration/gaming/) · [CachyOS/proton-cachyos](https://github.com/CachyOS/proton-cachyos) · [Open-Wine-Components/umu-protonfixes (`upscalers.py`)](https://github.com/Open-Wine-Components/umu-protonfixes) · [ValveSoftware/Proton (official runtime variables)](https://github.com/ValveSoftware/Proton)
- **Dedicated Shader Cache (12 GB):** `__GL_SHADER_DISK_CACHE_SIZE=12000000000` prevents shader compilation stutter on initial game launches.
- **Steam Shader Pre-Caching Disabled:** Disabled in Steam settings to avoid redundant cache downloads, as CachyOS and GE Proton bundle modern codec libraries.

### Adaptive Smooth Motion & Direct Scanout Architecture

When running frame generation via `NVPRESENT_ENABLE_SMOOTH_MOTION=1`, Hyprland's `direct_scanout = 2` sends framebuffers directly to the display, preventing the Vulkan presentation layer from injecting interpolated frames and locking refresh rates to 30 FPS.

**Solution:** The open-source Rust utility **`with-smooth-motion`** ([GitHub: ceduardorodrig/WITH-SMOOTH-MOTION](https://github.com/ceduardorodrig/WITH-SMOOTH-MOTION)):
1. Temporarily suspends direct scanout in Hyprland (`direct_scanout = 0`);
2. Sets `NVPRESENT_ENABLE_SMOOTH_MOTION=1` inside the game's child process;
3. Executes the game natively in Wayland with full compositor frame pacing;
4. Restores `direct_scanout = 2` upon process exit or termination via Rust RAII drop guards.

### Non-Steam Emulation & Neural Remastering Stack

| Title / Utility | Host Location | Target Proton | Launch Profile | Functionality |
|---|---|---|---|---|
| **Azimuth (Forza PC)** | `/mnt/NVME_PCI/azimuth (forza_pc)/azimuth.exe` | `GE-Proton11-12-x86_64` | `dx12_smooth_motion` | Xbox One to DX12 translation with descriptor heap, Reflex low latency, and NVIDIA Smooth Motion frame generation |
| **PCSX2** | `/usr/bin/pcsx2-qt` (AUR `pcsx2` 2.8.2, maintainer xiota) | Native Linux (no Proton) | `game-performance` | Native PS2 emulation, Vulkan renderer; DLSS 5 experiment via `DLSS5VKLayer` planned |

#### Azimuth (Forza PC) Architecture
- **Shortcut & AppID (2026-11-03):** Non-Steam shortcut under AppID `3758807005` (`-536160291` signed). Canonized in `~/.config/steam-launch-options/games.toml` with profile `dx12_smooth_motion` and `proton = "GE-Proton11-12-x86_64"`.
- **Target Proton:** `GE-Proton11-12-x86_64` (updated from GE-Proton 11-11 on 2026-11-03 across all 9 GE profiles).
- **Launch Options & Wayland Nativo:**
  - `PROTON_ENABLE_WAYLAND=1`: executa sob `winewayland.drv` nativo, eliminando a camada XWayland, scaling artifacts e latência de IPC.
  - `VKD3D_CONFIG=descriptor_heap`: descriptor allocation directly on the GPU via `VK_EXT_descriptor_heap` (NVIDIA 570+ / RTX 5050), reducing CPU overhead in DX12 translation.
  - `PROTON_VKD3D_LOWLATENCY=1`: native NVIDIA Reflex DX12 inside VKD3D-Proton for minimal sampling latency.
  - `systemd-run --user --scope game-performance`: CachyOS performance governor and VRAM prioritization (`dmem.low`) via `hyprland-focused-booster`.
  - `with-smooth-motion`: Rust RAII wrapper that suspends `direct_scanout = 0` in Hyprland during execution and injects `NVPRESENT_ENABLE_SMOOTH_MOTION=1` for smooth frame interpolation without half-rate lock.
- **Hyprland Window Rule (2026-11-03):** mapped to `workspace = name:gaming` and `content = "game"`. In `~/.config/hypr/config/windowrules.lua`, `emulatorApps` matches `^(pcsx2.*|PCSX2.*|[Aa]zimuth.*|steam_app_3758807005)$` positioned *after* the generic `.*\\.exe` rule, preventing the window from being hijacked to workspace 1 via `monitor = PRIMARY_MONITOR`.
- **Gaming `PRIMARY_MONITOR` Pinning (2026-11-14):** the rules for `gamingApps`, `xdg_tag = "^(.*game.*)$"`, `content = "game"` and `Launching...` in `~/.config/hypr/config/windowrules.lua:26-44` include `monitor = PRIMARY_MONITOR`, `workspace = "name:gaming"` and `suppress_event = "fullscreenoutput"` (preventing `xdg_toplevel.set_fullscreen(wl_output)` from `winewayland.drv` from throwing the fullscreen onto `PF-1`), without `size = { "monitor_w", "monitor_h" }` in the `gamingApps` rule (avoiding inheriting `PF-*` dimensions when focused), plus `package.loaded["config.windowrules"] = nil` in `~/.config/hypr/hyprland.lua:14`. Note: `proton-cachyos-slr` (`CachyOS-11.0-100`) has neither `WAYLANDDRV_PRIMARY_MONITOR` nor reading of `xrandr --primary` (exclusive to GE-Proton), and `hyprland-focused-booster` `0.1.7` fails on Hyprland `0.57.2` (`missing field id` in `activewindow` + panic in `WorkspaceAddedV2` with non-numeric names).
- **Boot-race VRAM revert, fixed 2026-12-03:** at login UWSM spawns the whole session at once and `dmemcg-booster` needs more than 2 s to `chown` `app-*/dmem.low`, so `Op::Revert` exhausted its 4 × 500 ms retries and logged `Error reverting VRAM: Permission denied (os error 13)` for `app-Hyprland-kitty-*.scope`. A scope we never boosted still has `dmem.low = 0`, so the refused revert is a no-op. `should_log_dmem_error` (`src/boost.rs:182`) now treats `PermissionDenied` like `NotFound` for `Op::Revert` (a refused `Boost` is still logged, and `ACCEPTED_ERRORS` still drives the retries); covered by `test_should_log_dmem_error_ignores_refusals_on_revert`. The service was rebuilt and restarted, and `stenio --gaming` now reports `0 IPC/deserialization or VRAM write errors since activation`. That same audit used to read `INACTIVE (max 0 B)` whenever the focused app ran as a transient `app-*.service` (what `systemd-run --user` creates) because `max_scope_dmem_low` filtered on `.scope` only; fixed in `governance/stenio/src/gaming.rs:269` (`.scope` or `.service`) with `max_scope_dmem_low_reads_transient_services`. Proof on the live tree: the only boosted cgroup was `app-com.stremio.Stremio@*.service` at 8 546 942 976 B — the pre-fix binary printed `INACTIVE (max 0 B)` and the fixed one `active (max ~8.5 GB protected VRAM)` seconds apart.

#### PCSX2 (native) Architecture
- **Replaced (2026-11-01):** the Windows build `pcsx2-qt.exe` under Proton plus the UNCANNY STRATA stack were removed entirely. Reasons: UNCANNY is a closed-source, unsigned Windows alpha whose PowerShell-based installer cannot run under Wine, and the Windows build with `Renderer = -1` (Auto) selected D3D12/VKD3D, which failed on `Method 'Load' for structured buffers` and produced a black screen. `Renderer = 11` is the *Null* renderer, not D3D12.
- **Install:** AUR `pcsx2` (builds upstream `PCSX2/pcsx2` v2.8.2 against system libs). Flatpak was rejected because its sandbox cannot see host Vulkan layers (needed by `DLSS5VKLayer`).
- **Data directory:** `~/.config/PCSX2/` (`inis/PCSX2.ini`, `bios/`, `memcards/`, `sstates/`, `cheats/`, `patches/`, `gamesettings/`, `inputprofiles/`, `covers/`, `textures/`). Game images live in `/mnt/NVME_PCI/pcsx2-games/` (`[GameList] RecursivePaths`).
- **Graphics:** `Renderer = 14` (Vulkan), `UpscaleMultiplier = 3`, `LoadTextureReplacements = true`.
- **Gamepad:** Xbox Wireless Controller (`14:CB:65:A4:3D:32`) via SDL (`[InputSources] SDL=true`), DualShock 2 bindings under `[Pad1]`. Power the controller on (Xbox button) before launching.
  - **udev (2026-11-01):** `steam-devices` only grants `uaccess` to the Xbox Elite 2 (`0B22`). The Xbox Series pad over Bluetooth (`045E:0B13`, `uhid`) came up as `hidraw` `root:root 600`, so SDL listed it ("Added HIDAPI device") but never opened it and the Start button did nothing. Fixed with `/etc/udev/rules.d/70-xbox-series-uaccess.rules` (`0B12` USB + `0B13` BT, `MODE=0660`, `TAG+="uaccess"`), same pattern as Valve's rule. Reconnect the controller (or restart PCSX2) after applying.
- **Steam shortcut:** non-Steam entry `PCSX2` (same `appid` 3162449111 so grid artwork persists) with launch options `systemd-run --user --scope game-performance %command%`. No Proton, no `PROTON_ENABLE_WAYLAND`. DLSS 5 is **not** used here (see below).
- **Hyprland:** window rule matches `pcsx2.*` → `workspace = name:gaming`, `content = "game"`, no forced `fullscreen_state` (see `windowrules.lua`).
- **VRAM Boost:** `systemd-run --user --scope game-performance` + `hyprland-focused-booster`.
- **DLSS 5 (experimental, working 2026-11-01):** community Vulkan layer [`DLSS5VKLayer`](https://github.com/bmitch87/DLSS5VKLayer) 0.3.2-1 (AGPL-3.0), installed per-user from the release tarball (`install.sh --user`) into `~/.local/lib/dlssnr/` with Vulkan manifests in `~/.local/share/vulkan/implicit_layer.d/`. The installer's global `~/.config/environment.d/dlssnr.conf` (`VK_INSTANCE_LAYERS`) was deliberately **removed** so the layer only loads when `VKLayer_DLSS5=1` is set. It generates synthetic motion vectors via `VK_NV_optical_flow`, so PCSX2 need not provide depth/motion.
  - **Manifest location (2026-11-01):** Steam's runtime container (`pressure-vessel`) only searches system dirs for Vulkan layers and ignores `~/.local/share/vulkan` and `VK_ADD_IMPLICIT_LAYER_PATH` (loader log showed only `MESA_device_select`). The 64-bit manifest therefore lives in `/etc/vulkan/implicit_layer.d/VK_LAYER_NV_dlssnr.x86_64.json` (admin-local dir per the Vulkan Loader spec), pointing at `~/.local/lib/dlssnr/layer/libVkLayer_NV_dlssnr.so`; the duplicate under `~/.local/share/vulkan` was removed to avoid loading the layer twice. Related upstream: ValveSoftware/steam-runtime #564, #662, #837.
  - **NGX runtime:** `nvngx_dlssnr.dll` is imported from the official DLSS 5 update of Portal with RTX (`.../SteamLibrary/steamapps/common/PortalRTX/bin/.trex/`) via `dlssnr-helper import-binaries` into `~/.local/share/dlssnr/binaries/`. No leaked builds. If Portal RTX is updated or removed, re-import.
  - **Helper:** a Windows helper runs under `proton-cachyos-slr` in a managed prefix (`~/.local/share/dlssnr/prefix`, config `~/.config/dlssnr/config.ini`, log `~/.local/state/dlssnr/helper.log`). Manage with `dlssnr-helper {status,doctor,start,stop}`.
  - **Per-game use (2026-11-02):** DLSS 5 is enabled per game by putting `/home/edu/.local/bin/with-dlss5` in front of the command in its launch options (declaratively via a `steam-launch-options` profile). PCSX2 was tested (~80% emulation speed vs 100%, ~+10% with `workingscale 0.75` but visibly softer) and **reverted to no DLSS 5**. First real target: Valheim (profile `gale-valheim-native-dlss5` = `gale-valheim-native` + wrapper: `systemd-run --user --scope game-performance /home/edu/.local/bin/with-dlss5 ./start_game_bepinex.sh %command%`; rollback = set Valheim back to `gale-valheim-native` in `games.toml`). Do **not** combine with Smooth Motion (layer order). Candidates considered (unverified API, DX11/DX9 via DXVK): GTA IV, Hellblade, Ghostrunner, Enshrouded; avoid DX12/VKD3D titles, online/anti-cheat games and OpenGL (Project Zomboid).
  - **Live controls (2026-11-02):** `dlss5 fx` toggles the effect (`enabled`) and `dlss5 style [next|default|natural|cinematic]` switches the model style (0/1/2) through `dlssnr-shmctl` on the shared-memory header, with a `notify-send` OSD. Hyprland binds in `~/.config/hypr/config/binds.lua`: **`SUPER+F10`** = next style, **`SUPER+F11`** = effect on/off (A/B). Persistent defaults live in `~/.config/dlssnr/settings.conf` (`key value` lines, applied by `with-dlss5` at every start; currently `style 2` = Cinematic). Full key list: `dlssnr-shmctl /tmp/dlssnr-1000/shm.bin settings`. The layer also has a native single-key toggle (`togglekey`, Linux `KEY_` code or `DLSSNR_TOGGLE_KEY`) that only flips `enabled`; not used. `compare` (1 side-by-side, 2 wipe) gives an in-engine A/B.
  - **Performance (2026-11-02):** with DLSS 5 on, PCSX2 runs ~80% speed vs 100% off (shared RTX 5050). Per project source, `workingscale` = fraction of the frame the model works at (0.25-2.0); cost scales roughly with its square (community report). Measure with `DLSSNR_TIME=1` (helper log `[time] ... flow= eval= total= ms`).
  - **Verified working 2026-11-01:** helper log shows `Feature=18 created=true path=vulkan-snippet size=1920x1080`, `neural ready 1920x1080` and optical-flow passes while Burnout 3 runs; `GetFeatureRequirements -> 0xbad00005` is logged but harmless. **Caveats:** experimental third-party stack; no source documents PCSX2 specifically; Smooth Motion layer ordering (`VK_LAYER_NV_present`) is not configured. The effect is neural post-processing of the final frame, not DLSS-native motion data.
- **Steam Grid Artwork:** capsule (`3162449111p.png`), hero, logo, icon and landscape files live in the Steam userdata `grid/` folder; the shortcut icon is `~/.config/PCSX2/icon.png`.

### Non-Steam & External Gaming Inventory (Verified 2026-11-15)

Full inventory of non-Steam shortcuts, emulators and external launchers on `psicopompo` (~130 GiB in total):

| Item | Type / AppID | Where the files are | Prefix / Config | Size | How to uninstall |
|---|---|---|---|---|---|
| **Azimuth (Forza PC)** | Proton (`3758807005`) | `/mnt/NVME_PCI/azimuth (forza_pc)` (FH2 39 GiB + FH3 51 GiB) | `compatdata/3758807005` (546 MiB) | **~90.5 GiB** | Remove the Steam shortcut + `rm -rf "/mnt/NVME_PCI/azimuth (forza_pc)" ~/.local/share/Steam/steamapps/compatdata/3758807005 ~/.local/share/Steam/userdata/115099278/config/grid/3758807005*` + remove from `games.toml` and `windowrules.lua` |
| **PCSX2** | Native (`3162449111`) | `/mnt/NVME_PCI/pcsx2-games` (4 ISOs: Burnout 3, NFS Carbon, NFS Most Wanted, SotC) | `~/.config/PCSX2` (38 MiB: saves/BIOS) | **~12.0 GiB** | Remove the Steam shortcut + `yay -Rns pcsx2` + delete `/mnt/NVME_PCI/pcsx2-games`, `~/.config/PCSX2` (if you do not want the saves) and `grid/3162449111*` |
| **(Minecraft) Prism Launcher** | Native (`3651350099`) | `~/.local/share/PrismLauncher` (`Dominium` instance 5.4 GiB + assets 1.4 GiB) | `~/.local/share/icons/prismlauncher.png` | **7.3 GiB** | Remove the Steam shortcut + `pacman -Rns prismlauncher` + `rm -rf ~/.local/share/PrismLauncher` and `grid/3651350099*` |
| **Winboat (Windows VM)** | Outside Steam | `/mnt/NVME_PCI/winboat` (`data.img` 18 GiB) | — | **18 GiB** | Uninstall the Winboat package + `rm -rf /mnt/NVME_PCI/winboat` |
| **Bottles (Flatpak)** | Outside Steam | `~/.var/app/com.usebottles.bottles` (runners 627 MiB) | — | **905 MiB** | `flatpak uninstall com.usebottles.bottles` + `rm -rf ~/.var/app/com.usebottles.bottles` |
| **Lutris** | Outside Steam | `~/.local/share/lutris` (runtime 471 MiB; `~/Games` empty) | — | **472 MiB** | `pacman -Rns lutris` + `rm -rf ~/.local/share/lutris ~/Games` |
| **Heroic Games Launcher** | Outside Steam | `~/.config/heroic` (tools 115 MiB; no games in `~/Games/Heroic`) | — | **256 MiB** | `pacman -Rns heroic-games-launcher-bin` (or installed package) + `rm -rf ~/.config/heroic` |

> **Note on `compatdata/`:** `~/.local/share/Steam/steamapps/compatdata/` still holds `0` (547 MiB, generic Steam prefix) and `1493710` (378 MiB, *Proton Experimental*). Steam does **not** delete `compatdata/<AppID>` or `grid/<AppID>*` automatically when a non-Steam game is removed from the library.

### 🎯 Returnal (`1649240`) & Direct Scanout `non_shader_cm = 0` (2026-11-21)

- **Canonized Proton:** `proton-cachyos-slr` in `~/.config/steam-launch-options/games.toml:165-169` (replacing `GE-Proton11-12-x86_64`, `profile = "dx12"`).
- **Black screen with `direct_scanout = 2` (NVIDIA Wayland):** with `PROTON_ENABLE_WAYLAND=1` + `render:direct_scanout = 2`, Hyprland entered `solitary` (`directScanoutTo: "0"`) and the screen stayed black until the compositor composed again (e.g. on opening the scratchpad or switching workspace).
- **Canonical fix:** enabled `non_shader_cm = 0` in `~/.config/hypr/config/misc.lua:57` while keeping `direct_scanout = 2` active. Validated live (`hyprctl getoption render:non_shader_cm → 0`, `render:direct_scanout → 2`, Returnal rendering normally in `gaming`).
- **SCSKiller (`v1.4.9`, installed 2026-11-21):** AppImage at `~/.local/bin/SCSKiller-x86_64.AppImage` (`BlueHeisenberg/SCSKiller`) to precompile DX12/`vkd3d-proton` shaders (offline warming + optional Recorder mode) into the NVIDIA cache before opening the games.


## See Also

- [`servers/psicopompo.md`](psicopompo.md) — Host hardware profile
- [`guides/hyprland-noctalia-guide.md`](../guides/hyprland-noctalia-guide.md) — Wayland compositor tuning