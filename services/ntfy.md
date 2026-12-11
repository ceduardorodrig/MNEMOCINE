---
tags: [homelab, service, ntfy, monitoring, ybytu]
pending: [HB-117]
---

# Ntfy

Push notification server. Runs on ybytu (Docker).

**Server:** ybytu

## Deployment

Config-as-code (Docker Compose) on ybytu: `/home/ubuntu/homelab/ntfy/compose.yml`.

```yaml
services:
  ntfy:
    image: binwiederhier/ntfy:latest
    container_name: ntfy
    restart: unless-stopped
    command: ["serve"]
    environment:
      - TZ=America/Sao_Paulo
    volumes:
      - ./data:/etc/ntfy
      - /etc/localtime:/etc/localtime:ro
      - /usr/share/zoneinfo:/usr/share/zoneinfo:ro
    ports: [ "8083:80" ]
    healthcheck: wget -q -O /dev/null http://127.0.0.1:80/v1/health
```

> ⚠️ **No custom `server.yml`** — ntfy operates using **defaults** (without auth/ACL). `./data` is currently empty.

## Access

- URL: `http://ybytu:8083` (MagicDNS) · `http://100.115.253.109:8083` · `http://ybytu.chimaera-heptatonic.ts.net:8083`
- Publish: `curl -d "msg" -H "Title: ..." http://ybytu:8083/<topic>`

### History window (2026-12-04)

`/alerts/json?poll=1&since=` accepts **only** `s`/`m`/`h` — `since=14d` returns HTTP 400
`invalid since parameter` — and even then the answer is capped by `cache-duration`, which is the ntfy
default **12 h** (<https://docs.ntfy.sh/config/#message-cache>). "The last 14 days of a topic" is therefore
structurally impossible without raising that setting on the server: an audit that needs a longer window must
accumulate its own counter (see [`../guides/notification-load-reduction.md`](../guides/notification-load-reduction.md), M4).

## Topics (09/10/2026)

| Topic | Origin | Usage |
|---|---|---|
| **`backup`** | Backup automation scripts (config, configs-git-push, restic, agentic-ai, docs-sync, n8n, monitoring, zomboid, valheim, sumaenima, miracena, rclone, scryfall, arandu) | **OK/FAILED** status reports for all scheduled backups |
| **`alerts`** | **Uptime Kuma** (50 monitors, 3 profiles since 2026-12-04: `ntfy (urgent)` Down 5 / Up 4 for Portal Miracena + Frappe; the default for the 6 host pings, Down 4 / Up 3; `ntfy (silent)` Down 2 / Up 1 for the other 42) **+ `adguard-probe`** (the DNS page) **+ `stenio-drift` / `miracena-health`** **+ `alertmanager-ntfy`** (Prometheus/Alertmanager) **+ `arm-hunt`** **+ `hl-backlog-report`** | Service downtime + homelab alerts + ARM instance acquisition + weekly backlog digest (silent `min`, `low` on drift) |

> **`notification.is_default` must be 0 once every monitor has an explicit binding.** Uptime Kuma applies
> a notification marked `is_default = 1` **in addition to** the monitor's own binding, not instead of it.
> Measured 2026-12-04: all 50 monitors carried exactly one binding (6 + 2 + 42) *and* notification 1
> (`ntfy (alerts)`, priority 3) was still `is_default = 1`, so every "silent" monitor also emitted the
> loud card — Crafty Controller alone produced 11 `Down` at p4 and 11 `Up` at p3 in 11.6 h from the silent
> profile. Setting the column to 0 on all three notifications took effect only after a container
> restart; verify with `select id, name, is_default from notification` and count the bindings
> (`select n.name, count(*) ... group by n.name`) before trusting a split.

| `chimaera-heptatonic` | Changedetection.io | Webpage change notifications |
| **`kururu-heartbeat`** | `kururu-sentinel` on kururu (Android chroot) | Liveness every ~306 s at `min` — **not a notification**: silence is the alarm. Delivery was broken until 2026-12-04 (HB-151); it is deliberately not subscribed on the phone. |
| ~~`uptimekuma`~~ | **Deprecated / unused** — Uptime Kuma publishes directly to **`/alerts`** (Option A, 08/10/2026) | — |

> **Active Mobile Subscriptions:** **`backup`** and **`alerts`** (`/alerts` consolidates uptime monitors and ARM notifications).

## Outage log

**2026-12-04, 12:45 to at least 13:10 BRT — the whole alert path is down.** `ybytu` left the tailnet
(`tailscale status`: `active; relay "sao"; offline, tx 14508 rx 0`; `tailscale ping` no reply; tx grows
while rx stays at zero, so the node transmits and nothing comes back) and took `ntfy` and `uptime-kuma`
with it. From two vantages: `:8083/v1/health` unreachable from psicopompo and from kavure, TCP 22 also
dead, so no SSH path to repair it. The cascade is visible in the bridge's own log on kavure —
`monitoring-alertmanager-ntfy` answers `HTTP 502` for every Alertmanager `POST /hook` (last at
13:07:52, latency 10.0 s), and `kururu-sentinel` on the phone logs `Connect error to
100.115.253.109:8083` instead of `200`. Every alert generated in that window was dropped silently.

This is HB-117's acceptance criterion failing in production, not a new class of fault: *the alarm lives
inside the host it watches*. Two consequences worth stating plainly — a degraded `ybytu` is
indistinguishable from a healthy fleet because the only channel that would say so is the one that
failed, and the `502` is the only witness, so the bridge's log is the sensor of record for this outage
until `ntfy` moves to a host that is not itself a monitored target.

**Root cause, and it was self-inflicted.** The trigger was a Timeshift snapshot started on `kuaray` at
12:34 whose exclude list was only `/home/kuaray/**` and `/root/**`, so the rsync walked
`/srv/backup-configs` — an **NFS mount of psicopompo**. `ybytu` mounts three of those
(`/srv/backup-configs`, `/srv/backup-gitrepos`, `/srv/data/miracena/offbox`); when the fileserver
stopped answering, its NFS clients blocked and the kernel logged
`nfs: server 100.82.51.112 not responding, timed out` together with
`systemd-journald: Under memory pressure, flushing caches`, and the 15-minute load average reached
**11.53**. At that point `tailscaled` lost the direct path (`offline, tx growing, rx 0`) and the node
disappeared from the mesh — 25 minutes, until 16:13:48Z. The bridge shows the boundary exactly: 49
`502` during the window, then 17 `200` after recovery.

The chain is the lesson: **a bulk copy that traverses a network mount stalls the fileserver, and the
casualty can be a third host that only borrows that mount.** The corrected run excludes `/srv/**`,
`/mnt/**`, `/DATA/**`, `/var/lib/docker/**`, `/var/log/journal/**` and both caches, and reads local
paths only. Any whole-disk snapshot on this fleet must exclude every NFS target before it starts.



> **Topic contract & priority rules:** see [`notification-methodology.md`](../guides/notification-methodology.md) (priority = Android channel, anti-flap, who may publish where).

> **Unauthenticated Topics:** Any node on the tailnet can publish/subscribe. ntfy is **private to the tailnet** (published only on the tailnet address `100.115.253.109:8083`, HB-047; verified 2026-11-27 in the mirrored compose `ybytu/homelab/ntfy/compose.yml`). Consider provisioning a `server.yml` with authentication if further isolation is required.

## Integrations

- **ntfy mobile app** — Subscribe to **`backup`** (singular!) and **`alerts`**.
  In app: *Settings → Manage users → Add* → Server URL `http://ybytu.chimaera-heptatonic.ts.net:8083` (or via tailnet IP), then **Subscribe** to each topic.
- Uptime Kuma → ntfy **to `/alerts`** (configured as `ntfy (alerts)`), not `/uptimekuma`.
- **Prometheus/Alertmanager → ntfy via bridge `alertmanager-ntfy`** (09/10/2026):
  Alertmanager **does not support message templating** inside standard `webhook_configs` — pointing it directly to the topic posted **raw JSON payloads** without clean headers, polluting `/alerts`.
  The bridge container (`monitoring-alertmanager-ntfy` on kavure) formats alerts cleanly: title `🚨 Fired` / `✅ Resolved` + summary, priority by severity (`urgent` critical / `low` warning / `min` resolved), click action linking to graphs.
  Details in [`monitoring.md`](monitoring.md). Policy is canonical in [`notification-methodology.md`](../guides/notification-methodology.md).
- Changedetection.io → `ntfy://100.115.253.109:8083/chimaera-heptatonic`

> **Configuration Backup:** ybytu's `config-backup` mirrors `/home/ubuntu/homelab` (which includes `compose.yml`). The empty `./data` directory is **not** mirrored — if a `server.yml` is created, add its directory to `SRC_DIRS`.

## RAM Usage

~15 MB.

---

# Migration runbook — ntfy to kavure behind a Tailscale Service (2026-12-04)

**Status: plan only. Nothing has been moved, stopped or edited on any host.** This is the remaining
half of HB-117 ("move `ntfy` — and preferably `uptime-kuma` — off `ybytu` onto a host that is **not** a
monitoring target"), decided 2026-11-06 and re-confirmed by the three drops of 2026-12-04, each of which
removed ntfy + AdGuard + Kuma at the same instant.

**Verified on:** 2026-12-04, 21:12–21:40 -03, from `psicopompo`, `kavure`, `ybytu`, `kuaray`, `ybyra`
(read-only probes; no container was restarted).

## 1. Current state (measured)

| Item | Value | Evidence |
|---|---|---|
| Host / runtime | `ybytu`, Docker, container `ntfy` | `docker ps` |
| Image | `binwiederhier/ntfy:latest` **2.38.3**; container image id `sha256:874299b2…` = the `v2.38.3` digest pinned in the compose | `docker inspect ntfy`, `docker exec ntfy ntfy --version` |
| Compose | `/home/ubuntu/homelab/ntfy/compose.yml` (image pinned `v2.38.3@sha256:874299b207a9815e7a0cf551b3a094241db7604fa2d274bbd86f569154b6ea51`, `mem_limit: 128m`, `restart: unless-stopped`) | file read |
| Bind | `100.115.253.109:8083->80/tcp` (tailnet address only) | `docker inspect` |
| State | `./data` = **4.0 KiB, empty**; **no `server.yml`**; **no `/var/cache/ntfy`** inside the container → the 12 h message cache is **in memory only** and dies with the process | `ls -la`, `du -sh`, `docker exec ls /var/cache/ntfy` |
| Memory | cgroup `memory.peak` = **72,945,664 B = 69.6 MiB** (the "~15 MB" above is the old estimate; correct it) | `/sys/fs/cgroup/system.slice/docker-<id>.scope/memory.peak` |
| CPU | `usage_usec` 5,420,498,444 over 7 d ≈ **0.9 % of one vCPU** | same cgroup, `cpu.stat` |
| Second ingress | device `tailscale serve`: `https://ybytu…:8443 → http://100.115.253.109:8083` | `tailscale serve status` |
| References | `rg -l '100.115.253.109:8083\|ybytu:8083' /mnt/NVME_PCI/agentic-ai /mnt/NVME_PCI/homelab` = **77 files**; **49 live** after dropping `.bak/.prev`, `agent-runs/` logs and the Syncthing mirror; 20 of the 49 are documentation | command in §5 |
| Target port | kavure `:8084` **free**; `:8083` is Calibre Web (`100.124.146.77:8083`) | `ss -lntp`, `docker ps` |

Migration cost of state: **nothing to copy** — there is no config, no database and no cache file.

## 2. Target design

One address that does not name a host:

- `https://ntfy.chimaera-heptatonic.ts.net` — TLS terminated by `tailscaled`, the TailVIP of `svc:ntfy`.
- `http://ntfy.chimaera-heptatonic.ts.net` — same name on port 80, for clients that cannot do TLS
  (the `kururu-sentinel` binary, cheap embedded posters).
- Backend: kavure, container published on **`127.0.0.1:8084`** only. `tailscale serve` proxies to it.

Moving the service later (kavure dies, host is replaced) = drain + advertise the same `svc:ntfy` on
another tagged host; no consumer is touched again. That is the whole point: today's 77 references exist
because the address is an IP.

Constraints that shaped it, all verified:

- A Service **host must use a tag-based identity** (kavure carries `tag:server`, `tag:monitoring`,
  `tag:edge`, `tag:exit-node`, `tag:subnet-router`) —
  <https://tailscale.com/docs/features/tailscale-services>, "Prerequisites".
- `tailscale serve` proxy targets must be `http://127.0.0.1` — hence the loopback publish, not
  `100.124.146.77:8084` — <https://tailscale.com/docs/reference/tailscale-cli/serve>, "Reverse proxy".
- Linux clients **1.93 or earlier** need `tailscale set --accept-routes` to discover Services
  (<https://tailscale.com/docs/features/tailscale-services>, "Step 4"); the fleet runs **1.104.7** on
  kavure and ybytu (`tailscale version`), the phone must be checked.
- ntfy has **no clustering here**: two hosts advertising one service are two independent servers with
  separate subscribers and caches. Use a dual-advertise only for a sub-minute rollback switch, never as HA.

## 3. The `services` block — which file it actually belongs to

**Correction to the common assumption:** `services` is **not** a tailnet-policy key. The documented
top-level sections are `grants`, `acls`, `ssh`, `autoApprovers`, `nodeAttrs`, `postures`, `tagOwners`,
`groups`, `hosts`, `ipsets`, `tests`, `sshTests`
(<https://tailscale.com/docs/reference/syntax/policy-file>) — a Service is created in the admin console,
and its endpoints are declared in a *host* serve configuration file. Whether the parser rejects an
unknown top-level key is `não verificado` (the policy is GitOps-applied; testing it would mean pushing a
deliberately bad policy). The repo's own draft says the same at
`mnemocine-acl/policy.hujson.proposed:281` ("a Service is defined in the admin console …, not in this
file"). Three different artefacts are involved:

### 3a. Service resource — admin console (one-time, manual)

`console.tailscale.com → Services → Define a Service`: name **`ntfy`**, endpoints **`tcp:443`** and
**`tcp:80`**, tag **`tag:monitoring`**. This creates the MagicDNS name and the TailVIP.

### 3b. Host serve configuration — kavure, `/srv/data/ntfy/serveconfig.json`

This is the file whose top-level key *is* `services`
(<https://tailscale.com/docs/reference/tailscale-services-configuration-file>):

```json
{
  "version": "0.0.1",
  "services": {
    "svc:ntfy": {
      "endpoints": {
        "tcp:443": "http://127.0.0.1:8084",
        "tcp:80":  "http://127.0.0.1:8084"
      }
    }
  }
}
```

Applied with `sudo tailscale serve set-config --service=svc:ntfy /srv/data/ntfy/serveconfig.json`
followed by `sudo tailscale serve advertise svc:ntfy`; or equivalently, in one step each (the CLI
auto-advertises, per the docs):

```sh
sudo tailscale serve --service=svc:ntfy --https=443 http://127.0.0.1:8084
sudo tailscale serve --service=svc:ntfy --http=80  http://127.0.0.1:8084
```

### 3c. Access control — tailnet policy file (HuJSON, GitOps)

Two insertions in `homelab/mnemocine-acl/policy.hujson`. The grant, next to grant (1) (the member
catalogue, current line 66 carries `tcp:8083` for the old address):

```jsonc
// (1d) ntfy is a Tailscale Service: the destination is svc:ntfy, not a host IP.
//      Replaces the tcp:8083 entries in grants (1) and (5) once the old bind is gone.
{
  "src": ["autogroup:member", "tag:server"],
  "dst": ["svc:ntfy"],
  "ip": ["tcp:443", "tcp:80"],
},
```

The auto-approver, inside the existing block at line 360 (today it only has `routes`):

```jsonc
"autoApprovers": {
  "routes": {
    "192.168.3.0/24": ["autogroup:admin", "ceduardorodrig@gmail.com"],
  },
  "services": {
    "svc:ntfy": ["tag:monitoring"],
  },
},
```

`tag:monitoring` is deliberately narrow: only kavure may advertise ntfy unattended, so a compromised
`tag:server` host cannot silently become the alert channel and read the fleet's messages. A rollback
onto ybytu (`tag:server`, not `tag:monitoring`) therefore needs **one manual approval** in the console —
budget 30 s for it in the rollback.

## 4. Compose — kavure, `/srv/data/ntfy/compose.yml`

```yaml
name: ntfy
services:
  ntfy:
    image: binwiederhier/ntfy:v2.38.3@sha256:874299b207a9815e7a0cf551b3a094241db7604fa2d274bbd86f569154b6ea51
    container_name: ntfy
    mem_limit: 128m
    restart: unless-stopped
    command: ["serve"]
    environment:
      - TZ=America/Sao_Paulo
      - NTFY_BASE_URL=https://ntfy.chimaera-heptatonic.ts.net
      - NTFY_BEHIND_PROXY=true
      - NTFY_CACHE_FILE=/var/cache/ntfy/cache.db
      - NTFY_CACHE_DURATION=12h
    volumes:
      - ./data:/etc/ntfy
      - ./cache:/var/cache/ntfy
      - /etc/localtime:/etc/localtime:ro
      - /usr/share/zoneinfo:/usr/share/zoneinfo:ro
    ports:
      - "127.0.0.1:8084:80"
    healthcheck:
      test: ["CMD-SHELL", "wget -q -O /dev/null http://127.0.0.1:80/v1/health"]
      interval: 60s
      timeout: 10s
      retries: 3
      start_period: 30s
```

Notes: `./data` stays empty (no `server.yml`, exactly as today — HB-148 remains open, do not mix it into
this change). `./cache` is **new**: the poller's 12 h window survives a restart instead of dying with
the process; drop those two lines if byte-identical behaviour is wanted. Environment keys are ntfy's
documented `NTFY_*` names (<https://docs.ntfy.sh/config/>).

## 5. Consumers to rewrite — **35 production artefacts + 18 docs**

Measured: 77 raw file matches → 49 live files in vault/repos (20 docs, 14 ops scripts, 3 vault scripts,
1 unit, 2 ACL drafts, 2 Python, 5 Rust, 2 cloud-init) → plus 12 host-only artefacts that the grep cannot
see (Kuma's SQLite rows, Homepage's YAML, the bridge config, the 8443 serve, Stenio's signer file, four
scripts whose source is not in the repo).

| Type | Count | Where |
|---|---|---|
| Shell scripts (systemd `ExecStart`) | **20 unique / 29 host instances** | psicopompo 18, kuaray 4, ybytu 3, ybyra 3, kavure 1 |
| systemd unit with a literal URL | **1 template / 4 hosts** | `notify-backup-failure@.service:16` |
| Uptime Kuma (SQLite, ybytu) | **3 notification profiles + 1 self-monitor** | `notification` ids 1–3, `monitor` id 140 |
| Alertmanager → bridge | **1** | `/srv/data/monitoring/alertmanager-ntfy/config.yml:11` |
| Homepage tile | **1** | `/home/ubuntu/homelab/homepage/config/services.yaml:366` |
| Tailscale device ingress | **1** (+1 consumer) | ybytu serve `:8443`; `/etc/stenio/owner-signers.toml:8` |
| Application defaults | **5 units / 7 files** | Miracena, Hub, cloud-init, kururu-sentinel, Stenio template |
| ACL policy | **1 file, 2 grant entries** | `policy.hujson:66` (member), grant (5) server range |
| Docs | **18 notes + 3 backlog rows** | vault |

Scripts — `/backup` topic (10): `config-backup:38`, `configs-git-push:26`, `rclone-gdrive-backup:17`,
`restic-configs-backup:12`, `restic-configs-check:6`, `agentic-ai-backup:10`, `miracena-backup:9`,
`homelab-docs-sync:38`, `hl-arandu-sync:20`, `sops-store-guard:56`.
`/alerts` topic (10): `hl-hygiene:38`, `hl-container-check:24`, `hl-autopilot:33`,
`hl-backlog-report:25`, `arm-hunt:23`, `arm-hunt-watchdog:14`, `dnat-audit:26`,
`hl-ntfy-metrics.sh:16`, `audit-access-fleet.sh:13`, `adguard-probe.sh:28` (kavure).
**Four of them exist only on hosts, not in MNEMOCINE-OPS**: `dnat-audit`, `sops-store-guard`,
`hl-arandu-sync`, `adguard-probe.sh` — import them into the repo before editing, or the next provision
reintroduces the old URL.

Code defaults: `miracena/ntfy.py:28` (and `tests/w4_pure.py:50`), confirmed live — the production site
config `/home/frappe/frappe-bench/sites/frontend/site_config.json` carries **no** `miracena_ntfy_*` key,
so the compiled default `http://ybytu:8083` is what runs. `sumaenima-hub/app/server/src/payments_api.rs:175`
(+ the `arandu-sync-src` copy), `provisioning/cloud-init/ybytyra.yaml:279` (+ copy),
`kururu-tab3lite-linux/…/kururu-sentinel/src/main.rs:73-74` (compiled into the tablet binary),
`governance/stenio/templates/digest.toml.example:4`.

## 6. Runbook — ordered, with a verification after each step

**Window:** 40–60 min, outside a backup window (05:00–06:30 local is `config-backup`/restic/rclone).
Steps 0–3 add capacity without touching traffic; step 4 is the only long one.

**Step 0 — pre-flight, reversible (10 min).**
On kavure: `ss -lntp | rg ':8084 '` empty, `free -m` available > 1 GB, `docker ps | rg '^ntfy'` empty.
On ybytu: back up the compose (`cp -a compose.yml compose.yml.bak-<date>-loopback`) and add a **second,
additive** port line — `"127.0.0.1:8083:80"` beside the existing tailnet one — then
`docker compose up -d` (recreate, ~5 s; it empties the in-memory message cache, which already dies on
every restart). This is the only host-compose edit in the plan; it exists so
the rollback target is reachable by `serve`, which only proxies to loopback.
*Verify:* `xh get http://127.0.0.1:8083/v1/health` from ybytu → `{"healthy":true}` **and** the old
tailnet URL still answers from psicopompo.

**Step 1 — stand up kavure, no traffic (10 min).**
`install -d -m 755 /srv/data/ntfy/{data,cache}`; write the compose of §4; `docker compose up -d`.
*Verify:* container `healthy`; `xh get http://127.0.0.1:8084/v1/health` → `{"healthy":true}` from kavure;
`docker stats --no-stream ntfy` well under 128 MiB; `du -sh /srv/data/ntfy` still kilobytes.

**Step 2 — publish the Service (10 min + one GitOps PR).**
Define `svc:ntfy` in the console (§3a); merge the policy change (§3c) and confirm the console shows the
new policy version; run the two `tailscale serve --service` commands (§3b).
*Verify:* `tailscale serve get-config --all` lists both endpoints; `tailscale status` shows the service
approved; from psicopompo `xh get https://ntfy.chimaera-heptatonic.ts.net/v1/health` and the `http://`
variant both answer `{"healthy":true}`. A timeout here is the grant; a 403 is the approval.

**Step 3 — prove the address is host-independent before any consumer moves (5 min).**
On kavure `tailscale serve drain svc:ntfy`, wait for the health check to fail, `tailscale serve advertise
svc:ntfy`, health returns. *Verify:* the name resolves to the same TailVIP and answers again.

**Step 4 — rewrite consumers, low risk first (20–30 min).**
4a scripts (20): replace the default with `https://ntfy.chimaera-heptatonic.ts.net`, keep the env
override; `bash -n` each; deploy via the documented sync; nothing to restart (`Type=oneshot` reads at
the next firing). *Verify:* run `hl-container-check` by hand and read the card in `/alerts`.
4b unit (4 hosts): edit `ExecStart` in `notify-backup-failure@.service`, `daemon-reload`, fire
`systemctl start notify-backup-failure@runbook-test.service`; *verify* one card arrives, then
`systemctl reset-failed`.
4c Kuma (3 rows + monitor 140): set `ntfyserverurl` to the service URL, restart the container (the
`is_default`/profile split is read at start), *verify* with the notification test button and by reading
`select id,name,config from notification`.
4d bridge (1): `baseurl:` → service URL, `docker compose up -d alertmanager-ntfy`, *verify* with
`amtool alert add` and a `200` in the bridge log.
4e Homepage (1): `href:` → service URL; *verify* the tile opens.
4f Stenio (1): `owner-signers.toml:8` → service URL (or move the `:8443` serve to kavure); *verify* one
owner alert.
4g code (5 units): commit, rebuild, redeploy. Miracena needs no rebuild if `miracena_ntfy_url` is set in
`site_config.json` first; `kururu-sentinel` needs a new binary flashed to the tablet.
4h docs (18): update in the same commit as the code.

**Step 5 — retire the old instance (2 min).**
`docker stop ntfy` on ybytu (keep the container and the compose; do not remove).
*Verify:* service health 200; one posted message lands; Kuma's own page green.

**Step 6 — acceptance with ybytu unreachable (5 min).**
On ybytu `sudo tailscale down` (host powered, off the tailnet; `tailscale up` restores it). From
psicopompo: `printf '%s' "runbook acceptance $(date -Is)" | xh post https://ntfy.chimaera-heptatonic.ts.net/alerts 'Title: ntfy migration acceptance' 'Priority: high'`.
*Verify:* HTTP 200 with a message id **and** the owner confirms the card on the phone within 30 s, while
ybytu is unreachable. Then `sudo tailscale up` on ybytu.

**Step 7 — decommission (after 7 clean days).**
Remove the ybytu `:8443` serve and the old compose (or keep them cold for one more week), update
`network/ports.md`, `services-catalog.md`, `servers/ybytu.md`, close HB-117, open the follow-ups of §10.

## 7. Rollback — ≤ 10 minutes, consumers untouched

The address is the service, so rollback moves the **endpoint**, never the 35 consumers.

1. `docker start ntfy` on ybytu (it was only stopped) — <10 s.
2. On ybytu: `sudo tailscale serve --service=svc:ntfy --https=443 http://127.0.0.1:8083` and the
   `--http=80` twin. Approve the host in the console (it is `tag:server`, outside the auto-approver).
3. `xh get https://ntfy.chimaera-heptatonic.ts.net/v1/health` until it answers — traffic now splits
   between the two hosts; ntfy does not replicate, so keep this under 60 s.
4. `sudo tailscale serve drain svc:ntfy` on kavure, then `sudo tailscale serve clear svc:ntfy`.

Total: 4 commands + one console click, **under 5 minutes measured by construction**; the 10-minute
budget covers the approval. Nothing on the consumer side changes in either direction. If ybytu itself is
down, the rollback target does not exist — that is the failure this migration removes, and the correct
action is to stay on kavure.

**Rehearse it once before step 5**, with ybytu's ntfy still running: the rehearsal is steps 1–4 with no
consumer change, and it is the only way to know the approval path works.

## 8. Acceptance criteria

1. With ybytu's tailscaled down, a POST to `https://ntfy.chimaera-heptatonic.ts.net/alerts` returns 200
   and the card reaches the owner's phone in < 30 s.
2. `/v1/health` from psicopompo and from kavure answers in **< 2 s** (today a poll on ybytu took 15–73 s,
   HB-150).
3. `rg -l '100.115.253.109:8083|ybytu:8083'` over vault + homelab returns only historical files
   (`*.bak*`, `agent-runs/`, backlog archives).
4. Kuma's three profiles and monitor 140 point at the service; the bridge logs `200`.
5. The rollback of §7 has been rehearsed once and took < 10 min.

## 9. Cost on kavure

Measured, not estimated, for the container: **69.6 MiB peak RSS**, cap 128 MiB, **≈0.9 % of one vCPU**
(5,420 CPU-seconds in 7 days). Disk: 24 KB of state, ~90 MB of image (image size not measured — `docker
system df` hung on the unstable ybytu; the pull on kavure is the measurement), 73 GB free on `/`.

kavure today: 4 vCPU, 11.5 GiB RAM, **5.7 GiB available**, load 0.33, and the whole monitoring stack at
**625 MiB** — Prometheus 189, Loki 160, Grafana 102, cadvisor 71, promtail 58, Alertmanager 37, bridge
7.7. Adding ntfy takes the stack to ~695 MiB, **0.6 % of RAM and under 1 % of one core**: it fits with
more than 5 GiB to spare and does not compete with Prometheus or Grafana. The risk on kavure is not RAM,
it is that kavure already carries the monitor, Prometheus and the FUSE-backed *arr stack (HB-130 showed a
backup run pushing it to load 30); ntfy must keep `mem_limit` and be excluded from any bulk-copy path.

## 10. Open items this runbook does not close

- **HB-148** — no `server.yml`, no auth: every tailnet process can publish to any topic. Unchanged by the
  move; do not bundle it.
- **HB-157** — the dead-man's switch. Moving ntfy to kavure removes the ybytu dependency but keeps one
  failure domain: if kavure dies, silence still looks like health. The external heartbeat is still the
  missing piece.
- **Kuma stays on ybytu** — it is the monitor of the host it lives on; the same HB-117 decision applies and
  is not in this plan.
- **Four host-only scripts** must be imported into MNEMOCINE-OPS or the next provision reverts them.
- **Phone** — a new server entry (`https://ntfy.chimaera-heptatonic.ts.net`) and re-subscription to
  `alerts` and `backup`; the old subscription must be removed after acceptance.
- **Deterministic check worth encoding (Stenio opportunity):** a rule that flags any `http://<tailnet-ip>:<port>`
  literal in provisioning scripts and units when a `svc:` of the same purpose exists — the manual check
  here was `rg` over five hosts plus the vault, which is exactly the class of check the gate should own.
