---
tags: [homelab, oracle, oci, cloud, tutorial, todo]
pending: [HB-008, GB-567]
---

# Always Free ARM VM (A1.Flex) Capture — Loop Design

> Objective: Automatically capture the **most powerful Always Free tier instance** provided by Oracle Cloud — the **`VM.Standard.A1.Flex`** configured with **2 OCPU / 12 GB RAM** (the maximum entitlement for this tenancy). Because regional host capacity fluctuates constantly, an **automated polling loop** is required. Designed on **2026-10-08**.

## Target Specifications

| Parameter | Value |
|---|---|
| Shape | **`VM.Standard.A1.Flex`** (Ampere Altra ARM) |
| OCPU / Memory | **2 OCPU / 12 GB RAM** |
| OS Image | Canonical Ubuntu 24.04 **aarch64** platform image |
| Availability Domain | `WdCV:SA-SAOPAULO-1-AD-1` (Single regional AD) |
| Boot Volume | 50 GB |
| Public IP | None (Account limit of 2 ephemeral IPs reached; node accesses the mesh via **Tailscale**) |
| Subnet | Shared private cloud subnet |

## Execution Strategy

- **Fixed Target:** `2 OCPU / 12 GB RAM`. Smaller allocations are rejected to claim the full entitlement.
- **Interval:** **2-minute polling interval**. Testing at 1-minute intervals triggered `TooManyRequests: Too many requests for the user` API rate limiting. When host capacity opens, it remains available for minutes, not seconds. *Note (2026-10-29): that 60 s measurement was taken while the CLI was still doing 7 internal retries per cycle; with `--no-retry` each cycle is a single request, so the effective request rate dropped ~7×. The interval stays at 2 min — no reason to trade 429 risk for a window that lasts minutes.*
- **Tailscale Mesh Networking:** The node launches without a public IP and joins the Tailnet automatically on initial boot.
- **Automatic Sentinel Stop:** Successful instance launch touches `/var/lib/arm-hunt/done`, terminating subsequent polling.
- **ntfy Push Alerts:** Dispatches high-priority notifications on successful launch or unhandled errors.

## Polling Driver (`provisioning/scripts/arm-hunt`)

```bash
#!/bin/bash
# arm-hunt — Automated claim script for Always Free ARM VM. Executed via hl-arm-hunt.timer.
set -euo pipefail

TENANCY="${ARM_TENANCY:-ocid1.tenancy.oc1..aaaaaaaad7bkoaf4ze5dqpncywag5fsktwnnqzjgrd5ktgbcmf6r7x5clokq}"
AD="${ARM_AD:-WdCV:SA-SAOPAULO-1-AD-1}"
SUBNET="${ARM_SUBNET:-ocid1.subnet.oc1.sa-saopaulo-1.aaaaaaaaf32oeak5kdzfyqic5b4y77uxnffxdlyh5dlw2e4pyiipv53dibma}"
IMAGE="${ARM_IMAGE:-ocid1.image.oc1.sa-saopaulo-1.aaaaaaaaqqxqqfkhlzjcneto533jgu7ey6nzlzlpt5kuh6cqtbldhy2bu2hq}"
KEYS_FILE="${ARM_KEYS_FILE:-/etc/arm-hunt/ssh_authorized_keys}"
OCPUS="${ARM_OCPUS:-2}"; MEMGB="${ARM_MEMGB:-12}"
NTFY="${ARM_NTFY:-http://ybytu:8083/alerts}"
STATE=/var/lib/arm-hunt; LOG=/var/log/arm-hunt.log

mkdir -p "$STATE"
[ -f "$STATE/done" ] && exit 0
log(){ echo "$(date '+%F %T') $*" >> "$LOG"; }
notify(){ curl -s -H "Title: $1" -H "Priority: $2" -H "Tags: $3" -d "$4" "$NTFY" >/dev/null 2>&1 || true; }

KEYS=$(cat "$KEYS_FILE" 2>/dev/null || true)
META=$(printf '{"ssh_authorized_keys":"%s"}' "$KEYS")

out=$(oci compute instance launch \
  --compartment-id "$TENANCY" --availability-domain "$AD" \
  --shape "VM.Standard.A1.Flex" \
  --shape-config "{\"ocpus\":$OCPUS,\"memoryInGBs\":$MEMGB}" \
  --image-id "$IMAGE" --subnet-id "$SUBNET" \
  --assign-public-ip false --boot-volume-size-in-gbs 50 \
  --display-name ybytyra --metadata "$META" 2>&1) && rc=0 || rc=$?

if printf '%s' "$out" | grep -qi 'Out of host capacity'; then
  log "capacity constrained (A1 $OCPUS/$MEMGB)"; exit 0
fi
if [ "$rc" -eq 0 ] || printf '%s' "$out" | grep -q '"id"'; then
  id=$(printf '%s' "$out" | python3 -c 'import sys,json;print(json.load(sys.stdin)["data"]["id"])' 2>/dev/null || echo '?')
  touch "$STATE/done"
  log "INSTANCE CAPTURED id=$id ($OCPUS/$MEMGB)"
  notify "🎉 ARM Instance Captured" "high" "tada" "A1.Flex $OCPUS OCPU/$MEMGB GB — $id"
else
  log "error: $out"
  notify "⚠️ arm-hunt: unexpected error" "default" "warning" "$(printf '%s' "$out" | head -c 300)"
fi
```

> **Note (2026-10-13, HB-008):** the snippet above is the *original* loop. The **deployed** `arm-hunt`
> additionally injects the **tagged** Tailscale auth key into the cloud-init (resolved from SOPS, never
> hardcoded) and **refuses to launch** when that key is unavailable — see *Identity & tags* below.

### Systemd Units (`provisioning/systemd/`)

`hl-arm-hunt.service`:
```ini
[Unit]
Description=Homelab: arm-hunt (capture Always Free ARM VM)
Wants=network-online.target
After=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/local/bin/arm-hunt
```

`hl-arm-hunt.timer`:
```ini
[Unit]
Description=Every 2 min: arm-hunt
[Timer]
OnBootSec=2min
OnUnitActiveSec=2min
AccuracySec=1s
Persistent=true
[Install]
WantedBy=timers.target
```

### Cadence hardening + reconciliation (2026-10-29)

Two real defects surfaced in the 21-day log analysis, both fixed on psicopompo without moving the host:

**(a) Unbounded CLI retries collapsed the cadence.** `oci compute instance launch` retries **7 times
internally** by default (OCI CLI docs, `--max-retries`). When the API wobbles, one cycle lasted
**8–9 min**; because the timer is `OnUnitActiveSec=2min` (counted from *activation*, not from
completion), the next fire lands immediately after the slow run finishes → the cadence **decays to
the run duration** instead of staying at 2 min. Measured: **50 gaps > 5 min totalling 8.3 h** in 21
days, all concentrated on **2026-10-26** (05:40→12:18) and **2026-10-28** (11:18→12:16), i.e. ~5×
fewer launch attempts during those windows — not a single one caused by a reboot.

Fixed with the officially documented bounds:

```bash
--no-retry --connection-timeout 10 --read-timeout 30   # ~1.5 s per cycle when capacity is absent
```
plus `TimeoutStartSec=90` in the unit as a backstop (measured: the miss went from ~100 s to **1.5 s**;
the 100 s were pure retry storm — the capacity verdict was already known by second 2).

> **Do not switch the timer to `OnUnitInactiveSec=2min`.** That would make the period
> `run time + 2 min` (~220 s), dropping the rate from ~720 to ~390 attempts/day. The correct fix is
> to keep the trigger and **bound the run**, not to stretch the interval.

**(b) A client timeout does not prove the launch failed.** If OCI accepted the request and the reply
was lost, the next cycle would launch **again** → two instances / Always Free quota blow-up. The
script now writes `$STATE/verify` on any non-capacity error and, on the next cycle, **reconciles**
via `oci compute instance list --display-name ybytyra` (states other than `TERMINATED`/`TERMINATING`)
before launching: if the instance exists it is treated as captured (`done` + ntfy); if the list call
itself fails it **does not launch blind** (3 consecutive failures discard the marker so a persistent
error cannot wedge the loop). Cost: one extra call, only after an error.

## Zero-Touch Automated Provisioning

Upon launch, the instance is provisioned automatically via cloud-init (`provisioning/cloud-init/ybytyra.yaml`):
1. Docker runtime installation with standardized log rotation defaults;
2. Automatic Tailscale registration using the pre-authenticated vault key (**tagged** — see below);
3. Deployment of core monitoring containers (node-exporter, promtail, glances, dockerproxy, autoheal, watchtower);
4. `etckeeper` backup initialization;
5. Completion push notification to ntfy `/alerts`.

> The captured node is designated **`ybytyra`** (Tupi: *mountain range*), continuing the naming convention of homelab Oracle cloud nodes (`ybytu` = wind, `ybyra` = tree).

### Identity & tags — the VM must be born tagged (HB-008 · HB-049)

The cloud-init joins the tailnet with `tailscale up --authkey="${TAILSCALE_AUTHKEY}"`. `arm-hunt`
resolves that value **at launch time from the SOPS store** (`/mnt/NVME_PCI/secrets/sops-decrypt.sh
TS_AUTH_KEY`) — it is **never hardcoded**. The key itself must be **tagged** (`tag:server`):

- **The tag comes from the key, not a flag.** Per the Tailscale docs, a device enrolled with a
  **tagged** auth key *"assumes the identity of the auth key's tags"*; `--advertise-tags` is **not**
  used together with an auth key (and cannot *remove* tags). The fix is therefore to regenerate
  `TS_AUTH_KEY` **with** `tag:server` — which also makes `ybytyra` a first-class server under the
  tag policy (`network/tailscale.md`, `guides/tailnet-tagging.md`).
- **Tagging also turns key expiry off.** *"When you apply a tag to a device for the first time and
  authenticate it, the tagged device's key expiry is disabled by default."* An **untagged** key is
  what would have left `ybytyra` carrying the default 180-day expiry (Trap 5 of `tailnet-tagging.md`).
- **Fail-closed.** If the cloud-init or `TS_AUTH_KEY` cannot be resolved, `arm-hunt` **refuses to
  launch** (it logs, fires a single ntfy alert, and retries next cycle) instead of capturing a VM
  with **no identity** — an unreachable machine that wastes the Always-Free slot.

**Verified 2026-10-13:** with `HOME=/home/edu` (as `hl-arm-hunt.service` sets it) `TS_AUTH_KEY`
resolves (62 chars) and the generated user-data is valid YAML carrying the tagged key, with no
unresolved placeholder; the live loop logged a normal capacity miss on the next tick.

## Extra Levers (research 2026-10-12) — and what does **not** work

Research across Oracle's official docs and the community (`oci-*-catcher` projects). Conclusion:
**the loop is already optimal**; there is no magic lever.

| Lever | Verdict |
|---|---|
| **PAYG (account upgrade)** | ❌ **does not** add host capacity or priority (docs only say "more resource types"); **requires a card** with a ~US$100 pre-auth. Out of scope |
| **Rotate ADs** | ❌ our region has a **single AD** (`WdCV:SA-SAOPAULO-1-AD-1`) |
| **Change region** | ❌ *Always Free* is **home-region-only** |
| **Capacity report** (`oci compute compute-capacity-report create`) | ⚠️ it is a **hint, not a reservation** — can be stale. Using it as a gate could **miss** a window. Not worth the risk |
| **Shorter interval** | ❌ 60 s hits **429** (measured). 120 s is the useful ceiling |
| **Fault domain** | ✅ already left **unset** (Oracle picks the best) |

> **Community consensus:** ARM capacity appears back in **windows of minutes to hours**; whoever is
> trying when one opens wins. Most tools use a **1–5 min** interval plus notification.
> **Idle reclamation:** Oracle may reclaim idle A1 instances (CPU/network/memory <20% for 7 days) →
> `ybytyra` needs **real work** (a resolver/edge counts as "serving").

## Loop Watchdog (HB-007)

The loop can **stop silently** (dead timer, stalled log). `arm-hunt-watchdog`
(`provisioning/scripts/arm-hunt-watchdog` + `hl-arm-hunt-watchdog.timer`, hourly since 2026-11-27) alerts on
`/alerts` if the timer is not active or the log has been idle for > 1 h. If already captured
(`done` sentinel), it does not watch.

**Cadence check added 2026-10-29:** an idle-log test cannot catch a **slow** loop — with a 10-min
cycle the log never goes stale. The watchdog now reads the last 60 ticks and alerts when **3
consecutive gaps exceed 5 min** (tunable via `ARM_WATCHDOG_MAX_GAP` / `ARM_WATCHDOG_GAP_STREAK`),
deduplicated to one alert per day (`$STATE/cadence-alert`). Validated against the real 2026-10-26
window (streak reached 28) and against the healthy cadence (streak 0).

## Current Status (2026-10-29)

Active on **psicopompo** via `hl-arm-hunt.timer` (every 2 min). As of **2026-10-29 19:50**: **14,112
capacity misses** out of 14,615 ticks since 2026-10-08 (21 days, ~97 % of the theoretical 720/day) —
**not captured yet**. Target shape 2 OCPU/12 GB, **kept deliberately** (no smaller fallback: the
decision on 2026-10-29 was to insist on the full entitlement). Last `429` was 2026-10-12; the
transient-error spikes (73 on 26/10, 39 on 28/10) are covered by the hardening above.

**Considered and rejected (2026-10-29): moving the loop to `kavure`.** The 21-day log shows **zero
gaps caused by reboots/suspends** on psicopompo, so the migration buys no cadence; it would add an
`oci` CLI install, a second copy of `/etc/arm-hunt/*`, and — the blocker — an **automatic refresh of
`/home/kavure/.config/mnemocine/secrets.enc.env`**, which is a **stale static copy** (hash differs
from the live store; `agentic-ai` syncs psicopompo↔kuaray, not to kavure). Running the loop there
today would resolve an outdated `TS_AUTH_KEY`. Revisit only if psicopompo stops being always-on.

**Corrected 2026-12-06 (HB-115):** the copy on `kavure` is **not stale today**. Measured
`sha256sum /home/kavure/.config/mnemocine/secrets.enc.env` → `59128c4c…`, byte-identical to
`mnemocine/secrets.enc.env` in the vault (30062 bytes on both sides), with an mtime of
**2026-12-04 05:10** on `kavure` against **2026-12-03 18:46** in the vault — so something did
refresh it after the 2026-10-13 reading above, and the earlier "hash differs" no longer holds.
*Who* refreshes it was not established in that measurement (the NAS mirror does not carry
`.config/mnemocine/`, so it is not `config-backup`), and that is the leg still open: the migration
argument above rested on an automatic refresh that exists but is undocumented.

**Ready to be born tagged (2026-10-13):** the SOPS `TS_AUTH_KEY` now carries `tag:server`, so when a
capacity window finally opens the VM will register with a tag identity and key expiry off — and the
loop will **refuse** to launch if the key is ever missing (see *Identity & tags* above).

**Soak result (verified 2026-11-26, HB-007 / HB-008):** still not captured; the timer is active and the last ticks are normal capacity misses (about 700 per full day on 11-22 to 11-24). On 2026-11-25 there were gaps of **471 min** (ending 18:03) and **133 min** (ending 21:21), inside home WAN outages (psicopompo `CONNECTED_SITE` 10:14–18:03 and 19:05–21:23); cycles were killed by `TimeoutStartSec=90` and logged nothing. The daily watchdog reads only the last 60 ticks, so it could not see a gap that had ended. Fix: MNEMOCINE-OPS PR #28 (24 h window, hourly).

**Installed 2026-11-27 (HB-007):** the watchdog now scans the last 24 h (`ARM_WATCHDOG_WINDOW`) instead of the last 60 ticks and alerts on one gap of 30 min or 3 consecutive gaps over 5 min. Verified: `hl-arm-hunt-watchdog.service` `Result=success`, timer next run on the full hour, 704 ticks in the previous 24 h with a largest gap of 128 s. Rollback: `/usr/local/bin/arm-hunt-watchdog.prev-i1` and `/etc/systemd/system/hl-arm-hunt-watchdog.timer.prev-i1`, then `daemon-reload`.

**Soak closed 2026-12-04 (HB-007):** the extended watchdog is armed (`hl-arm-hunt-watchdog.timer` enabled, active, hourly, `Persistent=true`) and the seven-day window is clean: 4 148 `arm-hunt` ticks, largest gap **4.5 min**, none above the 5-min threshold, and no alert in the watchdog journal. The loop still misses only on capacity (A1 2/12).

## Measured state (2026-12-04, HB-008 — day 57)

Re-checked on **psicopompo**: the loop is healthy; the VM still does not exist. Nothing was changed.

| Check | Command | Result |
|---|---|---|
| Timer armed | `systemctl is-active hl-arm-hunt.timer` | `active`; last fire 19:00:45, next 19:02:45 |
| Cadence | `/var/log/arm-hunt.log`, 4,056 ticks, 2026-11-29 00:41 → 12-04 19:00 | median gap **2.05 min**, **0** gaps > 5 min, ~700 ticks/day |
| Outcome | `rg -ci 'no capacity\|sem capacidade' /var/log/arm-hunt.log` | **4,053 / 4,056** capacity misses; 3 transient; **0** `429` |
| Captured? | `oci compute instance list --compartment-id <tenancy>` | only `ybyra` and `ybytu` (`E2.1.Micro`, RUNNING) — **no `ybytyra`** |
| Sentinel | `ls /var/lib/arm-hunt/` | empty — no `done`, no `verify` |

The log begins on 2026-11-29 because `/etc/logrotate.d/arm-hunt` is `weekly … copytruncate`: the 4,056
ticks are one rotation, not the lifetime. The deployed script was rewritten on 2026-12-04 and now
logs the capacity miss in English (`no capacity (A1 2/12)`), while the older lines are
`sem capacidade` — that is why the check above matches both spellings; a `sem capacidade`-only
count stops growing from that date. Since the 2026-10-29 count (14,615 ticks) the loop has added
roughly **25,000** more attempts at ~700/day — 36 days with **zero** capacity windows for A1
2 OCPU/12 GB in `SA-SAOPAULO-1-AD-1`. The host itself is not the variable: psicopompo rebooted twice
on 2026-12-03 (19:18, 20:43) and the cadence shows no gap over 5 min.

**What is left is a decision, not a defect.** Three owner calls, mutually exclusive:

1. **Keep insisting on 2 OCPU/12 GB** (status quo — 57 days, no window).
2. **Accept a fallback shape** (1 OCPU/6 GB): better availability odds, but it consumes the Always Free
   A1 slot and reverses the 2026-10-29 decision, so it needs an explicit order — the loop has no
   smaller-shape path by design.
3. **Upgrade to PAYG** (card, ~US$100 pre-auth, no documented capacity gain) **or stop the loop** and
   free the timer.

The "idle reclamation / needs real work" caveat stays **moot** until an instance exists.

## See Also

- [`guides/oracle-oci-cli.md`](oracle-oci-cli.md) — OCI CLI operations and quota limits
- [`guides/oci-shrink-boot-volume.md`](oci-shrink-boot-volume.md) — Storage reallocation runbook
