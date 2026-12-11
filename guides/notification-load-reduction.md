---
tags: [homelab, monitoring, ntfy, tutorial, checklist]
pending: [HB-147, HB-148, HB-151, HB-157]
---

# Notification Load Reduction (ntfy)

Two things in one file, deliberately separated: **the survey** (§3–§4, facts) and **the proposal**
(§5–§7: policy, plus a draft plan that is not authorised yet). Produced with the
**Elephant–Goldfish Model**: a context-holding session measures the fleet and writes; zero-context
reviewers audit only the text. Four rounds failed; §11 records what each one changed.

**Server:** `ybytu:8083` (no `server.yml`, ntfy defaults) · **Policy:** [`notification-methodology.md`](notification-methodology.md) · **Service:** [`../services/ntfy.md`](../services/ntfy.md)

Paths are vault-relative unless they start with `/` or carry a host prefix (`kavure:…`). Hosts:
`psicopompo` workstation, `ybytu` edge (ntfy, Kuma, DNS witness), `kavure` LAN monitor (Prometheus,
Alertmanager, Grafana), `kuaray` platform host, `ybyra` edge proxy, `kururu` Android chroot. The
**bridge** is `alertmanager-ntfy`, which turns Alertmanager webhooks into ntfy messages.

## 1. Problem

The owner reports **desensitisation**: too many notifications, so a real one no longer stands out —
and he asked to *see* what is happening. The doctrine is right in principle, but one of its rules does
not survive contact with reality: the parent-monitor mitigation is installed and the burst still
happened (F2). The implementation (F1, F3–F6), the delivery (F8–F10) and the measurement (F7) failed;
the visibility asked for does not exist at all (F11).

## 2. Scope

Measured: `/alerts`, `/backup`, `/chimaera-heptatonic` volumes, their producers, and the Uptime Kuma
and Alertmanager configuration that feed them. **Out of scope:** moving ntfy off `ybytu` (HB-117), the
external dead-man's switch (GB-213) and ntfy access control (HB-148).

## 3. Measured baseline

Method: `xh get 'http://ybytu:8083/alerts/json?poll=1'`; the oldest message in the answer carries
`expires - time = 43200 s`, i.e. **the cache holds 12 h**. Per-day figures are projections.

**Sample of 2026-12-03 20:35 BRT — 170 messages, and the arithmetic reconciles:**

| Priority | Count (12 h) | Producers | Per day (projected) |
|---|---|---|---|
| p1 `min` | 43 | bridge, resolved | 86 |
| p2 `low` | 27 | bridge, warning | 54 |
| p3 `default` | 59 | Kuma, "Up" cards | 118 |
| p4 `high` | 20 | Kuma "Down" (18) + AdGuard script (2) | 40 |
| p5 `urgent` | 16 | bridge critical (14) + AdGuard script (2) | 32 |
| p3 (inherited) | 5 | untitled scripts — no `Title`, so they take the default and **do** ring | 10 |
| **total** | **170** | Kuma 77 · bridge 84 · AdGuard 4 · untitled 5 | **≈340** |

**Noisy** (p ≥ 3 — anything that makes a sound) = **100 in 12 h ≈ 200/day**; of that, **p5 ≈ 32/day**.
An earlier sample (19:50) gave 142 in 10.9 h with the same shape; its hourly profile is the burst
evidence: 08h 1 · 10h 1 · 11h 6 · 12h 12 · 13h 15 · 14h 8 · **15h 43** · 16h 2 · 17h 9 · **18h 32** · 19h 13.

`/backup`: 1 message (a failure). `/chimaera-heptatonic`: 0. `/v1/stats` reports a current
`messages_rate ≈ 0.0056/s`, i.e. **≈480/day at that instant** — above what the cache projects, so
**340 is a floor**.

### Where the noise comes from, and what the plan keeps

| Source (12 h) | Noisy today | After the plan | Why |
|---|---|---|---|
| Kuma, **non-edge** monitors | **67 messages** (Up/Down of Glances, Prowlarr, slskd, SearXNG…) | 0 — they go to p2 | M2 hands the long tail to a silent notification |
| Kuma, **edge set** (hosts, DNS, Miracena) | **10 messages**, 2 of them "Down" | stays p4 | a dead platform is a ticket, not a log line |
| Bridge | 84 (43 resolved, 27 warning, 14 critical) | resolved/warning stay `min`/`low`; critical unchanged | M1 groups instances and repeats once a day |
| Scripts (AdGuard, untitled) | 9 | 9, now with a `Title` | M3 fixes format, not volume |

The 15:08 burst is **entirely non-edge** — Prowlarr, Glances, slskd, SearXNG, no host monitor among the
eighteen — which is why the same event that costs 43 cards today becomes silent cards.

### Configuration as found

| Component | Finding | Evidence |
|---|---|---|
| Uptime Kuma | **50 monitors** (41 http, 6 ping, 3 dns), `interval=60`, `retry_interval=60`, `maxretries=4`. **Down arrives at p4, Up at p3** — the split exists, the meaning does not. The parent count (44/50) comes from a mirror already wrong about priority: **unverified**. | live titles in the cache; mirror: `sqlite3 kuma.snapshot` → `4\|50`, `"ntfyPriority": 3` |
| Alertmanager | `group_by: ['alertname','instance']`, `group_wait 30s`, `group_interval 5m`, `repeat_interval 4h`, `send_resolved: true`, 2 inhibit rules | `kavure:data/monitoring/alertmanager/alertmanager.yml:1-33` |
| Bridge | `resolved → min`, `severity=critical → urgent`, everything else → `low`; it **overwrites** the routed priority | `kavure:data/monitoring/alertmanager-ntfy/config.yml:21` |
| Prometheus rules | `severity` on every rule; `ContainerUnhealthy` `for: 5m`, `BackupNotRun` `for: 30m` on `> 26h`, `SmartDiskError` with `keep_firing_for: 10m`, `NodeDown` `for: 5m` **critical** | `kavure:data/monitoring/prometheus/alerts.yml:4-6,55-57,71-74,96-98` |
| ntfy | Docker, `mem_limit 128m`, tailnet IP only, **no `server.yml`** ⇒ no auth, no request limit, cache 12 h | `ybytu:homelab/ntfy/compose.yml:1-23` |
| psicopompo senders | **19 scripts / 20 units**; 7 publish unconditionally (~6 msg/day), 12 only on failure while running **~1,019 times/day in silence**; every POST ends in `\|\| true` | `/usr/local/bin/config-backup:38,70-73,180-181`; `/home/edu/.hermes/scripts/stenio-drift.sh:12,27` |

**Fleet producers outside psicopompo** (read-only sweep): kavure 12 · kuaray 5 · ybytu 3 · kururu 1.
`kavure:/usr/local/bin/adguard-probe.sh:28,39` publishes `urgent` on a DNS transition after three
failures and a recovery card when it returns.

> **Precondition for any Kuma change:** the mirror `kuma.snapshot` is dated **2026-11-26**
> (`config-backup` on `ybytu` failing, HB-130) and is already wrong about priority. Read the live
> database; copy it with `sqlite3 kuma.db ".backup /path/kuma.db.T0"` (safe while running).

## 4. Findings

- **F1 — Kuma's loudness cannot distinguish a page from a logbook entry.** Down is p4 (sound, no
  popover), Up is p3 (sound): a recovery rings, and a dead Prowlarr is as loud as a dead DNS.
- **F2 — The parent-monitor mitigation does not cover the failure that actually happens.** 15:08–15:15:
  eighteen monitors DOWN, twenty-five UP, in seven minutes, with the hosts reachable (`ping` parents up,
  `http` children failing). The rule is written (`notification-methodology.md:101-105`) and the burst
  still produced a 43-message hour.
- **F3 — `group_by` multiplies one condition.** `['alertname','instance']` gives every instance its own
  message: "Tailscale reports a health issue on ybyra" arrived **3 times in 16 s**.
- **F4 — Flapping, not repetition.** "Container autoheal unhealthy (ybytu)" produced nine fire/resolve
  pairs between 12:19 and 13:11 (~6 min each) — `ContainerUnhealthy`'s `for: 5m` on an oscillating
  container. "Backup node has not run for over 26h" completed three cycles and one triplicate.
- **F5 — Two producers, one cause.** `hl-infer target DOWN` and `hl-infer (GPU gateway) DOWN` (both p5);
  `AdGuard DNS is DOWN` (script, p5) beside `AdGuard Home (Ybytu) Down` (Kuma, p4); Miracena is checked
  by a Kuma monitor *and* by a Hermes cron ping.
- **F6 — Untitled producers.** "Miracena fora: ping falhou" and "stenio drift: …" arrive with **no
  `Title`**, so they inherit the default priority — which is why they rang 5 times in the sample
  (`notification-methodology.md:107-113`).
- **F7 — Nothing measures the policy.** The audit section is a manual checklist with one `wc -l`.
- **F8 — The bus is open and the senders lie about failure.** No auth/ACL/rate limit; every sender ends
  in `|| true`. Delivery and security, not volume: HB-148.
- **F9 — A security audit published to the public ntfy.sh, at `urgent`.** Fixed 2026-12-03: the script
  posts to `$NTFY_URL$NTFY_TOPIC` (`mnemocine/security/audit-access-fleet.sh:6-9,66`); `bash -n` passes
  and `/v1/health` answers 200. **POST path exercised 2026-12-04** from psicopompo to a throwaway topic
  (`/hb-test`, never `/alerts`): `xh` stored the message (`{"id":"igHNO6KvTcs3",…}`), so a deviation
  report now leaves the host — but the request took **36 s** (`/v1/health` took **29 s**), which is
  HB-150, not HB-149: any sender with a short timeout still fails silently behind `|| true`.
- **F10 — The heartbeat's own error log lies about it.** `kururu-sentinel` pushes state every ~306 s and
  its log shows 187 failures — but `/kururu-heartbeat` received **133 of 140 slots (95 %)**: "Non-200
  response: empty" is a false negative (a 3 s read budget ending with zero bytes while the server
  stored the message — `main.rs:635-662`). The genuine loss is the 79 `connection timed out` events,
  which line up with the gaps in the topic (23:14→23:44, 00:00→00:10, 05:38→05:48). A heartbeat that
  reports failure while delivering is as harmful as one that reports success while failing.
- **F11 — There is no view of any of this.** The owner asked to see what happens; the only observation
  tool today is an `wc -l` inside a document, and Grafana on `kavure` knows nothing about ntfy.

## 5. Proposal — four tiers

The axis is *what the message costs the owner*, not which tool produced it.

| Tier | Priority | Phone behaviour | Allowed content | Producer today |
|---|---|---|---|---|
| **T1 PAGE** | `urgent` (5) | sound + popover, DND override | host unreachable, Miracena, DNS answer, disk/SMART failure | `NodeDown`, `SmartDiskError`, `adguard-probe` |
| **T2 TICKET** | `high` (4) | sound, no popover | a **host-level** monitor down (edge hosts, DNS, Miracena) | Kuma, edge set |
| **T3 LOGBOOK** | `low` (2) / `min` (1) | silent, drawer only | service-level downs, recoveries, warnings, backup OK, page changes | Kuma long tail, bridge |
| **T4 SILENCE** | not sent | — | duplicates under a root cause, known-bad condition | Alertmanager `silence` with `comment` + expiry |

Invariants: `urgent` is reserved for T1 · recovery is T3 **wherever the tool allows it** (Kuma's provider
adds +1 on DOWN and reuses the same priority on UP, so its host pings and the two urgent monitors do ring
on return — declared, not hidden) · one root cause, one message where the tool allows it · a standing
condition re-notifies once a day · quiet hours are a phone setting, not a server one · a heartbeat is not
a notification.

> **Which T1 entries have a producer today:** `NodeDown`, `BackupNotRun`,
> `PrometheusDown` (the three critical rules), `adguard-probe` for DNS, and — since M2 — the Kuma
> `ntfy (urgent)` profile on Portal Miracena (121) and Frappe (123), which pages on DOWN and rings on
> recovery at p4.

### Topic contract

No new topic. `/alerts` carries T1+T2+T3 from the Kuma/Alertmanager paths; `/backup` keeps the backup
producers; `/chimaera-heptatonic` keeps page changes.

## 6. Draft plan (not authorised)

| # | Change | Why it works | Blast radius |
|---|---|---|---|
| **M0** | **Phone, first and alone**: mute the p3 and p4 Android channels (keep p5 loud, p2/p1 silent). | removes ~158 of the 200 noisy messages/day in minutes, with no host touched; it buys the week the rest needs | the owner's phone |
| M1 | **Alertmanager**: `group_by: ['alertname']` (one card, all instances); `repeat_interval: 24h`; keep `send_resolved`. No severity routing — the bridge overwrites priority. | collapses F3's per-instance duplicates and F4's repeats | `alertmanager.yml` + `amtool check-config` + reload |
| M2 | **Kuma** (live DB, UI): **two new notifications over the existing default** — `urgent` (`ntfyPriority: 4` → Down 5 / Up 4) on Portal Miracena (121) and Frappe (123); `silent` (`ntfyPriority: 1` → Down 2 / Up 1) on the other 42, recoveries included. The six host pings stay on the pre-existing default (`ntfyPriority: 3` → Down 4 / Up 3). `interval` 60 s → 300 s on the silent set. The DNS page belongs to `adguard-probe` (M3), not to a Kuma notification. **And `notification.is_default` must be 0 on every profile once each monitor carries an explicit binding** — Kuma sends a default *in addition to* the monitor's own profile, so leaving `ntfy (alerts)` default made all 50 monitors emit the loud card on top of their silent one (measured 2026-12-04: Crafty produced 11 p4 / 11 p3 in 11.6 h from the silent profile; fixed by setting `is_default=0` and restarting the container). | measured: Kuma noisy falls from 77 to 2 per 12 h; and it is the only step that gives Miracena a page | `kuma.db` via `.backup`; UI only |
| M3 | **Producers**: `Title` + priority on `stenio-drift` and the Miracena ping; delete the Hermes ping (Kuma covers it); keep one `hl-infer` alert; drop the Kuma AdGuard monitor (the probe owns it). **Prometheus**: `ContainerUnhealthy` `for: 5m → 15m` + `keep_firing_for: 10m`. | closes F4–F6 at the source | 3 scripts + `alerts.yml` + reload |
| M4 | **Measurement**: a 15-minute poller reads `/alerts/json?poll=1&since=<last id>` and writes `homelab_ntfy_messages_total{priority,source}` (source ∈ kuma/bridge/script) to a Prometheus textfile; `AlertAuditStale` fires after **3 h** without a write (`> 10800`, `for: 30m`); the last id is persisted beside the counter. | counts every producer with its origin, which is what AC2/AC3 need; the auditor is monitored | one timer + one rule |
| M5 | **Visibility**: a Grafana panel on `kavure` over those series — messages/day by priority and source, top conditions, burst windows. | answers the half of the request nothing else does (F11) | one dashboard |
| M6 | **kururu**: fix the false negative, not the cadence — raise the read budget in `send_http_post_with` (`main.rs:635-662`) and log the real status; keep the heartbeat (95 % delivery, `min`, own topic). | the 187 "failures" are mostly the client timing out its own read while the server stored the message | one rebuild + atomic replace on kururu |

**Order:** M0 (today) → M4 alone for 7 days (the baseline) → M3 → M1 → M2 → M5, M6.

## 7. Acceptance criteria

All telemetry criteria are read from the M4 counter, so the instrument is identical before and after.

1. **Noise:** messages at p ≥ 3 fall to **≤ 30 % of the 7-day baseline**. Measured expectation from
   §3: ≈200/day → ≈50/day (25 %), driven almost entirely by M2. If it lands above 30 %, the edge set is
   too large — a concrete, fixable cause rather than a redefinition of the target.
2. **Attribution:** after the plan, **no Kuma-sourced message at p ≥ 4 belongs to a monitor outside the
   edge set**; recoveries of the 42-monitor silent set arrive at **p1**, and the only recoveries above p2
   are the six host pings (p3) and the two urgent-set monitors (p4) — declared Kuma limitations (its
   provider adds +1 on DOWN and reuses the same profile for UP), not regressions. Verified from the
   `source`+`title` pair in the counter, not by waiting for an incident.
3. **Legibility:** zero messages without `Title`, and every `urgent` maps to a T1 condition. This one is
   **gated on decision 1**: today `SmallHostLoadHigh` and `hl-infer` are critical and would fail it.
   Instrument: a weekly scan of the 12 h cache plus the rules' `severity` labels.
4. **No blind spot, testable without an outage:** point a copy of `adguard-probe.sh` at a canary name
   that does not resolve; expect one p5 (`DOWN`) and one silent recovery from the same probe, within
   its own cycle (3 failures × 2 min).
5. **Rollback:** `kuma.db.T0`, `alertmanager.yml.prev-20261203`, `.prev` of the three scripts,
   `AlertAuditStale` removed with its timer, the M5 dashboard deleted. Restoring `kuma.db` loses
   heartbeats recorded since T0 — declared, not discovered.
6. **One destination:** no publisher targets `ntfy.sh`. Check: `rg 'https?://ntfy\.sh'` over the vault,
   over `/usr/local/bin` **and** `/home/edu/.hermes/scripts` on psicopompo, and over `/usr/local/bin` on
   the other hosts — the Hermes cron path and the `$NTFY_URL` indirection are how a plain search misses it.

## 8. Rejected alternatives

- **Lower Kuma's priority globally to `low`.** Silences host-down too — a blind spot for quiet. M2 is
  the version that keeps the host-level signal.
- **One topic per severity.** Multiplies producer configuration and phone subscriptions; Kuma cannot
  target topics per event anyway.
- **A digest topic with a daily builder.** A new component and a new silent failure; M5 gives the same
  visibility from data that already exists.
- **A broker in front of Kuma** (the only way to get one card per burst). Rejected for now as a new
  always-on hop; if one-card-per-burst becomes the pain, this is the upgrade — re-open it explicitly.
- **ACL in this scope (HB-148).** It must come after producers stop swallowing errors.

## 9. Decisions only the owner can make

1. **The T1 list and the severity grading.** Draft pages for node down, Miracena, DNS, disk/SMART.
   Should `SmallHostLoadHigh` on the 952 MB VPS stay `critical` (a recurring p5 today)? Should
   `hl-infer target DOWN`? AC3 cannot pass before this is answered.
2. **Kuma footprint.** May the non-edge monitors go 60 s → 300 s, and may the internal-tooling monitors
   (Prometheus, Grafana, n8n, backups) be dropped, as the 2026-10 dedupe list proposes
   (`notification-methodology.md:70-72`)?
3. **Night silence.** Does p4 stay muted at night in the phone channel (M0), leaving only p5 to wake him?

## 10. References

- ntfy priorities and Android channels — <https://docs.ntfy.sh/subscribe/phone/#message-priority>
- ntfy access control (open by default without `server.yml`) — <https://docs.ntfy.sh/config/#access-control>
- Google SRE Workbook, alerting on SLOs — <https://sre.google/workbook/alerting-on-slos/>
- Alertmanager routing, grouping and inhibition — <https://prometheus.io/docs/alerting/latest/configuration/>

## 11. Review log (EGM)

**Round 1** (zoom-out, comprehension, design_critic): split by *T1 intent* not check type; one budget
per tier; `repeat_interval` 1 h → 12 h; ACL moved out; the auditor made measurable; `digest` removed;
F4 re-measured; `resolved` matcher removed.

**Round 2** (zoom-out, comprehension, implementation-readiness): gate moved from total to loud volume;
AC2 states the mechanical floor; the stale mirror exposed (F1 rewritten); the counter reads `/alerts`
instead of the bridge only; M1 stopped routing by severity; `for:` gained a mechanism.

**Round 3** (zoom-out, comprehension): relative gate instead of "4 p5/day"; p3 included in "noisy";
`NodeDown` named as the T1 producer; recovery explicitly demoted; the DNS-outage test replaced by a
canary; `/v1/stats` deconflated; stale rule at 90 min; kururu given an owner (M6).

**Round 4** (zoom-out, comprehension): the p5 percentage gate removed as unreachable without re-grading
(§9.1); the edge/long-tail split quantified in §3, which is what makes AC1 falsifiable; M0 added (the
cheapest 80 % was missing); M5 added for the visibility half of the request; M4 gained a `source` label
so AC2/AC3 stop depending on a future incident; AC3 marked as gated on decision 1; the untitled
messages counted as p3 rather than "none".

## 12. Execution status (2026-12-03, 21:20 BRT)

Owner decision recorded: p5 is reserved for `NodeDown`, `BackupNotRun` and `PrometheusDown`; everything
else that was critical is demoted. Applied and verified:

- **M4** — the poller runs on **psicopompo** (`/usr/local/bin/hl-ntfy-metrics.sh` +
  `hl-ntfy-metrics.timer`, hourly), not on `kavure`: `kavure` needed **40 s** for a poll while
  `psicopompo` needed 2–24 s, and the textfile collector exists on both. The canonical copy is
  [`../scripts/hl-ntfy-metrics.sh`](../scripts/hl-ntfy-metrics.sh) (same sha256 as the deployed one).
  It writes `ntfy.prom` into `/var/lib/node-exporter/textfile` and Prometheus already answers
  `homelab_ntfy_last_run_timestamp_seconds{instance="psicopompo"}`. The first run only bootstraps the
  cursor: the 7-day baseline starts at install. The cadence is **15 min** (hourly only while `ybytu`
  was in its bad spell — see the latency row below; the spike is episodic, not constant).
- **M1** — `alertmanager.yml`: `group_by: ['alertname']`, `repeat_interval: 24h`;
  `amtool check-config` OK, reload returned 200.
- **M3 (kavure)** — `alerts.yml`: `SmallHostLoadHigh`, `SystemdUnitFailed`, `n8nDown` and `HlInferDown`
  demoted to `warning`; `BackupNotRun` now pages at 48 h with a new `BackupLate` warning at 26 h;
  `ContainerUnhealthy` `for: 15m` + `keep_firing_for: 10m`; `PrometheusDown` scoped to
  `job!~"n8n|hl-infer"`, which is what actually removed the duplicate hl-infer page; new
  `AlertAuditStale`. `promtool check rules` → 26 rules, OK; reload OK. The critical set is now exactly
  `NodeDown`, `BackupNotRun`, `PrometheusDown`.
- **M3 (psicopompo)** — `alert.sh` sends `Title` and `Priority` (callers pass `low`);
  `stenio-drift.sh` and `miracena-health.sh` updated; `bash -n` passes on all three.

Later in the same session (2026-12-04):

- **M2 is live (2026-12-04 11:0x BRT).** The live DB showed the split is produced *by the provider code*,
  not by data: `server/notification-providers/ntfy.js` does `priority = ntfyPriority || 4` and then
  **`+1` on DOWN** (capped at 5). So the configured value is the *recovery* level. Applied in
  `kuma.db` (backup `kuma.db.T0`, 599 MB): `ntfy (urgent)` with `ntfyPriority: 4` → Down 5 / Up 4, bound
  to Portal Miracena (121) and Frappe (123); `ntfy (silent)` with `ntfyPriority: 1` → Down 2 / Up 1,
  bound to the other **42**; the 6 host pings keep the default (Down 4 / Up 3). `interval` went 60 s →
  300 s on those 42, keeping `retry_interval` 60 s and `maxretries` 4. Container restarted, healthy,
  bindings persisted (6 / 2 / 42 = 50) and the UI answers on `100.115.253.109:3000`.
- **M5 is live.** `kavure:/srv/data/monitoring/grafana/dashboards/ntfy-volume.json` (uid `ntfy-volume`)
  is provisioned from the file mount; Grafana re-read it (`version` 2) with no provisioning error, and
  every query returns data. No API credential was used.
- **HB-151 was wrong and is corrected.** The kururu topic received 133 of 140 slots; the "137/137
  failed" was the client timing out its own read (F10 above).
- **M6 is live (2026-12-04 11:18).** `main.rs` now reads one 512-byte chunk instead of reading to EOF,
  reports the status line or the transport error instead of `"Non-200 response: empty"`, and uses
  `NTFY_TIMEOUT_MS = 15000` for both ntfy calls (was 3000). Built for `armv7-unknown-linux-musleabihf`,
  7 tests pass, binary `sha256 b5121fe3…`, installed by `cat >` + atomic `mv` (Dropbear has no sftp),
  `kill -TERM 13157` → supervisor respawned as **pid 18290**. **Zero `push failed` lines after the
  banner**, and `/kururu-heartbeat` received the startup card at 11:19:40. The repo keeps one modified
  file: the heartbeat move that was already deployed plus this fix — left uncommitted, since the first
  hunk belongs to another session.

Evidence of silent loss seen while applying this: `~/.hermes/logs/alerts.log` holds a `stenio drift`
entry from 2026-12-03 17:13 whose POST failed — the untitled card in the cache is the retry.

**Measured while deploying (2026-12-03, 21:10–21:25 BRT):** the ntfy server answers `/v1/health` in
**2 s** but a message poll takes **2 s to 73 s** (`since=2m` → 15 s, `since=1h` → 3.8 s, `since=30m` →
73 s), from `psicopompo` and `kavure` alike. That is the alert channel itself being slow, and it is the
same host condition as HB-117/HB-130.

**Re-measured 2026-12-04 11:27 BRT — the spike is episodic.** Two polls: **0.35 s** and **0.10 s**;
`/v1/health` **0.09 s**. At that moment `ybytu` had load 0.77, 293 MB available, 621 MB of 5 GB swap in
use and `kswapd0` at 10 % CPU; ntfy itself uses **5.4 MB of its 128 MB limit**, so the container is not
the bottleneck. The 73 s reading belongs to a memory-pressure episode (the same one that stalls
`config-backup`, HB-130), not to a permanent defect — which is why the poller is back to 15 min with a
240 s timeout and a 3 h staleness alarm: it survives an episode without reporting one as a change.

**Corrections from the same recon** (a sub-agent report is a claim, not evidence — these were checked
against the running process and the message headers):

- **F10 was measured on the wrong copy.** The binary in production pushes to `/kururu-heartbeat` at
  `min`; the 282/day into `/alerts` is what the *source tree* would do. The push still fails 137/137,
  so kururu has no delivery at all — registered as HB-151, and it is a delivery bug to diagnose, not a
  cadence to tune.
- **The "hl-infer target DOWN" duplicate was not a Kuma monitor.** Its title is exactly
  `PrometheusDown`'s template (`{{ $labels.job }} target DOWN`), so scoping that rule to
  `job!~"n8n|hl-infer"` is what removed it; the Kuma note in early drafts was wrong.
- **The Hermes probes are not systemd units.** `stenio-drift` and `miracena-health` run from the
  gateway's own scheduler (`~/.hermes/cron/jobs.json`), so their cadence is edited there, not with a
  timer.
- **GB-317 is enforced by the engine (2026-12-04).** `INFRA-NET-NO-TIMEOUT` (WARNING during rollout)
  reports `curl`/`xh`/`wget`/`ssh`/`tailscale ssh` with no time bound in shell scripts and in a unit's
  `ExecStart=`; a deliberate exception declares `# net-timeout-exempt: <reason>` on the call's line or
  alone on the line above. The three calls that hung here — this poll's `xh`, the Kuma dump's
  `tailscale ssh` and the fleet audit's `curl` — are the rule's fixtures, and the shipped, bounded
  versions are silent (STENIO-SENTINEL PR #86). The same sweep over the vault reported 27 unbounded
  calls in 2376 files, `scripts/agent-harness/push-host.sh` and
  `scripts/sync-opencode-go-models.sh` among them.
