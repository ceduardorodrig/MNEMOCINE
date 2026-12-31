---
tags: [homelab, hyprland, noctalia, tutorial, cachyos, gpu]
created: 2026-09-21
pending: [HB-159]
---

# Hyprland + Noctalia Desktop Guide — CachyOS (psicopompo)

> **2026-12-31:** Hyprland and the `hyprland-focused-booster` fork were removed from psicopompo; Umbriel is the desktop (see [hyprland-removal-plan](hyprland-removal-plan.md)). Hyprland details below are history.

Operational and architectural manual for Hyprland paired with the Noctalia desktop shell on CachyOS.

## Core Concepts

psicopompo runs Hyprland configured with the **native `scrolling` layout (Niri / PaperWM style)** (canonized 2026-09-27) — windows are arranged across a continuous horizontal ribbon of columns that glides smoothly across the viewport, supporting vertical window stacking within columns. The **Super** (Windows) key serves as the primary modifier.

## Display Manager & Login Sessions

System authentication is managed by the **Noctalia Greeter** (`greetd`, installed 2026-09-22, replacing KDE plasmalogin). Available sessions:

| Session Option | Description |
|---|---|
| **Hyprland (uwsm-managed)** | ✅ Recommended default — launched via UWSM with optimized NVIDIA environment variables |
| **Plasma (Wayland)** | Traditional KDE Plasma fallback (dual desktop environments retained by design) |

**Greeter Configuration:** `/etc/greetd/config.toml` specifies `command = "/usr/bin/noctalia-greeter-session"`, user `greeter`.
**Rollback:** `sudo systemctl disable --now greetd && sudo systemctl enable --now plasmalogin`.

**Declarative Greeter Config (`/var/lib/noctalia-greeter/greeter.toml` — v1.5.0):**
- `[session] default = "Hyprland (uwsm-managed)"`
- `[appearance] theme_mode = "dark"`
- `[output] name = "HDMI-A-4", 1920x1080, scale 1` (Samsung display supports native 71.91 Hz, matched at 72 Hz).
- `[keyboard] layout = "us"`
- `[cursor] theme = "McMojave" size = 36 path = "/usr/share/icons"`
- `[idle] timeout = 300` (5-minute blank timeout in greeter mode).

**Dual-DE Daemon Policy:** Redundant KDE daemons are suppressed in the Hyprland session:
- ✅ Disabled: `akonadi`, `kalendarac`, `kactivitymanagerd`, `baloo` (indexing), `powerdevil` (power management), and `org.kde.kdeconnect.daemon` (stopped and suppressed 2026-11-18 via `~/.config/autostart/org.kde.kdeconnect.daemon.desktop` `Hidden=true`; package kept for KDE Plasma debugging).
- ✅ Preserved: `xdg-desktop-portal-kde` (installed, but see portal note below) and `gnome-keyring`.
- ✅ Polkit Agent (2026-12-01): Built-in Noctalia Polkit agent (`polkit_agent = true` in `~/.config/noctalia/config.toml`) active for Wayland GUI elevation (`pkexec`, `cachyos-packageinstaller-git`); `hyprpolkitagent.service` disabled (previously enabled 2026-11-18).

## XDG Desktop Portal — FileChooser Backend (2026-10-13)

Portal backend selection lives in `~/.config/xdg-desktop-portal/portals.conf`:

```ini
[preferred]
default=hyprland;gtk
org.freedesktop.impl.portal.FileChooser=gtk
```

**`FileChooser=gtk`** (changed from `kde` on 2026-10-13). Rationale: the `FileChooser` portal is consumed by **GTK and Electron/Chromium apps on Wayland** (e.g. Obsidian runs native Wayland — `xwayland=false`), *not* by native Qt apps. Dolphin and other KDE apps use their own native Qt/KFileDialog, independent of this portal. Previously set to `kde`, which caused Electron apps (Obsidian "Export to PDF") to render the **KDE file dialog** — visually identical to Dolphin — instead of a GTK/Nautilus-style dialog, despite Nautilus being the default `inode/directory` handler.

- **Apply:** `systemctl --user restart xdg-desktop-portal.service` (the config is read at startup; portals are stateless per-call, so apps do **not** need to be restarted).
- **Qt side unaffected:** `xdg-desktop-portal-kde` remains installed; KDE/Qt apps keep their native pickers.

## D-Bus `FileManager1` Conflict — Known Benign, No Action (2026-10-13)

**Finding (known, not a defect):** Two D-Bus service files claim the same well-known name `org.freedesktop.FileManager1`:

| Service file | `Exec` | Package |
|---|---|---|
| `/usr/share/dbus-1/services/org.freedesktop.FileManager1.service` | `nautilus --gapplication-service` | `nautilus` |
| `/usr/share/dbus-1/services/org.kde.dolphin.FileManager1.service` | `dolphin --daemon` | `dolphin` |

The conflict exists because the Dolphin file violates the D-Bus naming recommendation — its filename (`org.kde.dolphin.FileManager1.service`) does not match the bus name it declares (`org.freedesktop.FileManager1`).

**Verdict: do NOT fix.** Documented decision after upstream research (2026-10-13):

1. **The live bus is `dbus-broker`, not `dbus-daemon`.** Confirmed via `systemctl --user status dbus.service` (`dbus-broker.service`) and `pgrep -a dbus-broker`. Per the dbus-broker maintainer (bus1/dbus-broker issue #339), the broker **deterministically ignores the Dolphin file** and honours the correctly-named one. Verified on host: `GetNameOwner org.freedesktop.FileManager1` → `/usr/bin/nautilus`.
2. **The dbus-daemon man page** calls the same-directory duplicate case "arbitrary" — but that ambiguity applies to the reference daemon, not to dbus-broker.
3. **The classic workaround** (symlink/service file in `~/.local/share/dbus-1/services/`) targets `dbus-daemon` precedence semantics and would introduce an orphan override pointing at a possibly-absent binary — i.e. risk with no benefit on this host.
4. **Upstream attribution:** the malformed service file ships in the `dolphin` package; KDE is responsible for correcting it (the dbus-broker maintainer explicitly urges this).

**Only remaining symptom:** a cosmetic journal line at boot (`Service file '...org.kde.dolphin.FileManager1.service' is not named after the D-Bus name...` / `Ignoring duplicate name 'org.freedesktop.FileManager1'`). This is log noise, not a functional fault.

**Revisit condition:** only if a "reveal / Open containing folder" action ever launches Dolphin instead of Nautilus (downloads, PDF export, etc.). That does not occur today because Nautilus owns the name and the broker is deterministic.

## Idle, Screen Power & Media Inhibitors (2026-09-24)

Managed exclusively by Noctalia's native idle system — standalone `hypridle` and `swayidle` daemons are not executed. Persistent settings in `~/.local/state/noctalia/settings.toml`:

| Action | Configured Threshold | Rule Behavior |
|---|---:|---|
| Screen Off | `0s` unlocked / `60s` locked | Screen never powers down during active sessions; turns off 60s after session lock |
| Lock Screen | `900s` (15 min) | Session locks automatically after 15 minutes of inactivity |
| Suspend on Idle | `0s` (Disabled) | Automatic idle suspend is disabled |
| Pre-Action Fade | `0s` (Disabled) | Disabled to avoid a momentary screen blackout before locking (adjusted 21/10/2026) |

Noctalia natively honors `org.freedesktop.ScreenSaver.Inhibit` signals from Chromium, Zen, Stremio, Electron, and Steam WebHelper, suppressing screen off during media playback.

## Essential Keybindings

### Application Launchers

| Shortcut | Action |
|---|---|
| `Super + Return` | Launch Kitty terminal |
| `Super + E` | Launch Nautilus file manager (floating, centered) |
| `Super + W` | Launch Zen browser |
| `Super + T` | Launch text editor |
| `Super + C` | Launch calculator |
| `Ctrl + Shift + Esc` | Launch system monitor (`btop`) |
| `Super + Space` | Open Noctalia application launcher |
| `Super + .` | Open emoji picker |

### Window Management

| Shortcut | Action |
|---|---|
| `Super + Q` | Close active window |
| `Super + Escape` | Force kill window |
| `Super + D` | Maximize column (fullscreen mode 1 with padding) |
| `Super + F` | True fullscreen |
| `Super + Alt + Space` | Toggle floating state |
| `Super + Tab` | Noctalia window switcher |
| `Alt + Tab` | Cycle active windows |

### Scrolling Layout Navigation (Horizontal Ribbon)

| Shortcut | Action |
|---|---|
| `Super + ←` / `→` | **Navigate columns** (shifts the horizontal ribbon and focuses adjacent column) |
| `Super + ↑` / `↓` | **Vertical focus** (cycle stacked windows in the current column) |
| `Super + Shift + ←` / `→` | **Swap columns** (`swapcol l/r` — shift active column left or right) |
| `Super + Shift + ↑` / `↓` | Move window vertically within stacked column |
| `Super + J` | **Toggle grouping** (`consume_or_expel` — stack window into previous column or expel into standalone column) |
| `Super + R` / `Shift + R` | **Cycle column width presets** (33% → 50% → 67% → 100%) |
| `Super + Home` / `End` | Jump to ribbon start / end |
| `Super + I` | `inhibit_scroll` — freeze horizontal scrolling |
| `Super + Alt + Wheel ↑/↓`| Scroll ribbon horizontally with mouse wheel |
| `Super + Mouse Drag` | Move floating window |
| `Super + Right Drag` | Resize window |

### Workspaces

| Shortcut | Action |
|---|---|
| `Super + Ctrl + Arrows` | Switch active workspace (left/right) |
| `Super + Alt + 1/2/3` | Switch directly to workspace N |
| `Super + Shift + Ctrl + N` | Move active window to workspace N and follow |
| `Super + Shift + Alt + N` | Move active window to workspace N without following |
| `Super + Shift + S` | **Toggle the active window to/from the scratchpad** — sends it when it sits on a desktop, pulls it back to the active (non-special) workspace when it is already inside the scratchpad. The drawer closes on the way back. |
| `Super + S` | Show / hide the scratchpad drawer (independent of the toggle above) |

**Scratchpad implementation (2026-10-19):** `hl.dsp.window.move({ workspace = "special" })` alone is not a toggle — Hyprland 0.56.2 short-circuits when the target workspace is the one the window already lives in (`Actions::moveToWorkspace`), so pressing the old bind while inside the scratchpad did nothing. `config/binds.lua` now branches on `hl.get_active_window().workspace.special` and sends `+0` when the window is already special; `+0` resolves to `monitor->activeWorkspaceID()` (the special lives in `m_activeSpecialWorkspace`, so `+0` is always the desktop underneath). Leaving the special also makes Hyprland clear the active special workspace, so the drawer closes by itself. Note: focusing any window that lives in the scratchpad re-opens the drawer — the drawer state follows the focused window's workspace.

**`hyprctl dispatch` gotcha on the Lua config manager (2026-10-19):** with `hyprland.lua` (Hyprland 0.55+) the compositor uses the **Lua** config manager, and `hyprctl dispatch X` is evaluated as `hl.dispatch(X)`. Legacy dispatcher strings therefore fail with a Lua parse error (`hyprctl dispatch movetoworkspace special` → `')' expected near 'special'`). Use the Lua form instead: `hyprctl dispatch 'hl.dsp.window.move({ workspace = "+0" })'`. For read-only inspection, `hyprctl repl 'return <lua>'` prints the result (e.g. `hyprctl repl 'return hl.get_active_window().workspace.name'`), while `hyprctl eval` only answers `ok`. Also note `hyprctl keyword` is refused under Lua (`keyword can't work with non-legacy parsers. Use eval.`).

### Hardware & Desktop Utilities

| Shortcut | Action |
|---|---|
| `F1` / `F2` / `F3` | Mute / Volume Down / Volume Up |
| `F4` | Mute microphone |
| `F7` / `F8` | Media Play-Pause / Next Track |
| `Super + G` | Region screenshot (Ctrl+C copy, Ctrl+S save to `~/Pictures/Screenshots`, Enter annotate) |
| `Super + Ctrl + G` | Fullscreen screenshot |
| `Super + P` | Color picker (`hyprpicker`) |
| `Super + Alt + C` | Session power menu |

---

## Window Rules & Floating Windows

Enforced in `~/.config/hypr/config/windowrules.lua`:

- **KeePassXC:** Only the **main window** floats centered at 960×702 — the match requires the
  DB prefix in the title (`title = "^.+ - KeePassXC$"`, e.g. `AlgoAqui.kdbx [Locked] - KeePassXC`).
  ⚠️ **Bug fixed 2026-10-26:** the *Attach file* dropdown (`Add file...` → "New Text Document /
  Load from Disk...") has the **exact** title `KeePassXC`. The old regex (`title = "KeePassXC$"`,
  any suffix) matched it, so Hyprland stretched the popup to 960×702 **and** re-centered it over
  the window while Qt's mouse grab stayed at the original coordinates — the two options became
  unclickable. The size/center rules are now scoped to the main-window title, and popups carry a
  trailing `persistent_size = false` (last match wins, per the 0.56 wiki) so the global
  `float → persistent_size` rule cannot re-restore the bad size from its class+title memory.
  Accepted trade-off: a fresh instance with **no DB open** (title also exactly `KeePassXC`) floats
  at its natural size instead of being centered.
- **Nautilus:** Floats centered at 55% width / 65% height (default GUI file manager, bound to `Super + E`).
- **Yazi:** Floats centered at 45% width / 55% height (orphaned — no keybinding; launch via `Super + Space`).
- **Swash, Calculator (`gnome-calculator`), Ark:** Configured floating defaults (the `.*[Cc]alc.*`
  rule matches the `gnome-calculator` bound in `variables.lua`; the `org.kde.ark` rule is a
  harmless fallback while KDE Gear stays installed).
- **Minecraft & Prism Launcher:** Bound to workspace `name:gaming` with `content = "game"` to trigger GPU direct scanout.

---

## Default Applications — GNOME Utilities Policy (2026-10-26)

The Hyprland/Noctalia session standardizes on **GNOME utilities** wherever a choice exists, while
KDE/Plasma remains fully installed and functional as the fallback session (retention is by design;
the appearance layer was fully unified in the *Unification Pass* below). **Owner exception: Okular**
stays the PDF handler by
owner preference; it was installed on 2026-10-26 because `~/.config/mimeapps.list` pointed to
`org.kde.okular.desktop` while the package was absent (broken handler).

`~/.config/mimeapps.list` defaults:

| MIME type | Handler (desktop id) | App |
|---|---|---|
| `application/pdf` | `org.kde.okular.desktop` | **Okular** (KDE — owner exception) |
| `image/{png,jpeg,webp,gif}` | `org.gnome.Loupe.desktop` | **Loupe** (GPU rendering + sandboxed *glycin* loaders; handles >256 MP images without stalling — replaced Gwenview as default) |
| `zip` `7z` `bzip2` `tar` `gzip` `xz` | `org.gnome.FileRoller.desktop` | **File Roller** (fixes `zip` → `gale.desktop`, a mod manager) |
| `text/plain` | `org.gnome.TextEditor.desktop` | **GNOME Text Editor** — unified with the `Super + T` binding (Zed removed from the default) |
| `inode/directory` | `org.gnome.Nautilus.desktop` | Nautilus (unchanged) |
| `text/html` + `http(s)` | `zen.desktop` | Zen (unchanged) |

Operational notes:

- **`mimeapps.list` is user-global:** these defaults also apply when logging into the Plasma
  session — KDE apps keep working, they simply stop being the *default* openers.
- **`TERMINAL=kitty`** added to `~/.config/uwsm/env` (canonical location per `man uwsm`, XDG
  `uwsm/env`). Noctalia uses `$TERMINAL` for `Terminal=true` apps and previously depended on its
  fallback discovery list (which includes Konsole). Effective from the **next login**.
- Noctalia community template **`konsole` removed** by owner (2026-10-26) from
  `~/.local/state/noctalia/settings.toml` (`theme.templates.community_ids` → `opencode`,
  `papirus-icons`). The `kcolorscheme`/`qt` built-in templates remain — they generate the Qt
  palette (`qt6ct → colors/noctalia.conf`) that keeps Qt/KeePassXC apps on the wallpaper scheme.
- **Nothing was uninstalled:** `kcalc`, `konsole`, `spectacle`, `kdialog`, `gwenview`, `ark`,
  `xdg-desktop-portal-kde`, `kdeconnect` and the Dolphin/KIO SFTP integration all stay — removing
  KDE Gear risks breaking Plasma and shared dependencies (owner decision, 2026-10-26).
- Packages installed 2026-10-26: `okular`, `loupe`, `file-roller` (both in `cachyos-extra-v3`).
  Caveat: `threadweaver` (okular dep) was unavailable on the CachyOS v3 mirrors (HTTP 404 /
  truncated file on `cdn77.cachyos.org` and `mirror5.krfoss.org`) and had to be pulled from the
  official Arch `extra` repo at the same upstream version (`6.30.0-1`).

### Unification Pass — Cursor, Icons, Font, Qt Widgets (2026-10-13)

Second KDE→GNOME pruning round, this time on the **appearance layer**. Principle: each visual
attribute has **one source per toolkit/layer**, all pointing at the same value.

- **Cursor = McMojave (36px) everywhere.** Already correct: `~/.config/uwsm/env`
  (`HYPRCURSOR_THEME`/`XCURSOR_THEME` + sizes), `~/.Xresources` (legacy X11/Steam apps),
  `gsettings` (`org.gnome.desktop.interface`), greeter (`/var/lib/noctalia-greeter/greeter.toml`)
  and `qt6ct.conf`. **Stale Bibata-Modern-Classic fixed** in: `gtk-3.0/settings.ini`,
  `gtk-4.0/settings.ini`, `~/.config/xsettingsd/xsettingsd.conf` (legacy GTK2/X11) and
  `~/.config/kcminputrc` (Plasma session) — all now `McMojave` + size 36.
  The theme is a **manual install** (`/usr/share/icons/McMojave`, v1.0.0, no pacman owner —
  unified Hyprcursor+XCursor build; source copy in `~/.local/share/icons/McMojave-cursors`):
  updates are manual rebuilds, not pacman.
- **Icons = Papirus-Dark everywhere.** Already correct: `gsettings`, `gtk-*.ini`, Noctalia
  `papirus-icons` template. **Stale breeze-dark fixed** in: `qt6ct.conf` (`icon_theme`),
  `xsettingsd.conf` (`Net/IconThemeName`), `kdeglobals` `[Icons] Theme=` and
  `~/.config/kdedefaults/kdeglobals` (Plasma defaults override).
- **Proportional font = Lexend 10 everywhere.** Applied in `gsettings` (`font-name`),
  `gtk-*.ini` (`gtk-font-name`), `xsettingsd.conf` (`Gtk/FontName`), `qt6ct.conf` (`[Fonts]
  general`, was 9) and `kdeglobals` `[General] font=` (key was missing). Noctalia already used
  `font_family = "Lexend"`. Monospace stays **Hack** (Lexend has no mono variant). Package:
  AUR `lexend-fonts-git`.
- **Qt widgets → Adwaita style.** `qt6ct.conf`: `style=Klassy → style=adwaita` (AUR package
  `adwaita-qt6 1.4.2`, plugin at `/usr/lib/qt6/plugins/styles/adwaita.so`). KeePassXC, Dolphin,
  Okular and kcalc now draw buttons/menus in the GNOME style. The **palette remains
  wallpaper-derived** (`qt6ct custom_palette` + `colors/noctalia.conf`, Sumænimá theme) — only
  the widget style changed.
- **Qt window decorations (titlebar/X): structurally inert under Hyprland.** The compositor
  advertises `zxdg_decoration_manager_v1` (verified via `wayland-info`) → Qt negotiates
  **server-side decoration** (Hyprland's border, no titlebar) and the CSD plugin is never loaded
  (`QT_DEBUG_PLUGINS` stays empty). Empirical test: native-Wayland `kcalc` with
  `QT_WAYLAND_DECORATION=adwaita` and `=bradient` → no titlebar in either case. CSD plugins
  (`qadwaitadecorations-qt6`, `QT_WAYLAND_DECORATION`) only engage on compositors **without**
  xdg-decoration (e.g. GNOME/Mutter). Consequence: Qt windows are titleless by Hyprland design —
  close via `Super + Q`, right-click menu or the Noctalia kill-switch. GTK apps keep their own
  headerbar with the close button (client-side, toolkit-drawn). Packages `qadwaitadecorations-qt6`
  and `qt5-wayland-decorations` were installed for the test and **uninstalled the same day**
  (2026-10-13, inert here). Caveat: `qt6-wayland` entered the system as their dependency but was
  **kept deliberately** (`pacman -D --asexplicit`) — it enables native-Wayland Qt6 apps, finally
  honoring the `QT_QPA_PLATFORM="wayland;xcb"` that `~/.config/uwsm/env` had requested since
  2026-09-27 (before that it silently fell back to XWayland/xcb).

---

## Appearance: Window Opacity & Icon Theme (2026-10-12)

### Window Opacity (Hyprland compositor)

Global opacity set in `~/.config/hypr/config/decorations.lua`:

| Setting | Value | Behavior |
|---|---:|---|
| `active_opacity` | `1.0` | Focused windows are **fully opaque** |
| `inactive_opacity` | `0.70` | Unfocused windows fade to **30% transparent** |
| `fullscreen_opacity` | `1` | Fullscreen always opaque |

> **Whitelist exception:** `firefox|zen`, terminals, and media players (`mpv`, `vlc`, etc) carry an `opacity = "1.0 override"` window rule (`windowrules.lua:140-142`) — they remain opaque even when unfocused, so terminal/browser text stays readable at a glance. All other apps (including Nautilus) follow the global active/inactive values.

### GTK Icon Theme (Nautilus & GTK apps)

The GTK icon theme is **`Papirus-Dark`** (modern third-party theme). Configured in three places:

- `~/.config/gtk-3.0/settings.ini` → `gtk-icon-theme-name=Papirus-Dark`
- `~/.config/gtk-4.0/settings.ini` → `gtk-icon-theme-name=Papirus-Dark`
- `gsettings get org.gnome.desktop.interface icon-theme` → `'Papirus-Dark'`

> **Unified since 2026-10-13:** the former dual-DE icon split (GTK=Papirus-Dark vs Qt/Plasma=
> breeze-dark) was retired — `qt6ct.conf`, `xsettingsd.conf`, `kdeglobals [Icons]` and
> `kdedefaults/kdeglobals` now also use `Papirus-Dark`. See *Unification Pass* above for the
> full inventory. Preview and switch GTK themes live with `nwg-look`.

---

## Dynamic VRAM Management (dmemcg via NVIDIA Cgroups)

The system leverages Linux kernel cgroup v2 memory controllers to dynamically prioritize VRAM allocation:

| Component | Responsibility | Status |
|---|---|---|
| `dmemcg-booster` | Enables the `dmem` controller and exposes GPU memory limits | ✅ Active |
| `hyprland-focused-booster` (local fork + AUR unit) | Monitors Hyprland focus events via IPC socket and grants maximum `dmem.low` (~8 GB) to active window in `app.slice` | ✅ Active (patched fork) |

Unfocused applications drop to `dmem.low = 0`, allowing the kernel to evict background assets to RAM when demanding games require dedicated VRAM.

### Local Fork & Upstream Lifecycle (2026-11-14)
- **Why a local fork is running:** Upstream `hyprland-focused-booster` `0.1.7` uses `hyprland = "0.4.0-beta.3"`, which panics on Hyprland `0.57.2` (`WorkspaceAddedV2: invalid integer error` on named workspaces like `name:gaming`) and fails with `missing field id` on `activewindow` when focusing windows in `special:special`.
- **Fork & fix:** `ceduardorodrig/hyprland-focused-booster` cloned at `/mnt/NVME_PCI/homelab/hyprland-focused-booster/` (branch `fix/hyprland-ipc-activewindow`) carries the local patch stack on top of `main`:
  - `addfb0e`: direct Unix socket IPC (`.socket2.sock` `activewindowv2>>` + `.socket.sock` `j/activewindow` deserializing only `pid`), startup active-window sync, and error-path revert;
  - `58d2978`: canonical `Human-in-the-Loop Agentic Engineering` disclaimer in `README.md`;
  - `50677a0`: remove `.expect()` panics (`RUST-NO-UNWRAP` compliant) and noisy clean-exit log;
  - `435692e`: non-blocking `dmem.low` retries with `AtomicU64` generation cancellation, poisoned-mutex recovery, and unit tests (`cargo test`);
  - `8b36c92`: `Fork Changes (fix/hyprland-ipc-activewindow)` summary added to `README.md`;
  - `8ca0407`: `clippy::pedantic` cleanups (`let ... else`, `PoisonError::into_inner`), `cargo fmt`, and `.github/workflows/ci.yml` (`cargo fmt --check`, `clippy -D warnings`, `cargo test`).
- **Upstream `0.2.0` parity rebase (2026-11-30):** Upstream `0.2.0` (`a90d9ba`, AUR `0.2.0-1`) added optional TOML config (`~/.config/hyprland-focused-booster.toml`), experimental `cpu_boost`/`ram_boost` (both `false` by default), `debug_logs`, and `NotFound`/`PermissionDenied` handling, but **still** uses `hyprland = "0.4.0-beta.3"`. Rebased `fix/hyprland-ipc-activewindow` onto `0.2.0` (tip `e03ddb0`, including `initialTitle` deserialization in `j/activewindow`, `BOOST_GENERATION` non-blocking retries in `src/boost.rs`, and removal of 3 new `.expect()` panics in `src/boost.rs`), merged `upstream/main` into `origin/main` (`83c1783`, preserving `.github/dependabot.yml`), rebuilt release binary, and verified live (`stenio --gaming` 0 IPC errors, `cargo test` 17/17).
- **Upstream `0.2.1` sync (2026-12-04):** Upstream `0.2.1` (`30c7fbd`, AUR `0.2.1-1`) is a dependency-only release — `git diff --name-status 0.2.0 0.2.1` lists only `Cargo.toml` and `Cargo.lock` (71 insertions / 16 deletions), no change to `src/`, `README.md` or the TOML schema. It replaces the crates.io `hyprland = 0.4.0-beta.3` pin with `hyprland-rs-next` (`rev 7d5efed`, crate `0.7.0`, `features = ["listener"]`) to stop the named-workspace/`activewindow` deserialization crash. This fork had already deleted that crate in favour of direct IPC, so the merge (`384ae7b`, PR #4, merged as `ac3635a`) kept our dependency graph and took only the version bump; the `Cargo.toml`/`Cargo.lock` conflict was resolved by dropping upstream's `hyprland-rs-next` entry (lock diff: 3 lines, the root package version). Every fork patch is **still needed** on `0.2.1`, verified file by file: direct socket IPC, startup active-window sync, error-path revert, the five `.expect()` sites (`src/boost.rs:56,93,106`, `src/main.rs:33,73`), the synchronous retry loop in `write_cgroup_dmem` and the poisoned-mutex drop. Upstream added `rustfmt.toml` and a Forgejo `clippy -D warnings` job; our `.github/workflows/ci.yml` carries the same checks on GitHub. `.github/workflows/lint.yml` duplicates it with a weaker lint; deleting it was refused by `stenio hub merge` with `check_missing` — a PR that removes a workflow cannot produce a run of that workflow on its own head — so the file stays and the dead end is GB-614. It was corrected in place instead (PR #10, `a2dedda`): `actions/checkout@v7` (nonexistent, the job failed on every run) is now `@v4`, and `clippy -- -D warnings` is now `--all-targets`. Verified: `cargo fmt --check`, `cargo clippy --all-targets`, `cargo test` 20/20, and `stenio --gaming` reports the daemon active with `0 IPC/deserialization or VRAM write errors` and ~8.5 GB protected VRAM after restart.
- **Systemd override (safe across updates):** Keep the AUR package installed (preserves `dmemcg-booster` dependency and `.service` unit); `~/.config/systemd/user/hyprland-focused-booster.service.d/override.conf` overrides `ExecStart` to run `/mnt/NVME_PCI/homelab/hyprland-focused-booster/target/release/hyprland-focused-booster` and adds `Restart=on-failure` (`RestartSec=2`) so the daemon recovers automatically if Hyprland reloads or drops the IPC socket. Updates via **`cachyos-packageinstaller-git`** (replaced `Shelly` on 2026-11-18), `paru`, or CachyOS package managers only touch `/usr/` and **never** overwrite `~/.config/systemd/user/`. Because of the override, `pacman -Q` reports the AUR version while the running process is the fork binary — never use the package version as proof of what is running; check `systemctl --user show -p ExecMainPID` and the `ExecStart` drop-in.
- **Scope note (`app.slice`):** `write_cgroup_dmem` only boosts cgroups under `app.slice` (such as games launched via `systemd-run --user --scope game-performance`), not apps running directly inside `session.slice/wayland-wm@hyprland.desktop.service`.
- **Selection defect — the boost can land on the slice root (HB-158):** `write_cgroup` (`src/boost.rs:294-314`, upstream code this fork does not touch) resolves the target with `systemd::login::get_cgroup(pid)`. Measured 2026-12-04 19:07 with Zen focused: the write landed on `app.slice/dmem.low` (`8518 MB`) while Zen's own `app.slice/app-graphical.slice/app-Hyprland-zen-browser-*.scope/dmem.low` stayed `0` — the lookup fell back to the slice root for a window Hyprland started itself. After the daemon restart the focused kitty, which runs as `app-kitty@*.service` in `app.slice`, was boosted on its own unit. Consequence: while a Hyprland-spawned window is focused the whole `app.slice` is protected and no background app is evicted, contradicting the design above. The fix is to read `/proc/<pid>/cgroup` (single cgroup-v2 line) instead of the systemd session lookup, the same "talk to the source" move as the IPC patch. Tracked as HB-158. **Fixed 2026-12-04 (PR #9, merged `332ca24`):** `write_cgroup` reads `/proc/<pid>/cgroup` and keeps `get_cgroup` only as a fallback when `/proc` is unreadable; `parse_proc_cgroup()` has a unit test for the nested scope, the v1 form and an empty file. Observed after the rebuild: the focused uwsm app's own unit holds ~8.5 GB and the stale `app.slice/dmem.low` value was reset to 0 by hand. Not yet observed on a Hyprland-spawned window at that moment — the classic `hyprctl dispatch focuswindow address:…` is rejected by this host's Lua config; the correct syntax here is `hyprctl dispatch 'hl.dsp.focus({ window = "class:<app>" })'`. **Confirmed live 2026-12-04 20:42 and closed with a replay receipt:** focusing the zen window put `8546942976 B` on `app-graphical.slice/app-Hyprland-zen-browser-*.scope/dmem.low` while `app.slice/dmem.low` stayed `0`, and focusing another window returned it to `0`.
- **Audit of `0.2.1` (2026-12-04, independent):** the release fixes the two **reported** triggers — in `hyprland-rs-next` the workspace id became `Option<WorkspaceId>` with `#[serde(default)]` and events go through `from_event_fields`, which falls back to address-only identity — but not the crash **class**: the crate still reads a fixed 4096-byte buffer and returns `Err` on any line it cannot parse (`hyprland-rs-next src/event_listener/immutable.rs:145-153`), and upstream hands that `Result` to `.expect("Failed to start event listener")` (`upstream/main:src/main.rs:69-73`). Reproduced against the pinned rev: a 5 KB `windowtitlev2` line — an ordinary long browser tab title — kills the listener; the fork's `BufReader::read_line` has no length limit and its prefix filter discards every other event, so the class cannot occur here. Nothing in the app catches or retries the error, and the shipped unit has no `Restart=`, so such a panic is a permanent, silent loss of VRAM protection upstream.
- **Fork regressions fixed (2026-12-04, PR #5, merged `99c355e`):** the same audit found two ordering defects introduced by our own patches, both corrected with a unit test. `sync_active_boost` bumped `BOOST_GENERATION` *before* comparing the incoming window with the boosted one, so a repeated `activewindowv2` for the window already focused cancelled its own in-flight `dmem.low` retry silently (`return None`, no log) and that window stayed unboosted; the bump now happens only when the target really changes (`target_unchanged()`, `src/main.rs:107`). And the one-shot startup sync ran *before* `UnixStream::connect`, so a focus change inside that window was seen by neither path; the sync now runs right after connect (`src/main.rs:154`).
- **AUR package on 0.2.1-1 (2026-12-04):** the PKGBUILD diff from `0.2.0-1` is `pkgver` + `sha256sums` only (AUR commits `c9b8835` → `1831fb1`), the unit file is byte-identical (`sha256 df4f395d…` at both tags and on disk), and the drop-in survives untouched. Because the drop-in shadows `ExecStart`, the package binary is a second, never-executed copy: after the upgrade `pacman -Q` says 0.2.1-1 while `readlink /proc/<MainPID>/exe` still points at the fork. Use `paru -Sua` (or `-S --aur <pkg>`) for this package — `paru -Syu` would drag unrelated repo upgrades (22 pending on 2026-12-04) through a live session — and remember there is no cached rollback package: rollback is `snapper -c root undochange` or a rebuild of AUR `c9b8835`.
- **Upstream contribution (pending):** the author is active and fast (issue #5, the named-workspace report, answered with a release in 4h27m), and the reporter already suggested "handle listener errors instead of `.expect()`" — which 0.2.1 did not implement. The cheapest route is one Codeberg issue (a login is required; anonymous issues are impossible) framed around the symptom, linking `https://github.com/ceduardorodrig/hyprland-focused-booster` and PR #4/#5, followed by a Codeberg PR or a `git format-patch` email to `tuomas.rin@protonmail.com`. Codeberg's banner now restricts LLM-generated content, so the text must be human-authored with agent help disclosed, not pasted raw. Do not invest in a GitHub PR: the mirror has issues and PRs disabled.
- **AUR licence mismatch (HB-159):** the PKGBUILD declares `license=('MIT')` while the `hyprland` crate it used to link is GPL-3.0-or-later, so the distributed `0.2.1` binary is GPL-3.0 — and 0.2.1 makes this permanent by depending on an unpublished git rev of `hyprland-rs-next`. The fork dodged the question entirely by dropping the crate (MIT holds for our binary). Worth reporting upstream with the listener fix.
- **Upstream repo & OSS contribution:** Canonical upstream is Codeberg (`https://codeberg.org/tumrin/hyprland-focused-booster`); `github.com/tumrin/hyprland-focused-booster` is a read-only mirror (`hasIssuesEnabled: false`, PRs disabled). Because the owner has no Codeberg account, sharing fixes upstream is done politely via `git format-patch main..HEAD` (excluding the personal README commit) sent to the author's public commit email (`tuomas.rin@protonmail.com`) or by sharing the GitHub branch link.
- **When upstream accepts the fix and releases a new AUR version:**
  1. Update the system package via `cachyos-packageinstaller-git` / `paru -Syu`.
  2. Remove the local override and restart with the official binary:
     ```sh
     rm ~/.config/systemd/user/hyprland-focused-booster.service.d/override.conf
     systemctl --user daemon-reload && systemctl --user restart hyprland-focused-booster.service
     ```
  3. Sync your fork cleanly without opening GitHub in a browser:
     ```sh
     gh repo sync ceduardorodrig/hyprland-focused-booster
     ```
- **Agent Workflow — Keeping Parity with Upstream (even as branches open/close):**
  Even if upstream opens and closes temporary feature branches on Codeberg, parity is maintained against `upstream/main` (which receives all merged work). Remotes as of 2026-12-04: **`upstream` = the Codeberg canonical** (`https://codeberg.org/tumrin/hyprland-focused-booster.git`, fetch and push) and **`github-mirror` = `github.com/tumrin/hyprland-focused-booster`**. The mirror is not a source of truth: on 2026-12-04 it was still at `0.2.0`/`a90d9ba` while Codeberg had released `0.2.1`/`30c7fbd`, so a `git fetch github-mirror` reports "nothing new" and a parity check against it silently certifies an old tree. Future agents asked to sync the fork should run:
  1. Check upstream updates without touching `main` directly:
     ```sh
     cd /mnt/NVME_PCI/homelab/hyprland-focused-booster
     git fetch upstream && git log --oneline main..upstream/main
     ```
  2. **Land the sync through a pull request, never a direct push** — `git push origin main` and any remote-ref deletion are refused by the Stênio gate (`GATE-MERGE`, `GATE-HISTORY`), and `stenio hub merge` only accepts a checked PR:
     ```sh
     git checkout main && git merge --no-ff upstream/main   # resolve Cargo.toml/Cargo.lock by keeping our deps
     git switch -c sync/upstream-<ver> main && git push -u origin sync/upstream-<ver>
     gh api -X POST repos/ceduardorodrig/hyprland-focused-booster/pulls \
        -f head=sync/upstream-<ver> -f base=main -f title="merge: sync upstream <ver>" -f body="…"
     stenio hub join --harness hermes
     stenio hub claim --worker <worker> repo:ceduardorodrig/hyprland-focused-booster
     stenio hub merge --repo ceduardorodrig/hyprland-focused-booster --pr <n> --worker <worker>
     git pull --ff-only && stenio hub release --worker <worker> --fence <fence>
     ```
     Two traps: `gh pr create` fails with a GraphQL permission error while the fork has issues disabled (`has_issues=false`, inherited from the mirror) — enable them with `gh api -X PATCH repos/ceduardorodrig/hyprland-focused-booster -f has_issues=true` and open the PR over REST; and the release binary takes **no CLI flags**, so `--version` starts the daemon and hangs — read the version from `Cargo.toml`, never from the binary.
  3. There is **no separate patch branch any more** — PR #3 squash-merged the IPC/retry/README stack into `main` (`17f73b2`), so the fork patches now live on `main` and the merge in step 2 carries them forward. Re-check them instead of rebasing: drop a patch only when upstream implements it, keep unit tests, non-blocking retries, the `RUST-NO-UNWRAP` fixes and the README notes, then rebuild and restart:
     ```sh
     git checkout main
     rg -n 'expect\(|unwrap\(\)' src/            # must stay empty (RUST-NO-UNWRAP)
     stenio --path /mnt/NVME_PCI/homelab/hyprland-focused-booster
     cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test && cargo build --release
     systemctl --user restart hyprland-focused-booster.service
     ```
  4. Verify live: `stenio --gaming` (must show `hyprland-focused-booster active` and `0 IPC/deserialization errors since activation`) and `journalctl --user -u hyprland-focused-booster.service -n 20`.

---

## Multi-Monitor & Tablet Virtual Display — Punktfunk (2026-11-03)

psicopompo integrates an external Samsung Galaxy Tab S9 FE+ ("Anansi") as an extended secondary display (`PF-1`) via **Punktfunk**:

- **Hardware Specs:** 12.4" TFT/IPS LCD display (2880x1800 native resolution, 90Hz, 16:10 aspect ratio). As an LCD, it carries zero risk of OLED burn-in during static extended desktop usage.
- **Mathematical Scale Alignment (Scale 1.8):**
  - $2880 \div 1.8 = 1600$ logical width.
  - $1800 \div 1.8 = 1000$ logical height.
  - Generates integer logical pixel dimensions matching the 1080p height of the primary monitor (`HDMI-A-4`) without subpixel rounding artifacts or fractional scaling warnings.
- **Automated Scale Enforcement:** Punktfunk internally defaults headless displays to `scale = 1`. Hyprland overrides this automatically via [`~/.config/hypr/config/monitors.lua`](file:///home/edu/.config/hypr/config/monitors.lua) using an event hook on `monitor.added` and staggered timers (`hl.timer(enforce_tablet_scale, { timeout = 500, type = "oneshot" })`).
- **Dedicated Dynamic Workspaces:** Workspaces `4`, `5` and `6` are bound to `MONITOR2` (`PF-1` / `PF-*`) in [`~/.config/hypr/config/workspaces.lua`](file:///home/edu/.config/hypr/config/workspaces.lua) via `sync_secondary_workspaces()`. They set `persistent = connected` dynamically: while the tablet is connected they remain open on `PF-*`; when disconnected (`monitor.removed`), persistence is disabled, any windows on `4, 5, 6` are moved silently to workspace `1`, and `hl.exec_scheduled_prop_refresh_immediately()` destroys workspaces `4, 5, 6` immediately.
- **Navigation Shortcuts:** `Super + 2` focuses monitor `PF-1`; `Super + Shift + 2` moves active window to tablet workspace.

---

## Native Parallel Session Persistence & Restoration (2026-11-03)

Wayland compositors lack the legacy X11 Session Management Protocol (XSMP). To enable seamless, instant restoration of open applications across reboots without blocking the compositor:

### 1. Architectural Design & Rejection of `hyprresume`
- **Why `hyprresume` was discarded:** Upstream `hyprresume` relies on a sequential 15-second timeout loop per window waiting on `socket2.sock` events, does not support Hyprland's native `scrolling` layout, and traps restored windows inside Hyprland's hidden scratchpad overlay (`special:special`), making applications like Kitty appear invisible.
- **Native Implementation (superseded 2026-11-09):** the original pair (a 2-minute polling script + `hyprland.shutdown` hook) was **retired** because it could snapshot a degraded moment and the shutdown hook never fires on a crash. It was replaced by the event-sourced daemon **`hypr-session-track`** (Rust, MNEMOCINE-OPS `provisioning/hypr-session-track`), which keeps `saved-session.json` current from the Hyprland event socket and still uses Hyprland's native `[workspace <id> silent] <cmd>` execution for restore. Verified live 2026-12-04: `hl-hypr-session-track.service` is **active**; the old `~/.local/bin/hypr-session-save` and its timer are **gone** (retired copies under `~/.local/state/hypr-session-save-retired-20261109/`).

### 2. Components
- **Session Tracker (`/usr/local/bin/hypr-session-track`, since 2026-11-09):**
  - Subscribes to the Hyprland event socket and rebuilds the snapshot on `openwindow` / `closewindow` / `movewindow` / workspace events, so the file is always current (no polling window).
  - Filters out system UI, overlay daemons, portals, and Noctalia (`extra_ignore_classes` in `~/.config/hypr-session-track/config.conf`).
  - **Scratchpad Normalization:** windows parked in `special:special` are written back to a visible workspace (`special_workspace_target = 1`).
  - Maps classes to executables via `[class_commands]` (`com.stremio.Stremio = stremio`, …) and writes `~/.config/hypr/saved-session.json`; `boot_settle_secs = 30` suppresses writes while the session is still settling.
- **Systemd User Unit (`~/.config/systemd/user/hl-hypr-session-track.service`):**
  - `Type=simple`, `PartOf=graphical-session.target`, `ExecStart=/usr/local/bin/hypr-session-track`, `Restart=on-failure` with `RestartSec=2`.
  - There is **no timer** any more: the old `hypr-session-save.timer` (`OnCalendar=*:0/2`) was retired on 2026-11-09.
- **Boot Loader (`~/.config/hypr/config/autostart.lua`):**
  - Reads `~/.config/hypr/saved-session.json` on Hyprland startup, clamping workspaces `4, 5, 6` to `1` if the secondary monitor (`PF-*`) is not connected at boot:
    ```lua
    local has_secondary = is_secondary_connected()
    for ws, cmd in content:gmatch('"workspace":%s*"([^"]+)",%s*"cmd":%s*"([^"]+)"') do
        local target_ws = (not has_secondary and (ws == "4" or ws == "5" or ws == "6")) and "1" or ws
        hl.exec_cmd(string.format("[workspace %s silent] %s", target_ws, cmd))
    end
    ```
  - Dispatches all application processes simultaneously in parallel (< 0.1s total launch overhead).

---

## Noctalia Theming & Wallpaper Screen-Flicker Elimination (2026-11-03)

### The Defect (Screen Blink on Wallpaper Rotation)
When changing wallpapers via Noctalia, Noctalia extracts Material You 3 colors and executes templates. The default template catalog included `"hyprland"`, which ran `/usr/share/noctalia/assets/templates/hyprland/apply.sh` to physically rewrite `~/.config/hypr/noctalia.lua` on disk. 
Because Hyprland uses inotify file-watching on `~/.config/hypr/`, any disk write triggers a full compositor reload. On NVIDIA drivers under Wayland, a compositor reload forces a pipeline modeset and shader reload, resulting in an irritating black flash across all screens and triggering XIO fatal errors in Xwayland clients (e.g. Steam).

### Canonical Remediation
1. **Template Decoupling:** Removed `"hyprland"` from Noctalia's runtime template emission (`theme.templates.builtin_ids` in `~/.local/state/noctalia/settings.toml` and `~/.config/noctalia/export/merged-config.toml`):
   ```bash
   noctalia msg config-set theme.templates.builtin_ids '["alacritty", "btop", "gtk3", "gtk4", "kcolorscheme", "kitty", "qt"]'
   ```
2. **Dynamic Theming Preserved:** All user applications (GTK3/4, Qt5/6, Kitty, Alacritty, Btop) and the entire Noctalia shell (bar, launcher, dock, clock) continue to adapt their color palettes dynamically to wallpaper changes.
3. **Autonomous Hyprland Borders:** Window border colors are statically defined in [`~/.config/hypr/config/decorations.lua`](file:///home/edu/.config/hypr/config/decorations.lua#L11-L15), completely insulating Hyprland from disk write reloads during wallpaper transitions.
4. **Recurrence & Ephemeral Workspace 8 Carry-Over (2026-11-14):** `"hyprland"` reappeared in runtime `~/.local/state/noctalia/settings.toml` (`theme.templates.builtin_ids`) and `state.toml` (`applied_builtin_ids`) even though `~/.config/noctalia/config.toml` and `export/merged-config.toml` excluded it. Every 300s wallpaper rotation rewrote `~/.config/hypr/noctalia.lua`, triggering `config.reloaded`, NVIDIA modeset stalls, and Punktfunk direct-capture loss (`compositor failed the capture frame (reason 1)`), causing `punktfunk-host` to rebuild `PF-*` heads and carry ephemeral workspace `8` across heads (`carried the streamed workspace onto the replacement head workspace=8`). Removing `"hyprland"` again via `noctalia msg config-set theme.templates.builtin_ids ...` deleted `noctalia.lua` and stopped the reload loop (verified across all 4 Noctalia config/state files).

---

## Scratchpad Focus-Stealing Prevention & Steam CEF Fix (2026-11-03)

### 1. Scratchpad Protection Against Notification Activation, Scroll-Wheel Ejection & Dock Double-Click
- **Wayland Activation Suppression (`xdg-activation-v1`):** Added `activate activatefocus` to the global `suppress-maximize-events` rule in [`~/.config/hypr/config/windowrules.lua`](file:///home/edu/.config/hypr/config/windowrules.lua#L188-L192):
  ```lua
  hl.window_rule({
      name  = "suppress-maximize-events",
      match = { class = ".*" },
      suppress_event = "maximize activate activatefocus",
  })
  ```
- **Antigravity CLI Notification Suppression:** Disabled `"notifications": false` in [`~/.gemini/antigravity-cli/settings.json`](file:///home/edu/.gemini/antigravity-cli/settings.json) so `agy` does not emit desktop notifications or terminal bells on every turn, preventing notification clicks (`hl.dsp.focus({ window = "address:..." })`) from pulling the `special:special` overlay onto the screen.
- **Scroll-Wheel Move Guard (`moveWinIfNotSpecial`):** In [`~/.config/hypr/config/binds.lua`](file:///home/edu/.config/hypr/config/binds.lua#L63-L82), `Super + Shift + mouse_up/down` (`window.move({ monitor = "-1/+1" })`) and `Super + Control + Shift + mouse_up/down` (`window.move({ workspace = "m-1/m+1" })`) are wrapped with `moveWinIfNotSpecial`. Touching the scroll wheel while holding `Super + Shift` inside `special:special` is ignored, preventing accidental ejection onto the normal workspace.
- **Noctalia Dock Double-Click Note:** Clicking a pinned app icon (e.g. `kitty`) twice within 8 seconds in the Noctalia Dock triggers Noctalia's built-in "bring window to current monitor" action (`hl.dsp.window.move({ monitor = "...", window = "address:...", follow = false })`), which moves the first matching instance out of `special:special` into the active workspace.
- **Manual Toggle Preserved:** `Super + Shift + S` (`toggleScratchpad` in [`~/.config/hypr/config/binds.lua`](file:///home/edu/.config/hypr/config/binds.lua#L207-L217)) remains the intentional manual toggle between the scratchpad and the active workspace (`+0`).

### 2. Steam CEF XWayland Corruption Fix (`-cef-disable-gpu`)
- **The Defect:** Steam's embedded Chromium UI (`steamwebhelper`) clashes with NVIDIA proprietary drivers under XWayland, producing horizontal sliced buffer artifacts across the client window.
- **Canonical Fix:** Added `-cef-disable-gpu` to `Exec=/usr/bin/steam -cef-disable-gpu -pipewire %U` in [`~/.local/share/applications/steam.desktop`](file:///home/edu/.local/share/applications/steam.desktop). This isolates software rendering strictly to the `steamwebhelper` web UI while leaving game processes (Proton/Vulkan/DXVK) on 100% hardware acceleration on the RTX 5050.

### 3. Hyprland Lua API Invariants & Dynamic Punktfunk Workspaces (Anti-Regression)
- **`hl.bind` Signature:** Always takes **2 or 3 arguments**: `hl.bind(key_combo_string, action_fn, [options_table])`, e.g., `hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd(...), { locked = true, repeating = true })`. Passing an empty modifier string as a first argument (`hl.bind("", "XF86...", ...)`) is invalid in Hyprland's Lua API, triggers the red config error bar, and breaks media/volume keys.
- **Dynamic Secondary Monitor Workspaces (`sync_secondary_workspaces` in [`workspaces.lua`](file:///home/edu/.config/hypr/config/workspaces.lua#L15-L71)):** Workspaces `1, 2, 3` are permanently pinned (`persistent = true`) on `MONITOR1` (`HDMI-A-4`). Workspaces `4, 5, 6` (`MONITOR2` / `PF-*` via Punktfunk) set `persistent = connected` dynamically on `config.reloaded`, `monitor.added`, and `monitor.removed`. When the tablet disconnects (`connected == false`), `sync_secondary_workspaces()` disables persistence on `4, 5, 6`, moves any open windows from `4, 5, 6` silently to workspace `1` (`hl.dsp.window.move({ workspace = "1", window = w, follow = false })`), and calls `hl.exec_scheduled_prop_refresh_immediately()` so workspaces `4, 5, 6` are immediately destroyed instead of lingering on `HDMI-A-4`.
- **Enforced by Hook:** `scripts/agent-hooks/rust-tools-guard.sh` (`config-clobber-guard`) blocks full-file overwrites of `~/.config/hypr/config/*.lua`, and `scripts/agent-hooks/hypr-config-verify.sh` verifies `luac -p` + `hyprctl configerrors` before an agent can finish a turn.

---

## NVIDIA Display & Gaming Invariants

1. **Kernel Parameters:** `nvidia-drm.modeset=1`, `nvidia.NVreg_EnableResizableBar=1` (ReBAR enabled), `resume_offset` for zstd hibernation.
2. **Smooth Motion & Direct Scanout Wrapper:** When utilizing `NVPRESENT_ENABLE_SMOOTH_MOTION=1`, direct scanout must be bypassed during execution to prevent 30 FPS half-rate locking. This is handled transparently by the native Rust wrapper **`with-smooth-motion %command%`**.
3. **ZRAM High-Performance Swap:** 46.9 GB compressed ZRAM (`/dev/zram0`) configured with priority 100 and zstd compression, eliminating disk swap wear.

## Diagnostics

```bash
# Verify active monitors and refresh rates
hyprctl monitors

# Inspect workspace rules
hyprctl workspacerules

# Check active VRAM allocations across cgroups
for d in /sys/fs/cgroup/user.slice/user-1000.slice/user@1000.service/app.slice/app-*/; do
  echo "$(basename $d) | dmem.low: $(cat $d/dmem.low 2>/dev/null | grep -oP 'vidmem \K.*')"
done
```
