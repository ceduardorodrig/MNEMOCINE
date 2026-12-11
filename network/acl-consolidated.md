---
tags: [homelab, network]
pending: [GB-555]
date: 2026-12-04
---

# ACL consolidated — applied, proven, pending, and out of reach

> [!summary] For the owner — measured 2026-12-04, updated 2026-12-05
> The network path to `Config.Env` is closed on all four hosts that expose the socket proxy: nginx returns `403` on `inspect`, `200` on list/stats, and Homepage still answers `200`. The write-scope fix for NFS is designed and was proven in `/tmp`, but nothing in `/etc/exports` changed: 21 client entries are still `rw`. The GB-555 port diff is **not applied** — the live netfilter still carries `tcp:1-2374` and `tcp:2376-65535` to psicopompo — and the diff as written would **not** fix the dashboard: it keeps `tcp:3001` (`zomboid-panel`), never adds `tcp:3003` (Homepage), and tags **ybytu** as the dashboard host while Homepage runs on **kavure**. Three risks have no ACL answer: kavure is the Swarm leader, the backup export is writable by four hosts, and the LAN is unfiltered.
>
> ACL versions, as of 2026-12-05: **v4 was rejected** by all three blind reviewers and is kept as evidence in [`acl-v4/`](acl-v4/); **v5 was rejected by four blind reviewers** — its guard read only `grants[].{src,dst,ip}`, so seven other sections and the checker itself were pass-through — and is kept in [`acl-v5/`](acl-v5/); **v6 is the rewrite in review** in [`acl-v6/`](acl-v6/): one `policy.lock` over the canonical whole document plus shape rules that survive a re-lock, the positional port list and its evasions deleted. **The guard moved into the engine** (`stenio acl check`, GB-669): the policy repository cannot require a status check — its branch protection answers `403 "Upgrade to GitHub Pro or make this repository public"`, `protected=false` — so a `pull_request` workflow can be replaced by the pull request it judges; the engine is installed, is not part of that repository, and `stenio hub merge` now runs the check on the exact head. Neither policy version was applied; the live policy is still `0821c42`.
>
> Counts: **7 applied**, **3 proven in `/tmp`**, **7 not started**, **6 not resolvable by ACL**.

This note is the decision piece; it does not repeat the evidence already published. Read the source that owns each fact:

| Source | What it already answers — do not re-derive here |
|---|---|
| [`tailnet-census.md`](tailnet-census.md) | Node → tag → IP map, per-host listeners with owner and bind scope, the `:3000/:3002/:8083/:9091/:9095/:9096` collision table, Homepage on `kavure:3003`, the `policy.hujson:305-310` contradiction, and the alert bridge |
| [`acl-hardening.md`](acl-hardening.md) | Risk ranking (NFS write > Swarm leader > credential read > grant 5), the three levels (a)/(b)/(c), Tailnet Lock procedure and rollback, where the disablement secret lives |
| [`nfs.md`](nfs.md) | The 21 live exports with options, the three `/tmp` proofs of per-host write scope, the client mounts, and the `-x` loop check |
| [`ports.md`](ports.md) | Canonical port matrix per node, accepted `0.0.0.0` exceptions, and the rule that tailnet traffic is filtered by the ACL, not UFW |

## 1. Applied and proved

Every row was re-measured in this pass (2026-12-04) unless marked otherwise. The reader is `kavure` (`tag:monitoring`), the only source grant 5a allows to reach `tcp:2375`; a probe from psicopompo times out by design, not by fault.

| # | Item | Evidence |
|---|---|---|
| A1 | nginx guard runs on **4 hosts** — psicopompo, kuaray, ybyra, ybytu | `docker ps` on each: `dockerproxy-guard  nginx:alpine  Up` (54 m / ~1 h / 47 m / 42 m) |
| A2 | The guard owns the tailnet listener on each host | `docker exec dockerproxy-guard nginx -T` → `listen 100.82.51.112:2375`, `100.94.209.99:2375`, `100.66.224.34:2375`, `100.115.253.109:2375` |
| A3 | The socket proxy itself is loopback-only on all four | `docker ps` → `127.0.0.1:2375->2375/tcp` on each; compose `ports: "127.0.0.1:2375:2375"` |
| A4 | `list` is allowed | `GET /containers/json` from kavure → `200` on 4/4 after retry (ybyra returned `000` once on the first read; 3/3 `200` after) |
| A5 | `inspect` is denied, and with it `Config.Env` over the network | `GET /containers/<id>/json` from kavure → `403` on 4/4; catch-all `location / { return 403; }` (`nginx.conf:165`) |
| A6 | `stats` is allowed | `GET /containers/<id>/stats?stream=false` from kavure → `200` on 4/4 (ybytu answered `000` once, then `200` 3/3 — cloud link, not policy) |
| A7 | Homepage still works | `GET http://100.124.146.77:3003/` → `200`; `docker ps` on kavure → `homepage … 100.124.146.77:3003->3000/tcp, 127.0.0.1:3003->3000/tcp` |

**What A1–A7 close, precisely:** the 47 credential-shaped env names on psicopompo — `BORG_PASSPHRASE` among them — are no longer readable through the proxy by any peer. That is a network-path closure, not a data-at-rest one: `docker inspect` on the host still prints them (row X3).

**Not measured in this pass:** kavure has no guard because its proxy has been loopback-only since 2026-11-27 and Homepage reads it locally; that is consistent with `ports.md:98`, not a missing host.

## 2. Proven in `/tmp`, not applied

The design is sound; the production exports are untouched. All three proofs were run on throwaway exports (`exportfs -o` / `exportfs -u` under `/tmp`) and are recorded with commands in [`nfs.md`](nfs.md) §"Write scope per host". Re-verified in this pass: `/etc/exports` still has **21 client entries, all `rw`** (`sudo exportfs -s` on psicopompo), and `/tmp` holds no remaining artifact.

| # | Fact | Evidence |
|---|---|---|
| T1 | A nested export that is not a mount point is shadowed by its parent — "parent `ro` + child `rw`" fails | kuaray mounted `/tmp/exptest/x`, `findmnt` showed `rw`, every write returned `Read-only file system` (`nfs.md:42`) |
| T2 | A child that is a bind mount is a real crossing point — owner writes, outsider gets `EROFS` | `mount --bind` on the server; owner `rw`, outsider `Read-only file system` (`nfs.md:43`) |
| T3 | With no covering export, the outsider's mount fails with `ENOENT` — stricter and disclosure-free | mount answered `No such file or directory` (`nfs.md:44`) |

**Consequence for the design:** per-host scope must remove the parent export, not add an exception under it. `configs-homelab` should have one export per host (`configs-homelab/<host>` → that host only), and no export covering the parent. `repos/git` should be `ro` to the four clients unless a writer is proved; which client actually writes it is **not verified**.

## 3. Not started

| # | Item | Evidence / state |
|---|---|---|
| N1 | GB-555 port diff not merged | `policy.hujson.patch` is untracked in the clone (`151 insertions, 23 deletions`); clone HEAD `0821c42`; live `tailscale debug netmap` still has `1-2374` and `2376-65535` to `100.82.51.112/32`, 9 packet-filter rules. **2026-12-05: v4 rejected on all three lenses** ([`acl-v4/review-20261205.md`](acl-v4/review-20261205.md)); **v5 rejected by four blind reviewers** ([`acl-v5/review-20261205-elephant.md`](acl-v5/review-20261205-elephant.md)): its guard read only `grants[].{src,dst,ip}` and eight edits passed it. **v6 in review** ([`acl-v6/README.md`](acl-v6/README.md)): one `policy.lock` over the canonical whole document + shape rules, 31 grants, 31 test blocks, `tcp:3003`/`tcp:8446`, no new tag, no device step. **The guard is now `stenio acl check` in the engine, not the repository-side script** (GB-669; 21 fixtures: 11 original negative + 8 adversarial refused, 2 honest controls accepted). Still nothing applied |
| N2 | Catalogue grant still wrong, and the diff does not fix it | Proposed grant 1 keeps `tcp:3001` (`policy.hujson.proposed:73`); `rg 3003` over patch and proposed → no match; `:3001` on kavure is `zomboid-panel`, Homepage is `:3003` |
| N3 | The diff encodes the wrong dashboard host | Patch adds `tag:dashboard` and says it is required on **ybytu** (`policy.hujson.proposed:19,56,231`); the live Homepage is on **kavure** (`A7`) |
| N4 | Policy comment `305-310` still says ybytu | `policy.hujson:305-310` ("Homepage dashboard (ybytu, tag:server)") contradicts `:174-175` ("Homepage host (kavure, tag:monitoring)"); not edited — the file is applied by GitOps |
| N5 | NFS per-host exports not applied | §2; 21 entries still `rw` |
| N6 | Secrets still in `Config.Env` at rest | 47 names matching `PASS\|TOKEN\|SECRET\|KEY` on psicopompo, `BORG_PASSPHRASE` present; `acl-hardening.md` counts 40 with values |
| N7 | Tailnet Lock and Swarm autolock off | `tailscale lock status` → "Tailnet Lock is NOT enabled"; kavure `docker info` → `{"AutoLockManagers":false}` |

### 3.1 The guard that cannot be deleted with the policy

The v6 investigation ended on a structural fact: the check lived in `MNEMOCINE-ACL`, the same repository as the policy, as `contrib/acl-check.sh` plus a workflow. Measured 2026-12-05, `gh api repos/ceduardorodrig/MNEMOCINE-ACL/branches/main/protection` answers `403 "Upgrade to GitHub Pro or make this repository public"` (same for `/rulesets`), and `protected=false`; a `pull_request` run executes the pull request's own workflow file, so the check can be deleted or replaced by the change it judges. The owner's standing rule is the structural fix, so the check moved **into the engine**:

```bash
stenio acl check policy-v6.hujson --lock policy.lock           # judge
stenio acl check policy-v6.hujson --lock policy.lock --write-lock  # record a reviewed change
```

- The lock is the sha256 of the canonical whole document (HuJSON parsed in Rust, sorted keys, compact — byte-compatible with the existing `jq -S -c` lock, `8d0c4be…`). Every section counts; an unknown top-level key is `TOP-LEVEL`, not silently ignored.
- The lock also carries derived counters — grants, `tests`, `sshTests`, `hosts`, ip entries per grant, and the `ip:["*"]` port-address-pair estimate. A decrease is `COUNTER` and refuses even `--write-lock`, so a deleted deny pin or test cannot be re-blessed. A pre-counter lock migrates only over the document it already reviewed.
- The shape rules judge meaning, not spelling: aliases resolve, `autogroup:tagged` expands to the tag set, `SERVER-PLANE` is infra-to-infra (member-facing catalogue grants keep their game ranges), `WILDCARD` is the owner's four signatures held in the engine, `SSH` refuses root to every tagged node whatever token spelled it, `AUTOAPPROVERS` reads `routes`/`exitNode`/`services`, `NODEATTRS` pins `funnel` to `tag:edge`.
- The `tests` array is parsed from the document, never sliced by indentation; the old one-space trick that emptied `tests_block_v6.hujson` leaves the engine's count unchanged.
- `stenio hub merge` is **prepared** to fetch a changed `policy.hujson` and its sibling lock at the exact head, run the check in memory, refuse with `acl_failed` when it fails, and record the lock hash in the merge record — the merge path is the only place the check can be mandatory. The change is `patches/gb-669-hub-merge-acl.patch`, not applied: `src/hub/merge.rs` is a `GATE-TRUST` anchor (`stenio gate check --write src/hub/merge.rs` → `deny GATE-TRUST`, "no grant lifts it"), so the owner applies it; the PR carrying it then needs `merge.approve` (`guards_itself`).

Proof: the 13 v6 fixtures behave as designed (11 negative refused, `12`/`13` honest controls accepted) and the 8 adversarial edits the blind review found passing are refused as well (`14`–`21` in [`acl-v6/mutations/`](acl-v6/mutations/README.md)).

## 4. Not resolvable by ACL

| # | Risk | Why a grant cannot fix it |
|---|---|---|
| X1 | kavure is the Swarm **leader** | `docker node ls` → `kavure … Leader`, 3 nodes, 1 manager. A manager schedules a task on any node with `--cap-add SYS_ADMIN --mount type=bind,source=/,target=/host`; no listening port is involved. The exploit was **not executed** — `not verified` end-to-end; the capability is in `docker service create --help` |
| X2 | NFS write scope | ACL only decides who reaches `2049`. The four clients that must reach it are the four that write; the fix is the export layout (§2) |
| X3 | `Config.Env` at rest | The guard stops the network read; local root, a backup of `/var/lib/docker`, or a copy of the socket still yields the values. Fix is Docker secrets / file secrets, not policy |
| X4 | The LAN is unfiltered | `ts-input` accepts `tailscale0`; `192.168.3.0/24` traffic never meets the ACL. The router forwards DNS unfiltered (`acl-hardening.md` §4); the router's own config was **not measured** this pass |
| X5 | Stenio ingress is loopback-only | `kavure 127.0.0.1:8797`; no socket exists for a grant to land on. Needs a bind change plus a grant, in that order |
| X6 | Rogue enrolment | Without Tailnet Lock a copied `tailscaled.state` joins as its old identity. Lock is a separate control, not a port rule |

## 5. Application order, and why

Configuration first, ports last. Each configuration step bounds the *value* of reaching a host and is reversible per host; a policy merge is cluster-wide in seconds and hides its gaps until something breaks. The guard is step 0 because it is already applied and is the only change that removed a credential path without touching the mesh.

| Step | What | Host | Why here |
|---|---|---|---|
| 0 | nginx guard (done) | psicopompo, kuaray, ybyra, ybytu | Closes the network read of `Config.Env`; independent, reversible per host |
| 1 | NFS per-host write scope | psicopompo + 4 clients | Defeats recovery, and no grant can shrink it; one export at a time, rollback is a file copy |
| 2 | Secrets out of `Config.Env` | psicopompo, kuaray | The guard removed the remote reader, not the local one; do it before the port merge so the diff does not look like containment |
| 3 | GB-555 ports + `3003`/`3001` + comment, **one PR** | `MNEMOCINE-ACL` (GitOps) | The catalogue fix must ride the same merge; separately, the dashboard stays denied and the game panel stays granted |
| 4 | Tailnet Lock | two signing nodes | One-way door; go last, with the disablement secrets already in sops |

Do **not** merge step 3 before step 1 and report the server class as contained: the diff closes 4 of 11 high-value doors and leaves `2049` (rw), `2375` (to kavure), and `2377/7946/4789` (cluster) open.

### 5.1 Step 0 — guard (applied; verify and rollback)

```bash
# On each host (compose path differs by user):
cd /home/edu/homelab/dockerproxy        # kuaray: /home/kuaray/...; ybyra/ybytu: /home/ubuntu/...
docker compose up -d
docker exec dockerproxy-guard nginx -T | rg 'listen 100\.'

# From kavure (the only tag:monitoring source):
for ip in 100.82.51.112 100.94.209.99 100.66.224.34 100.115.253.109; do
  id=$(curl -s -m5 "http://$ip:2375/containers/json" | jq -r '.[0].Id')
  printf '%s list=%s inspect=%s stats=%s\n' "$ip" \
    "$(curl -s -m5 -o /dev/null -w '%{http_code}' "http://$ip:2375/containers/json")" \
    "$(curl -s -m5 -o /dev/null -w '%{http_code}' "http://$ip:2375/containers/$id/json")" \
    "$(curl -s -m5 -o /dev/null -w '%{http_code}' "http://$ip:2375/containers/$id/stats?stream=false")"
done
# expect: list=200 inspect=403 stats=200 on all four
```

Rollback: `cd <compose dir> && docker compose stop guard`. That restores the pre-guard state (no tailnet `:2375`), so Homepage's remote tiles go dark — it does **not** reopen `inspect`.

Does not fix: X1–X6; not even X3.

### 5.2 Step 1 — NFS per-host write scope

On **psicopompo**, never rewrite the file whole: copy it, remove the two parent exports, append one child per owner, reload.

```bash
sudo cp -a /etc/exports /etc/exports.bak-2026-12-04-acl
sudo sd '^/mnt/BACKUP/configs-homelab.*\n' '' /etc/exports
sudo sd '^/mnt/BACKUP/repos/git.*\n' '' /etc/exports
printf '%s\n' \
'/mnt/BACKUP/configs-homelab/kavure 100.124.146.77(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)' \
'/mnt/BACKUP/configs-homelab/kuaray 100.94.209.99(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)' \
'/mnt/BACKUP/configs-homelab/ybytu 100.115.253.109(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)' \
'/mnt/BACKUP/configs-homelab/ybyra 100.66.224.34(rw,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)' \
'/mnt/BACKUP/repos/git 100.94.209.99(ro,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)' \
'/mnt/BACKUP/repos/git 100.124.146.77(ro,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)' \
'/mnt/BACKUP/repos/git 100.115.253.109(ro,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)' \
'/mnt/BACKUP/repos/git 100.66.224.34(ro,async,no_subtree_check,all_squash,anonuid=1000,anongid=1000)' \
| sudo tee -a /etc/exports >/dev/null
sudo exportfs -ra && sudo exportfs -s | rg 'configs-homelab|repos/git'
```

On each **client** (kavure shown; same shape on kuaray, ybytu, ybyra), the mount point and the writer's destination must move together or `DEST="$MOUNT/$HOST"` nests `<host>/<host>`:

```bash
sudo umount /srv/backup-configs
sudo sd '100.82.51.112:/mnt/BACKUP/configs-homelab ' '100.82.51.112:/mnt/BACKUP/configs-homelab/kavure ' /etc/fstab
sudo sd '^MOUNT=/srv/backup-configs$' 'MOUNT=/srv/backup-configs/kavure' /usr/local/bin/config-backup
sudo sd '^HOST=.*$' 'HOST=""' /usr/local/bin/config-backup
sudo mkdir -p /srv/backup-configs/kavure && sudo mount -a && findmnt /srv/backup-configs/kavure
```

Prove it: `touch /srv/backup-configs/kavure/.acl-probe` succeeds on kavure; from kavure, `sudo mount -t nfs4 100.82.51.112:/mnt/BACKUP/configs-homelab/kuaray /tmp/x` fails (`ENOENT` or `EPERM`). Remove the probe file.

Rollback: `sudo cp -a /etc/exports.bak-2026-12-04-acl /etc/exports && sudo exportfs -ra`; on each client restore `fstab` and `config-backup` from their `.bak`, then `mount -a`.

Does not fix: `sec=sys` identity (any client still writes as uid 1000 inside its own tree), X1, X3, X4.

### 5.3 Step 2 — secrets out of `Config.Env`

Inventory by name only (never print values), on each host:

```bash
ssh psicopompo "docker inspect \$(docker ps -q) | jq -r '.[].Config.Env[]?' | cut -d= -f1 | rg -i 'PASS|TOKEN|SECRET|KEY' | sort -u"
ssh kuaray    "docker inspect \$(docker ps -q) | jq -r '.[].Config.Env[]?' | cut -d= -f1 | rg -i 'PASS|TOKEN|SECRET|KEY' | sort -u"
```

Per container, replace `VAR: value` with a file secret: `secrets: { var: { file: ./secrets/var } }` plus `environment: { VAR_FILE: /run/secrets/var }`, or a Swarm secret where the service runs on Swarm. One container per change, `docker compose up -d <svc>`, then prove the app still authenticates and `docker inspect <c> | jq '.Config.Env'` no longer contains the name. Backup each compose before editing (`cp -a compose.yml compose.yml.bak-2026-12-04-secrets`); rollback is that file plus `up -d <svc>`. Rotate any value that was already exposed through the proxy before 2026-12-04.

Does not fix: X2, X4, X5; copies of the old env in backups remain until rotated.

### 5.4 Step 3 — GB-555 ports, catalogue and comment in one PR

```bash
cd /mnt/NVME_PCI/homelab/mnemocine-acl
git fetch origin && git switch -c wave1/GB-555 origin/main
git apply --3way policy.hujson.patch          # untracked in the stale clone; never edit the stale main
# then, in the same branch:
#   grant 1: add "tcp:3003"; delete "tcp:3001"
#   replace tag:dashboard's host from ybytu to kavure in the comments and probe grants
#   apply tag:dashboard to kavure in the admin console (ybytu keeps server + exit-node)
#   rewrite policy.hujson:305-310 to say kavure (tag:monitoring)
git diff --check && git diff | delta
gh pr create --title 'acl(GB-555): per-port server class, dashboard on kavure:3003' --body-file /tmp/gb555.md
```

Merge is the apply: GitOps pushes the policy in seconds. Verify on the destination node, not on psicopompo (the netmap only carries rules targeting self):

```bash
ssh kavure "sudo tailscale debug netmap | jq '.PacketFilter | length'"          # > 9
ssh kavure "sudo tailscale debug netmap | jq -r '.PacketFilter[] | .Dsts[] | select(.Ports.First==3003) | .Net' | sort -u"
# from a member device: :3003 → 200, :3001 → timeout
```

Rollback: `git revert <merge-sha> && git push`; the policy re-applies in seconds. Verify a port that should be closed and one that should be open.

Does not fix: `2049` (rw), `2375` (kavure only), `2377/7946/4789`, X1–X6. Merging the patch **unchanged** would additionally leave the dashboard denied (N2) and tag the wrong host (N3) — hence the three edits above are part of the step, not follow-ups.

### 5.5 Step 4 — Tailnet Lock

The full sequence, preconditions and the 10-secret handling are in [`acl-hardening.md`](acl-hardening.md) §8. The command is `tailscale lock init <flags from the console>`; capture to a `0600` file, sops-encrypt, then shred. Rollback: `tailscale lock disable <secret>` (or `tailscale lock local-disable` per node as a last resort).

Does not fix: X1–X5; it only fixes X6, and not re-use of an already-signed stolen state file.

### 5.6 The two non-ACL controls

```bash
ssh kavure 'docker swarm update --autolock=true'   # prints the unlock key once; store it before the next restart
ssh kavure 'docker info --format "{{json .Swarm.Cluster.Spec.EncryptionConfig}}"'   # expect AutoLockManagers:true
```

Rollback: `docker swarm update --autolock=false` (needs the unlock key if the manager has restarted). LAN DNS has no command here: the router's configuration was **not verified**; the only measured fact is that `192.168.3.1` resolves names the tailnet resolver blocks (`acl-hardening.md` §4).

## 6. Divergences found between the existing documents

| # | Where | Divergence | Which side the measurement supports |
|---|---|---|---|
| D1 | `acl-hardening.md` §2 vs this brief | 47 matched env names / 40 with values vs "≥42 secrets" | 47 names on psicopompo, `BORG_PASSPHRASE` present — the brief's floor is right, the doc's count is the precise one |
| D2 | `acl-hardening.md` §7 / `tailnet-census.md` §10 vs `policy.hujson.patch` | The decision says "add `tcp:3003`, retire or re-point `tcp:3001` in the same PR"; the patch adds **no** `3003` and keeps `3001` | The patch is the divergence: merging it as-is still grants `zomboid-panel` and denies the dashboard |
| D3 | `policy.hujson.patch` vs `tailnet-census.md` §9.1 | The patch introduces `tag:dashboard` and says it is required on **ybytu**; Homepage is on **kavure** | kavure: `docker ps` and `:3003` → 200. The patch encodes the stale premise the census corrected |
| D4 | `policy.hujson:305-310` vs `:174-175` | Grant-11 comment says Homepage is ybytu/`tag:server`; grant-5a comment says kavure/`tag:monitoring` | `:174-175` is correct; `:305-310` is wrong and still unedited |
| D5 | `ports.md:98,145,167,179` vs the applied guard | The matrix records `2375` as loopback-only on kavure and tailnet-bound on the other hosts, but does not mention a guard; the live listener on four hosts is `dockerproxy-guard`, with the proxy on `127.0.0.1` | Both true after today: proxy loopback everywhere, guard owns `100.x:2375` on four hosts. The matrix needs the guard row |
| D6 | `nfs.md:33` vs `acl-hardening.md` §2 | "Client root cannot escalate" reads as safety; the same clients write as the owner | Both true; `nfs.md` §38-46 already carries the correction. Not a live contradiction, but the sentence alone is misleading — cite §38 when quoting it |

## Sources

- [`tailnet-census.md`](tailnet-census.md) — listeners, collisions, Homepage location, `policy.hujson:305-310` correction
- [`acl-hardening.md`](acl-hardening.md) — risk ranking, levels, Tailnet Lock procedure, rollback
- [`nfs.md`](nfs.md) — exports, client mounts, the three `/tmp` proofs
- [`ports.md`](ports.md) — canonical port matrix and the ACL-not-UFW decision
- Tailscale: [ACLs](https://tailscale.com/docs/features/access-control/acls), [Grants](https://tailscale.com/docs/features/access-control/grants), [Grants syntax](https://tailscale.com/docs/reference/syntax/grants), [Tags](https://tailscale.com/docs/features/tags), [Tailnet Lock](https://tailscale.com/docs/features/tailnet-lock)
- Docker: [docker service create](https://docs.docker.com/reference/cli/docker/service/create/) (manager-only, `--cap-add`, `--mount`)

Local evidence, 2026-12-04: `docker ps` and `docker inspect` on psicopompo, kuaray, ybyra, ybytu, kavure; `docker exec dockerproxy-guard nginx -T` on the four guard hosts; `curl` status matrix from kavure (`list`/`inspect`/`stats` × 4, with 3 retries on ybyra and ybytu); `curl http://100.124.146.77:3003/` → 200; `sudo exportfs -s` on psicopompo (21 entries, all `rw`); `sha256sum` and `git status` in `/mnt/NVME_PCI/homelab/mnemocine-acl`; `rg` over `policy.hujson`, `policy.hujson.proposed` and `policy.hujson.patch`; `sudo tailscale debug netmap` (9 packet-filter rules, `1-2374` and `2376-65535` to `100.82.51.112/32`); `tailscale lock status`; `docker info` on kavure (`AutoLockManagers:false`); `docker node ls` on kavure (Leader). Not measured this pass: the NFS `/tmp` proofs were not re-executed (artifacts cleaned), the Swarm exploit was not run, and the router's DNS configuration was not read.
