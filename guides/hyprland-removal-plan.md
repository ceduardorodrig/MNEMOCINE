---
tags: [homelab, psicopompo, umbriel, hyprland]
---

# Removing Hyprland from psicopompo (executed 2026-12-31)

Status 2026-12-31: **executed** (steps 0-7 except the reboot). The 18 packages are gone, `umbriel-session-track` and `umbriel-vram-booster` are active, the fork is archived on GitHub. Owner decisions: archive the fork, `Super+F10/F11` need nothing, `hyprpicker` goes. **Pitfall:** the removal renamed `/var/lib/noctalia-greeter/greeter.toml` (login screen) to `.pacsave`; it was copied back with `sudo cp -p` and parses. Check `rg pacsave /var/log/pacman.log` after any removal. `sd` needs `-A` to match across lines (step 6). Reboot verified 2026-12-31 19:13: Umbriel up, session restore spawned Nuvio, Zen and Steam, both session-track and vram-booster units active, both portals active, no failed units, no `hypr`/`uwsm` package. VRAM boost under a game verified the same evening: the Steam scope of `longshot-game` had `dmem.low` 7692248678 of 8546942976 (90%) with 5985885600 B in use. Not tested: a screen-share stream.

## Why

The owner works in Umbriel with the Noctalia shell and will not use Hyprland again. Removing it includes the local fork `hyprland-focused-booster`: VRAM boost for the focused window is done under Umbriel by `umbriel-vram-booster` (active, verified 2026-12-31).

**Done means:** after a reboot, Umbriel starts, `umbriel-session-track` and `umbriel-vram-booster` are active, saved apps come back, and no Hyprland package or unit is left.

**Out of scope:** Plasma (stays as fallback session), the Stenio engine code (row `GB-854`), deleting anything on GitHub.

## Must stay

| Item | Why |
|---|---|
| `/usr/local/bin/session-track`, its repository, `umbriel-session-track.service`, `umbriel-session-restore.service` | Saves and restores Umbriel sessions despite the repository name `hypr-session-track` |
| `~/.config/hypr-session-track/config.conf` | Read by session-track under Umbriel; it is not Hyprland configuration |
| `dmemcg-booster` and its units | Required by `umbriel-vram-booster` |
| `slurp`, `grim`, `brightnessctl`, `qview` | `pacman -Rs` would sweep them; `slurp` is an optional dependency of the Umbriel portal |
| `~/.config/umbriel`, `~/.config/noctalia`, `~/.config/environment.d`, McMojave cursor theme | In use by Umbriel |

## Steps (fish, in order, stop at the first failure)

### 0. Way back

```fish
sudo snapper -c root create -d "before hyprland removal"
sudo snapper -c home create -d "before hyprland removal"
sudo snapper -c nvme create -d "before hyprland removal"
ouch compress ~/.config/hypr ~/.config/uwsm ~/.config/xdg-desktop-portal ~/.config/systemd/user /mnt/BACKUP/hyprland-config-20261231.tar.zst
pacman -Qqe > /mnt/BACKUP/pkglist-explicit-before-hyprland-removal.txt
```

`ouch list /mnt/BACKUP/hyprland-config-20261231.tar.zst` must list entries under `hypr`, `uwsm`, `xdg-desktop-portal` and `user`; otherwise stop. Run every step from the Umbriel session.

### 1. Protect what stays

```fish
sudo pacman -D --asexplicit slurp grim brightnessctl qview
```

### 2. Disable the units (before their packages go)

```fish
sudo systemctl --global disable hyprland-focused-booster.service
systemctl --user disable --now hl-hypr-session-track.service
systemctl --user disable xsettingsd.service
```

`hl-hypr-session-track` is the Hyprland-only unit, not `umbriel-session-track`. `xsettingsd` must be disabled before its user unit file goes: the package ships a unit without the Hyprland condition, which the dangling link would start.

### 3. Remove the packages

First print the list, and compare it with the one below:

```fish
pacman -Rs --print --print-format '%n' cachyos-hypr-noctalia hyprland hyprland-focused-booster hyprpolkitagent xdg-desktop-portal-hyprland uwsm
```

Then remove:

```fish
sudo pacman -Rs cachyos-hypr-noctalia hyprland hyprland-focused-booster hyprpolkitagent xdg-desktop-portal-hyprland uwsm
```

Expected list, simulated 2026-12-31: the six above plus `hyprland-qt-support hyprland-guiutils hyprtoolkit hyprgraphics hyprcursor hyprlang hyprwire hyprutils aquamarine hyprpicker muparser cachyos-alacritty-config` (18 packages; the four protected ones do not appear). `cachyos-alacritty-config` is swept because only the Hyprland meta-package required it; `hyprland-qt-support` is not in the pacman cache. **Any other package in the prompt means: answer no and stop.**

### 4. Remove user leftovers (moved to the trash, not deleted)

```fish
gio trash ~/.config/systemd/user/hyprland-focused-booster.service.d
gio trash ~/.config/systemd/user/hl-hypr-session-track.service ~/.config/systemd/user/hl-hypr-session-track.service.d
gio trash ~/.config/systemd/user/graphical-session.target.wants/hypr-session-save.service
gio trash ~/.config/systemd/user/xsettingsd.service
gio trash ~/.local/bin/hypr-session-save.bak-20261108
gio trash ~/.config/hypr ~/.config/uwsm
gio trash ~/.cache/hyprland ~/.cache/hyprland-schema ~/.local/share/hyprland
sudo rm /usr/local/bin/hypr-session-track
gio trash ~/.config/xdg-desktop-portal/portals.conf
systemctl --user daemon-reload
```

`/usr/local/bin/hypr-session-track` is a symlink to `session-track`; only the link goes. `portals.conf` goes whole: Umbriel reads `umbriel-portals.conf` (screen sharing through `xdg-desktop-portal-umbriel`), and a user `default=` line would override the portals of the Plasma fallback. `hypr-session-save.service` is a dangling link with no unit file.

### 5. The fork

The checkout is clean and equal to `origin/main` (checked 2026-12-31), so the local copy goes to the trash:

```fish
gio trash /mnt/NVME_PCI/homelab/hyprland-focused-booster
```

Only if the owner chooses it (open decision 1), the GitHub fork is archived, which is reversible: `gh repo archive ceduardorodrig/hyprland-focused-booster`.

### 6. Backup configuration

In `/etc/config-backup.conf`: drop the `~/.config/hypr` and `~/.config/uwsm` entries and the two `hyprland-focused-booster` excludes; add `~/.config/umbriel` and `~/.config/hypr-session-track` (they are not in `SRC_DIRS`). Edit with `sudoedit /etc/config-backup.conf` (surgical: those lines only). Dropped sources stay in the mirror, because `rsync --delete` only acts inside transferred directories, so then:

```fish
gio trash /mnt/BACKUP/configs-homelab/psicopompo/hypr /mnt/BACKUP/configs-homelab/psicopompo/uwsm
```

### 7. Verify, then reboot

```fish
pacman -Qq | rg -i 'hypr|uwsm'
systemctl --user is-active umbriel-session-track.service umbriel-vram-booster.service
systemctl --user --failed
```

The first command must print nothing; the second `active` twice. The owner then reboots and checks that Umbriel starts, the open apps come back (this also closes `HB-174`), screen sharing works and the focused game gets the VRAM boost.

## Rollback

| Failure | Way back |
|---|---|
| Umbriel does not start | Pick Plasma in the greeter, or a TTY, and reinstall with `sudo pacman -S <name>`. Last resort: boot the root snapshot of step 0 from the Limine menu and run `limine-snapper-restore` |
| A removed config is needed | `gio trash --list`, then `gio trash --restore 'trash:///<name>'`; or `ouch decompress /mnt/BACKUP/hyprland-config-20261231.tar.zst -d /mnt/NVME_PCI/agent-scratch/hypr-restore` and copy the file back. Never roll back the whole of home |
| The fork is needed | `gh repo unarchive`, clone again |

`hyprland-focused-booster` itself was not found in the pacman cache: it would be rebuilt from the AUR or the fork. A snapper restore was not rehearsed.

## Documents to update after execution

`servers/psicopompo.md`, `servers/psicopompo-gaming.md`, `guides/hyprland-noctalia-guide.md` (mark retired), `guides/umbriel-guide.md`, `guides/yazi-guide.md`, `services/punktfunk.md` (virtual display logic lived in the Hyprland Lua), `services/autopilot.md`, `backups/config-backup.md`, `README.md`. Backlog rows HB-152 and HB-159 are reassessed. `stenio --gaming` will report the old booster as inactive until `GB-854` is built.

## Open decisions for the owner

1. Archive the GitHub fork (recommended) or leave it as it is.
2. Two binds exist only in Hyprland, `Super+F10/F11` (`dlss5` controls): port them to Umbriel or drop them.
3. `hyprpicker` (colour picker) goes. Keep it?

Punktfunk does not block this: it has a native Umbriel display backend (not tested with a stream), and the per-device rules in the Hyprland Lua already do not apply under Umbriel.
