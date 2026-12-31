---
tags: [mnemocine, homelab, docs, referencia]
pending: [GB-854, HB-174]
---

# Umbriel Guide (`psicopompo`)

> **2026-12-31:** Hyprland and the `hyprland-focused-booster` fork were removed from psicopompo; Umbriel is the desktop (see [hyprland-removal-plan](hyprland-removal-plan.md)). Hyprland details below are history.

> [!summary]
> Parallel **Umbriel** (`1.1.0-2.1`) session installed alongside **Hyprland** and **KDE** on `psicopompo`, sharing the **Noctalia** shell (`5.8.0`) and selectable from `noctalia-greeter`.

Active config lives at `/home/edu/.config/umbriel/config.toml` (hot-reloads on save; validate with `umbriel config validate`) with an isolated portal config at `/home/edu/.config/xdg-desktop-portal/umbriel-portals.conf`.

## Files and Packages

| Item | Path / Package | Role |
|---|---|---|
| Compositor | `umbriel` `1.1.0-2.1` (`cachyos-extra-v3`) | Session `/usr/share/wayland-sessions/umbriel.desktop` |
| Portal | `xdg-desktop-portal-umbriel` `1.1.0-1.1` | Screen share / global shortcuts |
| Main config | `~/.config/umbriel/config.toml` | Outputs, input, layout, and keybinds |
| User portal config | `~/.config/xdg-desktop-portal/umbriel-portals.conf` | Isolates `default=umbriel;gtk` without touching Hyprland |
| Noctalia unit | `~/.config/systemd/user/noctalia.service` | Starts Noctalia via `umbriel-session.target` (`Restart=on-failure`) |
| VRAM booster | `~/.config/systemd/user/umbriel-vram-booster.service.d/override.conf` | `dmem.low` VRAM boost scoped to `UMBRIEL_SOCKET` |
| File manager | `luciole` `1.3.0-1.1` (`cachyos-extra-v3`) | Default `inode/directory` (`dev.noctalia.luciole.desktop`), Noctalia `luciole` template |
| Session tracker | `~/.config/systemd/user/umbriel-session-track.service` | `session-track --compositor umbriel` (`UMBRIEL_SOCKET`, `saved-session.json`) |
| Session restore | `~/.config/systemd/user/umbriel-session-restore.service` | `session-track --compositor umbriel --restore` (`session-restore.toml`, `umbriel msg spawn`) |
| Hyprland tracker guard | `~/.config/systemd/user/hl-hypr-session-track.service.d/override.conf` | Isolates `hl-hypr-session-track.service` to `HYPRLAND_INSTANCE_SIGNATURE` |

## Mouse, Focus, and Cursor

Pointer acceleration disabled (`accel_profile = "flat"`), focus-follows-mouse enabled (`follows_mouse = "sloppy"`), and `McMojave` cursor size `36` configured under `[input.mouse]`, `[input.focus]`, and `[input.cursor]`.

| TOML Section | Setting | Effect |
|---|---|---|
| `[input]` | `tiled_edge_resize = true` | Resize tiled window borders directly with the pointer |
| `[input.mouse]` | `accel_profile = "flat"`, `sensitivity = 0.0` | No pointer acceleration (1:1 libinput) |
| `[input.focus]` | `follows_mouse = "sloppy"` | Focus follows pointer across windows |
| `[input.cursor]` | `theme = "McMojave"`, `size = 36`, `hide_when_typing = true` | Native cursor size in compositor and Xwayland |

## Mouse Bindings

| Binding | Action | Description |
|---|---|---|
| `Super + Left-Drag` | Built-in | Move window (tiled or floating) |
| `Super + Right-Drag` | Built-in | Resize window from nearest edge/corner |
| `Super + Middle-Drag` | `layout-scroll-drag` | Pan the horizontal scrolling strip |
| `Super + Wheel` | `workspace-previous` / `workspace-next` | Switch workspaces (`cooldown_ms = 120`) |
| `Super + Alt + Wheel` | `column-move-left` / `column-move-right` | Move column along the strip |
| `Super + Ctrl + Wheel` | `zoom-in` / `zoom-out` | Animated cursor-following zoom |

## Keyboard Bindings — Noctalia and Session

| Binding | Action | Description |
|---|---|---|
| `Super + Return` | `spawn kitty` | Open terminal |
| `Super + E` | `spawn luciole` | Open file manager |
| `Super + C` / `XF86Calculator` | `spawn gnome-calculator` | Open calculator |
| `Super + G` / `Super + Ctrl + G` | `noctalia msg screenshot-region` / `fullscreen` | Region / fullscreen screenshot |
| `Super + Shift + W` | `noctalia msg panel-toggle wallpaper` | Wallpaper selector |
| `Super + Space` | `noctalia msg panel-toggle launcher` | App launcher |
| `Super + .` | `noctalia msg panel-toggle launcher /emo` | Emoji picker |
| `Super + Tab` | `noctalia msg window-switcher` | Noctalia window switcher |
| `Alt + Tab` | `window-focus-next` | Cycle focus to next window |
| `Super + Z` | `noctalia msg settings-toggle` | Noctalia settings |
| `Super + X` | `noctalia msg panel-toggle control-center` | Control Center |
| `Super + A` | `noctalia msg panel-toggle control-center notifications` | Notifications |
| `Super + V` | `noctalia msg panel-toggle clipboard` | Clipboard history |
| `Super + Shift + L` | `noctalia msg session lock` | Lock screen |
| `Super + /` | `cheatsheet-toggle` | Show/hide built-in keybinds cheatsheet |
| `Super + Alt + C` | `noctalia msg panel-toggle session` | Logout / power menu |
| `Super + Escape` | `session-quit` | Exit Umbriel session immediately |

## Keyboard Bindings — Windows, Columns, Tabs, and Overview

| Binding | Action | Description |
|---|---|---|
| `Super + Q` | `window-close` | Close focused window |
| `Super + Arrows` or `H/J/K/L` | `window-focus-*` | Move focus across windows/columns |
| `Super + Shift + Arrows` | `column-move-left/right`, `window-move-up/down` | Move column or window |
| `Super + O` | `overview-toggle` | Workspace overview (drag windows across workspaces) |
| `Super + Shift + O` | `overview-toggle spread` | Spread Overview (all open windows side by side) |
| `Super + W` | `column-toggle-tabbed` | Toggle column tab group |
| `Super + Alt + L` | `workspace-set-layout toggle ...` | Cycle workspace layout (`scrolling` / `dwindle` / `master` / `stacking`) |
| `Super + Shift + E` | `effect-border-cycle borders` | Cycle border effect (`audio` / `pulse`) |
| `Ctrl + Shift + Escape` | `scratchpad-toggle monitor` | Toggle `btop` monitor scratchpad |
| `Super + Alt + Left/Right` | `column-focus-tab-previous` / `next` | Cycle tabs inside a tabbed column |
| `Super + ,` | `window-consume-left` | Consume left neighbour into current column |
| `Super + Ctrl + ,` / `.` | `window-consume-from-left` / `right` | Pull neighbour window into current column |
| `Super + R` / `Super + Shift + R` | `window-cycle-primary-extent` / `-back` | Cycle column width (`33%`, `50%`, `66%`) |
| `Super + -` / `Super + =` | `window-modify-primary-extent -/+0.02` | Adjust column width |
| `Super + Ctrl + -` / `=` | `window-modify-secondary-extent -/+0.02` | Adjust window height in column |
| `Super + T` or `Super + Alt + Space` | `window-toggle-floating` | Toggle floating / tiled |
| `Super + Shift + T` | `window-focus-switch-floating` | Switch focus between tiled and floating |
| `Super + P` | `window-toggle-pinned` | Pin window across all workspaces |
| `Super + F` | `window-toggle-fullscreen` | Real fullscreen |
| `Super + D` or `Super + Ctrl + F` | `window-toggle-maximize` | Maximize inside layout |
| `Super + Alt + F` | `window-toggle-windowed-fullscreen` | Windowed fullscreen (keeps bar visible) |
| `Super + M` | `window-toggle-maximize-to-edges` | Maximize without borders or gaps |
| `Super + Ctrl + Left/Right` | `workspace-previous` / `workspace-next` | Switch to previous / next workspace |
| `Super + 1..9` or `Super + Ctrl + 1..9` | `workspace-switch --index 1..9` | Switch to workspace 1–9 |
| `Super + Shift + 1..9` or `Super + Ctrl + Shift + 1..9` | `window-move-to-workspace --index 1..9` | Move window to workspace 1–9 |
| `Super + Shift + S` | `window-toggle-scratchpad` | Send window to scratchpad or restore it back |
| `Super + S` or `Super + Ctrl + Space` | `scratchpad-toggle` | Toggle scratchpad |
| `Super + Shift + Space` | `window-restore-from-scratchpad` | Restore window from scratchpad |

## Audio-reactive Border

The focused window's border uses the local preset `audio-theme` (`~/.config/umbriel/effects/border-audio-theme/`), selected by `[effects] border = "audio-theme"` and included from `config.toml`. Its shader (`effect.toml`, `shader.glsl`, 2026-12-30) maps the 64 audio spectrum bands around the frame perimeter, tints them from the theme palette (`umbriel_palette_at`), adds a bass pulse, and enables the border `light` halo (`spread = 72`, `intensity = 2.2`, `threshold = 0.8`). Without a feed it renders the plain border; in silence it stays dim.

Umbriel does not capture audio. The feed comes from Noctalia with `[shell] umbriel_audio_provider_enabled = true` (Settings → Umbriel → Audio → Provide Audio to Umbriel; stored in `~/.local/state/noctalia/settings.toml`, verified 2026-12-30), or from any external `effect-audio` version 2 producer sending 64 bands over `$UMBRIEL_SOCKET` with a 100 ms heartbeat. No visualizer widget is required. A second producer receives `audio producer already connected`, which is the quick check that the feed is alive.

The border effect draws only on the focused, decorated, non-fullscreen, non-urgent window (`border_unfocused = false`, kept intentionally); fullscreen games never show a border effect. `Mod+Shift+E` (`effect-border-cycle borders`) cycles the runtime override between `audio-theme` and `pulse`.

Its colors follow the Noctalia theme, which rotates with the wallpaper, without recompiling the shader (verified 2026-12-30): `[theme] source = "wallpaper"` (`~/.config/noctalia/config.toml:71-74`), the builtin `umbriel` template enabled (`config.toml:77`, `~/.local/state/noctalia/settings.toml:1755`), and Noctalia rewrites `~/.config/umbriel/noctalia.toml` (`accent_primary`, `accent_secondary`, `warning`, `error`) on each wallpaper change; Umbriel reloads it (journal: wallpaper at 19:57:38, `config reloaded (sections: colors, window rules)` at 19:57:41, every 30 min). With `palette = true`, `umbriel_palette` is filled from `config().colors` each pass (Umbriel source `src/scene/effect_registry.cpp:640-651`), so `umbriel_palette_at(t)` tracks the new colors live; the base border (`umbriel_sample`) also follows the theme. The shader uses the four Umbriel color roles, not the full wallpaper palette, and its 2.4× saturation boost keeps low-saturation wallpapers visible but still muted.

## File Manager

`luciole` (`cachyos-extra-v3`) replaces `nautilus` on `Super + E` (`"Mod+E" = { action = "spawn luciole", repeat = false }`), is registered as the `xdg-mime` default for `inode/directory` (`dev.noctalia.luciole.desktop`), and receives Noctalia palette updates via the builtin `luciole` template (`theme.templates.builtin_ids` in `~/.config/noctalia/export/merged-config.toml`).

## Session Save and Restore

Umbriel session state is tracked continuously by `umbriel-session-track.service` (`/usr/local/bin/session-track --compositor umbriel`, `ConditionEnvironment=UMBRIEL_SOCKET`, ordered `After=umbriel-session-restore.service`). At login, `umbriel-session-restore.service` (`Type=oneshot`, `--compositor umbriel --restore`) replays saved windows from `session-restore.toml` with `match.at_startup = true` and `umbriel msg spawn`.

To prevent cross-compositor interference, `hl-hypr-session-track.service` carries a drop-in at `~/.config/systemd/user/hl-hypr-session-track.service.d/override.conf` setting `ConditionEnvironment=HYPRLAND_INSTANCE_SIGNATURE`.

**Known limits (measured 2026-12-29, fix installed 2026-12-30, HB-174).** The old tracker saved apps closing during a reboot as closed: the journal showed `wrote 4 entries`, then `wrote 1 entries`, within 0.6 s, and only that app was restored. The installed tracker holds any shrinking write for 10 s (`shrink_delay_secs`, 0 disables) and drops it if it is stopped first. Remaining limits: an app closed less than 10 s before a reboot comes back; closing every window keeps the previous set; scratchpad windows are never saved (by choice). Not yet confirmed with a real reboot. Recovery: an earlier `saved-session.json` from a btrfs snapshot under `/home/.snapshots/`, restored with `session-track --compositor umbriel --restore --out <copy>` (check with `--dry-run` first).

## Sources

- `https://docs.noctalia.dev/umbriel/keybinds/`
- `https://docs.noctalia.dev/umbriel/actions/`
- `https://docs.noctalia.dev/umbriel/input/`
- `https://docs.noctalia.dev/umbriel/pointer-and-focus/`
- https://docs.noctalia.dev/umbriel/effects/
- https://docs.noctalia.dev/umbriel/ipc/
- https://docs.noctalia.dev/noctalia/v5.8.0/compositor-settings/umbriel/
- https://docs.noctalia.dev/noctalia/v5.8.0/templates/official/umbriel/
- `~/.config/umbriel/config.toml`
- `~/.config/umbriel/effects/border-audio-theme/`
- `~/.local/state/noctalia/settings.toml`
- `~/.config/systemd/user/umbriel-session-track.service`
- `~/.config/systemd/user/umbriel-session-restore.service`
- `~/.config/systemd/user/hl-hypr-session-track.service.d/override.conf`
