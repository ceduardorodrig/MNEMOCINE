---
tags: [homelab, network, acl]
pending: [GB-555]
date: 2026-12-05
---

# ACL v5 — hosts aliases, no new tags, a port list that fails on an addition

> [!summary] What this is, and what it is not
> v4 was rejected on all three lenses. v5 is a rewrite under the reviewers' contract, not a polish: every singleton destination is a `hosts` alias, **no tag is created and no device is touched**, and the guarantee "the server plane has no port beyond this list" moved out of seven deny sentinels into a **committed port list that is diffed in the GitOps workflow before every apply** — a check that fails on an *added* port, proven by mutation below. Measured on the candidate: 31 grants, 31 test blocks, 93 assertions, 0 failing; the vendor-style tests still pass when five ports are added to grant (5) (`93/93`), which is exactly why the port list exists.
> Nothing was applied. No tag was set, no node was touched, the live checkout is unmodified (`git status` clean apart from the pre-existing `README.md`/two untracked files), and no API call was made.

- Date: `date -Iseconds` → `2026-12-05T18:24:06-03:00`.
- Base: `0821c42` (`Merge pull request #19`), live `policy.hujson` sha256 `a079e48a…`, 21 grants / 23 test blocks / 93 assertions in v5 after the rewrite.
- Package: `/home/edu/.hermes/cache/scratch/acl-v5/`, mirrored to `mnemocine/network/acl-v5/`.
- Vendor syntax read for this version: https://tailscale.com/kb/1337/policy-syntax (`hosts`, `tests`), https://tailscale.com/docs/features/access-control/key-expiry, https://tailscale.com/kb/1068/tags.

## 1. The six blockers, and what v5 does instead

| # | v4 blocker (measured by the review) | v5 |
|---|---|---|
| 1 | Step 0.5 assigned tags that do not exist in `tagOwners`; the tag API **replaces** the device's tag set, so the obvious repair strips `tag:server`+`tag:registry` from psicopompo before any snapshot. | **No tag at all.** The desk is named by the `psicopompo` host alias inside grant (1); the probers are `tag:monitoring` + the `ybytu` alias. There is no step 0.5. |
| 2 | The rollback GET `/acl` and POSTed the same bytes back with that GET's ETag: 200, nothing restored. No step captured the pre-change policy. | Step 0 captures the policy **to a dated file** from both the API and `git show`; the rollback POSTs **that file**, with `If-Match` from a fresh GET of the *current* policy. The un-tag call is written too, because a revert does not remove a tag. |
| 3 | The tests locked nothing: +5 ports to grant (5) → 146 assertions, 0 failing; a new `tag:server → autogroup:member ip:*` grant → 0 failing. | The port-list check fails on both, by name. Measured below: M1 and M2 fail the check and still pass all 93 tests — the two guarantees are now owned by two different checks, stated explicitly. |
| 4 | Grant (1d) pinned the ledger and its test pinned the same IP: a kavure rebuild kills the path, every test green. | `{"src": ["psicopompo"], "dst": ["kavure"], "ip": ["tcp:8443"]}`; the test names the same aliases. A re-IP is one edit in `hosts`. |
| 5 | `tag:workstation` contradicts the file's own doctrine and the vendor's advice. | Removed. No new tag exists in v5 (`tagOwners` is byte-identical to the live file). |
| 6 | The closure's real checks lived in a scratch `.py`, outside the merge path, and the vault rejects `.py`. | `contrib/check-ports.sh` (awk + jq, no Python) is a **step in `.github/workflows/tailscale.yml`**, before the apply; the tests artifact is sliced from the policy by `contrib/slice-tests.sh`. |

### 1.1 The IP literals, measured

| File | IP literals in data (comments excluded) |
|---|---|
| live `policy.hujson` | 15 |
| `policy-v4.hujson` | 60 (`100.124.146.77` alone appears 20×) |
| `policy-v5.hujson` | **5** — all inside `hosts` |

`awk -f tools/hujson2json.awk <file> | rg -o '100\.[0-9.]+' | wc -l`.

## 2. `hosts` — one place per machine

```json
"hosts": {
  "psicopompo": "100.82.51.112",   // desk, NFS exporter, registry
  "kavure":     "100.124.146.77",  // Swarm leader, Homepage, Prometheus, DNS
  "kuaray":     "100.94.209.99",   // apps, WordPress, NPM
  "ybytu":      "100.115.253.109", // AdGuard DNS, Uptime Kuma, exit node
  "kururu":     "100.127.188.45"   // untagged WoL relay + node_exporter
}
```

The vendor defines the section as "a human-friendly name for an IP address or CIDR range", valid in a grant's `src`/`dst` and in a test's `accept`/`deny` ("Host — Includes the Tailscale IP address in the `hosts` section", https://tailscale.com/kb/1337/policy-syntax).

**The honest limit:** the alias does not follow the device. It is a literal IP with a name. A rebuild that changes the tailnet IP still needs one edit — but one edit in one place, and every grant and every test follows it. That is the whole improvement, and it is what v4 failed to do with `100.124.146.77` in 20 places.

Measured inventory (`tailscale status --json` + `sudo tailscale debug netmap` on psicopompo, 2026-12-05): 14 peers + self, 7 tagged, 5 aliases above map 1:1 to the live IPs. `nodes-v5.json` records name → IP → alias → tags → key expiry.

## 3. No new tag — and what each selector costs

`tagOwners` is untouched: `tag:server`, `tag:edge`, `tag:subnet-router`, `tag:exit-node`, `tag:monitoring`, `tag:registry`. `tag:workstation` and `tag:prober` do not exist in v5.

| Where v4 used a tag | v5 selector | What it costs |
|---|---|---|
| `tag:workstation` on psicopompo, added to grant (1) | `"src": ["autogroup:member", "psicopompo"]` | The desk gets **exactly the member catalogue** — not one port more — but because it still carries `tag:server` it is the union of both classes: the most privileged device on the tailnet. |
| `tag:prober` on kavure + ybytu-vnic, grants (5c)/(5d) | `"src": ["tag:monitoring", "ybytu"]` | Any future node that carries `tag:monitoring` joins the prober set without a policy edit — a Prometheus on a third host would silently gain catalogue-read. |

Both selectors were read from the live netmap, not from the inventory file: kavure carries `tag:monitoring`; `ybytu-vnic` (DNS `ybytu.chimaera-heptatonic.ts.net`) is `100.115.253.109`, which is the `ybytu` alias.

## 4. The closed server plane, and the check that owns it

Grant (5) goes from `tcp:1-2374`, `tcp:2376-65535`, `udp:*`, `icmp:*`, `58:*` to nine entries: `tcp:22`, `tcp:2377`, `tcp:7946`, `udp:7946`, `udp:4789`, `tcp:22000`, `udp:22000`, `icmp:*`, `58:*`.

### 4.1 Why the closure is not guarded by `tests`

The vendor's test destination is `host:port` where "port is a single numeric port"; ranges and `*` are invalid, and "Sources in `src` and destinations in `accept` and `deny` must refer to specific entities and do not support `*` wildcards" (https://tailscale.com/kb/1337/policy-syntax § Tests). **"No port beyond this set" is therefore not expressible in `tests`.** v5 says so in the policy comment, in the tests block and here, and moves the guarantee:

| Guarantee | Owner | Fails on |
|---|---|---|
| a named path still resolves | `tests` in `policy.hujson` | removing the grant, narrowing it, deleting a selector (`autogroup:tagged` from DNS) |
| the port set of every grant is unchanged | `acl-ports.expected.hujson` + `contrib/check-ports.sh` | **added port**, removed port, added/removed grant, changed `src`/`dst` |
| the server plane has no ranges | same script, structural rule | `tcp:a-b` between `tag:server` — independent of the list, so regenerating the list cannot legitimise a range |
| the file the tailnet loaded is the file reviewed | live netmap check in step 4 | a policy that did not apply |

### 4.2 The check, and the mutation proof

Baseline:

```
$ ./contrib/check-ports.sh policy.hujson acl-ports.expected.hujson
OK  31 grants, 126 port entries — matches the committed list
```

**M1 — the exact v4 finding: five ports added to grant (5).**

```
$ sd 'tcp:22", "tcp:2377' 'tcp:22", "tcp:6379", "tcp:6443", "tcp:10250", "tcp:2379", "tcp:2380", "tcp:2377' policy-v5.hujson > mutations/M1-five-ports.hujson
$ ./contrib/check-ports.sh mutations/M1-five-ports.hujson acl-ports.expected.hujson ; echo $?
PORT LIST MISMATCH — mutations/M1-five-ports.hujson does not match acl-ports.expected.hujson
  grant #9  src=tag:server dst=tag:server
    ADDED   tcp:10250 tcp:2379 tcp:2380 tcp:6379 tcp:6443
1
```

**M2 — a whole new `tag:server → autogroup:member ip:*` grant.**

```
$ ./contrib/check-ports.sh mutations/M2-new-grant.json acl-ports.expected.hujson ; echo $?
  grant #32  [NEW GRANT]  src=tag:server dst=autogroup:member
    ADDED   *
  GRANT COUNT: expected 31, policy has 32
1
```

**M3 — `autogroup:tagged` deleted from the DNS grant.**

```
$ ./contrib/check-ports.sh mutations/M3-dns-untagged.json acl-ports.expected.hujson ; echo $?
  grant #23  src=autogroup:member dst=kavure,ybytu
    SELECTORS CHANGED (src/dst are part of the committed list)
1
```

**M4 — the old range put back in grant (5).**

```
$ ./contrib/check-ports.sh mutations/M4-range-return.hujson acl-ports.expected.hujson ; echo $?
  grant #9  src=tag:server dst=tag:server
    ADDED   tcp:1-2374 tcp:2376-65535 udp:*
    REMOVED tcp:22 tcp:2377 tcp:7946 udp:4789 udp:7946
SERVER-PLANE RANGE: tcp:1-2374 tcp:2376-65535
1
```

### 4.3 What the vendor tests do with the same four mutations

`tools/eval-tests.jq` expands every assertion over the live netmap and checks it against the grant union — 93 assertions:

| File | tests failing |
|---|---|
| `policy-v5.hujson` | 0 / 93 |
| M1 (5 ports added) | **0 / 93** — a `tests`-only gate is green, which is v4 blocker 3 reproduced |
| M2 (blanket grant added) | **0 / 93** |
| M3 (DNS `autogroup:tagged` removed) | **2 / 93** (`tag:server → kavure:53`, `→ ybytu:53`) — the hole v4 had is closed by a test |
| M4 (range restored) | **0 / 93** |

No single check covers everything; the table in §4.1 says which one owns which, and the workflow runs both.

## 5. The changes that are not mechanical

Two catalogue ports are added, both measured on the tailnet interface, both to `autogroup:member`:

- `tcp:3003` — Homepage. `ss -lntp` on kavure: `100.124.146.77:3003 docker-proxy`. It was never in grant (1) (`acl-consolidated` N2), so the dashboard tile has been down for every member since phase 3.
- `tcp:8446` — Frappe (Miracena), `100.94.209.99%tailscale0:8446 tailscaled` (a `tailscale serve`). It was in grant (1) of v3 and v4; dropping it would silently cut the client's ERP.

Everything else in grant (1) is byte-identical to the live list. The desk keeps 41 of the 45 reviewed endpoints (`tools/matrix.jq`); the four it loses are the four that have no UI: `kavure:9098` (zomboid-health), `kuaray:8180`/`8445` (NPM ingress vhosts), `kuaray:9099` (miracena-stenio). Counter-check: kuaray — a pure `tag:server` host — reaches **1 of 23** catalogue ports on kavure (`:3100`, promtail). The server class did not widen.

## 6. Residual exposure — stated, not closed

The policy's real exposure is not the server plane. These grants give a member device the household and the personal mesh; closing them changes daily use and is an owner decision.

| Grant | What it gives | Quantified |
|---|---|---|
| (3) `member → 192.168.3.0/24 ip:*` | every member device reaches every LAN host on every port | 254 hosts × 65 535 TCP + 65 535 UDP = **33,291,780** port-address pairs per device; × 8 untagged member devices = **266,334,240** |
| (7) `member → autogroup:self ip:*` | a member's own devices, all ports | bounded by device count, not by the LAN |
| (7b) `member → autogroup:member ip:*` | every member device reaches every other member device on any port (owner decision D11, "a grande LAN") | 8 × 7 peers × 131 070 = **7,339,920** directed port-address pairs |
| `autoApprovers.routes["192.168.3.0/24"]` | any device signed in as the owner (or an admin) can advertise the LAN route and *become* the tailnet's path to it — no approval needed | 1 credential, not a port |
| (1) `udp:53` → `tag:server` | members may query any server's resolver port, not only kavure/ybytu | 5 servers, 1 port |
| (10)/(12) `tag:server → autogroup:member` | servers may initiate `:9096` and `:1716` to any member device | 8 devices × 2 ports |

Combined, a single lost member device keeps **273,674,160** port-address pairs (LAN + mesh) until it is deleted from the tailnet, plus the route-approval right if it is signed in as the owner. That is the number the owner is deciding about; v5 does not change it.

## 7. Application order — every step reversible by the next line

v5 has **no device step**: no tag is applied, so the v4 "step 0.5" and its footgun do not exist. What remains is one atomic policy apply plus the captures that make it reversible.

| # | Step | Change? | Rollback (the next line of this document) |
|---|---|---|---|
| 0 | **Capture.** `GET /acl` → `acl-before-2026-12-05.hujson`; `git show origin/main:policy.hujson` → the same file; `sha256sum` both must match. Capture every device's tag set → `devices-before-2026-12-05.json`. | no | none needed — if the two hashes differ, **stop**: someone else wrote the policy |
| 1 | Branch, `git apply acl-v5.diff`, run `check-ports.sh` + `slice-tests.sh --verify` + the local evaluator. | local only | `git switch main`, delete the branch |
| 2 | PR. CI runs the port list and the vendor tests; `validate` on the API applies nothing. | none | close the PR |
| 3 | **Merge** (GitOps applies on push). Record `git rev-parse HEAD` → `merge-sha.txt`. | **the tailnet** | `git revert -m 1 <sha> && git push` — restores the exact previous bytes and re-runs the same tests in reverse |
| 4 | Verify from the nodes: netmap rule count and the data-plane probes (§7.1). | none | step 3's revert |
| 5 | 48 h observation window (§7.2). | none | step 3's revert, then diagnose from the named failure |
| 6 | **API restore** — only if the revert path itself is broken. | the tailnet | — |
| R | **Un-tag** — only if a tag was ever applied (v5 applies none). | a device | the captured `devices-before-…json` |

### 7.1 Step 0 — the capture that v4 did not have

```bash
cd /mnt/NVME_PCI/homelab/mnemocine-acl
D=2026-12-05
# The capture MUST outlive the change: ~/acl-rollback is not pruned (the agent
# scratch dir is, after 24 h) and is not synced to the phones (the vault is).
mkdir -p "$HOME/acl-rollback/$D" && cd "$HOME/acl-rollback/$D"
git -C /mnt/NVME_PCI/homelab/mnemocine-acl fetch origin
git -C /mnt/NVME_PCI/homelab/mnemocine-acl status --porcelain

# (a) the policy as the tailnet holds it, from the API
xh -a "$TS_API_KEY:" GET \
  "https://api.tailscale.com/api/v2/tailnet/chimaera-heptatonic.ts.net/acl" \
  -o "acl-before-$D.hujson"

# (b) the policy as git holds it
git -C /mnt/NVME_PCI/homelab/mnemocine-acl show "origin/main:policy.hujson" > "acl-before-$D.git.hujson"

# (c) they must be the same file, or the merge would revert someone else's change
sha256sum "acl-before-$D.hujson" "acl-before-$D.git.hujson"

# (d) the device tag sets — the only state a policy revert cannot restore
tailscale status --json \
  | jq '[.Self]+[.Peer[]] | map({name:.HostName, ip:.TailscaleIPs[0], id:.ID, tags:(.Tags//[])})' \
  > "devices-before-$D.json"
```

If (c) prints two different hashes, **stop and find out who wrote the policy**. A rollback built on a stale capture restores the wrong state, which is v4's blocker 2 in a new costume.

### 7.2 Step 4 — verification from the nodes

```bash
for h in psicopompo kavure kuaray ybyra ybytu; do
  printf '%s rules=%s\n' "$h" "$(ssh "$h" 'sudo tailscale debug netmap | jq ".PacketFilter|length"')"
done
# baseline measured 2026-12-05 (`sudo tailscale debug netmap | jq '.PacketFilter|length'`):
# psicopompo 9, kavure 18, kuaray 9, ybyra 9, ybytu 16.
# Every count must CHANGE; none may be 1 (an empty filter means the policy did not load).

xh -m5 -o /dev/null -w 'kavure:3003 %{http_code}\n' http://100.124.146.77:3003/     # from a member phone: 200
xh -m5 -o /dev/null -w 'kavure:8443 %{http_code}\n' https://kavure.chimaera-heptatonic.ts.net:8443/  # from the desk: not 000
xh -m5 -o /dev/null -w 'kuaray:8446 %{http_code}\n' https://kuaray.chimaera-heptatonic.ts.net:8446/  # from a member: not 000
xh -m5 -o /dev/null -w 'kuaray:2049 %{http_code}\n' http://100.94.209.99:2049/       # from a member: 000 (closed)
stenio hub status                                                                   # from the desk: answers (grant 1d)
```

### 7.3 Step 6 — API restore, body from the recorded file

The rule that makes this different from v4: **the body comes from a file recorded before the change; only the ETag comes from a fresh GET**, because the ETag must describe the policy you are about to overwrite.

```bash
# the ETag of the policy CURRENTLY in force — for the If-Match only
ETAG=$(xh -h GET "https://api.tailscale.com/api/v2/tailnet/chimaera-heptatonic.ts.net/acl" \
        | rg -i '^etag:' | tr -d '\r' | cut -d' ' -f2-)

# the body is the RECORDED file, never a fresh GET
xh -a "$TS_API_KEY:" POST \
  "https://api.tailscale.com/api/v2/tailnet/chimaera-heptatonic.ts.net/acl" \
  "If-Match: $ETAG" \
  "Content-Type: application/hujson" \
  --data-binary @"$HOME/acl-rollback/2026-12-05/acl-before-2026-12-05.hujson"
```

HTTP 200 here means *the bytes in that file are in force*. Verify it: `GET /acl | sha256sum` must equal `sha256sum ~/acl-rollback/2026-12-05/acl-before-2026-12-05.hujson`. v4 called 200 a success without comparing; that is precisely how "nothing restored" passed review the first time.

### 7.4 Step R — the un-tag call a revert does not perform

Tags live on the device, not in the policy, so `git revert` never removes one. The API **sets the desired tag list**, it does not append: post the complete set you want the device to end with.

```bash
# psicopompo must end as server+registry and nothing else
xh -a "$TS_API_KEY:" POST "https://api.tailscale.com/api/v2/device/<deviceId>/tags" \
  "Content-Type: application/json" \
  --data-binary '{"tags": ["tag:server", "tag:registry"]}'
```

`<deviceId>` comes from `~/acl-rollback/2026-12-05/devices-before-2026-12-05.json` (`.id`), never from memory. This is the call that undoes a v4-style retag — and it is the reason v5 applies no tag at all: the only safe tag operation is the one you do not need.

## 8. Device loss — the procedure the package did not have

What the owner does when a phone is lost, in order:

1. **Admin console → Machines → find the device → Delete.** Deleting the node revokes its key; every grant that named it stops matching, because the grants name selectors, not devices. This is the only step that actually removes access — the policy cannot revoke a node.
2. **If the device was signed in as the owner**, treat the tailnet as exposed: revoke auth keys (`Auth keys` page), and check `tailscale status` from another device for a node that came back.
3. **Check what it kept until step 1 completed**: grants (3), (7) and (7b) — the whole LAN and the whole personal mesh — plus the `autoApprovers` route right. Deleting the node is what ends that window; nothing in the policy shortens it.
4. **Key expiry does not help for tagged devices.** "When you apply a tag to a device for the first time and authenticate it, the tagged device will have key expiry disabled by default" (https://tailscale.com/docs/features/access-control/key-expiry). Measured: the 7 tagged nodes report `disabled`; the 5 user devices carry dates (2027-01 → 2027-05), and one — `Tab S10 FE de Izabele` — is already past its `2026-11-20` date, so it cannot connect until reauthenticated. A lost *untagged* device expires on its own date; a lost *tagged* one never does.
5. **If a lost device was a subnet router or exit node**, delete it before advertising the route elsewhere — `autoApprovers` would otherwise let the replacement inherit the role silently.
6. **Tailnet Lock is not enabled** (measured earlier: `tailscale lock status` → "NOT enabled"), so a copied `tailscaled.state` joins as the old identity until step 1. Lock is the control that would bound this; it is out of v5's scope and stays an owner decision.

## 9. What v5 does not fix, and what is not verified

1. **The LAN and the personal mesh stay open** (§6). Not closed on purpose: it changes the household's daily use.
2. **`autoApprovers` still lets the owner's account advertise the LAN route** with no approval. Same reason.
3. **NFS write scope is unchanged.** Grant (5b) decides *who* reaches 2049; `/etc/exports` still has 21 `rw` entries with `sec=sys` (`acl-hardening` §3.2).
4. **Server-side acceptance of the file is `não verificado`** — no API call was made, so `POST /acl/validate` has not run on v5. The local evaluator is a reading of the grant union, not the engine.
5. **The `kavure` alias maps to the device's IP, not to its identity.** If kavure is deleted and re-enrolled with a new IP, `hosts` must be edited in the same PR that re-advertises its services; nothing fails until someone checks. Same class of failure as before, one line instead of twenty.
6. **`tcp:8446` was verified as a listener** (`ss -lntp`), not as an application path exercised from a member device.
7. **The 48 h window and the four exercises are a plan.** Nothing here has been executed.
8. **The port list can be regenerated to silence itself.** The check makes a widening *visible in the diff and blocking before the apply*; it cannot make an author honest. The branch protection that makes the job a required check is an owner setting, not a file.
9. **A `hosts` alias with the same spelling as a device's MagicDNS name is `não verificado`.** The vendor documents the section and the `@` restriction, and says nothing about a collision with a node name. The safety net is step 2: `POST /acl/validate` (and the CI `test` action) reject the file without applying it. If it is rejected, the fix is a prefix (`host-kavure`) — one edit, five lines.
10. **The tag API's replace semantics are cited, not exercised here** — "send a `POST` request for a device, with the body specifying the desired `tags`" (https://tailscale.com/kb/1068/tags). The un-tag call in §7.4 is therefore written with the *complete* desired set, never a delta.

## 10. Evidence

- `policy-v5.hujson` — 31 grants, 31 test blocks; `acl-v5.diff` — 13 hunks, applies cleanly to `0821c42` (`git apply --check` OK in a throwaway clone, result byte-identical).
- `acl-ports.expected.hujson` + `contrib/check-ports.sh` — baseline OK; M1/M2/M3/M4 fail with the offending grant and ports named.
- `tests_block_v5.hujson` — sliced from the policy, `--verify` → identical, 31 blocks.
- `tools/eval-tests.jq` — 93 assertions, 0 failing on the candidate and on M1/M2/M4; 2 failing on M3 (the DNS lock working).
- `tools/matrix.jq` — the desk 41/45, kuaray 1/23 on kavure's catalogue.
- No policy, tag, device or API change was made. The live checkout was read only; `git status` there shows the same pre-existing `M README.md` and two untracked files as before this pass.
