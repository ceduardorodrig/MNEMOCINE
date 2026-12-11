---
tags: [homelab, network, dns, tailscale]
---

# DNS

Domain name resolution architecture across the homelab ecosystem.

> **Whole-fleet consistency audit (2026-10-13):** the per-host resolver topology, the
> libc-vs-resolved filtering test, the unification **and its implementation** live in
> [`../guides/dns-consistency-map.md`](../guides/dns-consistency-map.md). Since **2026-10-13**
> all five reachable hosts run the **same** host-resolver topology: `systemd-resolved` in
> **stub mode** + Tailscale on the **`systemd-resolved`** backend. `kururu` is still unmapped
> (administrative path restored 2026-11-03, HB-060 resolved — see the map §4.2).

> **Invariant (2026-10-13; role corrected 2026-12-04) — this is an invariant, not a preference.**
> Every tailnet device MUST keep resolving through the tailnet's own resolvers (`100.100.100.100`
> MagicDNS → Pi-hole on `kavure`; AdGuard on `ybytu` is configured as the second address of the same
> MagicDNS but, measured **2026-12-06**, it answers 50–100 ms behind Pi-hole (200–264 ms against
> 144–196 ms on cold names) and the reply a client consumes is Pi-hole's — see
> [Who resolves what](#who-resolves-what-measured-2026-12-04)). A change that could cut that path —
> an **ACL**, **UFW**, a **resolver's bind**, or the **AdGuard/Pi-hole containers** — is a
> **regression**: verify it live and keep the ACL `tests`
> pinning `100.124.146.77:53` and `100.115.253.109:53` (grant **8**; evidence in
> [`../guides/acl-lockout-audit.md`](../guides/acl-lockout-audit.md) §4.1/§5b). The whole-fleet map
> is [`../guides/dns-consistency-map.md`](../guides/dns-consistency-map.md); the rule is also
> written for agents in
> [`../../governance/multi-agent-workflow.md`](../../governance/multi-agent-workflow.md).

## Overview

Two DNS servers are wired into the tailnet. **One of them answers.**

```mermaid
graph TB
    subgraph clients[Tailnet Clients]
        psicopompo[psicopompo<br>100.82.51.112]
        kuaray[kuaray<br>100.94.209.99]
        kavure[kavure<br>100.124.146.77]
        desktop[Windows Desktop<br>100.72.116.114]
        mobile[Smartphones / IoT]
    end

    quad100[MagicDNS<br>100.100.100.100]

    subgraph resolvers[DNS servers]
        pihole[Pi-hole :53<br>kavure · 144–196 ms cold<br>ANSWERS]
        adguard[AdGuard Home :53<br>ybytu · ~76 ms RTT<br>200–264 ms cold · discarded]
    end

    subgraph egress[Egress Layer — Upstream Internet Resolution]
        unbound[Local recursive unbound 127.0.0.1:5053<br>DNSSEC · kavure]
        roots[Root / TLD / Authoritative nameservers<br>Direct recursion, no third-party upstream]
        dot[AdGuard DoT fallback (ybytu only)<br>Quad9 9.9.9.9 · Cloudflare 1.1.1.1]
    end

    psicopompo --> quad100
    kuaray --> quad100
    kavure --> quad100
    desktop --> quad100
    mobile --> quad100

    quad100 -->|"copy 1 — answers in 144-196 ms cold"| pihole
    quad100 -.->|"copy 2 — 50-100 ms behind, discarded"| adguard

    pihole -->|"127.0.0.1#5053"| unbound
    unbound --> roots

    adguard -->|"tcp://100.124.146.77:5053"| unbound
    adguard -.->|"fires on ~48% of exchanges"| dot
```

## Who resolves what (measured 2026-12-04)

Every device reaches DNS by one path, and one server produces the answer that is consumed. The table
below is the verdict; the proof column names the file or command it rests on.

| Client | Learns its resolver from | Query goes to | Proof |
|---|---|---|---|
| psicopompo, kuaray, kavure, ybyra | `systemd-resolved` stub; global `9.9.9.9#dns.quad9.net 1.1.1.1#cloudflare-dns.com`, and on `tailscale0` `100.100.100.100` with the `~.` routing domain — so the tailnet link is the **default route** and Quad9/Cloudflare is only the fallback used if `tailscale0` goes away | `100.100.100.100` → Pi-hole `100.124.146.77:53` → `unbound 127.0.0.1:5053` | `resolvectl status` and `resolvectl status tailscale0` on each host, 2026-12-04 20:2x −03: `DNS Servers: 100.100.100.100 fd7a:115c:a1e0::53`, `DNS Domain: chimaera-heptatonic.ts.net ~.` |
| ybytu | same stub + tailnet backend | same | `resolvectl status` on ybytu |
| any tailnet device, phones included | Tailscale `--accept-dns=true` → MagicDNS | `100.100.100.100`, which forwards **two copies**: one to Pi-hole, one to AdGuard | `tailscale dns status` on psicopompo lists *Resolvers (in preference order): 100.115.253.109, 100.124.146.77* |
| LAN / IoT (`192.168.3.0/24`) | DHCP from the router `192.168.3.1`, which hands out itself | the router — **unfiltered** | `dig @192.168.3.1 doubleclick.net` returns the real IP (`dns-architecture.md` §4.3) |
| containers on ybytu | docker embedded DNS → host | AdGuard → `tcp://100.124.146.77:5053` | `querylog.json`, client field |

**AdGuard receives every query; the client keeps Pi-hole's answer — by 50–100 ms, not by 100×.**
The mechanism and the timing are two separate claims, measured separately; only one of them survived a
re-measurement.

*Mechanism — proven.* On **2026-12-04** a `tcpdump -i any "udp port 53"` on ybytu, while psicopompo
sent 8 unique names through `100.100.100.100`, showed each name arriving on `tailscale0` as
`100.82.51.112.x > 100.115.253.109.53` and then SNAT'd as `172.22.0.1.x > 172.22.0.2.53`. The
coordination server really does query both resolvers: a duplicate is sent, its reply discarded.
Re-checked **2026-12-06**: the same names appear in AdGuard's querylog **in the same second** the
client sent them, upstream `tcp://100.124.146.77:5053`, `Elapsed` **191–197 ms** — AdGuard does the
work on a query whose answer it never delivers.

*Timing — re-measured 2026-12-06, and the old story does not reproduce.* `dig +time=4 +tries=1`, four
disjoint cold names per resolver, one `dig` per name:

| Resolver | Cold, 4 names | Cached |
|---|---|---|
| Pi-hole `100.124.146.77` | 144 / 145 / 145 / 196 ms | 0–1 ms |
| AdGuard `100.115.253.109` | 200 / 215 / 252 / 264 ms | 19–41 ms |
| MagicDNS `100.100.100.100` | 144 / 145 / 197 / 200 ms | — |

The copies are **50–100 ms apart**. The names are disjoint, so this is a distribution, not a pairing:
every Pi-hole cold time lies below every AdGuard cold time, and MagicDNS's cold answers (144–200 ms)
sit in Pi-hole's band, which is what makes the client's reply Pi-hole's. The `2 ms vs 200–484 ms` /
`~100×` figure this section carried until 2026-12-06 compared a **Pi-hole cache hit** against a cold,
load-starved AdGuard: the `1 ms` was a cached answer, never a tailnet round trip.

*Not proven.* Which reply the client's OS actually consumes was not captured on 2026-12-06 — that
needs a client-side capture (or a querylog read the measurement did not have). It rests on the
2026-12-04 packet capture plus the ordering above. Nor does anything here prove the race is *fair*:
AdGuard answered last on every cold name measured.

**Therefore "two resolvers serve the fleet" is false as an operational claim.** Both are queried; one
answers, and the second spends a full recursive round trip on a reply nobody reads — on a 2-vCPU host
that ran at load 2.9–15 (1 min) and 20.8 (15 min) on 2026-12-04 (`uptime` on ybytu). The margin is
50–100 ms, not two orders of magnitude, and tens of milliseconds is enough to decide it. The "race"
exists; its outcome is fixed.

> [!warning] Why AdGuard's log looks like it has a single client — and why that reading is wrong
> AdGuard is published through docker-proxy (`ss -lntup` on ybytu: `docker-proxy` on
> `100.115.253.109:53`), and the userland proxy rewrites the source address. All **324,027** remote
> entries in `querylog.json` read `172.22.0.1` — the docker bridge gateway — plus 7,420 from
> `127.0.0.1` and 6,396 from `100.115.253.109` (ybytu itself). **No tailnet IP appears, ever.**
> That is not one client: it is every client, anonymised by SNAT. Client attribution in AdGuard's
> log is unusable, and "only the probe consumes AdGuard" is the artifact of reading that field
> literally — the probe is the only consumer that can be *identified*, not the only one that exists.

**No Pi-hole without a container.** `systemctl | rg pihole` returns nothing on every host, which is
true and misleading: Pi-hole runs as the Docker container `pihole` on kavure (`network_mode: host`,
`pihole-FTL` bound to `100.124.146.77:53` and `127.0.0.1:53`; `docker ps` on kavure). It is a
container, not a unit.

### AdGuard's upstream: one server, and half the exchanges fail

| Setting | Measured value | Source |
|---|---|---|
| `upstream_dns` | `tcp://100.124.146.77:5053` — **one** server, kavure's unbound over TCP | `AdGuardHome.yaml`, docker volume `adguard_conf` |
| `upstream_mode` | `load_balance` | idem — with a single upstream there is nothing to balance |
| `fallback_dns` | `tls://9.9.9.9`, `tls://1.1.1.1` | idem |
| `upstream_timeout` | `1s` | idem |
| upstream failures | **609 of 1,277** dnsproxy lines in 60 min (**47.7%**, 2026-12-04), every one naming the kavure upstream: `dial tcp 100.124.146.77:5053: i/o timeout` / `read tcp … i/o timeout` | `docker logs --since 60m adguardhome` |
| upstream failures, re-checked | **30** `i/o timeout` lines in 30 min (2026-12-06), all naming `tcp://100.124.146.77:5053` — the path still times out while unbound answers Pi-hole normally | `docker logs --since 30m adguardhome` |
| fallback actually in use | querylog entries answered by `"Upstream":"tls://1.1.1.1:853"` — the fallback is not rare, it carries a large share of answers | `querylog.json` |
| container health | `unhealthy, fails=4` recorded earlier the same evening; `healthy, fails=0` at 23:17–23:29 −03 with five consecutive `exit=0` checks | `docker inspect adguardhome` |

Two consequences that matter more than the health label:

- **The DoT fallback works and is not idle.** Outbound 853 from ybytu is reachable and AdGuard uses
  it: production log lines carry `"Upstream":"tls://1.1.1.1:853"`. The earlier reading "port 853 is
  not published, connection refused" confused two directions — what is not published is an **inbound**
  853 listener (AdGuard consumes DoT, it does not serve it). The consequence is the opposite of the
  one feared: the fallback is not a rare event, so a large slice of the fleet's DNS is answered by
  Cloudflare/Quad9 at 1–2 s instead of by the local recursor.
- **The container healthcheck cannot see this.** It runs `nslookup example.com 127.0.0.1` every 60 s,
  10 s timeout, 3 retries (`docker inspect .Config.Healthcheck`). `example.com` is permanently in
  AdGuard's cache, so the check proves the process is alive, not that its upstream works — which is
  exactly why the container reports `healthy` while 47.7% of the exchanges to kavure time out.

### Why `adguard-probe` passes while a 3 s client fails

`/usr/local/bin/adguard-probe.sh` (kavure) asks for the canary with:

```bash
answer="$(dig +time=5 +tries=2 +short "@$HOST" "$CANARY" A 2>/dev/null)"
```

`+time=5` is **per try**, `+tries=2` sends **two** tries, so the probe's budget is **10 s**, not 5.
With a 3 s budget a client gives up; the probe waits. It measures *"answered"*, not *"answered in
time"* — and on a resolver whose upstream path costs 1–2 s per cold name, those are different
questions. The 2026-11-06 corpse was caught because the canary was **not filtered**; a slow resolver
is invisible to this probe by construction.

Fix (not applied, owner decision): `+time=2 +tries=1` for a 2 s budget, and record the elapsed time
as a metric so `p95 > 1 s` alarms separately from `DOWN`.

### Historical: the dispatch benchmark (2026-10-06 / 2026-10-08) no longer holds

The 2026-12-06 re-measurement replaces two earlier claims at once. The 2026-10-06 claim that AdGuard was
an *"active parallel peer (not just failover): wins whenever AdGuard has a warm cache and Pi-hole has a
cold miss"* is **unproven, not disproven**: on 2026-10-06 the same queries did appear in both logs and
AdGuard won 8 of 25 probes at 35–92 ms, and nothing since has re-run that paired test. The 2026-12-04
claim that AdGuard answers *"200–484 ms on a cache hit, 1.2–2.4 s on DoT, against ~2 ms"* was taken on
a host at load 20.8 and **does not reproduce**: on 2026-12-06 AdGuard answered cold names in
**200–264 ms** and served its cache in **19–41 ms**, against Pi-hole's **144–196 ms** cold and
**0–1 ms** cached (`dig +time=4 +tries=1`, four disjoint names each). What changed is not the dispatch —
the two resolvers are simply 50–100 ms apart, so the race is decided by tens of milliseconds and
AdGuard loses it because it is the copy *behind*, not because it is 100× slower.

**Query volumes (2026-12-04):** Pi-hole **4,869 queries in the last hour** (`sqlite3 -readonly
pihole-FTL.db`, `timestamp > now-3600`); unbound `total.num.queries=3390`,
`cachehits=2414`, `recursivereplies=973` (`unbound-control stats_noreset`). AdGuard's volume is not
comparable: its log counts the same queries under a single SNAT address, so its "traffic" is the
fleet's traffic, not its own share.

## Egress Layer — Local Recursive Unbound (2026-10-08)

The **filter layer** (Pi-hole / AdGuard) decides what to block; the **egress layer** decides who inspects the query.
Since **2026-10-08**, egress from kavure is native `unbound` (listening on port 5053) and it is **purely recursive**: it walks root → TLD → authoritative itself and validates DNSSEC, with **no third-party upstream**. A `forward-zone: "."` with DoT to Quad9/Cloudflare plus `forward-first: yes` existed for a few hours on **2026-12-04** (HB-118) and was **reverted the same day by owner decision** — this recursion *is* the homelab's DNS; public resolvers are fallback only, and that fallback does not live inside `unbound`. See [HB-118 — recursion restored](#hb-118--recursion-restored-2026-12-04):

| Resolver | Egress Mode | ISP Visibility | Third-Party Upstream Visibility |
|---|---|---|---|
| Pi-hole (kavure) | Local `unbound` → **pure recursion** (root/TLD/authoritative, DNSSEC validated) · no `forward-zone` | Partial — authoritative lookups and the names resolved are visible in cleartext (UDP/53) to the transit ISP | ✅ None at steady state — no third-party resolver receives the queries |
| AdGuard (ybytu) | `tcp://100.124.146.77:5053` → **the same kavure recursive unbound instance** · own fallback `tls://9.9.9.9` / `tls://1.1.1.1` (DoT) when that path fails | Partial (same transit path) | ⚠️ **Not "only during a real fallback" (measured 2026-12-04): the fallback carries ~48% of exchanges** — 609/1,277 failed to the kavure upstream in 60 min and answers with `"Upstream":"tls://1.1.1.1:853"` appear in the querylog. At steady state a large share of AdGuard's answers leave for Quad9/Cloudflare |
| Hosts (systemd-resolved) | Global fallback `9.9.9.9` / `1.1.1.1` with `DNSOverTLS=opportunistic` | ✅ Encrypted when active | Partial (DoT upstream inspection) |

> **Where the fallback lives (owner decision, 2026-12-04):** **not inside `unbound`.** `unbound` 1.19.2 has no "recursion primary, forwarder on failure" mode, and `forward-first: yes` is its inverse — *forward first, recurse only on SERVFAIL* ([unbound.conf(5)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html)). The fallback lives in the two filters in front: **AdGuard on ybytu** already holds its own DoT (`tls://9.9.9.9` / `tls://1.1.1.1`), and **Pi-hole** keeps its own upstream list. If a fallback *inside* `unbound` is ever wanted, the answer is a dispatcher in front of it (dnsdist or stubby) that probes and switches — recorded here as an option, deliberately not implemented.
>
> **Correction to this paragraph (2026-12-04).** The "the fallback only fires when kavure stops answering" framing was a design intention, not a measurement. Measured the same evening: the DoT fallback answers a **large share of AdGuard's traffic while kavure is up** — 609 of 1,277 exchanges to `tcp://100.124.146.77:5053` failed in 60 min (47.7%) and the querylog shows answers with `"Upstream":"tls://1.1.1.1:853"`. A fallback that fires on half the traffic is not a fallback; it is a second primary that nobody chose.

> **Architecture decision 2026-10-08:**  
> The previous anonymized chain (Anonymized DNSCrypt routing through US-East CryptoStorm relays) introduced **353 ms cold latency** per query due to transatlantic round-trips with **no South American relay nodes available**, severely degrading interactive browsing responsiveness.  
> Chosen design: **fluent browsing latency prioritized over absolute anonymity**. Unbound eliminates all commercial upstream resolvers (self-hosted recursion with native DNSSEC validation) while accepting generic authoritative lookups visible to the ISP. Detailed benchmark data and image comparisons: [`services/unbound.md`](../services/unbound.md).

> **Fleet parity (2026-10-13):** the *Hosts (systemd-resolved)* row above is now true for **every**
> reachable host. `ybyra` previously had an **empty** `[Resolve]` (no `DNS=`, no `DNSOverTLS=`) and
> resolved only via `tailscale0` + Oracle metadata DNS; the canonical fallback was added. `ybytu`
> was moved off its parallel `direct` topology (AdGuard on `0.0.0.0:53`) onto the fleet standard
> (`systemd-resolved` stub + tailnet backend) — full evidence in
> [`../guides/dns-consistency-map.md`](../guides/dns-consistency-map.md) §4.1.

### HB-118 — recursion restored (2026-12-04)

For a few hours on **2026-12-04**, `kavure`'s `unbound` carried a `forward-zone: "."` pointing at DoT forwarders (Quad9 `9.9.9.10#dns10.quad9.net` and Cloudflare `1.1.1.1#cloudflare-dns.com`, port 853) plus a `tls-cert-bundle` to validate their certificates. It was introduced as a "DoT fallback" for a broken recursive path, but the directive used was `forward-first: yes`, which is **not** "recursion first": per [unbound.conf(5)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html), the query goes **to the forwarder first** and `unbound` recurses **only if the forwarder answers SERVFAIL**. The steady state therefore moved to third parties — every query left for Quad9/Cloudflare, and the homelab stopped running its own DNS.

**Owner decision (2026-12-04):** `unbound` recursion **is** the homelab's DNS; public resolvers are fallback only. The forward-zone was reverted the same day and the instance is purely recursive again.

**How it was reverted (surgical, not a file overwrite):** the current file was first saved as `mnemocine.conf.bad-hb118-forwardfirst`, then a `patch` removed exactly two things — the `tls-cert-bundle` line with its comment, and the `HB-118` footer block with the `forward-zone` it declared. `unbound-checkconf` reported `no errors`, and the service was **restarted** (not reloaded: a `tls-cert-bundle` change builds its TLS context only at process start, see the gotcha below). The resulting config is functionally identical to `mnemocine.conf.bak-20261204-hb118` — `diff` of the non-comment lines is empty (49 lines on both sides).

The block that was removed, kept here as the record of what not to reintroduce:

```yaml
server:
    tls-cert-bundle: "/etc/ssl/certs/ca-certificates.crt"
forward-zone:
    name: "."
    forward-tls-upstream: yes
    forward-first: yes          # forward FIRST; recursion only on SERVFAIL
    forward-addr: 9.9.9.10@853#dns10.quad9.net
    forward-addr: 1.1.1.1@853#cloudflare-dns.com
```

**Measured limitation of the experiment (kavure, 2026-12-04):** with both forwarders temporarily pointed at a blackhole (`192.0.2.1`/`192.0.2.2@853`), `forward-first: yes` did **not** rescue the query — a cold `dig @127.0.0.1 -p 5053 <random>.iana.org A +time=50` timed out at the full **50 s** client limit and the `hl-dns-watchdog.timer` restarted `unbound`; SERVFAIL-based fallback is real per the man page, but unreachable/blackholed forwarders **hang**. So the mechanism did not even buy the resilience it was added for, while it did move every query to a third party.

Validation and proof on `kavure` after the revert (2026-12-04 19:33 −03):

```bash
unbound-checkconf /etc/unbound/unbound.conf      # no errors
systemctl restart unbound                        # restart, not reload (tls-cert-bundle history)
unbound-control list_forwards                    # empty → no forward-zone at all
dig @127.0.0.1 -p 5053 example.com +short        # 172.66.147.243 / 104.20.23.154
dig @127.0.0.1 -p 5053 example.com +dnssec | rg 'status:|flags:'   # NOERROR / qr rd ra ad
unbound-control stats_noreset | rg 'num.quer|cachehits|recursivereplies'
ss -tnp | rg ':853'                              # empty → no DoT session to any third party
```

**Evidence (2026-12-04 19:33 −03, immediately after the restart):** `list_forwards` printed nothing; `example.com` → `172.66.147.243` / `104.20.23.154`; flags `qr rd ra ad`; a cold random label under `iana.org` answered `NXDOMAIN` in **233 ms** (real recursion, no forwarder); `total.num.queries=3` / `cachehits=1` / `recursivereplies=2`; `ss -tnp | rg ':853'` returned no socket; `unbound-control get_option tls-cert-bundle` returned empty. Chain intact: `dig @100.124.146.77 example.com` → `104.20.23.154` / `172.66.147.243` (Pi-hole, kavure).

> **Operational gotcha (measured 2026-12-04, kept):** while the DoT block was live, a `unbound-control reload` after a `tls-cert-bundle` edit left **every** handshake failing (`ssl handshake failed … certificate verify failed`, 116 events in 40 s, clients timing out); the TLS context is built at process start, so only `systemctl restart unbound` fixed it. With the block gone the option is unused, but the rule stands: **any** `tls-cert-bundle` change needs a restart, not a reload.

Rollback (back to the rejected state, deliberately documented so it is not repeated by accident): `cp -a /etc/unbound/unbound.conf.d/mnemocine.conf.bad-hb118-forwardfirst /etc/unbound/unbound.conf.d/mnemocine.conf && systemctl restart unbound`.

### Resilience & Failover Proofs (Re-verified 2026-10-08)

| Simulated Failure Scenario | System Behavior & Measured Result |
|---|---|
| **kavure `unbound` daemon stopped (2026-10-08)** | Queries forwarded via `100.100.100.100` resolved cleanly in **131 / 87 ms** (immediate TCP RST triggers instant DoT fallback) → **zero internet outage**. Unbound restored and normalized ✅ |
| **Residential WAN drop / Kavure packet blackhole (2026-10-15)** | With `upstream_timeout: 1s` + `autoheal: "false"` on ybytu, AdGuard ceases dialing after 1s and degrades to DoT. The 2026-10-15 figure was **~95–245 ms**; the 2026-12-04 measurement of the same path is **1.2–2.4 s** per cold name (`querylog.json`, `Elapsed` field on `tls://1.1.1.1:853` answers) — re-measure before relying on the old number |
| kavure `dnscrypt-proxy` stopped (historical test 2026-10-06) | Pi-hole stopped responding; tailnet queries via `100.100.100.100` continued resolving within 60 ms via AdGuard DoT fallback → zero outage |
| ybytu `dnscrypt-proxy` stopped | AdGuard degraded gracefully to secondary fallback within ~197 ms |
| **kavure forwarders blackholed (`192.0.2.1/2@853`, HB-118 test 2026-12-04 — experiment reverted)** | `forward-first: yes` did **not** fall back on unreachable forwarders: cold `dig` timed out at the **50 s** client limit and `hl-dns-watchdog.timer` restarted `unbound` instead. Recursion fallback is SERVFAIL-only, which is why the forward-zone was removed — see [HB-118](#hb-118--recursion-restored-2026-12-04) |
| Pi-hole configured with `strict-order` + flat upstream fallback | **Failed to failover** (6 consecutive upstream timeouts) → architecture permanently rejected |

> **Key Architectural Insight (restated 2026-12-04):**  
> What this environment has is **not** redundancy through a parallel race. It is one resolver (Pi-hole → unbound on kavure) plus a second server that receives the duplicate copy and answers 50–100 ms too late to be used (AdGuard on ybytu, 200–264 ms cold against Pi-hole's 144–196 ms, both 2026-12-06). Real redundancy here means a second path with a *different* upstream; AdGuard has the same upstream as Pi-hole plus a DoT fallback that already carries ~48% of its exchanges. Flat fallbacks inside Pi-hole either **leak unfiltered queries** (without `strict-order`) or **hang during outages** (with `strict-order`) — still true.

## Three-Tier Caching Architecture (Measured 2026-10-07, Tuned 2026-10-08)

| Tier | Host Node | Allocation / Settings | Operational Status |
|---|---|---|---|
| **unbound** | kavure | `msg-cache 128m` · `rrset-cache 256m` · `key-cache 64m` · `neg-cache 16m` · `prefetch: yes` + `prefetch-key: yes` + `serve-expired: yes` (24h TTL tolerance, v2 tuning) · 2 threads | Succeeded the historical dnscrypt cache on 2026-10-08; metrics monitored via `unbound-control stats_noreset` (⚠️ running `stats` without `noreset` resets internal counters; watchdog logs telemetry every 2 minutes) |
| **Pi-hole (FTL)** | kavure | `dns.cache.size = 10000` · `optimizer = 3600` (serve-stale) | **0 evictions** across 22,422 insertions · **~82% hit rate** (33,312 hits / 7,516 misses) |
| **AdGuard** | ybytu | `cache_size = 4194304` (4 MiB default) · `cache_ttl_min/max = 0` (preserves upstream TTL) · `cache_optimistic` on | Container `healthy` while **47.7% of upstream exchanges fail** (2026-12-04) — the cache hides it |

**Available memory headroom:** kavure has ~6.3 GB free RAM, and both DNS resolvers combined consume less than 60 MB RSS. However, official [Pi-hole FTL documentation](https://docs.pi-hole.net/ftldns/dns-cache) explicitly notes: *"there is no benefit in increasing this number unless cache evictions are greater than zero"* — and lookup hash efficiency degrades beyond 10,000 entries. Since evictions remain at **zero**, Pi-hole cache allocation is optimal. AdGuard cache remains conservatively sized due to ybytu's constrained memory footprint (~270 MB free).

> To inspect active Pi-hole cache metrics on kavure at any time:  
> `dig +short chaos txt {cachesize,insertions,evictions,hits,misses}.bind @127.0.0.1`

## Node Profiles

### Psicopompo
| Component | Configuration |
|---|---|
| Local Resolver | systemd-resolved (`stub` mode → `/run/systemd/resolve/stub-resolv.conf`) |
| Tailnet DNS | `100.100.100.100` (Quad100) — scope `~.` (default routing domain) |
| Fallback | Quad9 `9.9.9.9` → Cloudflare `1.1.1.1` (Opportunistic DoT, **no Google DNS**) — active only if Tailscale drops |

> **NetworkManager Integration Fix (2026-09-21):**  
> NetworkManager was configured with `dns=systemd-resolved` (under `[main]` in `/etc/NetworkManager/NetworkManager.conf`) and `/etc/resolv.conf` was established as a direct symlink to the systemd-resolved stub file. This resolved the Tailscale `tailscale.com/s/resolve-nm` routing alert and enabled reliable MagicDNS resolution (`*.chimaera-heptatonic.ts.net` resolves via `100.100.100.100`).

### Kavure
| Component | Configuration |
|---|---|
| Server Software | **Pi-hole** (Docker container `pihole`, `network_mode: host`, bound exclusively to `tailscale0`) |
| Service Ports | Port `53` (DNS) · Admin console `http://100.124.146.77/admin` |
| Upstream Target | `127.0.0.1#5053` → **local recursive unbound instance** (DNSSEC enabled since 2026-10-08 — [`services/unbound.md`](../services/unbound.md)) |
| Operational Role | **The resolver that answers**: Pi-hole is the copy MagicDNS consumes, because it is the first to answer — 144–196 ms cold, cached 0–1 ms (`dig +time=4 +tries=1`, 2026-12-06; see *Who resolves what* above). Not "one of two peers" |

### Ybytu
| Component | Configuration |
|---|---|
| Server Software | **AdGuard Home** (Docker container `adguardhome`) |
| Service Ports | DNS `53` — **published on the tailnet IP (`100.115.253.109:53`) + loopback (`127.0.0.1:53`) only** since 2026-10-13 (was `0.0.0.0:53`, which blocked the stub); Admin console `http://ybytu.chimaera-heptatonic.ts.net:3000` |
| Upstream Target | `tcp://100.124.146.77:5053` → **kavure recursive unbound endpoint** · DoT fallback `tls://9.9.9.9` / `tls://1.1.1.1` |
| Operational Role | **Second MagicDNS address; receives every query and answers 50–100 ms after the client has already been served** (200–264 ms cold against Pi-hole's 144–196 ms, 2026-12-06). Its distinct value is the DoT fallback, which today fires on ~48% of exchanges — see *Who resolves what* |
| Host Resolver | **`systemd-resolved` stub** (`/etc/resolv.conf` → `stub-resolv.conf`, `127.0.0.53`) + Tailscale **`systemd-resolved`** backend; global fallback `9.9.9.9`/`1.1.1.1` with `DNSOverTLS=opportunistic` |
| Memory Tuning | Memory limit 954 MB RAM — querylog set to `7d` retention with `size_memory: 200` since 2026-10-06 (preventing past 4 GB OOM issues) |

### Kuaray
| Component | Configuration |
|---|---|
| Resolver | **`systemd-resolved` stub** (`/etc/resolv.conf` → `stub-resolv.conf`) + Tailscale **`systemd-resolved`** backend (`100.100.100.100`, `~.`); global fallback `9.9.9.9`/`1.1.1.1` (`DNSOverTLS=opportunistic`) |
| Local DNS Server | **None** — Pi-hole was historically hosted on this node and migrated to kavure on 2026-08-09 |

### Ybyra
| Component | Configuration |
|---|---|
| Resolver | **`systemd-resolved` stub** (`/etc/resolv.conf` → `stub-resolv.conf`) + Tailscale **`systemd-resolved`** backend (`100.100.100.100`, `~.`); Oracle Metadata DNS (`169.254.169.254`, domain `vcn…oraclevcn.com`) |
| Global Fallback | `9.9.9.9` / `1.1.1.1` with `DNSOverTLS=opportunistic` — **added 2026-10-13** (the `[Resolve]` section was empty) |
| Local DNS Server | None |

> **MagicDNS Route Fix (2026-09-21):**  
> `tailscale set --accept-dns=true` was previously defaulting to `CorpDNS: false` (preventing MagicDNS injection into systemd-resolved, causing `getent` lookups to fail despite working `dig @100.100.100.100` tests). After enabling CorpDNS: `resolvectl status tailscale0` reports `Current Scopes: DNS` with `DNS Domain: chimaera-heptatonic.ts.net`, restoring local hostname resolution.

### Kururu
| Component | Configuration |
|---|---|
| Resolver | **Mapped 2026-11-03** (HB-060 resolved) — L3-reachable (`tailscale ping` OK) and reachable over SSH with the dedicated automation key; the passphrase-protected personal key from the earlier audit is no longer the only credential. It is **Alpine/musl with no systemd**, so the stub recipe does **not** apply verbatim; the applied target is `CorpDNS=true` + a non-trampled `/etc/resolv.conf`. See [`../guides/dns-consistency-map.md`](../guides/dns-consistency-map.md) §4.2 |

## Domain Namespace Routing

| Domain Namespace | Handled By |
|---|---|
| `*.chimaera-heptatonic.ts.net` | Tailscale MagicDNS — **and only MagicDNS**. A direct query to Pi-hole returns the *public Funnel* records (`199.38.181.54` / `209.177.145.137`, 498 ms cold) instead of `100.124.146.77` (1 ms); see the warning below |
| `ybytuvcn.oraclevcn.com` | Oracle VCN Internal DNS |
| `ybyravcn.oraclevcn.com` | Oracle VCN Internal DNS |
| Local LAN Hostnames | Pi-hole (kavure); AdGuard (ybytu) answers the same names and its reply is discarded |
| Public Internet Domains | Upstream authority reached by kavure's recursor; AdGuard's copy of the same query is answered 50–100 ms later (200–264 ms vs 144–196 ms cold, 2026-12-06) and discarded |
| LAN / IoT clients | the router `192.168.3.1` — neither Pi-hole nor AdGuard, **unfiltered** |

> [!warning] Pi-hole does not honour the `ts.net` split route — it leaks public Funnel records
> Measured **2026-12-06**: `dig A kavure.chimaera-heptatonic.ts.net` returns `100.124.146.77` from
> MagicDNS (`100.100.100.100`, 1 ms) but **`199.38.181.54` + `209.177.145.137` from Pi-hole**
> (`@100.124.146.77`, 498 ms cold) — the public Funnel addresses. MagicDNS answers tailnet names
> itself; the split route lives in Tailscale, not in the filter, and whatever is asked of Pi-hole
> directly is resolved from public DNS. So "`*.ts.net` → MagicDNS" is true of the *MagicDNS* path and
> false of the resolver path: any client that queries Pi-hole for a tailnet name gets the internet-facing
> address, and a 498 ms cold answer on top of it. Re-checked live on 2026-12-06 17:17 −03 (cached run:
> same two A records from Pi-hole, single `100.124.146.77` from MagicDNS).

## Resolver Parity Verification Commands

```bash
# Parity = both resolvers answer a real record. Two rules, both measured 2026-12-06 (17:17 −03):
#   1. The canary must RESOLVE (the names in the loop below do). The earlier version of this check
#      compared two block pages, because the name it used, `ge.globo.com`, is on both deny lists
#      and answers 0.0.0.0 from Pi-hole, AdGuard *and* MagicDNS.
#   2. Do NOT compare the exact address: these names are CDN/anycast. The same minute, A for
#      www.google.com was 142.251.154.119 / 142.251.156.119 / 142.251.152.119 from Pi-hole /
#      AdGuard / MagicDNS, and `example.com` answered 172.66.147.243 on both filters vs
#      104.20.23.154 on MagicDNS at 17:17 — then 104.20.23.154 on all three minutes later.
#      A swapped record and a rotated CDN answer look identical to a string comparison.
for d in example.com wikipedia.org www.google.com; do
  printf '%-22s pihole=%-16s adguard=%-16s\n' "$d" \
    "$(dig +time=2 +tries=1 +short A "$d" @100.124.146.77 | head -1)" \
    "$(dig +time=2 +tries=1 +short A "$d" @100.115.253.109 | head -1)"
done
# PASS = a public address in both columns. `0.0.0.0` or empty on both is a block, not parity.
# FILTER parity is the opposite test and needs a blocked name on purpose — T7 in
# dns-architecture.md §6: `dig +short A doubleclick.net @<each>` must give 0.0.0.0 on both.
# No single name proves both properties; that is why the old one-name check proved neither.

# Audit which resolver recently processed local queries:
ssh root@100.124.146.77 "sqlite3 /srv/data/pihole/etc-pihole/pihole-FTL.db \
  \"SELECT domain,client,status FROM queries ORDER BY timestamp DESC LIMIT 10;\""

# Measure who actually receives the duplicate copy (ybytu, 2026-12-04 method):
#   ssh root@100.115.253.109 'tcpdump -nni any "udp port 53"'
#   dig +time=2 +tries=1 @100.100.100.100 <unique-name>   # from another host
# Expect: <peer>.x > 100.115.253.109.53 on tailscale0, then SNAT 172.22.0.1.x > 172.22.0.2.53
# Do NOT read the client IP from AdGuard's querylog: docker-proxy rewrites it to 172.22.0.1.
```

## Useful Operational Commands

```bash
# Query active name resolution status for a given service:
resolvectl query servico.chimaera-heptatonic.ts.net

# Inspect configured DNS nameservers:
resolvectl status
tailscale dns status

# Test resolution directly against specific endpoints:
dig @100.100.100.100 google.com        # Quad100 (Tailscale forwarder)
dig @100.124.146.77 google.com         # Pi-hole (kavure)
dig @100.115.253.109 google.com        # AdGuard (ybytu)
```
