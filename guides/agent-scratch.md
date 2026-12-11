---
tags: [homelab, tutorial, agents, automation, btrfs, storage, psicopompo]
---

# Agent scratch space — psicopompo

AI agents used to leave temporary clones, build output and dumps all over the disk. Since **2026-12-11** they have one place, and it cleans itself.

| What | Where |
|---|---|
| Temporaries | `/mnt/NVME_PCI/agent-scratch/<task>/` (own btrfs subvolume, so disk snapshots skip it) |
| Rescued work | `/mnt/BACKUP/agent-scratch-rescue/<date>/<name>/` (owner only) |
| Deletion log | `/mnt/BACKUP/agent-scratch-rescue/deletions.log` and `journalctl -u hl-agent-scratch` |
| Janitor | `/usr/local/bin/hl-agent-scratch`, daily at 08:30 (`hl-agent-scratch.timer`, persistent) |
| Source | `mnemocine-ops` repository, `provisioning/scripts/hl-agent-scratch` and `provisioning/systemd/` |

Harness-managed session scratchpads and `stenio run` task directories stay where their tools put them.

## What gets deleted

Only direct children of the scratch directory, and only when all of these hold:

- nothing inside was modified in the last 7 days;
- no process has a file open or its working directory inside;
- there is no mount point, other filesystem or subvolume inside (symlinks are removed, never followed);
- every git repository inside was saved and the copy verified.

Anything doubtful is kept and reported. A failed rescue makes the service fail, which sends the usual failure notification.

`README.md` at the top of the scratch directory is never deleted.

> Moving old files into the scratch directory keeps their old timestamps, so they can expire on the next run.

## What is rescued

Per repository: commits that are on no network remote, including every stash (`commits.bundle`), uncommitted changes (`worktree.patch`, `staged.patch`), untracked files (`untracked.tar`) and `info.txt` with the origin path and remotes. **Ignored files and files outside a git repository are not saved.** The rescue directory is not expired automatically.

## Restore

In a clone of the same project:

```bash
D=/mnt/BACKUP/agent-scratch-rescue/<date>/<name>/repo-1
git bundle verify $D/commits.bundle
git fetch $D/commits.bundle '+refs/*:refs/restored/*'
git switch --detach refs/restored/rescue/HEAD
git apply $D/worktree.patch
tar -xf $D/untracked.tar
```

Stashes appear as `refs/restored/rescue/stash-N` (apply with `git stash apply <ref>`). `worktree.patch` already contains the staged changes.

## Operate

```bash
hl-agent-scratch                      # report only, changes nothing
sudo systemctl start hl-agent-scratch # run now (deletes what is expired)
systemctl list-timers hl-agent-scratch.timer
```

## Rollback

This stops and removes the janitor. The scratch directory and the rescued work stay.

```bash
sudo systemctl disable --now hl-agent-scratch.timer
sudo rm /etc/systemd/system/hl-agent-scratch.service /etc/systemd/system/hl-agent-scratch.timer /usr/local/bin/hl-agent-scratch
sudo systemctl daemon-reload
```
