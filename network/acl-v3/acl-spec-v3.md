---
tags: [homelab, network, acl]
pending: []
---

[ACL-SPEC-V3]

# ACL v3 — the spec three blind reviewers must break

> [!warning] Superseded by [ACL-SPEC-V4](../acl-v4/acl-spec-v4.md) (2026-12-05).
> Two of three blind reviewers REJECTED this file. The closed grant (5) cut psicopompo — `tag:server`, therefore never `autogroup:member` — from 42 of 45 service endpoints; `tcp:8446` was carried twice in grant (1); the tests artifact had drifted from the policy (29/122 against 30/123); and the closed port list had no assertion of its own. v4 keeps what survived review (the 3001→3003 swap, the closed list, the IP-pinned NFS/registry) and replaces the admin fix, the prober selector, the tests artifact and the application order. Read v4 before changing the policy.

> [!summary] What this is, in one paragraph
> A replacement for `policy.hujson` (live == `origin/main` `0821c42`) that fixes the six measured divergences of the GB-555 patch: it puts `tcp:3003` (Homepage on kavure) in the member catalogue and takes `tcp:3001` (zomboid-panel) out, drops the dead `tcp:8082`, closes grant (5) to a measured port list, and gives the dashboard probe a `src` that exists — kavure (`tag:monitoring`) plus Uptime Kuma on ybytu pinned by IP, **not** a `tag:dashboard` that no node carries. Nothing here is applied: the live policy is byte-identical to `origin/main` (`git hash-object policy.hujson` → `ec9bb115…`, same as `origin/main:policy.hujson`). This document is the artifact under review, not a change.

- Date: 2026-12-04/05 (−03). Base: `0821c42` (`git log -1 --format=%h` in `/mnt/NVME_PCI/homelab/mnemocine-acl`).
- Artifacts: this file, `policy-v3.hujson` (860 lines, parses as HUJSON, 30 grants, 30 test blocks, no duplicate keys), `acl-v3.diff` (8 hunks, 491 lines), `acl_sim.py`, `acl_matrix.py`.
- Reviewer's job, in three questions: (1) is every port in the closed list backed by a listener or a config, and is anything reachable today left out; (2) does any `src` selector silently match more hosts than the comment says; (3) would a test still pass if the rule were deleted.

## 0. The measurement base

Everything below was read, not assumed. Five hosts (`psicopompo` local, `kavure`, `kuaray`, `ybyra`, `ybytu` via SSH), the tailnet's own view (`tailscale status --json`, `tailscale debug netmap`), the two probers' configs (`/srv/data/homepage/config/services.yaml` on kavure, `kuma.db` on ybytu), and Prometheus (`:9091`, 7-day counters).

| What | Command | Result |
|---|---|---|
| Nodes / tags | `tailscale status --json` → 14 peers + self | 15 nodes, **6 tagged**, **0 with `tag:dashboard`** |
| Tailnet listeners | `ss -lntp` on the five hosts | no `8082`, `5432`, `3306`, `9001`, `8084` anywhere; `3003` on kavure; `9091` on kavure **and** kuaray |
| Homepage probes | `rg -o 'https?://[^" ]+' services.yaml \| sort -u \| wc -l` | **54 URLs** across 5 hosts + 3 edge names |
| Kuma probes | `sqlite3 kuma.db 'select count(*) from monitor'` | **50 monitors, 48 active** |
| 9095 demand | Prometheus `count_over_time(up{job="hl-infer"}[7d])` | **40320** samples (15 s cadence) |
| zomboid-panel use | panel `db.json` → `users.admin.lastLogin` | **2026-08-08T00:52:35Z** — no human login since |

The live policy file is the reference for every line number of the form `policy.hujson:NNN` below; the v3 file is only quoted inside the diff and in §4. Prose citations carry the absolute path so a scanner can resolve them; the same citation inside a policy comment (`/mnt/NVME_PCI/agentic-ai/mnemocine/network/ports.md:77`) is part of the policy text, not of this document.

## 1. (a) Decisions — what changes, the proof, and what it does not solve

Nine decisions. D1, D4, D5, D7 and D8 are the five that move the policy most; the other four are corrections that would otherwise be re-discovered in review.

| # | Decision | What changes in the file | Proof (`path:line`, command → output) | What it does **not** solve |
|---|---|---|---|---|
| **D1** | **Homepage is `kavure:3003`; the member catalogue swaps 3001 for 3003** | grant (1): `"tcp:3001"` deleted, `"tcp:3003"` added | `policy.hujson:64` lists `tcp:3001`; `ss -lntp` on kavure → `100.124.146.77:3001` (docker-proxy → `zomboid-panel`, `/mnt/NVME_PCI/agentic-ai/mnemocine/network/tailnet-census.md:111`) and `100.124.146.77:3003` (`homepage`, `/mnt/NVME_PCI/agentic-ai/mnemocine/network/tailnet-census.md:113`; live `200`, `/mnt/NVME_PCI/agentic-ai/mnemocine/network/acl-consolidated.md:35`). Panel `db.json` → `users.admin.lastLogin=2026-08-08T00:52:35Z` | Members lose the `zomboid-panel` tile (it can stay in Homepage for Kuma; clicking it now times out). The game server behind it (`pz-server`) is down since it has no container (`/mnt/NVME_PCI/agentic-ai/mnemocine/network/service-topology.md:225`) — the tile was already dead weight. |
| **D2** | **`tcp:8082` leaves the catalogue: no listener exists** | grant (1): `"tcp:8082"` deleted; test pin added (`deny`) | `ss -lntp` on the five hosts → no `:8082`; Kuma monitor #139 `active=0`; `/mnt/NVME_PCI/agentic-ai/mnemocine/network/tailnet-census.md:197` and `/mnt/NVME_PCI/agentic-ai/mnemocine/network/ports.md:161` are **stale** and say otherwise — the listener is the newer fact | Nothing: a grant to a port with no listener only widens the surface. The two documents named above stay wrong until edited (out of scope of a policy diff; recorded here). |
| **D3** | **`tcp:8446` enters the catalogue: the Frappe tile was dead for members** | grant (1): `"tcp:8446"` added | `ss -lntp` on kuaray → `100.94.209.99%tailscale0:8446` (`tailscale serve`, not Funnel — Funnel is 443/8443/10000 and needs `tag:edge`, which kuaray lacks); Homepage `https://kuaray.chimaera-heptatonic.ts.net:8446`; Kuma #123 | Does not fix the Frappe app itself; it only makes the path exist. |
| **D4** | **No `tag:dashboard`. The prober is the host that runs Homepage (`tag:monitoring` = kavure) plus Kuma on ybytu, pinned by IP** | `tagOwners` unchanged; new grant (5d) `src: ["tag:monitoring", "100.115.253.109"]`; the earlier patch's `tag:dashboard` key and its "required on ybytu" comment are not carried | `tailscale status --json` → 15 nodes, 6 tagged, **0** with `tag:dashboard`; Homepage `docker ps` on kavure → `100.124.146.77:3003->3000/tcp`; Kuma runs on ybytu (`docker inspect uptime-kuma` → bind `/home/ubuntu/homelab/uptime-kuma/data`) whose only tag is `tag:server` | **A tag cannot name one host.** `100.115.253.109` is a pinned IP: if ybytu is rebuilt and re-IPs, the Kuma path dies silently and only a live check notices. That is the price of not inventing a tag; it is written in the grant comment. |
| **D5** | **Grant (5) becomes a closed port list** — `tcp:22, 2377, 7946`, `udp:7946, 4789`, `tcp/udp:22000`, `icmp:*`, `58:*` | grant (5) `ip` replaced (one entry per port, no ranges) | Live `tailscale debug netmap` still carries `tcp:1-2374` and `tcp:2376-65535` (`/mnt/NVME_PCI/agentic-ai/mnemocine/network/acl-consolidated.md:57`); `ss` listeners that justify each kept port: `:2377` kavure only, `:7946` kavure/ybyra/psico, `:22000` psico/kuaray/ybytu; `/mnt/NVME_PCI/agentic-ai/mnemocine/network/ports.md:77-78,92` for the Swarm trio | **Not containment.** It closes ~131 000 port-protocol pairs to 9, but every server still reaches NFS `2049` (rw, §6 item 2), the Swarm control plane, and every port of `tag:edge`. A new server is still a full peer of those nine. |
| **D6** | **Single-destination ports are pinned by IP: `2049` and `5000` only to psicopompo** | new grants (5b), (5c) | `ss` → `100.82.51.112:2049` (kernel NFS) and `100.82.51.112:5000` (registry) are the only listeners of those ports on any host; `/mnt/NVME_PCI/agentic-ai/mnemocine/network/ports.md:69`, `/mnt/NVME_PCI/agentic-ai/mnemocine/network/ports.md:80` | The lateral path is gone, the **write** scope is not: `/etc/exports` still has 21 `rw` client entries (`/mnt/NVME_PCI/agentic-ai/mnemocine/network/acl-consolidated.md:43`). |
| **D7** | **`:9091` is never granted tag-wide in the server plane; only the two probers reach it** | (5d) contains `9091`; no other grant does | `ss` → kavure `9091` Prometheus, kuaray `9091` Transmission (`/mnt/NVME_PCI/agentic-ai/mnemocine/network/tailnet-census.md:267`); Kuma #152 monitors Transmission; matrix row `psicopompo → 100.94.209.99:9091` = live **A**, v3 **.** | The two services still share a number. A future grant that says `tag:server:9091` re-opens both — the test `deny` pin for the four non-prober IPs is what makes that fail CI. |
| **D8** | **`tests` are rewritten: one assertion per port, and IP-pinned where a tag cannot tell two hosts apart** | 23 blocks / 71 assertions → **30 blocks / 121 assertions**; new `deny` pins with **IP** `src` | `python3 acl_sim.py policy-v3.hujson` → `121 assertions, 0 failing`; same script on the patch → `1 failing` (`src tag:dashboard` matches no node) **and it never asserts 3003** | Tests assert **policy intent**, not liveness: `tag:server:3003` passes even if nobody listens. A passing suite says "the rule is there", never "the tile answers". |
| D9 | Comments corrected: grant (11) says kavure, applied map notes Homepage, (5g) records that a `services` block is rejected | comment-only hunks h1, h2, h6, plus inline notes | `policy.hujson:305-310` vs `:174-175` disagree (`/mnt/NVME_PCI/agentic-ai/mnemocine/network/acl-consolidated.md:212`, D4); the wrong one is the one that survived a merge | A comment cannot be tested. The next merge can re-introduce a wrong one; only the address in the test (`tag:server:3003` + `100.124.146.77`) is load-bearing. |

### 1.1 The matrix that proves the dashboard regression is real

`python3 acl_matrix.py` — same path, three files, tags expanded from the live tailnet. `A` = Accept, `.` = Drop.

```
source            destination              live  patch v3     note
member            100.124.146.77:3003      .     .     A      # Homepage dashboard
member            100.124.146.77:3001      A     A     .      # zomboid-panel
member            100.115.253.109:8082     A     A     .      # changedetection (dead)
member            100.94.209.99:8446       .     .     A      # Frappe tile
kavure/Homepage   100.94.209.99:81         A     .     A      # NPM admin
kavure/Homepage   100.124.146.77:9091      A     .     A      # Prometheus
kavure/Homepage   100.94.209.99:9091       A     .     A      # Transmission
ybytu/Kuma        100.94.209.99:81         A     .     A      # NPM admin
ybytu/Kuma        100.94.209.99:9091       A     .     A      # Transmission
psicopompo        100.94.209.99:9091       A     .     .      # Transmission
psicopompo        100.94.209.99:5432       A     .     .      # postgres
psicopompo        100.94.209.99:3306       A     .     .      # mysql
psicopompo        100.94.209.99:5000       A     .     .      # registry (wrong host)
psicopompo        100.94.209.99:2049       A     .     .      # NFS (wrong host)
psicopompo        100.82.51.112:2049       A     A     A      # NFS exporter
ybytu/Kuma        100.127.188.45:22        A     A     A      # kururu SSH
```

Read the `patch` column: closing grant (5) without a `src` that exists turns **Homepage's and Kuma's own probes** into Drop (rows 5–9). That is the failure the 22 tests do not catch — they assert the member catalogue, and none of them asserts a prober path.

## 2. The six divergences, and what each one costs if ignored

| # | Divergence (as reported) | Measured state | What v3 does |
|---|---|---|---|
| R1 | There is no `services` section; `svc:` is valid only as a grant `dst`, in `tests`, or under `autoApprovers.services` | `policy.hujson` has no `services` key; the console is where a Service is created (`/docs/features/tailscale-services`) | Writes none. (5g) is a comment that says exactly this, so the next agent does not "add" one. |
| R2 | No deny rules: `acls` accepts only `accept`, grants **sum**; without an `acls` section the file is allow-all | the file's `acls` key is absent, all paths come from `grants` (`policy.hujson:53`); the union semantics are documented (`/docs/reference/syntax/grants`, "they add to them") | Keeps the grants-only model. `deny` appears **only** inside `tests`, where it is an assertion, never a rule. |
| R3 | `tests` accept a single numeric port; a range needs one assertion per port | `/docs/reference/syntax/policy-file?section=tests`: "`port` is a single numeric port" | Every granted range is asserted per port: `2456/2457/2458`, `16261/16262`. The live tests assert only `2456` and `16261` (`policy.hujson:554-555`). |
| R4 | The patch creates `tag:dashboard` and requires it on ybytu; Homepage is kavure:3003; 0/15 nodes carry it — with grant (5) closed, `→ kuaray:81` and `→ kavure:9091` flip to Drop | matrix rows 5–9 (`patch` column) | No tag. Prober = `tag:monitoring` (kavure) + `100.115.253.109` (Kuma), with the collision ports asserted by IP. |
| R5 | Nobody reaches 3003 today because no `tcp:3003` exists; absence of traffic does not measure demand | `rg -n 3003 policy.hujson` → no match; `3003` listens and answers `200` (`/mnt/NVME_PCI/agentic-ai/mnemocine/network/acl-consolidated.md:35`); `3001`'s only remaining consumer is Kuma, last human login 2026-08-08 | Adds `3003` for the named use (the family opens the dashboard), removes `3001` on measured use. |
| R6 | 8082 is gone; 5432/3306/9001/8084 have no tailnet listener; 9095 has 40 320 scrapes/7d; 9091 is two services | `ss` on the five hosts; Prometheus counter; `/mnt/NVME_PCI/agentic-ai/mnemocine/network/tailnet-census.md:267` | 8082 out, never granted for the other four, 9095 kept (grant 4), 9091 split by prober (§D7). |

One more divergence was found **while writing this spec**, and it is the reason D7 exists in its current form: the first draft of (5d) carried `tcp:5000` with `dst: tag:server` (because both probers read `/v2/_catalog`). The simulator caught `ybytu → kuaray:5000` = Accept — a prober reaching port 5000 on a host that does not serve it. The fix was to move `5000` to (5c) with `src: ["tag:server", "tag:monitoring"]` and `dst: ["100.82.51.112"]`. That is the whole argument for IP-pinning where a tag is coarser than the truth.

## 3. (b) The complete diff, hunk by hunk

Applyable to the live file as it stands (`git hash-object policy.hujson` = `origin/main:policy.hujson` = `ec9bb115…`). Check with `git apply --check acl-v3.diff` before reading; nothing below has been applied.

File header of the diff:

```diff
diff --git a/policy.hujson b/policy.hujson
index ec9bb11..2ec083d 100644
--- a/policy.hujson
+++ b/policy.hujson
```

**h1 — the banner (`@@ -8`).** Comment only. It names the review artifact and the four changes, so a reader of the file alone knows which branch this is. No rule, no test, no tag owner moves: if a reviewer rejects everything else, this hunk stands alone.

```diff
@@ -8,12 +8,23 @@
 // has been DELETED. Every path that must keep working is now covered by an
 // explicit, PURPOSE-SCOPED grant below — no wildcard source/destination is
 // load-bearing any more. Each addition carries the evidence that motivated it
 // (catalogue / ports / live probe); see also
 // `../mnemocine/guides/tailnet-acl-runbook.md` §6 and `network/tailscale.md`.
 //
+// v3 (2026-12-04) — ACL-SPEC-V3, for blind review. Not applied by this branch.
+//   • grant (1): `tcp:3001` (zomboid-panel) out, `tcp:3003` (Homepage, kavure)
+//     in, `tcp:8082` (dead) out, `tcp:8446` (Frappe) in;
+//   • grant (5): a CLOSED port list instead of `tcp:1-2374`/`tcp:2376-65535`;
+//   • grant (5d): the dashboard prober is the HOST THAT RUNS HOMEPAGE (kavure,
+//     tag:monitoring) plus Uptime Kuma on ybytu — NOT a `tag:dashboard` that
+//     no node carries;
+//   • `tests`: one assertion per port, plus IP-pinned assertions where a tag
+//     cannot tell two hosts apart (`:9091`, `:2049`, `:5000`).
+//   Read `acl-spec-v3.md` (same directory) before changing anything here.
+//
 // ⚠️ This repository is PRIVATE: the policy contains PII (the tailnet owner's
 //    login). Tailscale's docs are explicit: "Make sure this repository is
 //    private, as tailnet policy files contain personally identifiable
 //    information (PII)."
 //
 // References:
```

**h2 — the applied-tag map (`@@ -32`).** One line: kavure is recorded as the Homepage host. **No key is added to `tagOwners`** — that is the point. The patch this replaces added `"tag:dashboard": ["autogroup:admin"]` and then required the tag on ybytu, a host that does not run Homepage. A tag owner that no node carries is dead weight that reads like a control.

```diff
@@ -32,13 +43,14 @@
 	// Define the tags which can be applied to devices and by which users.
 	//
 	// Tags describe PURPOSE, never ownership. User devices stay untagged and are
 	// reached through autogroup:member / autogroup:self. Ownership is
 	// `autogroup:admin` (the `[]` shorthand means the same thing).
 	// Applied map (verified live 2026-10-13): psicopompo = server+registry;
-	// kavure = server+subnet-router+exit-node+edge+monitoring; kuaray = server;
+	// kavure = server+subnet-router+exit-node+edge+monitoring (Homepage :3003);
+	// kuaray = server;
 	// ybyra = server+edge; ybytu = server+exit-node; sumaenima/miracena = edge
 	// (Funnel containers); kururu + every user device = untagged.
 	"tagOwners": {
 		"tag:server":        ["autogroup:admin"],
 		"tag:edge":          ["autogroup:admin"],
 		"tag:subnet-router": ["autogroup:admin"],
```

**h3 — grant (1), the catalogue (`@@ -58`).** `tcp:3001` out, `tcp:3003` in, `tcp:8082` out, each with its measurement inline. `3003` is the dashboard; `3001` is a game panel whose last human login is 2026-08-08T00:52:35Z; `8082` has no listener on any of the five hosts. Nothing else in the array moves.

```diff
@@ -58,15 +70,25 @@
 		//     range allowed". Ports are therefore one array entry each.
 		// ---------------------------------------------------------------------
 		{
 			"src": ["autogroup:member"],
 			"dst": ["tag:server"],
 			"ip": [
-				"tcp:80", "tcp:443", "tcp:3000", "tcp:3001", "tcp:3002",
-				"tcp:4533", "tcp:5053", "tcp:5678", "tcp:8000", "tcp:8080", "tcp:8082",
-				"tcp:8083", "tcp:8123", "tcp:8188", "tcp:8384", "tcp:8444", "tcp:8686",
+				// v3 (ACL-SPEC-V3). Three edits, each measured:
+				//   `tcp:3001` OUT — on kavure it is `zomboid-panel`, and the panel's
+				//     last human login is 2026-08-08T00:52:35Z (panel `db.json`,
+				//     `users.admin.lastLogin`); Homepage left ybytu on 2026-11-18.
+				//   `tcp:3003` IN — Homepage, `100.124.146.77:3003->3000/tcp`, the
+				//     dashboard the family actually opens (census §9.1).
+				//   `tcp:8082` OUT — changedetection has no container and no listener
+				//     on any of the five hosts (`ss -lntp`, 2026-12-04); its Kuma
+				//     monitor is inactive. A grant to a dead port is a hole with no
+				//     purpose.
+				"tcp:80", "tcp:443", "tcp:3000", "tcp:3002", "tcp:3003",
+				"tcp:4533", "tcp:5053", "tcp:5678", "tcp:8000", "tcp:8080",
+				"tcp:8083", "tcp:8123", "tcp:8188", "tcp:8384", "tcp:8444", "tcp:8446", "tcp:8686",
 				// `tcp:8766` was REMOVED 2026-10-13 (audit reconciliation): the
 				// `sae-core_asciline` service it would have granted does not
 				// exist — no container, image or published port on any node
 				// (network/ports.md §2.2 correction). It was a dead grant entry,
 				// not a live tile; nothing member-facing loses access.
 				"tcp:9090", "tcp:9091", "tcp:9093", "tcp:9095", "tcp:9096",
```

**h4 — grant (1), the Frappe tile (`@@ -92`).** `tcp:8446` added next to `8085`, with the correction that `8446` is `tailscale serve`, not Funnel. An existing catalogue gap, not a GB-555 item: the tile and Kuma #123 both point at `:8446`, and the live grant never carried it.

```diff
@@ -92,12 +114,17 @@
 				// Caught by the new CI guard (see the `tests` section): the
 				// audit listed WordPress as covered, but grant (1) never
 				// carried :8085 — the Miracena "WordPress" tile (href
 				// http://kuaray:8085) was still down for every member. This
 				// completes PR #12's catalogue fix; additive, nothing else.
 				"tcp:8085",  // WordPress (kuaray) — Miracena tile
+				// v3: Frappe on kuaray is `tailscale serve` on :8446 (listener
+				// `100.94.209.99%tailscale0:8446`, not Funnel — Funnel only allows
+				// 443/8443/10000). Both Homepage and Kuma monitor it; it was absent
+				// from this grant, so the tile was dead for every member.
+				"tcp:8446",  // Frappe (kuaray) — tile + Kuma monitor #123
 			],
 		},
 		// (1b) The SHARED users are the game players. They reach only the tailnet
 		// IP of the node shared with them (kavure, 100.124.146.77) — Tailscale's
 		// rule is that "shared machines do not advertise subnets to the tailnets
 		// they're shared into", so they have no LAN path. Grant exactly the game
```

**h5 — grant (5) and the new grants (`@@ -150`).** The core. `tcp:1-2374` + `tcp:2376-65535` + `udp:*` becomes nine entries; `2375` stays in (5a); `2049` and `5000` get single-destination grants; the two probers get (5d) with the explicit warning about the tag that does not exist; the relay underlay (5e) and five config-only paths (5f) are written as grants instead of being carried by the old range; (5g) records the `svc:` rule so nobody adds a `services` block.

Two deliberate non-narrowings, commented in place: `2377/7946/4789` stay `tag:server` because a node joining Swarm later must not fail silently; `tcp:40000` stays although only `udp:40000` has a listener, because the relay's per-protocol transport is not documented and cutting it would be an unverified cut whose failure mode is a silent fallback to DERP.

```diff
@@ -150,37 +177,146 @@
 		//      http://100.124.146.77:3100/loki/api/v1/push).
 		{
 			"src": ["tag:server"],
 			"dst": ["tag:monitoring"],
 			"ip": ["tcp:3100"],
 		},
-		// (5) SERVER ↔ SERVER (except tcp:2375, see 5a): the infrastructure talks to itself over the tailnet.
-		//     Without this, removing the allow-all rule drops ~90% of the
-		//     host-to-host dependencies at once — all of them verified:
-		//       • NFS  :2049  (psicopompo → kuaray/kavure)
-		//       • Swarm raft :2377 / gossip :7946 / VXLAN :4789
-		//       • Loki :3100, the registry :5000, hl-infer :9095, steniorec :9090
-		//       • Netdata-style scrapes, Syncthing :22000 (psicopompo ↔ kuaray),
-		//         AdGuard → unbound :5053
-		//     The broad ranges are deliberate: these are control planes on a
-		//     trusted, WireGuard-encrypted mesh. Only `tcp:2375` is carved out
-		//     (docker-socket-proxy has no auth and container inspect returns
-		//     environment values). The entries keep what `"*"` distributed:
-		//     TCP, UDP, ICMP (1) and ICMPv6 (58).
+		// (5) SERVER ↔ SERVER — a CLOSED port list (v3, 2026-12-04).
+		//     WHAT THIS REPLACES: `tcp:1-2374`, `tcp:2376-65535`, `udp:*`,
+		//     `icmp:*`, `58:*` — i.e. every port of every server, from any
+		//     server, for any host that ever received the tag. The list below
+		//     is not the old range in pieces: each entry is a path that exists.
+		//       tcp:22         admin/rsync/config-backup (psico → kuaray)
+		//       tcp:2377       Swarm raft — kavure is the only listener
+		//       tcp/udp:7946   Swarm gossip (dockerd binds 0.0.0.0; ports.md:77)
+		//       udp:4789       Swarm VXLAN overlay (ports.md:78)
+		//       tcp/udp:22000  Syncthing between hosts (psico, kuaray, ybytu listen)
+		//       icmp/58        ping and path-MTU probing; carries no data path
+		//     Everything else the old ranges carried is dead (111, 20048,
+		//     2374, 2376), pinned to one destination (2049 → 5b, 5000 → 5c),
+		//     a prober path (5d), the relay underlay (5e) or a config-only
+		//     path (5f). No listener exists on any node for 5432/3306/9001/
+		//     8084, and none for 8082 — no grant is written for them.
+		//     WHY 2377/7946/4789 STAY `tag:server`: a node joining Swarm later
+		//     must not fail silently, gossip is bidirectional, and the gain of
+		//     pinning three IPs is smaller than the failure it invites.
 		{
 			"src": ["tag:server"],
 			"dst": ["tag:server"],
-			"ip": ["tcp:1-2374", "tcp:2376-65535", "udp:*", "icmp:*", "58:*"],
+			"ip": [
+				"tcp:22", "tcp:2377", "tcp:7946", "udp:7946", "udp:4789",
+				"tcp:22000", "udp:22000",
+				"icmp:*", "58:*",
+			],
 		},
 		// (5a) Only the Homepage host (kavure, tag:monitoring) reads the Docker
 		//      socket proxies.
 		{
 			"src": ["tag:monitoring"],
 			"dst": ["tag:server"],
 			"ip": ["tcp:2375"],
 		},
+		// (5b) NFS — ONE destination, ONE port. psicopompo is the only exporter.
+		//      All four clients mount `vers=4.2,proto=tcp,sec=sys` (`findmnt -t
+		//      nfs4` on kavure, kuaray, ybyra, ybytu), so the v3 helper ports are
+		//      dead ends: rpcbind is loopback-only on the two client hosts that
+		//      still run it (ports.md:171 and :199) and nothing connects to `20048`. Pinning the destination removes the lateral path where
+		//      a newly tagged server mounts every export of every peer.
+		//      ⚠️ This fixes WHO reaches 2049, not WHAT they may write: `sec=sys`
+		//      has no per-user authentication and `/etc/exports` still has 21 `rw`
+		//      client entries. The export layout is the fix (acl-hardening 3.2).
+		{
+			"src": ["tag:server"],
+			"dst": ["100.82.51.112"],
+			"ip": ["tcp:2049"],
+		},
+		// (5c) Image registry — pinned to the host that serves it.
+		//      `docker pull 100.82.51.112:5000/...` is how Swarm nodes fetch
+		//      images (ports.md:80, "Single source for Swarm images"). No running
+		//      container references it today: a deploy-time path, not a
+		//      steady-state one — kept, but only to psico.
+		//      `tag:monitoring` is in `src` because Homepage (kavure) reads
+		//      `/v2/_catalog` from the server side. Without it, 5000 would have to
+		//      stay in (5d) as `dst: tag:server`, which opens port 5000 on kuaray
+		//      and ybyra too — a tag cannot say "only psico".
+		{
+			"src": ["tag:server", "tag:monitoring"],
+			"dst": ["100.82.51.112"],
+			"ip": ["tcp:5000"],
+		},
+		// (5d) THE PROBERS — the two sources that read the catalogue ON THE
+		//      SERVER SIDE, and the only ones allowed to touch these ports.
+		//      Before v3, grant (5)'s open range let ANY tagged server do it.
+		//        • kavure (tag:monitoring) runs Homepage at :3003 and probes the
+		//          `href`/`siteMonitor` targets of
+		//          /srv/data/homepage/config/services.yaml (54 URLs, read live).
+		//        • ybytu (100.115.253.109) runs Uptime Kuma and probes 50 monitors,
+		//          48 of them active (kuma.db, `monitor` table). Pinned by IP
+		//          because its only tag is `tag:server` — the tag cannot tell
+		//          the prober from every other service on that host.
+		//      ⚠️ NO `tag:dashboard`: the earlier patch introduced it and required
+		//      it on ybytu, but Homepage is on kavure and 0 of 15 nodes carry it,
+		//      so that grant matched nothing and the closed grant (5) turned
+		//      `tag:server → kuaray:81` and `→ kavure:9091` from Accept into Drop.
+		//      The list is the union of both configs, minus what has no listener:
+		//      `8082` is gone, and `tcp:16261` (a UDP game port) has no TCP
+		//      listener since `pz-server` stopped.
+		{
+			"src": ["tag:monitoring", "100.115.253.109"],
+			"dst": ["tag:server"],
+			"ip": [
+				"tcp:80", "tcp:81", "tcp:3000", "tcp:3001", "tcp:3002",
+				"tcp:3030", "tcp:3100", "tcp:4533", "tcp:47992",
+				"tcp:5030", "tcp:5678", "tcp:8000", "tcp:8080", "tcp:8083",
+				"tcp:8085", "tcp:8123", "tcp:8188", "tcp:8191", "tcp:8265",
+				"tcp:8384", "tcp:8444", "tcp:8446", "tcp:8686", "tcp:9090",
+				"tcp:9091", "tcp:9092", "tcp:9093", "tcp:9095", "tcp:9096",
+				"tcp:9097", "tcp:9098", "tcp:9099", "tcp:9696", "tcp:61208",
+			],
+		},
+		// (5e) PEER-RELAY underlay. ybytu and kavure are the two relays: the
+		//      capability grant at the end of this list covers the app layer,
+		//      this one the transport, and only towards those two nodes.
+		//      `udp:40000` is measured (`ss -lnup` on both); `tcp:40000` has no
+		//      listener today and is kept because the relay's transport is not
+		//      documented per protocol — removing it would be an unverified cut.
+		{
+			"src": ["tag:server"],
+			"dst": ["100.115.253.109", "100.124.146.77"],
+			"ip": ["tcp:40000", "udp:40000"],
+		},
+		// (5f) SERVICE-TO-SERVICE — five paths a socket census cannot show
+		//      (short-lived HTTP, one every few minutes). Each is proven by
+		//      configuration, not by an established socket:
+		//      • psico:9090   the public portal's WebSocket backend; the edge
+		//        nginx on ybyra sets `$ws_backend "http://100.82.51.112:9090"`.
+		//      • psico:11434  Ollama; the autopilot on kavure calls
+		//        `http://psicopompo:11434` through the `ollama-tailnet` forwarder.
+		//      • kavure:5053  unbound as AdGuard's upstream, `tcp://100.124.146.77:5053`
+		//        (dns.md:66, :214). Without it DNS dies for every device.
+		//      • ybytu:8083   ntfy, fed by the Alertmanager bridge and by
+		//        `notify-backup-failure@.service` on every host.
+		//      • ybytu:8443   Stenio owner alerts (`/etc/stenio/owner-signers.toml`
+		//        `[notify] url = "https://ybytu…:8443/alerts"`). It is
+		//        `tailscale serve`, NOT Funnel: ybytu carries no `tag:edge` and
+		//        Funnel only allows 443/8443/10000 on an edge node.
+		{ "src": ["tag:server"], "dst": ["100.82.51.112"], "ip": ["tcp:9090"] },
+		{ "src": ["tag:server"], "dst": ["100.82.51.112"], "ip": ["tcp:11434"] },
+		{ "src": ["tag:server"], "dst": ["100.124.146.77"], "ip": ["tcp:5053"] },
+		{ "src": ["tag:server"], "dst": ["100.115.253.109"], "ip": ["tcp:8083"] },
+		{ "src": ["tag:server"], "dst": ["100.115.253.109"], "ip": ["tcp:8443"] },
+		// (5g) Tailscale Services (`svc:`) — NOT used. There is no top-level
+		//      `services` section in this file: a Service is created in the admin
+		//      console or the API, and `svc:<name>` is only valid as a grant
+		//      `dst`, in `tests`, or under `autoApprovers.services`. A `services`
+		//      block here is rejected. When the first Service exists, uncomment:
+		// {
+		//     "src": ["autogroup:member"],
+		//     "dst": ["svc:example"],
+		//     "ip": ["tcp:443"],
+		// },
 
 		// ---------------------------------------------------------------------
 		// PHASE 3 additions — each one is a path that the allow-all rule used to
 		// cover implicitly and that the audit found load-bearing.
 		// ---------------------------------------------------------------------
 		// (6) SSH NETWORK PATH for admins. Tailscale SSH needs BOTH an `ssh` rule
```

**h6 — grant (11)'s comment (`@@ -299`).** The sentence said "Homepage dashboard (ybytu, tag:server)". It is kavure. The grant itself is unchanged (`tag:server → tag:edge:443`) because kavure carries `tag:server` too; only the sentence that taught the next reader the wrong host is fixed. This is the pair that disagreed with `:174-175` for six hundred lines.

```diff
@@ -299,16 +435,20 @@
 		//       untagged, so the scraper needs this pinned path. Port 9100 only.
 		{
 			"src": ["tag:monitoring"],
 			"dst": ["100.127.188.45"],
 			"ip": ["tcp:9100"],
 		},
-		// (11) Homepage → Funnel node. The Homepage dashboard (ybytu, tag:server)
-		//      health-checks the Sumænimá portal through MagicDNS, which resolves
-		//      to the Funnel node's tailnet IP (sumaenima 100.75.200.18:443) —
-		//      verified live (`ss` on ybytu: `next-server → 100.75.200.18:443`).
+		// (11) PROBERS → Funnel node. Homepage (kavure, tag:monitoring — a
+		//      server tag as well, so it matches this grant) and Uptime Kuma
+		//      (ybytu) health-check the Sumænimá portal through MagicDNS, which
+		//      resolves to the Funnel node's tailnet IP (sumaenima 100.75.200.18:443).
+		//      CORRECTED in v3: this comment said "ybytu, tag:server" — ybytu is a
+		//      TARGET of the dashboard, not the dashboard (census 9.1). A comment
+		//      cannot be tested; two comments six hundred lines apart disagreed and
+		//      the wrong one survived a merge.
 		//      Without this the portal tile reads "down" while the public site
 		//      itself is fine. Servers → edge, :443 only.
 		{
 			"src": ["tag:server"],
 			"dst": ["tag:edge"],
 			"ip": ["tcp:443"],
```

**h7 — member tests (`@@ -494`).** One assertion per port; the games get one entry per port of each grant range; `3001` and `8082` become negative pins; `5053`, `8446`, `18554`, `18555`, `25565` are added because the grant carries them and the old tests did not assert them — an unasserted granted port can be deleted without CI noticing.

```diff
@@ -494,68 +634,88 @@
 		//     with a representative address inside the routed /24;
 		//   • only STATIC ports and tags are pinned — nothing that changes on
 		//     its own (no dynamic IPs, no transient state);
 		//   • SHARED users cannot be pinned — see the note at the end.
 		// ==================================================================
 
-		// --- Member → the catalogue (grant 1), TCP: one accept per tile
-		// port. Grouped by host so a diff reads like the catalogue. ---
+		// --- Member → the catalogue (grant 1), TCP. ONE ASSERTION PER PORT:
+		// a test destination is `host:port` with a SINGLE numeric port — a
+		// grant range needs one entry per port (official syntax,
+		// /docs/reference/syntax/policy-file?section=tests). Grouped by host
+		// so the diff reads like kavure:/srv/data/homepage/config/services.yaml.
 		{
 			"src": "ceduardorodrig@gmail.com",
 			"proto": "tcp",
 			"accept": [
 				// psicopompo
-				"tag:server:8384",  // Syncthing web (also kuaray)
+				"tag:server:8384",  // Syncthing web (also kuaray, ybytu)
 				"tag:server:47992", // Punktfunk console
 				"tag:server:9095",  // hl-infer (also minecraft-status on kavure)
 				"tag:server:8188",  // ComfyUI
 				"tag:server:61208", // Glances (every host)
 				"tag:server:9090",  // StênioREC
 				// kavure
 				"tag:server:80",    // Pi-hole admin
 				"tag:server:443",   // Pi-hole admin (TLS)
 				"tag:server:3000",  // AioStreams (also AdGuard on ybytu)
-				"tag:server:3001",  // Zomboid Control Panel
 				"tag:server:3002",  // Grafana (also Uptime Kuma on ybytu)
+				"tag:server:3003",  // Homepage — THE dashboard (v3: replaced 3001)
 				"tag:server:3100",  // Loki
 				"tag:server:4533",  // Navidrome
+				"tag:server:5053",  // unbound (kavure)
 				"tag:server:5678",  // n8n
 				"tag:server:8000",  // Comet
 				"tag:server:8080",  // SearXNG
 				"tag:server:8083",  // Calibre Web (also Ntfy on ybytu)
 				"tag:server:8123",  // Home Assistant
 				"tag:server:8444",  // Crafty Controller
-				"tag:server:9091",  // Prometheus (also Transmission on kuaray)
+				"tag:server:9091",  // Prometheus (kavure) AND Transmission (kuaray)
 				"tag:server:9093",  // Alertmanager
 				"tag:server:9096",  // WoL dispatcher
 				"tag:server:9097",  // unbound status
+				"tag:server:18554", // (unchanged from the live grant)
+				"tag:server:18555", // (unchanged from the live grant)
+				"tag:server:25565", // Minecraft (TCP path)
 				// kuaray
 				"tag:server:3030",  // Vert
 				"tag:server:5030",  // slskd
 				"tag:server:8085",  // WordPress (Miracena) — the guard caught this
 				"tag:server:81",    // Nginx Proxy Manager admin
 				"tag:server:8191",  // Flaresolverr
 				"tag:server:8265",  // Soularr
+				"tag:server:8446",  // Frappe (`tailscale serve`, kuaray)
 				"tag:server:8686",  // Lidarr
 				"tag:server:9696",  // Prowlarr
-				// ybytu
-				"tag:server:8082",  // Changedetection
 			],
 		},
 
-		// --- Member → the GAMES (grant 1), UDP. Valheim / Zomboid / the
-		// voice chat were cut by phase 3 and restored by PR #11; Minecraft
-		// rides both protocols. ---
+		// --- Member → the catalogue, NEGATIVE pins (v3). `tcp:3001` is
+		// zomboid-panel and leaves the member catalogue; `tcp:8082` has no
+		// listener anywhere. If either comes back, a test fails, not a tile. ---
+		{
+			"src": "ceduardorodrig@gmail.com",
+			"proto": "tcp",
+			"deny": ["tag:server:3001", "tag:server:8082"],
+		},
+
+		// --- Member → the GAMES (grant 1), UDP. NOTE: the grant carries
+		// `udp:2456-2458` and `udp:16261-16262`; a test cannot express a range,
+		// so every port in it gets its own assertion. A range with one test on
+		// its first port hides the other two, which is how the Valheim cut
+		// survived CI in phase 3. ---
 		{
 			"src": "ceduardorodrig@gmail.com",
 			"proto": "udp",
 			"accept": [
 				"tag:server:25565", // Minecraft (Java + Bedrock)
 				"tag:server:24454", // Minecraft voice chat
-				"tag:server:2456",  // Valheim (grant: udp:2456-2458)
-				"tag:server:16261", // Project Zomboid (grant: udp:16261-16262)
+				"tag:server:2456",  // Valheim — one per port of udp:2456-2458
+				"tag:server:2457",  // Valheim
+				"tag:server:2458",  // Valheim
+				"tag:server:16261", // Project Zomboid — one per port of 16261-16262
+				"tag:server:16262", // Project Zomboid
 				"tag:server:9777",  // Punktfunk native streaming (QUIC)
 			],
 		},
 
 		// --- Member → the PUBLIC portals and Funnels (grant 1c). MagicDNS
 		// resolves the portal/service names to the edge node's TAILNET IP, so a
```

**h8 — server-plane tests (`@@ -588`).** The closed list asserted port by port; the probers asserted with **IP destinations** on the ports where the tag is ambiguous (`:9091` on both hosts, `:81`, `:3003`, `:2049`, `:5000`); the deny block uses **IP sources**, never `tag:server`. In the file, the reason: kavure is both `tag:server` and `tag:monitoring`, so `tag:server → tag:server:3001` is *accepted* by (5d) and that deny would be false. A test that cannot fail is worse than no test.

```diff
@@ -585,42 +745,87 @@
 
 		// --- Member → Syncthing transport (grant 9): the vault keeps
 		// syncing to the phones over the tailnet when they are off the LAN. ---
 		{ "src": "ceduardorodrig@gmail.com", "proto": "tcp", "accept": ["tag:server:22000"] },
 		{ "src": "ceduardorodrig@gmail.com", "proto": "udp", "accept": ["tag:server:22000"] },
 
-		// --- Member ↔ KDE Connect (grant 12). ---
+		// --- Member ↔ KDE Connect (grant 12): tcp AND udp, both granted, both pinned. ---
 		{ "src": "ceduardorodrig@gmail.com", "proto": "tcp", "accept": ["tag:server:1716"] },
+		{ "src": "ceduardorodrig@gmail.com", "proto": "udp", "accept": ["tag:server:1716"] },
 
-		// --- The server plane (every consumer class the guard must cover). ---
-		// The scraper (tag:monitoring) must reach every exporter (tag:server):
-		{ "src": "tag:monitoring", "accept": ["tag:server:9100"] },
-		// promtail (tag:server) must reach Loki (tag:monitoring) — the reverse:
-		{ "src": "tag:server", "accept": ["tag:monitoring:3100"] },
-		// The server-to-server control plane (NFS :2049, Swarm raft :2377):
-		{ "src": "tag:server", "accept": ["tag:server:2049"] },
-		{ "src": "tag:server", "accept": ["tag:server:2377"] },
-		// docker-socket-proxy: closed between servers, open only to the Homepage host.
-		{
-			"src": "tag:server",
-			"proto": "tcp",
-			"accept": ["tag:server:22", "tag:server:2374", "tag:server:2376", "tag:server:5000", "tag:server:7946", "tag:server:9095"],
-			"deny": ["tag:server:2375"],
-		},
-		{ "src": "tag:server", "proto": "udp", "accept": ["tag:server:4789", "tag:server:7946"] },
+		// --- THE SERVER PLANE (grant 5, now a CLOSED list). One assertion per
+		// port; where a tag cannot tell two hosts apart, the destination is an
+		// IP (`:9091`, `:2049`, `:5000`). ---
+		// Exporter scrape (grant 4): kavure → every host's node_exporter, plus
+		// the three real scrape targets on :9095 and :5678.
+		{ "src": "tag:monitoring", "proto": "tcp", "accept": ["tag:server:9100", "tag:server:9095", "tag:server:5678"] },
+		// promtail (tag:server) → Loki (tag:monitoring) — the reverse:
+		{ "src": "tag:server", "proto": "tcp", "accept": ["tag:monitoring:3100"] },
+		// server → server, exactly the closed list (grant 5 + 5b + 5c + 5f):
+		{ "src": "tag:server", "proto": "tcp", "accept": [
+			"tag:server:22", "tag:server:2377", "tag:server:7946", "tag:server:22000",
+			// single destination: NFS and the registry live on psicopompo only
+			"100.82.51.112:2049", "100.82.51.112:5000",
+			// (5f) config-only paths
+			"100.82.51.112:9090", "100.82.51.112:11434",
+			"100.124.146.77:5053", "100.115.253.109:8083", "100.115.253.109:8443",
+		] },
+		{ "src": "tag:server", "proto": "udp", "accept": ["tag:server:7946", "tag:server:4789", "tag:server:22000"] },
+		// THE TWO PROBERS (grant 5d). Homepage runs on kavure (tag:monitoring);
+		// Uptime Kuma runs on ybytu and has no distinguishing tag, so it is
+		// pinned by IP. Both lists are subsets of the 5d port list — the point
+		// is that the two hosts that collide are asserted by IP, not by tag.
+		{ "src": "tag:monitoring", "proto": "tcp", "accept": [
+			"100.94.209.99:81",        // NPM admin (Homepage tile)
+			"100.124.146.77:9091",     // Prometheus — the kavure half of :9091
+			"100.94.209.99:9091",      // Transmission — the kuaray half of :9091
+			"100.124.146.77:3001",     // zomboid-panel: probed, not member-open
+			"100.94.209.99:9099",      // Stenio Sentinel health
+			"100.115.253.109:8083",    // ntfy
+		] },
+		{ "src": "100.115.253.109", "proto": "tcp", "accept": [
+			"100.94.209.99:81",
+			"100.94.209.99:9091",
+			"100.124.146.77:9091",
+			"100.94.209.99:8446",      // Frappe (Kuma monitor #123)
+			"100.82.51.112:5000",      // registry catalogue (Kuma #151)
+		] },
+		// docker-socket-proxy: closed between servers, open only to kavure (5a).
 		{ "src": "tag:monitoring", "proto": "tcp", "accept": ["tag:server:2375"] },
-		// The WoL dispatcher & workstation (tag:server) reach the member WoL relay / SSH on kururu:
-		{ "src": "tag:server", "accept": ["100.127.188.45:9096", "100.127.188.45:22"] },
-		// The scraper reaches kururu's node_exporter (HB-018):
-		{ "src": "tag:monitoring", "accept": ["100.127.188.45:9100"] },
-		// The Homepage (ybytu, tag:server) reaches the Funnel node (tag:edge):
+		// The WoL dispatcher and the workstation reach the relay / SSH on kururu:
+		{ "src": "tag:server", "proto": "tcp", "accept": ["100.127.188.45:22", "100.127.188.45:9096"] },
+		{ "src": "tag:monitoring", "proto": "tcp", "accept": ["100.127.188.45:9100"] },
+		// Probers → the Funnel node (grant 11), and the peer-relay underlay (5e):
 		{ "src": "tag:server", "accept": ["tag:edge:443"] },
-		// The tagged source still reaches the relay hosts' underlay port:
-		{ "src": "tag:server", "accept": ["100.115.253.109:40000", "100.124.146.77:40000"] },
+		{ "src": "tag:server", "proto": "tcp", "accept": ["100.115.253.109:40000", "100.124.146.77:40000"] },
+		{ "src": "tag:server", "proto": "udp", "accept": ["100.115.253.109:40000", "100.124.146.77:40000"] },
+
+		// --- DENY PINS for the server class. `src` is an IP, never
+		// `tag:server`: kavure carries tag:server AND tag:monitoring, so a
+		// `tag:server → tag:server:3001` deny would be FALSE (5d grants it to
+		// kavure) and a passing CI would be a lie. This is the trap the old
+		// 22 tests fell into. ---
+		{ "src": "100.82.51.112", "proto": "tcp", "deny": [
+			"tag:server:2375", "tag:server:3001", "tag:server:3003",
+			"100.94.209.99:9091", "100.94.209.99:2049", "100.94.209.99:5000",
+		] },
+		{ "src": "100.94.209.99", "proto": "tcp", "deny": [
+			"tag:server:2375", "tag:server:3001", "tag:server:3003",
+			"100.94.209.99:9091", "100.94.209.99:2049", "100.94.209.99:5000",
+		] },
+		{ "src": "100.66.224.34", "proto": "tcp", "deny": [
+			"tag:server:2375", "tag:server:3001", "tag:server:3003",
+			"100.94.209.99:9091", "100.94.209.99:2049", "100.94.209.99:5000",
+		] },
+		// ybytu IS a prober (5d), so it keeps :3001 and kuaray:9091; the rest holds.
+		{ "src": "100.115.253.109", "proto": "tcp", "deny": [
+			"tag:server:2375", "tag:server:3003",
+			"100.94.209.99:2049", "100.94.209.99:5000",
+		] },
 
-		// --- DENY pins: infrastructure ports a member must NOT reach. ---
+		// --- Member DENY pins: infrastructure ports a member must NOT reach. ---
 		{ "src": "ceduardorodrig@gmail.com", "deny": ["tag:server:2375", "tag:server:2049", "tag:registry:5000"] },
 
 		// ==================================================================
 		// NOT PINNABLE — documented so the next agent does not "fix" it.
 		//
 		// • SHARED users (the game players): `autogroup:shared` is rejected
```

## 4. (c) The new `tests` block, in full

Rules this block obeys, and why each one is there:

1. **One assertion per port.** A test destination is `host:port` and `port` is a single numeric port (official syntax, `/docs/reference/syntax/policy-file?section=tests`). Every grant range is therefore expanded: `udp:2456-2458` → `2456`, `2457`, `2458`; `udp:16261-16262` → `16261`, `16262`. The live block asserts only the first port of each range (`policy.hujson:554-555`), which is how a two-port cut can pass CI.
2. **One assertion per IP where the tag is coarser than the truth.** `tag:server:9091` resolves to *two* services (Prometheus on kavure, Transmission on kuaray), `tag:server:2049` and `:5000` resolve to hosts that do not serve them, and `tag:server` includes kavure — which is also the prober. Those assertions name `100.124.146.77` / `100.94.209.99` / `100.82.51.112` directly.
3. **Deny pins never use a tag as `src`.** kavure carries `tag:server` *and* `tag:monitoring`; a `"src": "tag:server"` deny of `tag:server:3001` would be evaluated against kavure, which (5d) allows, and the assertion would fail — or, worse, if it passed it would be asserting something the data plane does not do.
4. **Every granted member port has an assertion, and every removed one has a deny.** An unasserted grant is a rule that can be deleted without CI noticing; an unasserted removal can come back the same way.

Totals: **30 test blocks, 123 destinations** — 121 tailnet assertions (all evaluated by `acl_sim.py`, 0 failing) plus the subnet-route and exit-node assertions (`192.168.3.1:22`, `198.51.100.8:22`) which no local simulator can resolve and which the Tailscale engine does evaluate.

```hujson
	"tests": [
		// ==================================================================
		// THE CI GUARD — why these tests exist (read before editing).
		//
		// The owner's fear, verbatim: "da medo de perder acesso a serviços e
		// ter que ficar pescando durante semanas o que quebrou acesso e o que
		// não." Phase 3 (HB-049) proved it: deleting the allow-all grant
		// silently cut nine catalogue tiles and the Valheim ports, and CI
		// stayed green — because `tests` pinned only a handful of paths.
		//
		// These tests pin the EXPECTED-reach set, so a future tighten FAILS
		// CI instead of silently cutting an access. The set is the Homepage
		// tiles (the machine-readable "what the owner clicks":
		// ybytu:/home/ubuntu/homelab/homepage/config/services.yaml), the
		// games, the public portals, the admin paths and the server plane.
		// The per-consumer matrix is mnemocine/guides/acl-lockout-audit.md §4.
		//
		// Rules that keep it honest and stable:
		//   • a test `src` cannot be an autogroup ("unknown user or host"),
		//     so the member paths use the concrete owner e-mail;
		//   • a test `dst` cannot be a CIDR, so the subnet router is pinned
		//     with a representative address inside the routed /24;
		//   • only STATIC ports and tags are pinned — nothing that changes on
		//     its own (no dynamic IPs, no transient state);
		//   • SHARED users cannot be pinned — see the note at the end.
		// ==================================================================

		// --- Member → the catalogue (grant 1), TCP. ONE ASSERTION PER PORT:
		// a test destination is `host:port` with a SINGLE numeric port — a
		// grant range needs one entry per port (official syntax,
		// /docs/reference/syntax/policy-file?section=tests). Grouped by host
		// so the diff reads like kavure:/srv/data/homepage/config/services.yaml.
		{
			"src": "ceduardorodrig@gmail.com",
			"proto": "tcp",
			"accept": [
				// psicopompo
				"tag:server:8384",  // Syncthing web (also kuaray, ybytu)
				"tag:server:47992", // Punktfunk console
				"tag:server:9095",  // hl-infer (also minecraft-status on kavure)
				"tag:server:8188",  // ComfyUI
				"tag:server:61208", // Glances (every host)
				"tag:server:9090",  // StênioREC
				// kavure
				"tag:server:80",    // Pi-hole admin
				"tag:server:443",   // Pi-hole admin (TLS)
				"tag:server:3000",  // AioStreams (also AdGuard on ybytu)
				"tag:server:3002",  // Grafana (also Uptime Kuma on ybytu)
				"tag:server:3003",  // Homepage — THE dashboard (v3: replaced 3001)
				"tag:server:3100",  // Loki
				"tag:server:4533",  // Navidrome
				"tag:server:5053",  // unbound (kavure)
				"tag:server:5678",  // n8n
				"tag:server:8000",  // Comet
				"tag:server:8080",  // SearXNG
				"tag:server:8083",  // Calibre Web (also Ntfy on ybytu)
				"tag:server:8123",  // Home Assistant
				"tag:server:8444",  // Crafty Controller
				"tag:server:9091",  // Prometheus (kavure) AND Transmission (kuaray)
				"tag:server:9093",  // Alertmanager
				"tag:server:9096",  // WoL dispatcher
				"tag:server:9097",  // unbound status
				"tag:server:18554", // (unchanged from the live grant)
				"tag:server:18555", // (unchanged from the live grant)
				"tag:server:25565", // Minecraft (TCP path)
				// kuaray
				"tag:server:3030",  // Vert
				"tag:server:5030",  // slskd
				"tag:server:8085",  // WordPress (Miracena) — the guard caught this
				"tag:server:81",    // Nginx Proxy Manager admin
				"tag:server:8191",  // Flaresolverr
				"tag:server:8265",  // Soularr
				"tag:server:8446",  // Frappe (`tailscale serve`, kuaray)
				"tag:server:8686",  // Lidarr
				"tag:server:9696",  // Prowlarr
			],
		},

		// --- Member → the catalogue, NEGATIVE pins (v3). `tcp:3001` is
		// zomboid-panel and leaves the member catalogue; `tcp:8082` has no
		// listener anywhere. If either comes back, a test fails, not a tile. ---
		{
			"src": "ceduardorodrig@gmail.com",
			"proto": "tcp",
			"deny": ["tag:server:3001", "tag:server:8082"],
		},

		// --- Member → the GAMES (grant 1), UDP. NOTE: the grant carries
		// `udp:2456-2458` and `udp:16261-16262`; a test cannot express a range,
		// so every port in it gets its own assertion. A range with one test on
		// its first port hides the other two, which is how the Valheim cut
		// survived CI in phase 3. ---
		{
			"src": "ceduardorodrig@gmail.com",
			"proto": "udp",
			"accept": [
				"tag:server:25565", // Minecraft (Java + Bedrock)
				"tag:server:24454", // Minecraft voice chat
				"tag:server:2456",  // Valheim — one per port of udp:2456-2458
				"tag:server:2457",  // Valheim
				"tag:server:2458",  // Valheim
				"tag:server:16261", // Project Zomboid — one per port of 16261-16262
				"tag:server:16262", // Project Zomboid
				"tag:server:9777",  // Punktfunk native streaming (QUIC)
			],
		},

		// --- Member → the PUBLIC portals and Funnels (grant 1c). MagicDNS
		// resolves the portal/service names to the edge node's TAILNET IP, so a
		// member browser reaches tag:edge:443, tag:edge:8443 and tag:edge:10000 over the tailnet. ---
		{ "src": "ceduardorodrig@gmail.com", "accept": ["tag:edge:443", "tag:edge:8443", "tag:edge:10000"] },

		// --- Member → SSH (grant 6 network path + the `ssh` section). Both
		// are required for Tailscale SSH; the sshTests below pin the auth. ---
		{ "src": "ceduardorodrig@gmail.com", "proto": "tcp", "accept": ["tag:server:22"] },

		// --- Member → the LAN behind the subnet router (grant 3). A test
		// `dst` cannot be a CIDR, so pin a representative address inside the
		// routed 192.168.3.0/24 (the gateway). ---
		{ "src": "ceduardorodrig@gmail.com", "accept": ["192.168.3.1:22"] },

		// --- Member → the exit node (grant 2), pinned POSITIVELY. A public
		// address in the documentation range (198.51.100.0/24) is only
		// reachable through an exit node. A `deny` here would be false by
		// construction: members DO have autogroup:internet (PR #9 lesson). ---
		{ "src": "ceduardorodrig@gmail.com", "accept": ["198.51.100.8:22"] },

		// --- Member → DNS (grant 8): the two tailnet resolvers on :53
		// (Pi-hole on kavure, AdGuard on ybytu), UDP + TCP (TCP is the
		// truncation fallback). Without this nothing resolves. ---
		{ "src": "ceduardorodrig@gmail.com", "proto": "udp", "accept": ["100.124.146.77:53", "100.115.253.109:53"] },
		{ "src": "ceduardorodrig@gmail.com", "proto": "tcp", "accept": ["100.124.146.77:53", "100.115.253.109:53"] },

		// --- Member → Syncthing transport (grant 9): the vault keeps
		// syncing to the phones over the tailnet when they are off the LAN. ---
		{ "src": "ceduardorodrig@gmail.com", "proto": "tcp", "accept": ["tag:server:22000"] },
		{ "src": "ceduardorodrig@gmail.com", "proto": "udp", "accept": ["tag:server:22000"] },

		// --- Member ↔ KDE Connect (grant 12): tcp AND udp, both granted, both pinned. ---
		{ "src": "ceduardorodrig@gmail.com", "proto": "tcp", "accept": ["tag:server:1716"] },
		{ "src": "ceduardorodrig@gmail.com", "proto": "udp", "accept": ["tag:server:1716"] },

		// --- THE SERVER PLANE (grant 5, now a CLOSED list). One assertion per
		// port; where a tag cannot tell two hosts apart, the destination is an
		// IP (`:9091`, `:2049`, `:5000`). ---
		// Exporter scrape (grant 4): kavure → every host's node_exporter, plus
		// the three real scrape targets on :9095 and :5678.
		{ "src": "tag:monitoring", "proto": "tcp", "accept": ["tag:server:9100", "tag:server:9095", "tag:server:5678"] },
		// promtail (tag:server) → Loki (tag:monitoring) — the reverse:
		{ "src": "tag:server", "proto": "tcp", "accept": ["tag:monitoring:3100"] },
		// server → server, exactly the closed list (grant 5 + 5b + 5c + 5f):
		{ "src": "tag:server", "proto": "tcp", "accept": [
			"tag:server:22", "tag:server:2377", "tag:server:7946", "tag:server:22000",
			// single destination: NFS and the registry live on psicopompo only
			"100.82.51.112:2049", "100.82.51.112:5000",
			// (5f) config-only paths
			"100.82.51.112:9090", "100.82.51.112:11434",
			"100.124.146.77:5053", "100.115.253.109:8083", "100.115.253.109:8443",
		] },
		{ "src": "tag:server", "proto": "udp", "accept": ["tag:server:7946", "tag:server:4789", "tag:server:22000"] },
		// THE TWO PROBERS (grant 5d). Homepage runs on kavure (tag:monitoring);
		// Uptime Kuma runs on ybytu and has no distinguishing tag, so it is
		// pinned by IP. Both lists are subsets of the 5d port list — the point
		// is that the two hosts that collide are asserted by IP, not by tag.
		{ "src": "tag:monitoring", "proto": "tcp", "accept": [
			"100.94.209.99:81",        // NPM admin (Homepage tile)
			"100.124.146.77:9091",     // Prometheus — the kavure half of :9091
			"100.94.209.99:9091",      // Transmission — the kuaray half of :9091
			"100.124.146.77:3001",     // zomboid-panel: probed, not member-open
			"100.94.209.99:9099",      // Stenio Sentinel health
			"100.115.253.109:8083",    // ntfy
		] },
		{ "src": "100.115.253.109", "proto": "tcp", "accept": [
			"100.94.209.99:81",
			"100.94.209.99:9091",
			"100.124.146.77:9091",
			"100.94.209.99:8446",      // Frappe (Kuma monitor #123)
			"100.82.51.112:5000",      // registry catalogue (Kuma #151)
		] },
		// docker-socket-proxy: closed between servers, open only to kavure (5a).
		{ "src": "tag:monitoring", "proto": "tcp", "accept": ["tag:server:2375"] },
		// The WoL dispatcher and the workstation reach the relay / SSH on kururu:
		{ "src": "tag:server", "proto": "tcp", "accept": ["100.127.188.45:22", "100.127.188.45:9096"] },
		{ "src": "tag:monitoring", "proto": "tcp", "accept": ["100.127.188.45:9100"] },
		// Probers → the Funnel node (grant 11), and the peer-relay underlay (5e):
		{ "src": "tag:server", "accept": ["tag:edge:443"] },
		{ "src": "tag:server", "proto": "tcp", "accept": ["100.115.253.109:40000", "100.124.146.77:40000"] },
		{ "src": "tag:server", "proto": "udp", "accept": ["100.115.253.109:40000", "100.124.146.77:40000"] },

		// --- DENY PINS for the server class. `src` is an IP, never
		// `tag:server`: kavure carries tag:server AND tag:monitoring, so a
		// `tag:server → tag:server:3001` deny would be FALSE (5d grants it to
		// kavure) and a passing CI would be a lie. This is the trap the old
		// 22 tests fell into. ---
		{ "src": "100.82.51.112", "proto": "tcp", "deny": [
			"tag:server:2375", "tag:server:3001", "tag:server:3003",
			"100.94.209.99:9091", "100.94.209.99:2049", "100.94.209.99:5000",
		] },
		{ "src": "100.94.209.99", "proto": "tcp", "deny": [
			"tag:server:2375", "tag:server:3001", "tag:server:3003",
			"100.94.209.99:9091", "100.94.209.99:2049", "100.94.209.99:5000",
		] },
		{ "src": "100.66.224.34", "proto": "tcp", "deny": [
			"tag:server:2375", "tag:server:3001", "tag:server:3003",
			"100.94.209.99:9091", "100.94.209.99:2049", "100.94.209.99:5000",
		] },
		// ybytu IS a prober (5d), so it keeps :3001 and kuaray:9091; the rest holds.
		{ "src": "100.115.253.109", "proto": "tcp", "deny": [
			"tag:server:2375", "tag:server:3003",
			"100.94.209.99:2049", "100.94.209.99:5000",
		] },

		// --- Member DENY pins: infrastructure ports a member must NOT reach. ---
		{ "src": "ceduardorodrig@gmail.com", "deny": ["tag:server:2375", "tag:server:2049", "tag:registry:5000"] },

		// ==================================================================
		// NOT PINNABLE — documented so the next agent does not "fix" it.
		//
		// • SHARED users (the game players): `autogroup:shared` is rejected
		//   as a test `src` ("unknown user or host"), and naming the shared
		//   user's e-mail is accepted by the parser but the test engine does
		//   NOT model shared access — it asserts "want: Accept, got: Drop"
		//   for a path that works live (tailscale#9259, verified 2026-10-13).
		//   Grant (1b) is therefore guarded LIVE (a shared player connects),
		//   not by CI.
		// • The PEER RELAY capability (`tailscale.com/cap/relay`): app-level
		//   (no `ip`), invisible to network-layer `tests`; covered by the
		//   underlay pin above plus a live `tailscale status` check.
		// • The Funnel attribute (`nodeAttrs.target = tag:edge`): app-level,
		//   verified live.
		// ==================================================================
	],
```

## 5. (d) Application order — five steps, step 0 applies nothing

The order is the one `acl-consolidated.md` §5 already argues for: configuration before ports, because a policy merge is cluster-wide in seconds and hides its gaps until something breaks. v3 changes only the policy, so it enters at that §5 step 3 — but it must not be *reported* as containing the server class.

| Step | What | Where | Time | If it fails |
|---|---|---|---|---|
| **0** | **`validate` + `preview`** — the file is checked and the three critical paths are previewed; **nothing is applied** | psicopompo, API + local tools | 5 min | Fix the file. No state changed, no rollback needed. |
| 1 | Snapshot the live policy and open the branch | the clone | 3 min | Stop; nothing changed on the tailnet. |
| 2 | PR → merge (merge **is** the apply, GitOps) | GitHub → tailnet | seconds | Server-side tests reject the file; the tailnet keeps the old policy. |
| 3 | Verify from the nodes and from a member device | kavure, kuaray, psicopompo + one phone | 10 min (the clock) | Go to step 4. |
| 4 | Close the window: revert **or** record | git / vault | 2 min | — |

### Step 0 — validate and preview (nothing applied)

`POST /acl/validate` runs the file's `tests` without applying anything; a failure returns the assertion list instead of a policy. The semantics are the ones the policy file already records in its own header (`policy.hujson:463-465`: "If an assertion fails, Tailscale REJECTS the file (applies nothing)") and the endpoint is the API's "Validate and test policy file". The API key comes from the sops store and is never echoed; the commands below read it from the environment.

```bash
cd /mnt/NVME_PCI/homelab/mnemocine-acl
git apply --check /home/edu/.hermes/cache/scratch/acl-v3.diff && echo "diff applies cleanly"

# 1) local consistency gate (my simulator, not Tailscale's engine):
python3 /home/edu/.hermes/cache/scratch/acl_sim.py /home/edu/.hermes/cache/scratch/policy-v3.hujson
#   -> 30 grants, 30 test blocks, 121 assertions, 0 failing
python3 /home/edu/.hermes/cache/scratch/acl_matrix.py      # the 16-row before/after matrix

# 2) the real gate — runs the tests server-side, applies nothing:
curl -sS -X POST \
  "https://api.tailscale.com/api/v2/tailnet/chimaera-heptatonic.ts.net/acl/validate" \
  -u "$TS_API_KEY:" -H 'Content-Type: application/hujson' \
  --data-binary @/home/edu/.hermes/cache/scratch/policy-v3.hujson
#   -> empty JSON object on success; a list of failed assertions otherwise
```

**Preview** is the second half of step 0: the same three pairs, evaluated against the candidate file without saving it. Either the console (Access controls → **Preview**, paste the candidate file) or the API endpoint `POST /api/v2/tailnet/{tailnet}/acl/preview` — the endpoint and its section are documented, the request body must be copied from that section at use time, and is **not verified** in this document. The three pairs, and the expected answer:

| Pair | Expected | Why this one |
|---|---|---|
| `100.124.146.77 → 100.94.209.99:81` (tcp) | Accept | Homepage's own probe; the patch turns it into Drop |
| `100.115.253.109 → 100.94.209.99:9091` (tcp) | Accept | Kuma monitoring Transmission |
| `100.82.51.112 → 100.94.209.99:9091` (tcp) | **Drop** | no server role; the half of `:9091` that must stay closed |

### Step 1 — snapshot and branch

```bash
cd /mnt/NVME_PCI/homelab/mnemocine-acl
git fetch origin && git switch -c wave1/acl-v3 origin/main

# the rollback artifact: the live policy as the server has it now, plus its ETag
curl -sS -D /tmp/acl-headers.txt -u "$TS_API_KEY:" \
  "https://api.tailscale.com/api/v2/tailnet/chimaera-heptatonic.ts.net/acl" \
  -o /tmp/policy-live-2026-12-04.hujson
rg -i '^etag:' /tmp/acl-headers.txt        # recorded next to the file, for If-Match
sha256sum /tmp/policy-live-2026-12-04.hujson

git apply /home/edu/.hermes/cache/scratch/acl-v3.diff
git diff --check && git diff --stat        # 8 hunks, 264 insertions / 59 deletions (comments included)
```

### Step 2 — PR and merge

The merge is the apply: GitOps pushes the file and the server runs `tests` before accepting it. The PR body carries §1 and the matrix; reviewers read the diff, not the prose. Title: `acl(v3): Homepage on kavure:3003, closed server plane, probers by host`.

### Step 3 — verify from the nodes (the 10-minute clock)

The netmap only carries rules targeting *self*, so verify on each node, not on psicopompo.

```bash
for h in psicopompo kavure kuaray ybyra ybytu; do
  printf '%s rules=%s\n' "$h" "$(ssh $h 'sudo tailscale debug netmap | jq ".PacketFilter|length"')"
done
# baseline today: kavure 18, ybytu 16, ybyra 9, psicopompo 9 (kuaray did not answer in this pass).
# Expect EVERY count to change and none to be 1 — a count of 1 means the node sees no grants at all.

# from kavure (Homepage) and from a member phone:
curl -s -m5 -o /dev/null -w 'kuaray:81  %{http_code}\n' http://100.94.209.99:81/
curl -s -m5 -o /dev/null -w 'kavure:3003 %{http_code}\n' http://100.124.146.77:3003/
# from psicopompo (must now be closed):
curl -s -m5 -o /dev/null -w 'kuaray:9091 %{http_code}\n' http://100.94.209.99:9091/   # expect 000
curl -s -m5 -o /dev/null -w 'kuaray:2049 %{http_code}\n' http://100.94.209.99:2049/   # expect 000

# the two paths a closed grant (5) is most likely to break:
curl -s -m5 'http://100.124.146.77:9091/api/v1/query?query=up%7Bjob%3D%22hl-infer%22%7D' | jq -r '.data.result[0].value[1]'  # 1
ssh ybytu 'sudo sqlite3 /home/ubuntu/homelab/uptime-kuma/data/kuma.db \
  "select count(*) from heartbeat where status=0 and time > strftime(\"%s\",\"now\",\"-10 minutes\")*1000"'
# run this BEFORE the merge to get the baseline, then again inside the window:
# the number must not grow (Kuma: status 0 = DOWN, 1 = UP, 2 = PENDING)
```

### Step 4 — close the window: revert in ten minutes, or record

Under GitOps the console's **Configuration logs → Revert is unavailable** — the policy is not edited in the console, so there is no console revision to revert to (`/docs/features/tailnet-policy-file/manage-tailnet-policies`, "Revert changes": "You cannot revert the tailnet policy file if you are using GitOps"). The rollback order is therefore:

1. `git revert <merge-sha> && git push` — the normal path, under a minute, and it re-runs the same tests in reverse.
2. If GitHub is unreachable: `POST /acl` with the snapshot from step 1 and `If-Match: <etag>` so a concurrent edit is not overwritten. **The `tailscale` CLI does not write the policy file** — there is no command for it; the API or the console editor is the only other path.
3. If neither works and the member path is broken: the emergency access is the LAN (`192.168.3.0/24`, still unfiltered — §6, item 1), not the ACL.

Ten minutes is the whole window because the failure this change can cause is a *silent* Drop, not a lockout: the SSH path is `tag:server → tag:server:22` (grant 5, kept) and `autogroup:admin → tag:server:22` (grant 6, untouched), so a merge cannot cut the admin's own shell. That is an argument, not a test — see §6, item 1.

## 6. (e) What this document does **not** affirm

1. **The lockout is not documented, and no rehearsal exists.** There is no written, exercised procedure for "the merge cut the path the owner needs". `/mnt/NVME_PCI/agentic-ai/mnemocine/network/acl-hardening.md:185` lists "one lockout risk" as the cost of the whole change and never names it; `/mnt/NVME_PCI/agentic-ai/mnemocine/network/acl-hardening.md:149` notes the console lockout is active and the clone can be behind `main`. v3 is built so the admin shell cannot be cut (grant 5 keeps `:22`, grant 6 is untouched), but that is a reading of the file, not an executed rollback. Nobody has rehearsed a `git revert` under a failing netmap.
2. **The NFS filehandle is not tested.** v3 fixes *who* reaches `2049` (psicopompo only). It does not claim that a client cannot use a filehandle outside its export, nor that `sec=sys` isolates users — `nfs.md` contains no measurement for a forged handle, and `/mnt/NVME_PCI/agentic-ai/mnemocine/network/acl-hardening.md:125` says the protocol answer is `sec=krb5`, a project. Any statement that "the backup is contained" is false at the export layer; 21 `rw` client entries remain (`/mnt/NVME_PCI/agentic-ai/mnemocine/network/acl-consolidated.md:43`).
3. **There is no per-port telemetry.** `ss -tnp state established` is a snapshot: it sees long-lived sockets, not the 200 ms HTTP call that fails once an hour. The closed list in (5) is a floor built from listeners (`ss`), configuration (`services.yaml`, `kuma.db`, `/mnt/NVME_PCI/agentic-ai/mnemocine/network/dns.md:120`, `/mnt/NVME_PCI/agentic-ai/mnemocine/services/autopilot.md:57`), one 7-day counter (40 320 scrapes on `hl-infer`) and one live probe (`psico:9090/v1/health` → 200 from kavure). A short-lived path that nobody documented can exist and be invisible — that is the residual risk of every port list, including this one.
4. **One measured path has no grant that explains it.** From ybytu, `ping 100.127.188.45` answers (`1 packets transmitted, 1 received`), and a TCP connect to `:22` succeeds — that one is grant (10). The ICMP exchange is not explained by any rule I can find in `tailscale debug netmap` on ybytu (the only filter that names `100.127.188.45` from a tag:server source is `:9100`). v3 neither blesses it nor closes it: it keeps `icmp:*` inside (5) exactly as today and leaves the anomaly recorded rather than guessed at.
5. **A passing `tests` run is not liveness.** Every assertion here proves the policy's intent. `tag:server:3003` would pass with the Homepage container stopped. The step-3 curl matrix is what checks the data plane, and it covers sixteen paths, not all of them.
6. **`acl_sim.py` is a reading, not an engine.** It expands tags from `tailscale status --json` and applies the union of grants. It agrees with the live file (71/71 assertions) and with v3 (121/121), which is evidence that it models this policy family, not proof that it models Tailscale. `POST /acl/validate` is the only authority.

## 7. Evidence, and what was not done

- The live policy was **not edited**: `git hash-object policy.hujson` → `ec9bb115af6e68cc56a9a91573ea6e65a7e9100b`, identical to `origin/main:policy.hujson`. The clone's only other change is a pre-existing `M README.md` and two untracked files (`policy.hujson.patch`, `policy.hujson.proposed`).
- No policy was applied, no tag was added, no node was touched. The API was **not** called (no token was read or printed): step 0 is written for the owner or CI to run.
- Artifacts in `/home/edu/.hermes/cache/scratch/`: `policy-v3.hujson` (860 lines), `acl-v3.diff` (8 hunks, 491 lines), `acl_sim.py`, `acl_matrix.py`, `tests_block.hujson`, `nodes.json`.
- Deterministic gap this review needed and did not have: a gate that evaluates a candidate policy's tests against the grant union and the live tag inventory. Filed as **GB-669** through `stenio opportunity add` (origin: this review), with `acl_sim.py` as the evidence.
- Local checks run: `python3 acl_sim.py` on the live file, the patch and v3; `python3 acl_matrix.py`; HUJSON parse with duplicate-key detection on all three (v3: 30 grants, 30 test blocks, 6 tag owners, no duplicate keys); `git apply --check` of the diff against the live file.

### Reviewer checklist — six questions that should be able to reject this document

1. Is there a port in (5) with no listener and no config? (Defence: each is named in the comment; `40000/tcp` is the one kept *without* a listener, on purpose.)
2. Is there a listener that a prober or a server needs and (5)/(5d)/(5f) omits? (Defence: the 5d list is the union of 54 Homepage URLs and 50 Kuma monitors; `8446`, `9099`, `47992`, `61208`, `9098` are the ones a reviewer is most likely to think are missing.)
3. Does any `src` selector match more hosts than its comment claims? (Defence: `tag:monitoring` is kavure only — 1 of 15; `100.115.253.109` is ybytu.)
4. Would any `deny` assertion still pass if its rule were deleted? (Defence: deny `src` is an IP, never `tag:server`.)
5. Does closing (5) break the two things that are not servers but live on them — Kuma and Homepage? (Defence: matrix rows 5–9, and they are the reason D4 exists.)
6. Is the rollback a real artifact? (Defence: the snapshot from step 1 plus `If-Match`; and the honest note that the console Revert is unavailable under GitOps.)
