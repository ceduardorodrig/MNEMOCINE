---
tags: [mnemocine, homelab, docs, referencia]
---

# Umbriel Guide (`psicopompo`)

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
| `Super + E` | `spawn nautilus` | Open file manager |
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

## Sources

- `https://docs.noctalia.dev/umbriel/keybinds/`
- `https://docs.noctalia.dev/umbriel/actions/`
- `https://docs.noctalia.dev/umbriel/input/`
- `https://docs.noctalia.dev/umbriel/pointer-and-focus/`
- `~/.config/umbriel/config.toml`
