---
tags: [homelab, network, dns, decision]
date: 2026-12-04
author: Hermes Agent
aliases: [DNS architecture decision]
---

# DNS architecture: one resolver answers, the second is a duplicate copy

> [!summary] For the owner
> Resolution has **one recursor** (unbound on kavure, no `forward-zone`) and, on paper, **two filters**
> (Pi-hole on kavure, AdGuard on ybytu). Measured 2026-12-04, latency **re-measured 2026-12-06**: **only
> Pi-hole answers**. AdGuard receives every query — MagicDNS does dispatch both copies — and replies
> **50–100 ms later** (200–264 ms cold against Pi-hole's 144–196 ms), after the client has been served.
> It is not a peer and not a failover; it is a duplicate copy that arrives slightly late on every query.
> Its single upstream (`tcp://100.124.146.77:5053`) still times out (30 `i/o timeout` lines in 30 min,
> 2026-12-06), and the DoT fallback designed for emergencies answers a large share of its traffic.
> **Recommendation: retire AdGuard (option c)** — after proving T5 — unless the owner wants an
> out-of-domain fallback, in which case AdGuard needs its **own recursor** on ybytu (option b), not the
> current configuration. Keeping it as it is means paying 2 vCPU on the weakest host for answers nobody reads.
> The canonical client → resolver → proof table is `mnemocine/network/dns.md` § *Who resolves what*.

> [!info] How to read
> Everything marked "measured" was read from the hosts on **2026-12-04 between 19:30 and 23:30 (−03)** — the architecture analysis in the first window, the *Who resolves what* measurements (packet capture, AdGuard querylog, `dig` latencies) in the second — with the command cited in the same sentence. **Latencies and two record facts were re-measured on 2026-12-06** (§1.1); where the two dates disagree, 2026-12-06 wins and the 2026-12-04 number is kept only as history. Vendor behaviour is linked in §7. Anything I could not confirm live is marked **not verified**.

## Contents

1. [[#1. Measured state|Measured state]]
2. [[#2. The three options|The three options]]
3. [[#3. Recommendation|Recommendation]]
4. [[#4. The six variables|The six variables]]
5. [[#5. Implementation|Implementation]]
6. [[#6. Acceptance tests|Acceptance tests]]
7. [[#7. Sources|Sources]]
8. [[#8. Open decisions|Open decisions]]

## 1. Measured state

| Piece | Host | Listens on | Effective configuration | Role |
|---|---|---|---|---|
| unbound 1.19.2 | kavure | `127.0.0.1:5053/udp,tcp` + `100.124.146.77:5053/udp,tcp` | pure recursion: no `forward-zone` at all; `module-config: "validator iterator"`; `auto-trust-anchor-file`; `harden-dnssec-stripped: yes`; `prefetch` + `prefetch-key`; `serve-expired` 86400; `cache-min-ttl` absent (=0) | the fleet's only recursor |
| Pi-hole (FTL v6.9) | kavure | `100.124.146.77:53` + `127.0.0.1:53` (`network_mode: host`, `interface = "tailscale0"`, `listeningMode = "BIND"`) | `dns.upstreams = ["127.0.0.1#5053"]`; `dnssec = false`; `dns.blocking.mode = "NULL"`; cache 10,000 + `optimizer = 3600` | filter + cache, no fallback |
| AdGuard Home | ybytu | `100.115.253.109:53` + `127.0.0.1:53` (published on the tailnet IP + loopback, via docker-proxy) | `upstream_dns: tcp://100.124.146.77:5053`; `upstream_mode: load_balance`; `fallback_dns: tls://9.9.9.9, tls://1.1.1.1`; `bootstrap_dns: 9.9.9.10 …`; `upstream_timeout: 1s`; cache 4 MiB, `cache_optimistic: true`, `cache_optimistic_max_age: 12h`; `enable_dnssec: true`; `blocking_mode: default` | duplicate copy: receives every query, answers 50–100 ms later (§1.1), reply discarded |

Evidence for the table: `ss -lntup` on kavure (ports 53 and 5053, TCP and UDP) and on ybytu; `rg -n "." /etc/unbound/unbound.conf.d/mnemocine.conf`; `rg -n "upstreams|dnssec|mode =" /srv/data/pihole/etc-pihole/pihole.toml`; `AdGuardHome.yaml` read from the 2026-12-04 05:01 backup (`/mnt/BACKUP/configs-homelab/ybytu/adguard_conf/_data/`) because ybytu SSH was intermittent.

The chain, in text:

```text
                 MagicDNS 100.100.100.100  (two copies; the first answer wins)
                    │                                   │
     ┌──────────────▼───────────┐          ┌────────────▼─────────────────┐
     │ Pi-hole :53 (kavure)     │          │ AdGuard Home :53 (ybytu)     │
     │ filter + cache           │          │ answers 200-264 ms cold      │
     │ ANSWERS 144-196 ms cold  │          │ 50-100 ms behind, discarded  │
     └──────────────┬───────────┘          └───────┬──────────────┬───────┘
                    │ 127.0.0.1#5053               │ tcp://100.124│.146.77:5053
                    │                              │              │ fails ~48%
                    ▼                              ▼              ▼ of exchanges
     ┌──────────────────────────────────────────────────┐   ┌──────────────────────┐
     │ unbound 1.19.2 :5053 — recursion + DNSSEC (kavure)│   │ DoT 9.9.9.9 / 1.1.1.1│
     └──────────────────────┬───────────────────────────┘   └──────────────────────┘
                            ▼ root → TLD → authoritative
```

### 1.1 Latency, re-measured 2026-12-06

The 2026-12-04 version of this note said AdGuard replies **200–484 ms** later against **~2 ms** on
Pi-hole, "~100× slower". That does not reproduce. `dig +time=4 +tries=1`, four **disjoint cold** names
per resolver, one `dig` per name, 2026-12-06:

| Resolver | Cold, 4 names | Cached |
|---|---|---|
| Pi-hole `100.124.146.77` | 144 / 145 / 145 / 196 ms | 0–1 ms |
| AdGuard `100.115.253.109` | 200 / 215 / 252 / 264 ms | 19–41 ms |
| MagicDNS `100.100.100.100` | 144 / 145 / 197 / 200 ms | — |

The copies are **50–100 ms apart**. The names are disjoint, so this is a distribution and not a
pairing: every Pi-hole cold time lies below every AdGuard cold time, and MagicDNS's cold answers sit in
Pi-hole's band — which is why the reply the client keeps is Pi-hole's. The `2 ms` was a **cache hit**
on Pi-hole; the earlier proof read the same `1 ms` and concluded that "a 1 ms reply cannot have crossed
the tailnet", which was true and proved nothing about the race, because the 1 ms never left the machine.

**Proven by that measurement:** the two resolvers are a few tens of milliseconds apart, not two orders
of magnitude; the duplicate is processed by AdGuard (same names, same second, upstream
`tcp://100.124.146.77:5053`, `Elapsed` **191–197 ms** in its querylog); and the kavure upstream still
times out (**30** `i/o timeout` lines in 30 min).

**Not proven by it:** *which* reply the client's OS consumes — that needs a client-side capture (or the
querylog read the measurement did not have) and rests on the 2026-12-04 `tcpdump` plus the ordering
above — and the dispatch itself, which is a packet-level fact from 2026-12-04, not a latency
inference. Nothing here proves the race is fair: AdGuard answered last on every cold name measured.

> [!warning] Two record facts measured 2026-12-06, both corrections
> **Pi-hole leaks public `ts.net` records.** `dig A kavure.chimaera-heptatonic.ts.net` returns
> `100.124.146.77` from MagicDNS (1 ms) but **`199.38.181.54` / `209.177.145.137`** from Pi-hole
> (498 ms cold) — the public Funnel addresses. The `ts.net` split route lives in Tailscale, not in the
> filter, so "`*.ts.net` → MagicDNS" describes the MagicDNS path only; anything that asks Pi-hole
> directly gets the internet-facing address. Re-checked live 2026-12-06 17:17 −03 (cached run: same
> two A records from Pi-hole, one `100.124.146.77` from MagicDNS).
> **The name documented for the parity check was a block page.** §6/T7 and `dns.md` used to compare
> the two resolvers with `ge.globo.com`.
> That name is on both deny lists and returns `0.0.0.0` from Pi-hole,
> AdGuard *and* MagicDNS (2026-12-06 17:17 −03). The parity command was therefore comparing two block
> pages and proving neither filtering nor resolution. `dns.md` § *Resolver Parity Verification
> Commands* now uses names that resolve, and §6/T7 keeps `doubleclick.net` for the blocked case.

> [!warning] What is wrong today is the semantics, not the shape
> The `forward-zone` with `forward-first: yes` sent queries **first** to Quad9/Cloudflare and recursed only on SERVFAIL — the manual says exactly that: *"If a forwarded query is met with a SERVFAIL error and this option is enabled Unbound will fall back to less specific resolution"* ([unbound.conf(5)](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html), `forward-first`). And it was measured on 2026-12-04: with both forwarders blackholed, `forward-first` did **not** rescue the query — `dig` ran to the 50 s client limit and the watchdog restarted unbound (`mnemocine/network/dns.md` § *HB-118 — recursion restored*).

## 2. The three options

The question is no longer "how do we make the race fair" — it is **"does the second server earn its
keep"**. The measured state (§1, §1.1 and `dns.md` *Who resolves what*) is: AdGuard receives every query
and answers 50–100 ms after Pi-hole on every cold name measured, so no client waits for it. Three honest
options follow, each with its price and, explicitly, with what it does **not** fix.

### (a) AdGuard becomes the LAN resolver

Publish AdGuard on `192.168.3.x` and set DHCP option 6 on the router `192.168.3.1`.

- **Gains:** the LAN/IoT finally gets filtered. Today `dig @192.168.3.1 doubleclick.net` returns the
  real IP — the router hands out itself as DNS and nothing filters it (`§4.3`).
- **Costs:** one publish plus one router change; every LAN device starts resolving through ybytu.
- **Does not solve:** *it moves the filter onto the host that flaps.* The same evening ybytu ran at
  load 2.9–15 (1 min), 20.8 (15 min), with 295 MB available, and the container reported
  `unhealthy, fails=4` before returning to `healthy`. Every LAN outage becomes a DNS outage, and the
  owner's own rule — the fallback belongs outside the recursor's failure domain — is inverted.

### (b) AdGuard becomes a real tailnet secondary

The configuration already claims this: `tailscale dns status` lists both `100.115.253.109` and
`100.124.146.77`, and the packet capture confirms both receive the query. What is missing is not
configuration but **independence**: AdGuard's only upstream is kavure's own unbound, so it is inside
the failure domain it is supposed to cover.

- **Gains:** real redundancy — a second path with a *different* recursor, outside kavure's failure
  domain, and the DNSSEC trust would stay local instead of moving to Quad9.
- **Costs:** install, tune, anchor and monitor a **second unbound on ybytu** (the weakest host: 2 vCPU,
  ~295 MB free, swap in use); keep cache and blocklist parity; accept that ybytu still spends CPU
  on a copy that loses every race unless its own recursor is fast.
- **Does not solve:** docker-proxy SNAT — client attribution stays `172.22.0.1` forever, so nobody can
  tell which device is querying. It also does not remove the duplicate work, it doubles down on it.
- **Correction to the premise:** "it requires the three hosts to change resolver" is not true. The
  hosts already get both addresses through MagicDNS; nothing on kuaray, kavure or ybyra needs to change.

### (c) Retire AdGuard; unbound on kavure is the resolver

Stop the container, remove `100.115.253.109` from the tailnet DNS configuration, retire
`hl-adguard-probe`.

- **Gains:** one recursor, one validator, one failure domain. ~324k duplicate queries/day stop being
  processed on the weakest host; the ~48% DoT leakage to Quad9/Cloudflare stops; the "two filters,
  one of which is never consulted" contradiction disappears.
- **Costs:** the only server outside kavure's failure domain goes away, together with the edge filter
  for anything that still pointed at it.
- **Does not solve / loses:** on kavure's death, resolution falls back to each host's own
  `9.9.9.9`/`1.1.1.1` (already configured on all of them). Whether `systemd-resolved` actually uses
  them with `~.` on `tailscale0` is **not verified** — it is T5 in §6 and must be run **before** the
  container is removed.

| | (a) LAN resolver | (b) real secondary | (c) retire |
|---|---|---|---|
| Filter covers the LAN | ✅ | ❌ | ❌ |
| Survives kavure's host loss | ✅ | ✅ | ❌ (per-host fallback, unproven) |
| Keeps DNS local (no third party) | ✅ | ✅ | ✅ |
| Adds work to the flapping host | ✅ (bad) | ✅ (bad) | ❌ |
| New pieces to run | 0 | 1 recursor + parity | −1 |
| Fixes client attribution | ❌ | ❌ | n/a |

> [!tip] Decision rule
> The fallback belongs to whoever sits **outside** the recursor's failure domain — but a fallback that
> fires on half the traffic is not a fallback. Choose between "one resolver, honestly" (c) and "a real
> second resolver" (b); (a) only puts the weakest host in front of the whole LAN.

## 3. Recommendation

**(c) retire AdGuard**, in three steps — the first of which is a test, not a change:

1. **Prove T5 before touching anything.** Stop `unbound` on kavure in a window and confirm that a host
   with `~.` on `tailscale0` really falls back to its own `9.9.9.9`/`1.1.1.1`. Today that is **not
   verified**; if it fails, (c) is off the table and the answer is (b).
2. **Remove the tailnet entry first, the container last.** Delete `100.115.253.109` from the DNS
   configuration, confirm `tailscale dns status` lists only `100.124.146.77`, and keep the container
   stopped-but-present for a week so rollback is a start, not a rebuild.
3. **Retire `hl-adguard-probe`** and its ntfy dependency. With AdGuard gone the probe has no target,
   and its alert channel (`http://100.115.253.109:8083/alerts`) dies with ybytu anyway (§4.5).

**Why (c) and not (b).** (b) is the better architecture and the worse trade today: it asks the weakest
host in the fleet — 2 vCPU, ~295 MB free, swap in use, load 15–27 — to run a second DNSSEC recursor so
that it can answer a copy nobody reads. (c) removes work instead of adding it, and the risk it leaves
(kavure's death) is one the hosts are already configured to absorb on their own.

**If the owner wants the out-of-domain fallback, the answer is (b) done properly** — a second unbound
on ybytu with its own trust anchor — **not** the current configuration, which is a fallback living
inside the failure domain it was meant to cover, firing on half the traffic.

Unchanged from the previous version, and not in dispute: unbound stays purely recursive with no
`forward-zone`; Pi-hole keeps the single upstream `127.0.0.1#5053` and no fallback, by decision; no
`dnsdist`/`stubby` (same host, same failure domain, one more single point in front of the resolver).

## 4. The six variables

### 4.1 DNSSEC — where it is validated, and who the caches trust

There is exactly **one validator: unbound**. `module-config: "validator iterator"`, anchor at `/var/lib/unbound/root.key` (`auto-trust-anchor-file`), `harden-dnssec-stripped: yes`, and `dig … +dnssec` answering `flags: qr rd ra ad` (`mnemocine/services/unbound.md:26`).

Pi-hole does **not** validate: `dns.dnssec = false`; enabling it there would add a second validator with no gain — the vendor documents the option only as *"Validate DNS replies using DNSSEC?"* ([Pi-hole configuration](https://docs.pi-hole.net/ftldns/configfile)). AdGuard does **not** validate either: `enable_dnssec` means *"Defines whether the proxy should set the DO flag in the upstream requests"* ([AdGuard Home configuration](https://adguard-dns.io/kb/adguard-home/configuration/)) — it asks for the signatures, it does not check them.

Practical consequence: both filters trust the AD/DO that unbound returns; when AdGuard's fallback fires, Quad9/Cloudflare is the validator and trust changes hands. The 2026-12-04 measurement removes the comforting qualifier: that is **not** "the one moment kavure is not answering" — 609 of 1,277 exchanges failed in 60 min while unbound was answering normally, and querylog entries answered by `tls://1.1.1.1:853` are routine. A second validator, chosen by Cloudflare, is in the path today. Clients do not validate (`resolvectl status` reports `DNSSEC=no/unsupported`), so the trust chain ends at the filter.

### 4.2 Cache — three layers, one owner of staleness

| Layer | Current setting | Role | Recommendation |
|---|---|---|---|
| unbound | 128m msg / 256m rrset / 64m key / 16m neg; `prefetch` + `prefetch-key`; `serve-expired: yes`, `serve-expired-ttl: 86400`, reply TTL 30 s, client timeout 1800 ms | owner of truth and of staleness | keep; `86400` is inside the 1–3 day range the manual suggests from RFC 8767; `cache-min-ttl` stays 0 so no foreign TTL is stretched |
| Pi-hole | 10,000 entries, `optimizer = 3600` | edge cache | keep (zero evictions; the FTL docs warn that above 10,000 lookups degrade) |
| AdGuard | 4 MiB, `cache_optimistic: true`, `cache_optimistic_max_age: 12h` | edge cache | **lower `cache_optimistic_max_age` to 3600**: no layer should extend staleness beyond 1 h; the 24 h belong to unbound alone, for the case where the upstream disappears entirely |

Serving expired data in three layers at once is the silent way for a record to change and nobody notice: with 12 h in AdGuard and 24 h in unbound, a swapped A record can survive a full day. One hour at the filters, one day only at the recursor, is the coherent policy.

### 4.3 Discovery — how each client finds its DNS

| Client | How it learns | Verification |
|---|---|---|
| Tailnet devices | Tailscale `--accept-dns=true` → MagicDNS `100.100.100.100`, which **sends a copy to both** resolvers (`100.115.253.109` and `100.124.146.77`) and consumes the first reply — measured 2026-12-04, and consistent with the 2026-12-06 timings, that is Pi-hole's: 144–196 ms cold against AdGuard's 200–264 ms, cached 0–1 ms against 19–41 ms | `tailscale dns status` lists both under *Resolvers (in preference order)*; `tcpdump` on ybytu shows the duplicate copy arriving; `resolvectl query --cache=no example.com` answers `link: tailscale0` |
| Fleet hosts (psicopompo, kavure, kuaray) | the same `tailscale0`: a host's own lookup also leaves through the tailnet link | `resolvectl query --cache=no example.com` on kavure returns `link: tailscale0` (6.8 ms) |
| LAN / IoT (192.168.3.0/24) | DHCP from the router `192.168.3.1`, which hands out itself as DNS | **unfiltered**: `dig @192.168.3.1 doubleclick.net` returns `142.250.79.206`, the real IP |

Two consequences. First, do not edit `/etc/resolv.conf` or `resolvectl` per host — the path is Tailscale, and a stray `--accept-dns=false` takes the host out of filtering. Second, the LAN is not filtered and cannot be while Pi-hole listens only on `tailscale0`; filtering the LAN would require publishing Pi-hole also on `192.168.3.41` and changing DHCP option 6 on the router — an owner decision, outside this design (§8).

### 4.4 When kavure goes down

unbound, Pi-hole and the watchdog (`hl-dns-watchdog` runs on kavure) all go with it. AdGuard on ybytu **can still resolve**: the TCP upstream to `100.124.146.77:5053` stops answering, `upstream_timeout: 1s` fires and it moves to `tls://9.9.9.9` / `tls://1.1.1.1`; filtering keeps being applied by AdGuard itself, because the filter acts on the response, not on the upstream.

The cost is declared: during the outage resolution leaves for Quad9/Cloudflare and DNSSEC validation becomes theirs. Earlier measurement: with kavure blackholed, AdGuard degrades to DoT in ~95–245 ms after the 1 s timeout (`mnemocine/network/dns.md` § *Resilience & Failover Proofs*). `*.chimaera-heptatonic.ts.net` names keep resolving **through MagicDNS**, because the split route `ts.net.` goes to `199.247.155.53` and never touches the filters (`tailscale dns status`, *Split DNS Routes*) — but not through Pi-hole: a direct query there returns the public Funnel addresses (`199.38.181.54` / `209.177.145.137`, 498 ms cold, 2026-12-06; §1.1).

What does **not** exist today is anything that notices kavure's death: no external probe watches it, and `hl-dns-watchdog` dies with the host. Without an outside alert, the fleet sits on AdGuard's silent fallback and nobody knows.

### 4.5 When ybytu goes down

Pi-hole answers in 144–196 ms cold and the tailnet notices nothing: MagicDNS sends both copies and
Pi-hole's arrives first, every time measured (2026-12-06: AdGuard 200–264 ms against Pi-hole's
144–196 ms, cached 19–41 ms against 0–1 ms). What is lost is
the second *server*, the second cache and the only piece outside kavure's failure domain — if kavure
falls while ybytu is already down, per-host `9.9.9.9`/`1.1.1.1` is all that is left, and whether
`systemd-resolved` uses it with `~.` on `tailscale0` is **not verified** (T5).

The **ntfy** is lost too, and it runs on ybytu (`mnemocine/services/ntfy.md:14`). `adguard-probe` runs on kavure precisely so it does not die with its target, but its alert publishes to `NTFY_URL=http://100.115.253.109:8083/alerts` — ybytu itself (`/usr/local/bin/adguard-probe.sh:28`). So the probe detects the outage and the warning dies with the host it denounces. That is the most serious defect found in this design.

Real state during this analysis: between 19:41 and 19:47 ybytu was intermittent (SSH and TCP/53 timing out, `tailscale ping` with no reply) with **load average 25–27 on 2 vCPU**, 295 MB available and 797 MB of swap in use; at 19:46 it answered again and the probe marked `OK` with the canary `doubleclick.net → 0.0.0.0`. The piece is not theoretical: it oscillates.

### 4.6 Where `adguard-probe` and `hl-dns-watchdog` fit

| Probe | Where / when | What it proves | Change needed |
|---|---|---|---|
| `hl-dns-watchdog.timer` | kavure, every 2 min, nonce query to `127.0.0.1:5053`, 3 failures → `systemctl restart unbound` | that the **recursor** really answers, not merely that the port opens | keep it pointed at unbound; never at a dispatcher, or it would restart unbound because the dispatcher failed |
| `hl-adguard-probe.timer` | kavure, every 2 min, canary `doubleclick.net` must return `0.0.0.0` | that AdGuard not only answers but **still filters** (the 2026-11-06 corpse opened the port without filtering) | **its budget is 10 s** — `dig +time=5 +tries=2` counts the timeout per try (`dns.md` § *Why `adguard-probe` passes while a 3 s client fails*), so it measures "answered", not "answered in time". Use `+time=2 +tries=1` and export the elapsed time. Also move `NTFY_URL` to a channel outside ybytu |
| *(missing)* kavure probe | from kuaray or an external monitor | that kavure itself is up — today nothing proves it from outside | create it; it is the only observability hole in the chain |

## 5. Implementation

None of this was executed: the task is a design, and unbound was being reverted by another agent on the same host.

> [!warning] Under recommendation (c), items 3–5 below are **superseded** — they harden a component the
> recommendation removes. They stay recorded because they are the correct fix if the owner chooses (b).
> Items 1, 2 and 6 remain valid under every option.

1. **unbound (kavure)** — confirm there is no `forward-zone` and make explicit what is currently default: `qname-minimisation: yes`, `aggressive-nsec: yes`, `val-clean-additional: yes`. Back up first (`cp -a mnemocine.conf mnemocine.conf.bak-<date>`), then `unbound-checkconf`, then `systemctl restart unbound` (restart, not reload — `tls-cert-bundle` is only read at start, `mnemocine/network/dns.md` § *HB-118 — recursion restored*).
2. **Pi-hole** — no upstream change. Optional: `dns.blocking.mode = "NULL"` is already the value; keep it for parity with AdGuard's `blocking_mode: default` (both return `0.0.0.0`, and the probe canary proves it).
3. **AdGuard (ybytu)** — keep the DoT `fallback_dns`; lower `cache_optimistic_max_age` from `12h` to `3600`; confirm `upstream_timeout: 1s` (it fits the 2–3 s budget of mobile clients). No upstream change.
4. **Fallback observability** — AdGuard's query log records the upstream used; export the count of replies coming from `tls://` to the Prometheus already running on kavure and alarm on any use while unbound is healthy. Without this, "fallback" and "steady state" are indistinguishable — exactly the HB-118 failure.
5. **Probe alerting** — point `NTFY_URL` at a destination that is not ybytu (public ntfy, Telegram, or kavure's Alertmanager with an external receiver). While the destination is `100.115.253.109:8083`, ybytu's death is silent.
6. **External kavure probe** — from kuaray, a canary query to Pi-hole (`@100.124.146.77`) and a textfile metric; alert after 3 failures.
7. **Rollback** — every step reverses with the file backup and a `systemctl restart` of that piece; no step changes a port or an endpoint, so Pi-hole and AdGuard never need touching to go back.

## 6. Acceptance tests

> Tests **T2, T3, T4 and T6** assume AdGuard is still in the chain (options a/b). Under **(c)** the
> gate is **T5**: if a host cannot fall back to its own `9.9.9.9` when kavure is gone, (c) must not be
> executed. T1, T7 and T8 stay valid under every option; T8 becomes "the DoT leak is gone".

| # | Scenario | How to simulate | Expected | Fails if |
|---|---|---|---|---|
| T1 | Baseline | `dig @100.124.146.77 example.com` and `dig @100.115.253.109 example.com` | both `NOERROR` with a public A/AAAA; `+dnssec` against unbound directly with `ad`. Do **not** require identical addresses: `www.google.com` answered `142.251.154.119` / `142.251.156.119` / `142.251.152.119` from Pi-hole / AdGuard / MagicDNS in the same minute (2026-12-06), and that is anycast, not divergence | one resolver gives `0.0.0.0`, SERVFAIL or an empty answer, or `ad` is missing from unbound |
| T2 | unbound stopped | `systemctl stop unbound` on kavure (window) | `dig @100.115.253.109` keeps resolving in ~1.1 s (1 s timeout + DoT) and **still filters**; `dig @100.124.146.77` fails | AdGuard gives no answer, or answers unfiltered |
| T3 | unbound hung, not dead | `kill -STOP` on the unbound PID | same as T2: the timeout, not an RST, is the trigger | it only recovers if the process dies |
| T4 | kavure WAN down | block egress 53/853 from kavure in the window | same as T2: AdGuard goes DoT | the query exceeds the client budget (2–3 s) |
| T5 | whole kavure gone | stop unbound + Pi-hole (or power off in a window) | clients get SERVFAIL from both resolvers; `*.ts.net` still resolves **through MagicDNS** (never through Pi-hole — a direct query there returns the public Funnel IPs, §1.1); the OS falls back to `9.9.9.9`/`1.1.1.1` — **not verified** whether `systemd-resolved` does that with `~.` on `tailscale0`; test it, and if it does not, document `resolvectl dns tailscale0 9.9.9.9` as manual recovery | ending up with no DNS **and** no written plan B |
| T6 | ybytu down | `docker stop adguardhome` on ybytu (window) | Pi-hole answers in 144–196 ms cold (2026-12-06); the probe flips to `DOWN` within ≤6 min; the alert arrives on a channel that is not ybytu | the alert never arrives (today's case) |
| T7 | Filter parity | `dig +short A doubleclick.net` on both | `0.0.0.0` on both — this is the **blocked** canary on purpose. A resolving canary is a different test, with names that no deny list carries (`dns.md` § *Resolver Parity Verification Commands*) | one returns a real IP |
| T8 | Fallback visible | force T2 and read AdGuard's log | a line showing the `tls://…` upstream and a fallback metric > 0 | the fallback happens and appears nowhere |

## 7. Sources

**unbound**

- [unbound.conf(5) — forward-first, forward-zone, serve-expired, prefetch, qname-minimisation, aggressive-nsec](https://unbound.docs.nlnetlabs.nl/en/latest/manpages/unbound.conf.html)
- [Pi-hole — unbound as upstream (recursion + validation)](https://docs.pi-hole.net/guides/dns/unbound)

**Pi-hole**

- [Configuration — upstreams, dnssec, blocking.mode](https://docs.pi-hole.net/ftldns/configfile)
- [Blocking mode](https://docs.pi-hole.net/ftldns/blockingmode)
- [DNS cache — optimizer, size, evictions](https://docs.pi-hole.net/ftldns/dns-cache/)
- [DNS resolver — fastest-upstream selection](https://docs.pi-hole.net/ftldns/dns-resolver/)

**AdGuard Home**

- [Configuration — upstream_mode, fallback_dns, bootstrap_dns, cache_optimistic, enable_dnssec](https://adguard-dns.io/kb/adguard-home/configuration/)

**dnsdist (option rejected)**

- [Server pools and load balancing — health check, setServFailWhenNoServer](https://dnsdist.org/guides/serverselection.html)
- [Configuration reference — newServer, pool, healthCheckMode](https://dnsdist.org/reference/config.html)

**Fleet**

- [`mnemocine/network/dns.md`](dns.md) — *Who resolves what*, upstream failures, failover proofs, HB-118
- [`mnemocine/services/unbound.md`](../services/unbound.md) — directives and watchdog
- [`mnemocine/services/adguard-home.md`](../services/adguard-home.md) — upstream, fallback, memory limits
- [`mnemocine/services/pihole.md`](../services/pihole.md) — bind, upstream, cache

## 8. Open decisions

- [ ] **Decide between (b) and (c).** (c) is recommended; (b) only with a second unbound on ybytu — the current configuration is neither.
- [x] **Parity canary — decided 2026-12-06.** Two canaries, one per property: `example.com` + `wikipedia.org` must *resolve* on both filters (resolution parity, `dns.md` § *Resolver Parity Verification Commands*), and `doubleclick.net` must return `0.0.0.0` on both (filter parity, T7). `ge.globo.com` is retired from the check — it is on both deny lists and answers `0.0.0.0` from Pi-hole, AdGuard and MagicDNS, so it measured a block page. Re-run both after any blocklist change. *Still open:* whether to codify the pair as a scheduled probe rather than a command in a note.
- [ ] **Run T5** — does a host with `~.` on `tailscale0` fall back to `9.9.9.9` when kavure is gone? **Not verified**; it is the gate for (c).
- [ ] If (c): remove `100.115.253.109` from the DNS config, stop the container for a week, then retire `hl-adguard-probe`.
- [ ] If (b): build the second unbound on ybytu with its own trust anchor, then point `upstream_dns` at `127.0.0.1#53`.
- [ ] Fix the probe either way: `+time=2 +tries=1` and an alert destination that is not ybytu.
- [ ] Create the external kavure probe (kuaray or an external monitor) — needed under **both** options.
- [ ] Decide whether LAN/IoT becomes filtered. Under (c) that means publishing **Pi-hole** on `192.168.3.41` + DHCP option 6 on the router, not AdGuard.
