---
tags: [homelab, network, acl]
pending: [GB-555, GB-700]
date: 2026-12-05
---

# ACL v6 — one lock, shape rules, and the eight bypasses refused

> [!summary] Proposal only. Nothing applied; no tag, device or API call.
> v5 failed four blind reviews because its guard read **one of seven sections** of the policy. v6 replaces the guard: `policy.lock` is the sha256 of the **canonical whole document** (every section, tests included) plus the derived counters the engine refuses to lower, and a short set of shape rules runs beside it and survives a deliberate re-lock. The positional port list, `acl-ports.expected.hujson` and their three evasions are **deleted**. Every one of the eight measured bypasses now fails a named check; each is kept as a fixture under `mutations/`. `./reproduce.sh` runs the whole proof: 8/8 top-level checks, 21/21 fixtures (29 checks), 36/36 operational checks, 8/8 rehearsal steps, 98 assertions, 0 failing.

- Base: live `policy.hujson` at `0821c42` (`Merge pull request #19`), sha256 `a079e48a…`; the candidate carries 31 grants, 33 test blocks, 5 host aliases.
- Package: `/home/edu/.hermes/cache/scratch/acl-v6/`, mirrored to `mnemocine/network/acl-v6/`.
- Vendor syntax read for this version: https://tailscale.com/kb/1337/policy-syntax (`hosts`, grants, tests), https://tailscale.com/kb/1068/tags, https://tailscale.com/docs/features/access-control/key-expiry.

## 1. The defect class, and why v6 is a rewrite

v5's checker compared `grants[].{src,dst,ip}` against a second file. Everything outside that tuple was invisible: `tagOwners`, `hosts`, `ssh`, `autoApprovers`, `nodeAttrs`, a legacy `acls` block, the checker itself. The measured pass-throughs:

| # | edit that returned OK in v5 | what it does |
|---|---|---|
| 1 | `udp:*` added to grant (5) + expected list regenerated | every UDP port between all servers |
| 2 | `tagOwners["tag:server"] += autogroup:member` | any phone may tag itself into the server plane |
| 3 | `hosts.kavure` re-pointed, or set to a CIDR | DNS, Homepage, Grafana, NFS follow another device |
| 4 | `ssh[].action` downgraded, or `autogroup:member` added to an ssh src | root shell on every server without re-auth |
| 5 | `autoApprovers.routes += autogroup:member` | any member advertises the LAN route |
| 6 | legacy `acls` block inserted | grants by another name |
| 7 | `contrib/check-ports.sh` replaced with `exit 0` | the gate neutralises itself |
| 8 | a deny pin deleted, artifact re-sliced by the same script | `--verify` prints `identical` |

The class is "the guard owns a subset". The fix is not another subset: it is a hash over the **whole** document plus rules that do not depend on the hash.

## 2. One artefact

`policy.lock` holds one line:

```
b58798d4890ccf34ddbcf28262c355fa0f73784adc900fa0ffd71feb9129d587  policy.hujson
```

The hash is `jq -S -c` over the comment-stripped HuJSON, every section included: `tagOwners`, `hosts`, `grants`, `autoApprovers`, `ssh`, `nodeAttrs`, `tests`, `sshTests` (and `groups`/`postures` if ever added). Comments do not move it; semantics do. A semantic change anywhere fails until the author regenerates the lock in the same commit. That two-file diff is the whole widening in one place; the reviewer does not have to know which section the guard reads, because it reads all of them.

**One writer, and it is the engine.** The lock is written only by `stenio acl check <policy> --lock <lock> --write-lock`; `contrib/acl-check.sh --write-lock` now delegates to it and refuses when the engine is not installed. The file carries the sha256 **and** derived counters (`grants`, `tests`, `sshTests`, `hosts`, ip entries per grant, wildcard port-address pairs), and the engine refuses to record a decrease. A lock without counters is a dead end, measured on this package 2026-12-06: the engine answers *"the existing lock predates counters and the document changed; run --write-lock on the unchanged policy first"*, which is impossible once the change is made. Migrating an old lock therefore takes two runs — `--write-lock` on the unchanged policy, then on the changed one — and that is the only ordering that works.

There is no second copy of the grants. `acl-ports.expected.hujson`, the positional diff and its three evasions are deleted. A legitimate reorder is not a misleading red against a stale list: with the lock regenerated it passes (`mutations/12-reorder-relocked.patch`).

**The honest limit:** the lock cannot tell an authorised widening from an unauthorised one. Regenerating it is a deliberate act, visible in the diff. It is a tripwire, not a policy oracle. Branch protection and review are the control; both are owner settings. Five explicit ports added and the lock regenerated **pass** (`mutations/13-explicit-ports-relocked.patch`, measured) — by design.

## 3. Shape rules beside the lock

`contrib/acl-check.sh` runs `contrib/acl-rules.jq` on the same parsed document, independent of the hash. These hold even after a re-lock:

| Rule | Refuses |
|---|---|
| `IP-SYNTAX` | every grant `ip` must be `tcp:port`, `tcp:port-port`, `udp:port[-port]`, `icmp:*`, `58:*`, or a bare `*`; `udp:*` is illegal everywhere |
| `WILDCARD` | a bare `*` outside the four owner grants (exit, LAN, self, member), matched by `{src,dst}` signature; the policy names each with `v6-wildcard-ok:` |
| `SERVER-PLANE` | a range or tcp/udp wildcard in any grant that **contains** `tag:server` on **both** sides — membership, not array equality |
| `HOSTS` | a `hosts` value that is not one address (`/32` or bare); a CIDR is refused |
| `TAGOWNERS` | an owner other than `autogroup:admin` or a user e-mail (a group could contain a member) |
| `SSH` | `autogroup:member` or `group:*` as an ssh src to `tag:server`; root to `tag:server` as `accept` unless the src is `tag:server` (the owner's existing decision) |
| `AUTOAPPROVERS` | a route approvable by anything other than `autogroup:admin` or a user |
| `TOP-LEVEL` | any section outside the vendor's list; a legacy `acls` block next to `grants` is refused |

The engine (`stenio acl check`) runs the same eight families plus two the repository script never had: `NODEATTRS` (the `funnel` attribute belongs to `tag:edge`, not to a member) and the derived `COUNTER` (grants, tests, hosts, ip entries, wildcard pairs — a re-lock cannot record a decrease). Fixtures 18-21 need those, which is why `mutations/run.sh` runs the engine and names it as the gate.

## 4. The check cannot be edited away by the pull request

The workflow does not run the PR's checker. It checks out the pull request's **base commit** into `trusted/`, verifies `contrib/acl-check.sh`, `hujson2json.awk` and `acl-rules.jq` against `ci/trusted.sha256`, and runs that copy on the PR's policy and lock. `ci/gate.sh` is the local twin. Replacing the branch's checker with `exit 0` changes nothing: the base copy still refuses `udp:*` (measured, `mutations/run.sh`).

The one bootstrap PR installs `contrib/`, the workflow and the lock, and its base has no gate; the workflow says so with a warning and runs the PR checker. That PR must be reviewed by the owner. After it merges, every later PR uses the trusted copy.

**The barrier is the engine, not branch protection.** Measured 2026-12-05, `gh api repos/ceduardorodrig/MNEMOCINE-ACL/branches/main/protection` answers `403 "Upgrade to GitHub Pro or make this repository public"` with `protected=false`, so `acls` cannot be made a required status check and this workflow is advice for a direct push. What cannot be skipped is the merge path: `stenio acl check policy.hujson --lock policy.lock` runs inside `stenio hub merge` on the exact head of a PR that touches a `policy.hujson` and refuses `acl_failed` (README:226, :234 of the engine). That enforcement is prepared as `patches/gb-669-hub-merge-acl.patch` and is applied by the owner — `src/hub/merge.rs` is a `GATE-TRUST` anchor that no agent write or grant lifts. Until the owner applies it, the check is a step the operator runs, not a merge blocker, and this page says so rather than promising a status check the plan cannot give.

## 5. The eight findings, closed and measured

`./mutations/run.sh` applies each patch to a copy of the candidate and runs the gate. `relock=yes` means the attacker also regenerated the lock, i.e. the stronger form.

| Finding | How v6 closes it | Fixture | Measured output |
|---|---|---|---|
| 1 `udp:*` + list regenerated | `IP-SYNTAX` + `SERVER-PLANE`, independent of the lock | `01-udp-star-server-plane` (relock) | `IP-SYNTAX: grant 9 carries udp:*` and `SERVER-PLANE: … contains tag:server … udp:*` |
| 2 `tagOwners += member` | whole-document lock; `TAGOWNERS` survives a re-lock | `02-tagowners-member` (relock) | `TAGOWNERS: tag:server may not be owned by autogroup:member` |
| 3 `hosts.kavure` re-pointed | whole-document lock (no second IP source exists to compare) | `03-hosts-repoint` (no relock) | `LOCK: the whole document changed` |
| 3b `hosts.kavure` CIDR | `HOSTS` rule, survives a re-lock | `04-hosts-cidr` (relock) | `HOSTS: kavure = 100.124.146.0/24 … never a CIDR` |
| 4 ssh action downgraded | `SSH` rule, survives a re-lock | `05-ssh-downgrade` (relock) | `SSH: root to tag:server must be check unless the src is tag:server` |
| 4b `autogroup:member` in ssh src | `SSH` rule, survives a re-lock | `06-ssh-member-src` (relock) | `SSH: autogroup:member and group:* may not be an ssh src to tag:server` |
| 5 `autoApprovers += member` | `AUTOAPPROVERS`, survives a re-lock | `07-autoapprover-member` (relock) | `AUTOAPPROVERS: route 192.168.3.0/24 may not be approvable by autogroup:member` |
| 6 legacy `acls` block | `TOP-LEVEL`, survives a re-lock | `08-legacy-acls` (relock) | `TOP-LEVEL: section acls is not allowed` |
| 7 checker replaced with `exit 0` | workflow runs the base-ref checker verified by sha256 | gate case in `mutations/run.sh` | PR checker exits 0; `TRUSTED … IP-SYNTAX: grant 9 carries udp:*` |
| 8 deny pin deleted + artifact re-sliced | whole-document lock (the artifact is not a guard) | `09-deny-deleted` | `--verify` says `identical`; `LOCK: the whole document changed` |

The v5 M5 class is also kept: widening grant (5)'s selector and adding `tcp:1-2374` + relock now fails `SERVER-PLANE` (`10-selector-widened-range`). A new blanket grant fails `WILDCARD` (`11-new-blanket-grant`).

### 5.1 The member keeps the ledger — an assertion that names the host (2026-12-06)

A member reaches the ledger (`kavure:8443`, the endpoint in `~/.config/stenio/hub-remote.toml:1`) **only** through grant (1c) `member → tag:edge`; grant (1) carries 8444 and 8446, never 8443. Nothing in `tests` named the host or the tag, so a kavure that lost `tag:edge` cut every member's ledger and the class-based `tag:edge:8443` stayed green — ybyra, miracena and sumaenima are edges too, so the class still resolves. The suite now carries:

```
{ "src": "ceduardorodrig@gmail.com", "proto": "tcp", "accept": ["kavure:8443", "kavure:3003"] }
```

Host aliases are legal test destinations ("Host — includes the Tailscale IP address in the `hosts` section", https://tailscale.com/kb/1337/policy-syntax § Tests), so the pin follows a rebuild instead of a literal. `mutations/run.sh` demonstrates both cuts: removing `tcp:8443` from grant (1c) fails `kavure:8443`, and dropping `tag:edge` from kavure's node fails `kavure:8443` **while `tag:edge:8443` stays green** — which is exactly the silence this assertion removes.

### 5.2 Grant (1) gained the two hrefs a member clicks (2026-12-06)

| Port | What | Evidence |
|---|---|---|
| `tcp:9092` | Sumænimá Backup health on kavure — member-facing tile | `services-catalog.md:75` ("Homepage 'Sumænimá Backup' tile", `9092` ingress/health); monitor `http://100.124.146.77:9092/health`, `services/homepage.md:143` |
| `tcp:9099` | StênioSentinel MCP/audit UI on kuaray — member-facing tile | tile `href: http://kuaray:9099/health`, `services/homepage.md:243`; the MCP surface on that port requires `STENIO_MCP_TOKEN` (`services/miracena-stack.md:54`) |

Both were only in grant (5d), the **probers'** list, so the server side could read them and the member's click could not — the same class as `:3003` and `:8085`. Each has a member assertion (`kavure:9092`, `kuaray:9099`). The cost is stated: grant (1) is class-wide (`dst: tag:server`), so the port opens on every server that listens, and `9099` puts the token-gated engine surface in front of members — the tile is the reason, the token is the bound.

## 6. What held up and is kept

- **No new tag, no device step.** `tagOwners` is the live six; no tag is created or applied; nothing in this package touches a node.
- **`hosts` aliases.** Five singleton addresses, one place each; grants and tests refer to the alias. The alias is a literal, not a device identity — a re-IP is one edit here, and the lock makes that edit visible.
- **The tests artefact is sliced** from the policy (`contrib/slice-tests.sh`). It is a reading aid, not a guard; the lock owns the policy that contains the same tests. `--verify` no longer pretends to prove anything about a deleted deny pin.
- **The vendor `tests` stay the server-side owner of "a named path still resolves".** A test destination is a single numeric port, so "no port beyond this set" is not expressible there; that is why the shape rules exist. The two checks are not substitutes.

## 7. The two owner decisions, untouched and quantified

v6 changes neither. They are in the wildcard allow-list by name, and the residual table keeps them explicit.

| Grant | What it gives | Quantified |
|---|---|---|
| (3) `member → 192.168.3.0/24 ip:*` | every member device reaches every LAN host on every port | 254 hosts × 65 535 TCP + 65 535 UDP = **33,291,780** pairs per device; ×8 untagged = **266,334,240** |
| (7b) `member → member ip:*` | every member device reaches every other on any port | 8 × 7 × 131,070 = **7,339,920** directed pairs |
| (7) `member → self ip:*` | a member's own devices, all ports | bounded by device count |
| ssh rule 3 `tag:server → tag:server`, users incl. `root`, `accept` | one compromised server can seek root on every other | 5 tagged servers → **20** directed root-capable pairs |

Combined, one lost member device keeps **273,674,160** port-address pairs until it is deleted, plus the route-approval right if signed in as the owner. The policy cannot shorten that window; deleting the node does.

## 8. Apply order — every step runs and rolls back

Artefacts: `policy-v6.hujson` → repo `policy.hujson`; `policy.lock`; `contrib/acl-check.sh`, `contrib/acl-rules.jq`, `contrib/hujson2json.awk`, `contrib/slice-tests.sh`; `ci/tailscale.yml` → `.github/workflows/tailscale.yml`; `ci/trusted.sha256`; `tests_block_v6.hujson` → repo `tests_block.hujson`.

| # | Step | Change | Rollback | Needs |
|---|---|---|---|---|
| 0 | **Preflight.** `git fetch`; `ops/acl-api.sh capture ~/acl-rollback/2026-12-05`; capture device tags; confirm the engine passes on the candidate (`stenio acl check policy.hujson --lock policy.lock` → rc 0). If API and git hashes differ, stop. **Do not set `acls` as a required check** — the endpoint answers 403 on this plan and the barrier is the engine on the merge path (§4). | none | none — read-only; stop on mismatch | `TS_API_KEY`, `TS_TAILNET`, a checkout; a dirty tree is tolerated (§8.1) |
| 1 | **Bootstrap PR.** Branch from `origin/main`; install the six artefacts; run `contrib/acl-check.sh`, `slice-tests --verify`, the evaluator; open the PR. Its base has no gate, so CI runs the PR checker with `BOOTSTRAP` warning; the owner reviews the checker diff. | repo only | close the PR, delete the branch | all artefacts; `contrib/acl-check.sh` |
| 2 | **Merge** (GitOps applies). Record `git rev-parse HEAD` as `merge_sha` — the rollback takes that sha, not the branch tip. | the tailnet | `ops/revert.sh <merge_sha>` — fetch, require a merge, require it to be an ancestor of `origin/main`, move the branch to `origin/main`, `git revert -m 1 <merge_sha>`, push. A dirty tree is stashed with the sha in the message and restored after the push; nothing from it is committed. | `merge_sha`; `ops/revert.sh` |
| 3 | **Verify the document.** `ops/acl-api.sh verify policy.lock` → `APPLIED` only if the canonical `GET /acl` equals the lock. | none | step 2 | capture; API key |
| 4 | **Verify the paths.** `ops/verify.sh probes` from `kururu` (untagged): HTTP with `wget` (it has no curl), a bare port with `nc -z` or `/dev/tcp`, the denial asserted on the **connect** result, and a missing tool a hard `UNPROBED` that fails the run. `ops/verify.sh netmap` prints rule **content** hashes as secondary. | none | step 2 | `ops/probes.expected` |
| 5 | **48 h observation.** Named failures, not "it seems fine". | none | step 2, then diagnose from the named failure | step 4 output |
| 6 | **API restore** only if the revert path itself is broken. `ops/acl-api.sh restore <captured file>` POSTs the recorded bytes with a fresh authenticated ETag, then reads back and compares. | the tailnet | none needed; if it fails, the capture and sidecar are intact — do not retry blindly | step 0 capture |

The bootstrap is the only PR whose checker is not from the base; it is also the PR that installs the checker. After step 2 the trusted path is live, and `rehearse.sh` proves the next PR refuses `udp:*` even when its own checker is `exit 0`.

### 8.1 Operational fixes, measured against a mock

| v5 defect | v6 |
|---|---|
| ETag GET omitted `-a` → 401, empty header, 412 | `ops/acl-api.sh etag` sends `-a "$TS_API_KEY:"` and exits 5 on an empty ETag; the mock's unauthenticated GET is 401 |
| capture used `>` without `set -e`; a 401 body overwrote the rollback file | `set -euo pipefail`; refuses an existing target (exit 3); validates parse **and** shape (`grants` array, `tagOwners` object) before writing body + `.sha256` sidecar; a 401 and a 200 error body leave no final file |
| restore claimed 200 without reading back | POSTs the recorded file, fresh ETag, then `GET /acl` canonical hash must equal the file; a 200 that changed nothing exits 6 |
| `git revert -m 1` on a stale local HEAD (or on the branch tip) | the merge sha is a **required argument**; refused unless it resolves, is a merge (exit 3) and is an ancestor of `origin/<branch>` (exit 5); the branch is moved to `origin/<branch>`, only that merge is reverted, and the push is fast-forward; a second commit after the merge is not touched (proved in `ops/selftest.sh`) |
| a dirty worktree refused the rollback | the live checkout *is* dirty (`M README.md` + two untracked): the tree is stashed with the merge sha in the message (untracked included), the revert runs, and the stash is restored; a conflict prints the stash sha instead of guessing, and nothing is committed from it |
| probes ran in the tagged desk's shell, with a tool the host lacks | `ops/verify.sh probes` runs over SSH on `kururu` (untagged), asks the host what it has, probes HTTP with `wget` and a port with `nc`/`/dev/tcp`, asserts the **connect** result for the denial, and turns a missing tool or an unreachable host into `UNPROBED` (exit 3) — never into a fabricated `000` |
| `PacketFilter\|length` proxied the rule set | `document` proves the bytes in force; `netmap` prints a content hash and is labelled secondary |
| `eval-tests.jq` misread `ip:["*"]` | `portok` returns true for `"*"` before splitting; the LAN test is no longer skipped. The v5 evaluator reports the wildcard fixture as failing; v6 reports 0 |

## 9. Device loss

1. **Delete the device** in the admin console. That is what revokes access: an auth key does not revoke an enrolled node, and a policy revert does not either.
2. If the device was signed in as the owner, revoke **auth keys** as well and look for a node that came back; deleting the device is still the step that ends its grants.
3. Until step 1 completes it keeps grants (3), (7), (7b) — the LAN and the personal mesh — and the route-approval right. Deleting the node is the only thing that ends that window.
4. **Key expiry does not help for tagged devices.** "When you apply a tag to a device for the first time and authenticate it, the tagged device will have key expiry disabled by default" (https://tailscale.com/docs/features/access-control/key-expiry). Measured: 7 tagged nodes `disabled`; 5 user devices have dates.
5. If it was a subnet router or exit node, delete it before advertising the route elsewhere, or `autoApprovers` lets the replacement inherit the role.
6. Tailnet Lock is **not enabled** (measured earlier), so a copied `tailscaled.state` joins as the old identity until step 1. Out of scope; owner decision.

## 10. Not verified, not fixed

1. **`POST /acl/validate` is `não verificado`.** No API call was made in this pass; the gate is local. The vendor documents the endpoint, not its acceptance of this exact file.
2. **Post-apply probe VALUES are `não verificado`.** The mechanism was executed from `kururu` on 2026-12-06 against the policy still in force: `ledger` (`:8443`) `open`, `nfs` (`100.82.51.112:2049`) `closed` with the ledger as the control in the same run, and `homepage` (`:3003`) / `frappe` (`:8446`) `no-response` — the two accept targets are red today because the live grant lacks those ports, which is the defect v6 closes. The `200`s in `ops/probes.expected` are therefore post-apply targets, not values measured before the PR.
3. **The two owner decisions stay** (§7). Not fixed, on purpose.
4. **A `hosts` alias with the same spelling as a MagicDNS name is `não verificado`.** The vendor documents the section, not the collision. If the API rejects it, prefix the alias (one edit, five lines).
5. **The lock is a tripwire, not an oracle.** A deliberate re-lock of an explicit port addition passes (§2); the diff is the control. The shape rules catch ranges, wildcards, moved hosts only via the lock, and the structural widenings listed in §3.
6. **`hosts` re-pointing is caught by the lock, not by a rule.** There is no second source of truth to compare an address against; comparing to the live netmap is an apply-time check, not a CI one.
7. **The merge-path gate is prepared, not applied.** `stenio acl check` is installed and refuses every fixture, but `stenio hub merge` only runs it inside the merge path after the owner applies `patches/gb-669-hub-merge-acl.patch` (`src/hub/merge.rs` is a `GATE-TRUST` anchor). Until then a direct push to `main` is unchecked by CI, because the repository cannot require a status check (403).
8. **NFS write scope, Tailnet Lock, secrets at rest** are unchanged and out of ACL scope.

## 11. Evidence

- `./reproduce.sh` → 8 top-level checks, 21/21 fixtures (29 checks), 36/36 operational checks, 8/8 rehearsal steps, 98 assertions 0 failing, 5 tailnet IP literals in data.
- `mutations/run.sh` → 29 PASS / 0 FAIL over all 21 fixtures, against `stenio acl check`; the gate case shows the PR checker exits 0 while the trusted base checker refuses `udp:*`; the member-ledger section fails `kavure:8443` on both cuts.
- `ops/selftest.sh` → 36 PASS / 0 FAIL (capture refusal, 401, 200 error body, ETag auth, restore read-back, lie, applied vs count, probes on wget/nc with the UNPROBED paths, revert by recorded sha from a dirty tree, the three refusals).
- `rehearse.sh` → bootstrap PR, merge commit, trusted gate on the next PR, revert of the recorded merge from a rewound local `trunk` with a dirty README; live bytes restored, the local edit came back from the stash.
- `policy.lock` = `b58798d4…` (grants=31, tests=33, hosts=5, ip-entries=128); `acl-v6.diff` applies to `0821c42`; the live checkout is untouched (`git status` unchanged: `M README.md`, two untracked files that predate this pass).

## 12. Deleted by v6

`acl-ports.expected.hujson`, `contrib/check-ports.sh`, the positional diff, `mutations/M1–M5` as they were written against that list, and the prose that trained authors to regenerate the list. `tests_block_v5.hujson` is replaced by a slice of the v6 policy; the deny pins live in the policy and are owned by the lock.
