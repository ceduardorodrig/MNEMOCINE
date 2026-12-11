---
tags: [homelab, network, storage]
---

# Remote Server Access via File Managers (SFTP)

Canonical and unified methodology for accessing remote filesystems on homelab servers (`kuaray`, `kavure`) from **Psicopompo**, simultaneously compatible with both **Dolphin** (KDE Plasma) and **Nautilus** (GNOME).

## Architectural Principles

1. **Native SFTP Protocol Standard:** Do not use manually mounted `sshfs` or proprietary protocol abstractions (`remote:/`). The `sftp://` scheme is native, asynchronous, supports automatic reconnection, and respects connection directives in `~/.ssh/config`.
2. **Transparent Public-Key Authentication:**
   - `~/.ssh/config` defines explicit aliases `Host kuaray` and `Host kavure` backed by an Ed25519 identity key (`~/.ssh/id_ed25519`).
   - The user `ssh-agent` transparently negotiates sessions without manual passphrase entry.
3. **Multi-Desktop Compatibility Standard:**
   - **Nautilus (GIO/GVFS):** Parses bookmarks from `~/.config/gtk-3.0/bookmarks` and mounts endpoints at `/run/user/1000/gvfs/sftp:host={host}` via `gio mount sftp://{host}/`.
   - **Dolphin (KIO):** Parses bookmark definitions from `~/.local/share/user-places.xbel` using the XML structure `<bookmark href="sftp://{host}/">`.

## File Manager Configuration

### 1. Nautilus (`~/.config/gtk-3.0/bookmarks`)

```text
sftp://kuaray/ Kuaray (Root)
sftp://kavure/ Kavure (Root)
```

Manual on-demand mounting via CLI (for scripting or automated workflows):
```bash
gio mount sftp://kuaray/
gio mount sftp://kavure/
```

### 2. Dolphin (`~/.local/share/user-places.xbel`)

Entries are registered using the canonical `sftp://` scheme:
```xml
<bookmark href="sftp://kuaray/">
  <title>Kuaray (Root)</title>
  <info>
    <metadata owner="http://freedesktop.org">
      <bookmark:icon name="folder-remote"/>
    </metadata>
  </info>
</bookmark>
<bookmark href="sftp://kavure/">
  <title>Kavure (Root)</title>
  <info>
    <metadata owner="http://freedesktop.org">
      <bookmark:icon name="folder-remote"/>
    </metadata>
  </info>
</bookmark>
```

## Maintenance & Sanitization Performed (2026-10-04)

- Deprecated and removed legacy `remote:/kuaray-root` entries from Dolphin.
- Purged stale `fuse.sshfs` mount bookmarks referencing `/home/edu/kuaray` from `user-places.xbel`.
- Enrolled canonical `sftp://kuaray/` and `sftp://kavure/` bookmarks across all desktop managers.

## Automated Session Login Mounting & Recovery (2026-10-06)

To guarantee that remote shares appear automatically as mounted **Network Drives** inside Nautilus and Dolphin immediately upon graphical login:

1. **Mount Automation Script:** `~/.local/bin/homelab-sftp-mount.sh`
   - Checks whether the target endpoint is already mounted (`gio mount -l`).
   - If missing, mounts via `gio mount sftp://{host}/` with a 5-second defensive timeout in case the host is currently powered down.
2. **User Systemd Service:** `~/.config/systemd/user/hl-sftp-mount.service` (`Type=oneshot`, `RemainAfterExit=no` since 2026-12-06 so each run ends `inactive (dead)`).
3. **Periodic Health Check Timer:** `~/.config/systemd/user/hl-sftp-mount.timer`
   - `OnStartupSec=30s` plus `OnUnitActiveSec=5m`, i.e. 30 seconds after the timer starts and every 5 minutes after each service activation.
   - Ensures that if an offline server (such as `kuaray`) boots after Psicopompo has already initialized, it is discovered and mounted automatically the moment it becomes reachable.

> **06/12/2026 — the timer never fired, and now does.** `hl-sftp-mount.service` carried `RemainAfterExit=yes`, so it stayed `active (exited)` forever; `OnUnitActiveSec=5m` counts from the activation of a unit that never deactivates, and `systemctl --user list-timers` showed `Trigger: n/a` with the last run on 2026-12-03 20:44 — the "recover every 5 min" never happened. Fix: `RemainAfterExit=no` (one token; `Type=oneshot` then ends `inactive (dead)` after each run, giving the timer its reference point). The script is idempotent — `gio mount -l` short-circuits an existing mount — so a 5-minute cadence costs one `gio` call and never remounts over a live share. Verified live: `daemon-reload`, service stopped, timer restarted → real run at 14:51:27 (`Result=success`, `ExecMainStatus=0`), next trigger 14:56:27, second run at 14:56:29, third at 15:01:30 (5-minute cadence holding), service `inactive (dead)` between runs. Backup `hl-sftp-mount.service.bak-20261206` (and `.timer.bak-20261206`, untouched); rollback: restore the service file, `systemctl --user daemon-reload && systemctl --user restart hl-sftp-mount.timer`.
