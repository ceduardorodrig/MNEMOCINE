---
tags: [homelab, network, acl]
pending: []
---

[ACL-SPEC-V4]

# ACL v4 — the spec that answers the rejection, and the regression v3 introduced

> [!summary] What this is
> v3 was rejected by two of three blind reviewers. One of the three blockers was not a polish item: with `tag:server` on psicopompo and grant (5) closed to nine ports, the owner's own workstation lost **42 of 45** service endpoints — Homepage, NPM, Frappe, WordPress, Grafana, n8n, Prometheus. v4 fixes that with a **purpose tag** (`tag:workstation` on psicopompo) rather than by reopening the server class, replaces the pinned prober IP with `tag:prober` (kavure + ybytu-vnic), de-duplicates `tcp:8446`, **generates** the tests artifact from the policy instead of typing it, adds an assertion that actually locks the port closure, moves the rollback ETag read to the moment of restore, and puts a **48 h observation window** with three manual exercises between the merge and the word "success". Nothing here is applied: no policy, no tag, no node. `acl_sim.py` on the final file: **31 grants, 33 test blocks, 146 assertions, 0 failing**.

- Date: 2026-12-04/05 (−03), `date -Iseconds` → `2026-12-04T23:55:29-03:00`.
- Base: `0821c42`; `git hash-object policy.hujson` = `origin/main:policy.hujson` = `ec9bb115af6e68cc56a9a91573ea6e65a7e9100b` (unchanged since v3 — nothing was applied in between).
- Artifacts, all in `/home/edu/.hermes/cache/scratch/`: `policy-v4.hujson` (991 lines), `acl-v4.diff` (13 hunks, +391 / −59, `git apply --check` OK), `tests_block_v4.hujson` (291 lines, 33 blocks, 148 destinations), `acl_sim.py` (the gate), `acl_v4_matrix.py`, `gen_tests_block.py`, `build_policy_v4.py` (the 15 asserted edits that produce the policy), `nodes-v4.json` (the inventory after step 0.5).
- Reviewer's three questions, unchanged: (1) is every port in the closed list backed by a listener or a config, and is anything reachable today left out; (2) does any `src` selector match more hosts than the comment says; (3) would a test still pass if the rule were deleted.

## 0. What changed since v3, and the review that forced it

| # | Blocker, as the review stated it | What v3 did | What v4 does | Proof |
|---|---|---|---|---|
| **1** | **Admin regression.** psicopompo carries `tag:server` + `tag:registry`, and a tagged device connects **as the tag**, not as `autogroup:member`. With grant (5) closed, `psico → kavure:3003` = Drop and 42–45 of 45 service ports are lost per host. | Closed grant (5) to nine ports, left grant (1) `src` as `["autogroup:member"]`, and wrote a `deny` pin asserting `100.82.51.112 → tag:server:3003` — i.e. it encoded the regression as intended behaviour. | `tag:workstation` (purpose: *a tagged device a human sits at*) added to grant (1)'s `src`, plus grant (1d) for the Stenio ledger on kavure:8443, plus an 18-assertion test block. **One selector, no duplicated port list.** | §2.3 matrix: `live 45 / v3 3 / v4 40` of 45. Counter-check: kuaray and ybyra still reach **1 of 23** catalogue ports on kavure (only `:3100` promtail) — the server class did not widen. |
| **2** | **`tcp:8446` twice in grant (1).** | Carried in the compact port group *and* again in an annotated entry; the promise only covered duplicate **keys**. | One copy (annotated, at the end of the array). `acl_sim.py` now fails on a repeated value in **any** array. | `acl_sim.py policy-v3.hujson` → `STRUCT $.grants[0].ip: value 'tcp:8446' appears 2 times`; v4 → no STRUCT line. |
| **3** | **`tests_block.hujson` is not the block the diff produces** (29 blocks / 122 destinations vs 30 / 123; the UDP `:1716` assertion is missing). | Hand-maintained copy of the policy's `tests` array. | `gen_tests_block.py` **slices** the array out of `policy-v4.hujson`; the artifact is bytes copied from the policy, never typed. | `gen_tests_block.py --verify` → `33 blocks / 148 destinations \| identical: True`; `diff <(slice) tests_block_v4.hujson` → empty. The same command on v3 shows the missing `udp:1716` block. |
| **4** | **The rollback ETag goes stale.** Reading it at step 1 and sending it at restore returns 412. | Recorded `ETag` in step 1 and used it in step 4. | Step 4 opens with an explicit **re-GET at restore time**; the `If-Match` comes from *that* response, and the file body is re-read with it. | §7 step 4; API doc: the GET response "includes an `ETag` header, which can be optionally included when setting the policy file to avoid missed updates" (https://tailscale.com/api#tag/policyfile). |
| **5** | **A 10-minute window is shorter than the detection latency** — the spec itself admits silent failure and weekly paths (backup 05:00, NFS, registry pull). | "Ten minutes is the whole window." | A **48 h observation window** with three manual exercises (`config-backup --dry-run`, an NFS remount + read, a registry pull, plus `stenio hub status`) and checks at +1 h / +24 h / +48 h. | §7 step 5, with pass criteria and the exact failure that each exercise catches. |
| **6** | **The closed port list has no assertion**: it can return to `tcp:1-2374` with every test green. | Nine-port list, zero assertions about the closure. | Two `deny` blocks (`tag:server → tag:server` on tcp `1/2374/2376/5432/3306/8084/65535` and udp `1/65535`) **plus** a policy-shape lint: no `ip` entry may span more than 3 ports. | Negative test: put `tcp:1-2374` back in grant (5) → `STRUCT grant 9: tcp:1-2374 spans 2374 ports (max 3)` and `FAIL tag:server -> tag:server:1 \| want deny`. §4. |
| **7** | Four false statements: 7 tagged nodes, not 6; ybytu also carries `tag:exit-node`; step 3 has 6 checks, not 16; "a tag cannot name a host" is false. | Each stated in v3 §0, D4, §6.5 and the 5d comment. | Corrected in §1 and in the policy comment; the 5d comment now argues the opposite and says why. | §1 table; `tailscale status --json` → 7 tagged of 15; `ybytu-vnic → tag:exit-node,tag:server`. |

### 0.1 Two things v4 adds that the review did not ask for

1. **Grant (1d) — the Stenio ledger path.** Found while measuring blocker 1, not on the reviewer's list. psicopompo's hub client is configured against `https://kavure.chimaera-heptatonic.ts.net:8443` (`~/.config/stenio/hub-remote.toml:1`; `/etc/stenio/owner-signers.toml` names the same origin on its `origin` key, line 5, root-only), and 8443 on kavure is `tailscale serve` in front of `127.0.0.1:8797` (`network/ports.md:123`). Grant (1c) covers 8443 only for `autogroup:member`, so v3 left the owner's own work ledger with a Drop. Pinned: `tag:workstation → 100.124.146.77:8443`. Without this, blocker 1 would have been "fixed" for the browser and left broken for the agent harness.
2. **The gate itself.** `acl_sim.py` now checks four things a reviewer should not have to check by eye: duplicate keys, duplicate values in arrays, port-range width, and dead tags. Each corresponds to a real defect in v2/v3, not to a hypothesis.

## 1. The measurement base, corrected

Everything below was read on this machine, not assumed.

| What | Command | Result |
|---|---|---|
| Nodes / tags | `tailscale status --json` | 15 nodes, **7 tagged** (not 6): psicopompo, ybyra, miracena, Kuaray, sumaenima, ybytu-vnic, kavure |
| ybytu's tags | same | `tag:exit-node`, `tag:server` — **not** "only tag:server" |
| Tag inventory after step 0.5 | `nodes-v4.json` | the same 7, with `tag:workstation` on psicopompo and `tag:prober` on kavure + ybytu-vnic |
| Working tree | `git hash-object policy.hujson` | `ec9bb115…` = `origin/main`; `M README.md` and two untracked files are pre-existing |
| psicopompo's role | `$HOME`, `uname`, this session | homelab server **and** the owner's desktop — the reason a purpose tag is the honest fix |

The four v3 statements that were wrong, and their replacement:

| v3 said | Measured | v4 says |
|---|---|---|
| "15 nodes, **6 tagged**" (§0) | 7 of 15 carry a tag | 7 of 15 |
| ybytu "whose only tag is `tag:server`" (D4, 5d comment) | `tag:exit-node` + `tag:server` | ybytu-vnic carries `tag:exit-node` and, after step 0.5, `tag:prober` |
| "step 3 … covers **sixteen** paths" (§6.5) | step 3 runs **6** data-plane checks (2 from kavure/member, 2 from psico, 1 Prometheus query, 1 Kuma SQL) plus a netmap count loop over 5 hosts; *sixteen* is the row count of `acl_matrix.py` | 6 checks in step 3; 45 in the v4 matrix |
| "**A tag cannot name one host**" (D4) | `tag:monitoring` names kavure — one node, by purpose; a purpose tag names whatever carries it | A tag names a **purpose**, and today one node carries it. That is a pin by inventory, not by accident, and it is what §9 chooses |

## 2. Blocker 1 — the admin regression, resolved and measured

### 2.1 The three options, measured

All three were evaluated with `acl_sim.py`'s engine against the 45 service endpoints of §2.3.

| Option | What it changes | psico → endpoints (of 45) | What it costs |
|---|---|---|---|
| **(a)** `src: ["tag:server"]` in grant (1) | one selector | 40 | Every server becomes a browsing class: kuaray and ybyra gain the whole catalogue (**23/23** on kavure) for no measured use. This is the boundary v3 was created to draw. |
| **(b)** `tag:workstation` on psicopompo, added to grant (1)'s `src` | one selector + one tag + one `tagOwners` line | **40** | One additive tag on an already-tagged device (step 0.5). kuaray/ybyra stay at **1/23**. |
| **(c)** keep `3003/81/8085/8446/3002/5678` open in grant (5), close the rest | six ports in the server plane | **12** | Restores the six named tiles and little else: the workstation still loses Homepage's own links (`3100`, `4533`, `8123`, `3000`, `9696`…), and every server regains six ports nobody asked for. Measured: 12 of 45. |

### 2.2 The choice, and why (b)

- **(a)** buys the workstation at the price of the class boundary; the reviewer's own criterion — "does any `src` selector match more hosts than the comment says" — is violated by construction, because `tag:server` now means "server **or** browser".
- **(c)** is the smallest patch and the largest lie: it restores 13 endpoints of 45 and would let the next reviewer say, correctly, that the fix was tuned to the six numbers in the review rather than to the use.
- **(b)** is exact: the device carries two purposes (registry/NAS **and** the desk the owner and the agents work from), and a tag is Tailscale's own mechanism for a second purpose — "you can assign multiple tags to a device to account for multiple purposes" (https://tailscale.com/kb/1068/tags). It buys the **member catalogue and nothing else**, because it rides the existing grant (1) instead of a second port list (no `ARCH-DRY` duplication), and it is asserted by its own test block, so removing the selector fails CI.

The residual asymmetry is deliberate and stated: psicopompo is still `tag:server` for the server plane, so it keeps `:22`, Swarm, NFS-export and `:22000` **and** gains the catalogue — the union of both purposes, which is what the device physically is.

### 2.3 The matrix — psicopompo → each service, before / after

`python3 acl_v4_matrix.py`. `A` = Accept, `.` = Drop. `live` is `policy.hujson` as it is on `origin/main`; `v3` is the rejected file; `v4` is evaluated against `nodes-v4.json` (after the three additive tags of step 0.5). The 45 endpoints are every human-facing listener of the four remote hosts, from `network/ports.md` §2.2–2.5.

```
psicopompo (100.82.51.112) -> the 45 service endpoints of the four hosts

destination                live  v3   v4    service
kavure:3000                A     .    A     AioStreams
kavure:3001                A     .    .     zomboid-panel
kavure:3002                A     .    A     Grafana
kavure:3003                A     .    A     Homepage
kavure:3100                A     A    A     Loki
kavure:4533                A     .    A     Navidrome
kavure:5678                A     .    A     n8n
kavure:8000                A     .    A     Comet
kavure:8080                A     .    A     SearXNG
kavure:8083                A     .    A     Calibre Web
kavure:8123                A     .    A     Home Assistant
kavure:8443                A     .    A     stenio-hub serve
kavure:8444                A     .    A     Crafty
kavure:9091                A     .    A     Prometheus
kavure:9093                A     .    A     Alertmanager
kavure:9095                A     .    A     mc-status
kavure:9096                A     .    A     WoL dispatcher
kavure:9097                A     .    A     unbound status
kavure:9098                A     .    .     zomboid-health
kavure:18554               A     .    A     go2rtc
kavure:18555               A     .    A     go2rtc WebRTC
kavure:25565               A     .    A     Minecraft
kavure:61208               A     .    A     Glances
kuaray:81                  A     .    A     NPM admin
kuaray:8180                A     .    .     NPM HTTP
kuaray:8445                A     .    .     NPM HTTPS
kuaray:5678                A     .    A     n8n (Miracena)
kuaray:8446                A     .    A     Frappe
kuaray:8085                A     .    A     WordPress
kuaray:9099                A     .    .     miracena-stenio
kuaray:3030                A     .    A     Vert
kuaray:5030                A     .    A     slskd
kuaray:8191                A     .    A     Flaresolverr
kuaray:8265                A     .    A     Soularr
kuaray:8686                A     .    A     Lidarr
kuaray:9696                A     .    A     Prowlarr
kuaray:9091                A     .    A     Transmission
kuaray:8384                A     .    A     Syncthing web
ybytu:3000                 A     .    A     AdGuard web
ybytu:3002                 A     .    A     Uptime Kuma
ybytu:8083                 A     A    A     ntfy
ybytu:8443                 A     A    A     ntfy TLS serve
ybytu:9096                 A     .    A     WoL dispatcher
ybytu:8384                 A     .    A     Syncthing web
ybyra:80                   A     .    A     sae-edge public

ACCEPT                        45    3   40  of 45

counter-check: a PURE tag:server host must NOT gain the catalogue
  kuaray   -> kavure catalogue: live 23/23  v3 1/23  v4 1/23
  ybyra    -> kavure catalogue: live 23/23  v3 1/23  v4 1/23

counter-check: member and prober paths
  member -> kavure:3003            live .  v3 A  v4 A
  member -> kuaray:81              live A  v3 A  v4 A
  member -> kuaray:8085            live A  v3 A  v4 A
  member -> kuaray:8446            live .  v3 A  v4 A
  kavure(prober) -> kuaray:81      live A  v3 A  v4 A
  kavure(prober) -> kuaray:9091    live A  v3 A  v4 A
  kavure(prober) -> kavure:3001    live A  v3 A  v4 A
  ybytu(prober) -> kuaray:8446     live A  v3 A  v4 A
  ybytu(prober) -> psico:5000      live A  v3 A  v4 A
```

### 2.4 The five that stay closed, and why that is not a hole

`v4` is 40 of 45, not 45 of 45. The five are closed for the workstation **because they are closed for a member too** — measured: `member → kavure:3001`, `kavure:9098`, `kuaray:8180`, `kuaray:8445`, `kuaray:9099` are all Drop in v4. That is the precise claim v4 makes: *the workstation gets exactly the member catalogue*. The five:

- `kavure:3001` — zomboid-panel, removed from the catalogue by D1 (last human login `2026-08-08T00:52:35Z`); still probed server-side by (5d).
- `kavure:9098` — `hl-zomboid-health`, a status endpoint consumed by Homepage (5d), not a UI.
- `kuaray:8180` / `kuaray:8445` — NPM **ingress** vhosts for Miracena traffic, not an admin surface (the admin UI is `:81`, which is open).
- `kuaray:9099` — `miracena-stenio`, a service container polled by Kuma (5d), no browser UI.

If any of these turns out to be needed from the desk, the fix is to add it to grant (1) and its member test — which changes the member catalogue, not the workstation rule. That is the correct place for that decision.

## 3. Blocker 2 — the duplicated value, and the check that would have caught it

v3 carried `"tcp:8446"` twice in grant (1)'s `ip` array: once inside the compact group and once as an annotated entry four lines later. `acl_sim.py` parsed it happily, and the promise in v3's §7 ("HUJSON parse with duplicate-key detection … no duplicate keys") covered the wrong thing: duplicate **keys** in an object, not duplicate **values** in an array.

v4 removes one copy and adds the check:

```
$ python3 acl_sim.py /mnt/NVME_PCI/agentic-ai/mnemocine/network/acl-v3/policy-v3.hujson --nodes nodes-v4.json
/mnt/NVME_PCI/agentic-ai/mnemocine/network/acl-v3/policy-v3.hujson: 30 grants, 30 test blocks, 121 assertions, 0 failing  [nodes=nodes-v4.json]
  STRUCT $.grants[0].ip: value 'tcp:8446' appears 2 times
```

The same run on `policy-v4.hujson` prints no `STRUCT` line. The check is generic (`check_duplicate_values`), so the next duplicated game port, deny pin or `src` entry fails the gate by the same code path.

## 4. Blocker 6 — an assertion that actually locks the closure

v3's nine-port list had no assertion of its own. Every v3 test asserts a port that is **still open**, so restoring `tcp:1-2374` / `tcp:2376-65535` would have left CI green while the tailnet went back to ~131 000 port-protocol pairs between servers. v4 adds two layers:

1. **`tests` deny sentinels** (`policy-v4.hujson`, the closure block): `tag:server → tag:server` on tcp `1`, `2374`, `2376` (the first and last port of both old ranges), `5432`, `3306`, `8084` (the service ports the review proved have no listener) and `65535`; and udp `1`, `65535`. `src` is `tag:server` — no grant gives any of these to any server, so the assertion is true today and false the moment a range returns.
2. **A policy-shape lint** that does not depend on the engine's `tests` implementation: no `ip` entry may span more than 3 ports. The widest legitimate range in the file is `udp:2456-2458` (3) and `udp:16261-16262` (2).

Negative test — the range put back into grant (5), everything else identical:

```
$ python3 acl_sim.py policy-v4-RANGE-REGRESSION.hujson --nodes nodes-v4.json
policy-v4-RANGE-REGRESSION.hujson: 31 grants, 33 test blocks, 146 assertions, 6 failing  [nodes=nodes-v4.json]
  STRUCT grant 9: tcp:1-2374 spans 2374 ports (max 3)
  FAIL 100.82.51.112 -> 100.94.209.99:2049 | want deny | 100.94.209.99
  FAIL 100.94.209.99 -> 100.94.209.99:2049 | want deny | 100.94.209.99
  FAIL 100.66.224.34 -> 100.94.209.99:2049 | want deny | 100.94.209.99
  FAIL 100.115.253.109 -> 100.94.209.99:2049 | want deny | 100.94.209.99
  FAIL tag:server -> tag:server:1 | want deny | 100.82.51.112,100.66.224.34,100.94.209.99
  FAIL tag:server -> tag:server:2374 | want deny | 100.82.51.112,100.66.224.34,100.94.209.99
```

Six failures, two of them from the new deny block. The regression cannot return quietly.

## 5. Blocker 3 — the tests artifact is generated, not typed

`tests_block.hujson` in v3 was a hand-maintained copy and had drifted: 29 blocks / 122 destinations against the policy's 30 / 123, because the `udp :1716` assertion was never copied. The diff between the policy's own array and the artifact, as run today:

```
$ diff <(slice v3 policy) acl-v3/tests_block.hujson     # 1c1 is the slicer's own indentation
1c1
< "tests": [
---
> 	"tests": [
139c139
< 		// --- Member ↔ KDE Connect (grant 12): tcp AND udp, both granted, both pinned. ---
---
> 		// --- Member ↔ KDE Connect (grant 12). ---
141d140
< 		{ "src": "ceduardorodrig@gmail.com", "proto": "udp", "accept": ["tag:server:1716"] },
232c231
< 	]
---
> 	],
```

The `141d140` line is the whole defect: the UDP half of the KDE Connect path was in the policy and not in the artifact — so the one file a reviewer reads was quieter than the file that ships. The fix is not a corrected copy; it is that the copy no longer exists:

```
$ python3 gen_tests_block.py policy-v4.hujson tests_block_v4.hujson
tests_block_v4.hujson: 291 lines, 33 blocks, 148 destinations
$ python3 gen_tests_block.py --verify policy-v4.hujson tests_block_v4.hujson
policy slice: 33 blocks / 148 destinations | artifact: 33 / 148 | identical: True
```

`gen_tests_block.py` slices the array out of the policy by bracket matching and writes those bytes. The artifact cannot disagree with the policy, because it is not authored; `--verify` is the CI-shaped command that proves it in one line.

## 6. Blocker 7 — the four false statements

Corrected in §1 (measurement table) and in the policy itself. The one that mattered architecturally:

> v3: "**A tag cannot name one host.** `100.115.253.109` is a pinned IP …"

That is false twice over. A purpose tag names whatever carries it, and `tag:monitoring` already named exactly one node (kavure). What a tag cannot do is name a host **independently of its inventory** — and neither can an IP, once the host is rebuilt. §9 chooses the tag, with a guard for the inventory case.

## 7. The `tag:prober` question — evaluated, and chosen

| | v3: `tag:monitoring` + `100.115.253.109` | v4: `tag:prober` on kavure + ybytu-vnic |
|---|---|---|
| What it says | "the monitoring stack, plus this IP" | "may health-check the catalogue" |
| Survives a rebuild / re-IP | no — silent Drop, only a live check notices | yes |
| Matches a second monitoring host by accident | yes (`tag:monitoring` is a stack tag) | no — only a device deliberately tagged as a prober |
| Dead-tag failure mode | n/a | the gate fails: a tag named in `tests` but carried by 0 nodes is an error, and the policy's prober block has `src: "tag:prober"` |
| Cost | zero | one additive tag on two already-tagged devices (step 0.5) |

**Chosen: `tag:prober`, with the presence guard.** The decisive argument is the failure mode. v3's IP pin fails silently and only a human notices; a dead tag fails the gate before the PR, which is the same property v3 claimed for `tests` and did not have (the `tag:dashboard` patch's tag was carried by 0 of 15 nodes and nothing failed until someone read the matrix).

Honest limits of the choice:

- **Server-side behaviour for a dead tag is `não verificado`.** The docs say a test `src` "runs from the perspective of a device authenticated with the provided identity" (https://tailscale.com/docs/reference/syntax/policy-file) and do not say what happens when no device carries that identity. The guard that is certain is the local one (`acl_sim.py` `DEADTAG`), which is why it exists; the merge must not rely on the engine to catch a dead tag.
- **The tag is coarser than per-host intent.** `tag:prober` cannot express "kavure needs 3001, ybytu needs 5000". Both get the union (5d), exactly as v3's `tag:monitoring` + IP did. Splitting it into two purpose tags would double the list; the review did not ask for that and the union is what both configs contain.
- **The tag has to be applied before the merge.** Step 0.5. If the owner refuses the retag, the fallback is v3's rule (`src: ["tag:monitoring", "100.115.253.109"]`), which works today — but then the pinned-IP limitation comes back and must be written in the comment, as it was.

## 8. The diff, at a glance

`acl-v4.diff` — 13 hunks, +391 / −59, `git apply --check` OK against `origin/main`.

| Hunk | Where | What |
|---|---|---|
| h1 | header, line 8 | v4 banner: the regression, the duplicate, the prober tag, the observation window |
| h2 | `tagOwners` | `tag:workstation`, `tag:prober`; the applied map updated to the post-step-0.5 state |
| h3 | grant (1) | `src: ["autogroup:member", "tag:workstation"]` + the why, with the two rejected options named |
| h4 | grant (1) | the duplicated `tcp:8446` removed from the compact group; one annotated entry |
| h4b | after grant (1c) | new grant (1d): `tag:workstation → 100.124.146.77:8443` (Stenio ledger) |
| h5 | grant (5c) | `tag:monitoring` → `tag:prober` (registry catalogue reader) |
| h6 | grant (5d) | `src: ["tag:prober"]`; the "a tag cannot name a host" argument deleted and replaced |
| h7 | `tests` | the 18-assertion workstation block |
| h8 ×2 | `tests` | both prober blocks re-pointed to `tag:prober`, with the dead-tag note |
| h9 | `tests` | psico deny re-scoped: `:3003` and kuaray`:9091` are the member catalogue now |
| h10 | `tests` | ybytu deny comment (prober, and `tag:exit-node` is acknowledged) |
| h11 | `tests` | the closure deny blocks (blocker 6) |

Key hunk, verbatim:

```diff
-			"src": ["autogroup:member"],
+			"src": ["autogroup:member", "tag:workstation"],
 			"dst": ["tag:server"],
 			"ip": [
```

```diff
-			"src": ["tag:monitoring", "100.115.253.109"],
+			"src": ["tag:prober"],
 			"dst": ["tag:server"],
```

## 9. `tests` — what the file now asserts

33 blocks / 148 destinations (146 evaluated; `192.168.3.1:22` and `198.51.100.8:22` are not tailnet peers and the engine is asked about them separately). New since v3: the workstation block (18), the closure deny (9), `psico` deny re-scoped, both prober blocks.

Local gate output — the deliverable's required run:

```
$ python3 acl_sim.py policy-v4.hujson --nodes nodes-v4.json
policy-v4.hujson: 31 grants, 33 test blocks, 146 assertions, 0 failing  [nodes=nodes-v4.json]
```

And the same file against the **live** tag inventory, i.e. before step 0.5. This is not a defect; it is the fail-closed property:

```
$ python3 acl_sim.py policy-v4.hujson
policy-v4.hujson: 31 grants, 33 test blocks, 117 assertions, 3 failing  [nodes=live]
  DEADTAG tag:prober: carried by 0 of 15 nodes
  DEADTAG tag:workstation: carried by 0 of 15 nodes
  FAIL src tag:workstation | no node carries this selector | 
  FAIL src tag:prober | no node carries this selector | 
  FAIL src tag:prober | no node carries this selector | 
```

A merge attempted before the tags exist is rejected locally; the server-side `tests` would also reject the three blocks whose `src` resolves to nothing (`não verificado` for the engine, stated in §10).

## 10. Application order

Six steps. Step 0.5 is new; step 5 is new; step 4 changed.

| Step | What | Where | Time | If it fails |
|---|---|---|---|---|
| **0.5** | **Apply the three additive tags** and verify they are visible | API/console | 10 min | Stop. Nothing else changed; the policy is not merged |
| 0 | `validate` + `preview` + local gate — nothing applied | psicopompo | 5 min | Fix the file |
| 1 | Snapshot the live policy, open the branch | the clone | 3 min | Stop |
| 2 | PR → merge (merge **is** the apply) | GitHub → tailnet | seconds | Server-side tests reject the file |
| 3 | Verify from the nodes (6 checks) | kavure, kuaray, psico + a phone | 15 min | Go to step 4 |
| 4 | Rollback — `git revert`, or API with a **fresh** ETag | git / API | 5 min | Ladder below |
| 5 | **48 h observation window** with manual exercises | psico, kuaray, kavure, ybytu | 48 h | Revert, then diagnose |

### Step 0.5 — the three tags

`tag:workstation` on psicopompo; `tag:prober` on kavure and ybytu-vnic. All three devices are **already** tag-identified, so this is not the user→tag conversion that removes a user identity (https://tailscale.com/kb/1068/tags); it adds a purpose to a device that already has one. The documented operation is `POST /api/v2/device/{deviceId}/tags` (https://tailscale.com/api#tag/devices) or the console's *Edit ACL tags*.

Verification, and the gate that must pass before step 2:

```
tailscale status --json | jq -r '([.Self]+[.Peer[]])[] | "\(.HostName)\t\((.Tags//[])|join(","))"'
# expect: Psicopompo … tag:workstation; kavure … tag:prober; ybytu-vnic … tag:prober
```

Whether applying a tag to an already-connected device interrupts an established session is **`não verificado`** here; schedule it in the same low-traffic window as the merge, and treat a reconnect as expected rather than as a fault.

### Step 0 — validate and preview (nothing applied)

```
python3 acl_sim.py policy-v4.hujson --nodes nodes-v4.json     # 31 / 33 / 146 / 0
python3 acl_sim.py policy-v4.hujson                            # must FAIL: tags not applied yet
python3 gen_tests_block.py --verify policy-v4.hujson tests_block_v4.hujson
git apply --check acl-v4.diff
```

`POST /api/v2/tailnet/{tailnet}/acl/validate` runs the same `tests` server-side and applies nothing; empty JSON on success.

Preview the four pairs that the change is about, in the console or via `POST …/acl/preview`:

| Pair | Expected | Why this one |
|---|---|---|
| `100.82.51.112 → 100.124.146.77:3003` | Accept | blocker 1: the workstation and the dashboard |
| `100.82.51.112 → 100.94.209.99:81` | Accept | blocker 1: NPM admin from the desk |
| `100.82.51.112 → 100.124.146.77:8443` | Accept | grant (1d): the Stenio ledger |
| `100.94.209.99 → 100.124.146.77:3003` | **Drop** | the class boundary: kuaray is not a browser |

### Step 1 — snapshot and branch

```
cd /mnt/NVME_PCI/homelab/mnemocine-acl
git fetch origin && git switch -c wave1/acl-v4 origin/main
git apply /home/edu/.hermes/cache/scratch/acl-v4.diff
git diff --check && git diff --stat
```

### Step 2 — PR and merge

Title: `acl(v4): workstation catalogue via tag:workstation, prober by tag, closed server plane locked by tests`. The PR body carries §0 and §2.3.

### Step 3 — verify from the nodes (6 checks)

```
for h in psicopompo kavure kuaray ybyra ybytu; do
  printf '%s rules=%s\n' "$h" "$(ssh $h 'sudo tailscale debug netmap | jq ".PacketFilter|length"')"
done
# baseline 2026-12-04: kavure 18, ybytu 16, ybyra 9, psicopompo 9. Every count must change; none may be 1.

curl -s -m5 -o /dev/null -w 'kuaray:81   %{http_code}\n' http://100.94.209.99:81/          # from kavure
curl -s -m5 -o /dev/null -w 'kavure:3003  %{http_code}\n' http://100.124.146.77:3003/      # from a member phone
curl -s -m5 -o /dev/null -w 'kavure:8443  %{http_code}\n' https://kavure.chimaera-heptatonic.ts.net:8443/   # from psicopompo
curl -s -m5 -o /dev/null -w 'kuaray:9091 %{http_code}\n' http://100.94.209.99:9091/       # from psicopompo: 401/200, not 000
curl -s -m5 'http://100.124.146.77:9091/api/v1/query?query=up%7Bjob%3D%22hl-infer%22%7D' | jq -r '.data.result[0].value[1]'   # 1
ssh ybytu 'sudo sqlite3 /home/ubuntu/homelab/uptime-kuma/data/kuma.db \
  "select count(*) from heartbeat where status=0 and time > strftime(\"%s\",\"now\",\"-10 minutes\")*1000"'
# the Kuma count must not grow above the pre-merge baseline
```

Six data-plane checks, not sixteen. The `kuaray:9091` line is inverted from v3 on purpose: from psicopompo it must now **answer** (the member catalogue), and `kuaray:2049` is the one that must stay at `000`.

### Step 4 — rollback, with the ETag read at restore time

Under GitOps the console's Revert is unavailable; the policy is not edited there. The ladder:

1. `git revert <merge-sha> && git push` — under a minute, re-runs the same tests in reverse.
2. **API, with a fresh ETag.** The ETag captured in step 1 is stale by definition — the merge itself changed it. Re-read at the moment of restore, and send *that* value:

```
curl -sS -D /tmp/acl-restore-headers.txt -u "$TS_API_KEY:" \
  "https://api.tailscale.com/api/v2/tailnet/chimaera-heptatonic.ts.net/acl" \
  -o /tmp/policy-before-restore.hujson
ETAG=$(rg -i '^etag:' /tmp/acl-restore-headers.txt | tr -d '\r' | cut -d' ' -f2-)
# If-Match carries the ETag of the policy you are about to overwrite.
curl -sS -X POST -u "$TS_API_KEY:" -H "If-Match: $ETAG" \
  -H 'Content-Type: application/hujson' --data-binary @/tmp/policy-before-restore.hujson \
  "https://api.tailscale.com/api/v2/tailnet/chimaera-heptatonic.ts.net/acl"
```

The point is not the header syntax, it is the ordering: **re-GET, then POST, in the same breath**. A 412 here means someone else wrote between the two calls — re-read and re-apply, never retry with the old value. (The API documents the ETag and its use "to avoid missed updates"; the specific 412 status is standard `If-Match` semantics, `não verificado` against this endpoint.)

3. If neither works and the desk is cut off: the LAN (`192.168.3.0/24`) and SSH over the physical network are the emergency path, not the ACL.

### Step 5 — the 48 h observation window (this is the success criterion)

Ten minutes cannot see a 05:00 backup, a weekly NFS remount or a deploy-time registry pull. The window is **48 h**, and it ends with evidence, not with silence.

| When | What | Pass |
|---|---|---|
| before the merge | capture the Kuma DOWN count and `config-backup --dry-run` output on kuaray and kavure | baseline stored next to the PR |
| +1 h | the 6 checks of step 3, from all four hosts | all pass, Kuma count unchanged |
| +1 h | **exercise 1 — NFS**: `sudo umount /srv/backup-configs && sudo mount /srv/backup-configs` on kuaray, then read a file | mount succeeds, `findmnt -t nfs4` lists it |
| +1 h | **exercise 2 — config-backup**: `sudo config-backup --dry-run` on kuaray and kavure | the 2049 probe passes, the `DEST_FSTYPE` guard passes, rsync itemises files, no `aborted` |
| +1 h | **exercise 3 — registry**: `docker pull` the newest `100.82.51.112:5000/…` tag already present on kuaray (`docker image ls --format '{{.Repository}}:{{.Tag}}' \| rg '^100\.82\.51\.112:5000/' \| head -1`) | pull completes from psico, no timeout |
| +1 h | **exercise 4 — the ledger** (grant 1d): `stenio hub status` from psicopompo | answers; this is the path v3 broke silently |
| +24 h | the 05:00 `hl-config-backup` run on every client; the Kuma count; the 6 checks | both timers exited 0, health stamp written, Kuma count unchanged |
| +48 h | the 6 checks; Homepage and Kuma tile sweep; `stenio hub status` | no tile regressed, no new monitor DOWN |

If any exercise fails: step 4 (revert), then diagnose with the failure in hand — the window exists so that the diagnosis starts from a named broken path, not from "something feels off".

## 11. What this document does not affirm

1. **Server-side semantics for a dead test `src` tag are `não verificado`.** The docs describe a test as running "from the perspective of a device authenticated with the provided identity" and are silent on the empty case. The guard that is certain is local (`acl_sim.py` `DEADTAG`), and it runs before the PR.
2. **`acl_sim.py` is a reading, not an engine.** It models the union of grants and the tag inventory; it does not model posture, `via`, or the engine's own `tests` implementation. `POST /acl/validate` remains the only authority.
3. **The 48 h window is a plan, not an execution.** Nothing here has been applied; nobody has yet run the four exercises under the v4 policy.
4. **The NFS write scope is unchanged.** v4 fixes *who* reaches 2049 (psicopompo only, grant 5b); `/etc/exports` still has 21 `rw` client entries with `sec=sys`, so the export layout is still the real fix (`acl-hardening` §3.2).
5. **Small `0.0.0.0` binds on psicopompo remain UFW-scoped, not ACL-scoped** (Punktfunk 9777/47990/47992, Stremio 11470/12470) — unchanged by v4, and out of its scope.
6. **The 45-endpoint matrix is a floor.** It is built from the listener census (`ss -lntp` on five hosts) plus the two probers' configs; a service that only answers on a socket nobody documented can still be missing. That risk exists in every port list, including v3's.

## 12. Evidence, and what was not done

- No policy was applied, no tag was set, no node was touched. The API was not called; no token was read or printed.
- `policy-v4.hujson` is produced by `build_policy_v4.py` from `policy-v3.hujson` with **15 asserted single-match replacements** — the script aborts if any anchor is missing or ambiguous, so the file is reproducible, not hand-edited.
- `acl-v4.diff` applies cleanly to the live file (`git apply --check`), which is byte-identical to `origin/main` (`ec9bb115…`).
- Local checks run: `acl_sim.py` on v4 (post-tag and live inventories), on v3 (duplicate trips), on the range-regression variant (6 failures); `gen_tests_block.py --verify`; `diff` of the sliced block; `acl_v4_matrix.py`; `git apply --check`; `jq` tag inventory.
- A documentation mirror of this spec, `policy-v4.hujson`, `acl-v4.diff`, `tests_block_v4.hujson` and
  `nodes-v4.json` lives in `mnemocine/network/acl-v4/` (the v3 spec carries a supersede banner pointing at it).
  The four scripts stay in `/home/edu/.hermes/cache/scratch/` on purpose: the vault gate rejects any `.py` file
  (`ARCH-NO-PYTHON`), and the mirror is meant to be read, not executed from inside the vault.
- `policy-v4-RANGE-REGRESSION.hujson` is kept on purpose as the negative fixture of §4 — one line differs from
  the candidate (`tcp:1-2374` restored inside grant (5)). It is not a candidate policy.
- Still manual, and named so it can become a rule: the duplicate-value scan, the range-width scan and the dead-tag scan were done by eye in v2/v3 and are now `acl_sim.py`; what remains manual is the **45-endpoint matrix** (it needs the listener census, and the census is prose) and the **prober-port list** reconciliation against `services.yaml` + `kuma.db`.

### Reviewer checklist — six questions that should be able to reject v4

1. Does `tag:workstation` buy psicopompo more than a member has? (Defence: §2.4 — the five remaining closed ports are closed for a member too, measured in the same table.)
2. Did the fix widen the server class? (Defence: kuaray and ybyra still reach 1 of 23 catalogue ports on kavure — `:3100`, promtail, grant 4b.)
3. Is there a rule whose deletion would leave every test green? (Defence: the workstation block, the prober blocks with `src: tag:prober`, and the closure deny all fail if their rule disappears; the duplicate and dead-tag checks fail if the file regresses.)
4. Does the tests artifact match the policy? (Defence: `--verify` → `identical: True`, 33 / 148 on both sides.)
5. Would the rollback work if the merge were bad? (Defence: §10 step 4, with the re-GET; the honest limit is that no revert has been rehearsed under a failing netmap.)
6. Is the success criterion time-based? (Defence: no — §10 step 5 requires four exercises and 48 h of checks; a green CI is not one of them.)
