---
tags: [homelab, engineering, decision]
date: 2026-12-05
---

# Build acceleration: where the compilation CPU should come from

> Summary: the bottleneck was never a shortage of cores — it was the same ~400 crates compiled once
> per sub-agent. A shared sccache on the workstation removed that duplication for free. Shipping
> compiles to another node is technically possible and, with the hardware in this fleet, a bad trade.

## What was measured (2026-12-04, 21:57 -03)

| Host | CPU | Threads | Free RAM | Load at the time |
|---|---|---|---|---|
| psicopompo | Xeon E-2246G @ 3.60 GHz | 12 | — | 58 (9 concurrent cargo builds) |
| kavure | i3-8100 @ 3.60 GHz | 4 (no HT) | 5.7 GB | 0.66 |
| kuaray | i5-4200U @ 1.60–2.60 GHz | 4 | 3.1 GB | low |
| ybyra | EPYC 7551 slice | 2 (allotted) | 324 MB | low |

Cause of the load, measured with `procs --sortd cpu`: nine distinct `target/` directories
(`gb320/target`, `stenio-gb172/target`, `gb304-wt/target-fix`, …) each compiling the same dependency
graph. The fix is a cache, not more machines: `~/.cargo/config.toml` now sets
`rustc-wrapper = "sccache"`, `jobs = 6`, `target-dir = "/mnt/NVME_PCI/cargo-target"` (shared
host-wide across worktrees, GB-824, added 2026-12-09), `SCCACHE_DIR = /mnt/NVME_PCI/sccache` (30 GB).
Dependency crates live at the same absolute registry path in every checkout, so the next build reads
them instead of rebuilding.

## The options, ranked

1. **Shared local cache (adopted).** Zero moving parts, no network, no privileged daemon. The first
   build populates ~320 crates; every later build in any directory is a lookup.
2. **Shared cache storage across hosts** (sccache remote storage: S3-compatible, Redis or WebDAV).
   Sound in principle, but every lookup ships a compiled artifact over the tailnet; with rlibs in the
   megabytes the transfer can cost more than the compile. Worth it only for a cache that several
   *machines* hit for the same large dependency set — not this fleet.
3. **Distributed compilation (sccache-dist).** Possible for Rust: the official guide only requires the
   same `rustc` version on client and build server, plus `bubblewrap >= 0.3.0` to sandbox the compile.
   Against it here:
   - the build server must run a privileged sandbox daemon **on kavure**, which also hosts the hub,
     the DNS path and the governor — the one host where an extra daemon should be justified twice;
   - `sccache-dist` is not in the packaged `sccache` binary; it must be built with
     `--features dist-server` and kept in step with the client;
   - every `rustup update` re-packages the toolchain for each server;
   - the capacity gained is 4 threads without hyper-threading against 12 — a third of the box, minus
     transfer and scheduling overhead.

   A build farm is the right answer when a **32-core** machine is idle. `ybyra` has the silicon
   (EPYC 7551, 32 cores) but runs as a 2-vCPU slice with 324 MB free, so it is not that machine.

## What to do instead when a wave still feels slow

- Cap the wave by *build* count, not agent count: agents that only read and write files cost nothing.
- Let CI compile the PR; compile locally only the branch that is being changed right now.
- Prefer targeted `cargo test --test <name>` over a full `cargo test` while iterating.

## Revisit if

A node with 16+ idle physical cores and ≥16 GB RAM joins the fleet, or the vault's own build grows to
the point where a single `cargo build` exceeds ~5 minutes even warm. Then sccache-dist with a
dedicated build server — never on the host that runs the hub.
