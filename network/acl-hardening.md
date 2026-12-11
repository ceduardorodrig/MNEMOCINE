---
tags: [homelab, network, decision]
pending: [GB-555]
date: 2026-12-04
---

# Tailnet ACL hardening — the server class, Tailnet Lock, and where the secret lives

> [!summary] For the owner — corrected by measurement, 2026-12-04
> The worst path is not a port at all: `/mnt/BACKUP/configs-homelab` and `/mnt/BACKUP/repos/git` are exported **read-write** over AUTH_SYS (`sec=sys`, `all_squash,anonuid=1000`) to four hosts, so any of those four can rewrite the backup and the git repositories a restore depends on. Second, kavure is the Swarm **leader** of a three-node cluster: a manager can schedule a container onto psicopompo or ybyra without opening a single port, and the GB-555 diff keeps `2377/7946/4789` open because the cluster needs them. Third, `:2375` is **not** root — it is a read-only proxy (`POST=0`, `EXEC=0`) — but its `GET /containers/{id}/json` returns `Config.Env`: 47 credential-shaped variables on psicopompo and the MariaDB root password on kuaray. Grant 5's lateral movement is the fourth risk, not the first. Port policy closes 4 of the 11 high-value doors and leaves these three open by construction, so the order is **configuration first, ACL second**: level (b) now, (c) next, (a) never — and none of the three levels fixes the top three, which is what §3 is for.

1. [[#1. The problem in one page|The problem in one page]]
2. [[#2. What the risk actually is — corrected by measurement (2026-12-04)|What the risk actually is]]
3. [[#3. What port policy cannot fix|What port policy cannot fix]]
4. [[#4. The LAN is not filtered — measured 2026-12-04|The LAN is not filtered]]
5. [[#5. What it costs to have no Tailnet Lock|What it costs to have no Tailnet Lock]]
6. [[#6. Three levels of rigour|Three levels of rigour]]
7. [[#7. Recommendation|Recommendation]]
8. [[#8. Tailnet Lock, step by step|Tailnet Lock, step by step]]
9. [[#9. Where the secret lives — and why the ACL is not a secret|Where the secret lives]]
10. [[#10. Rollback, per level|Rollback, per level]]
11. [[#11. Open decisions|Open decisions]]

## 1. The problem in one page

A tailnet is not a trusted LAN with a firewall in front of it. Tailscale enforces access on each device, from the policy file it distributes, and the rules are deny-by-default, directional and locally enforced ([ACLs](https://tailscale.com/docs/features/access-control/acls)). Grants are the same engine with a cleaner syntax, and they follow the same deny-by-default and least-privilege model ([Grants](https://tailscale.com/docs/features/access-control/grants), [Grants syntax](https://tailscale.com/docs/reference/syntax/grants)).

On this fleet, nothing else filters that traffic. `ts-input` is the first rule of `INPUT` and accepts everything arriving on `tailscale0`; `DOCKER-USER` lets tailnet sources back out of Docker's own filter chain with `-s 100.64.0.0/10 -j RETURN`. Both were read live on 2026-12-04:

```text
-A INPUT -j ts-input
-A ts-input -i tailscale0 -j ACCEPT
-A DOCKER-USER -s 100.64.0.0/10 -j RETURN
```

So the policy file is not "one layer among several" for tailnet traffic — it is the layer. This is by design and was already recorded as an owner decision on 2026-10-19 in [`ports.md`](ports.md) §1: UFW is defence-in-depth on the tailnet, not a per-port control.

Grant 5 in `MNEMOCINE-ACL/policy.hujson` (clone at `0821c42`, matching `main` of 2026-11-27) reads:

```json
{
  "src": ["tag:server"],
  "dst": ["tag:server"],
  "ip": ["tcp:1-2374", "tcp:2376-65535", "udp:*", "icmp:*", "58:*"]
}
```

In plain terms: every device carrying `tag:server` may reach every TCP port except 2375, every UDP port, and every ICMP type on every other device carrying `tag:server`. Only `tcp:2375`, the Docker socket proxy, is carved out and handed to `tag:monitoring` alone (grant 5a). That proxy is **read-only** (`POST=0`, `EXEC=0`, measured 2026-12-04) — it does not act; it reads, and reading turns out to be enough (§2). Grant 5 is otherwise allow-all inside the server class.

The class is five hosts (`psicopompo`, `kavure`, `kuaray`, `ybyra`, `ybytu`) plus anything tagged `tag:server` later. The tailnet has 15 nodes, 8 of them untagged (`tailscale status --json`: 14 peers plus self; untagged: the three Android phones of the family, the tablet, `DESKTOP-3J1Q05G`, `morfosear`, `Pira-Nuya`, `kururu`). Tailnet Lock is off (`tailscale lock status` → "Tailnet Lock is NOT enabled").

| Fact | Value | How it was read (2026-12-04) |
|---|---|---|
| Nodes / untagged | 15 / 8 | `tailscale status --json` → 14 peers + `Self`; 8 without `.Tags` |
| Tailnet Lock | off | `tailscale lock status` |
| Grants in force | 21 | `policy.hujson` `grants` array |
| Server class | 5 hosts | `tag:server` on psicopompo, kavure, kuaray, ybyra, ybytu |
| Tailnet filtering | ACL only | `iptables -S INPUT`, `-S ts-input`, `-S DOCKER-USER` |
| Swarm | 3 nodes, **1 manager** (kavure, `Leader`), autolock off | `docker node ls` on kavure; `docker info --format '{{.Swarm.Cluster.Spec.EncryptionConfig}}'` → `{"AutoLockManagers":false}` |
| NFS rw exports | 2 trees × 4 clients | `sudo exportfs -v` on psicopompo → `rw,sec=sys,root_squash,all_squash,anonuid=1000` |

## 2. What the risk actually is — corrected by measurement (2026-12-04)

This section replaces the version written earlier the same day. That version read the policy file and the port matrix and ranked the risk from them. Measurement on the hosts corrected three of its premises; each row below is a command and its output, run on 2026-12-04.

| Morning premise | What was measured | Correction |
|---|---|---|
| "2375 gives control of the host" | `docker inspect dockerproxy` → `POST=0`, `EXEC=0`, `GET=1`, `CONTAINERS=1`, `SECRETS=0`, `SERVICES=0`; bound to `100.82.51.112` + `127.0.0.1`; the only source grant 5a allows is `tag:monitoring`, which is kavure alone (`tailscale status --json`) | Not escalation. A **credential read**: `GET /containers/{id}/json` returns `Config.Env` |
| "closing the ports contains the class" | `docker node ls` on kavure → 3 nodes, 1 manager, `kavure Leader`; `docker service create --help` lists `--cap-add` and `--mount` | A container on any node needs **no port**. `2377/7946/4789` stay open in the proposed diff — they must |
| "NFS is a read of the backup" | `sudo exportfs -v` → `configs-homelab` and `repos/git` `rw,sec=sys,root_squash,all_squash,anonuid=1000` to kuaray `.99`, kavure `.77`, ybytu `.109`, ybyra `.34` | It is a **write** to the backup |

### #1 — NFS write access to the backup (the morning version had this as a read)

`sudo exportfs -v` on psicopompo prints the same option string for both trees and all four clients: `rw,async,no_subtree_check,sec=sys,root_squash,all_squash,anonuid=1000,anongid=1000` — `100.94.209.99` (kuaray), `100.124.146.77` (kavure), `100.115.253.109` (ybytu), `100.66.224.34` (ybyra). `sec=sys` means the server trusts the UID the client claims; `all_squash,anonuid=1000` maps every remote user — container root included — to `edu`, owner of both trees. So "client root cannot escalate on the server", which is what [`nfs.md`](nfs.md) correctly says, is not the same claim as "cannot write": all four clients write **as the owner**, and can delete and rewrite at will.

The two trees are the recovery path. `configs-homelab` is the config mirror consumed by the 05:00 private-git + restic + snapper run; `repos/git` holds the repositories a restore reads. The four writers are not interchangeable: kavure runs the game servers (`valheim-server`, `zomboid-panel`) **and** is the Swarm leader, ybyra is the public HTTP edge (`sae-edge_proxy` on 80/443, `sae-edge_tunnel`), kuaray and ybytu are application hosts. An attacker on kavure or ybyra can make the backup agree with the compromise. The damage surfaces at restore time, when the original is already gone.

Why it is #1: it needs no second exploit beyond a foothold on a host that already runs third-party code, it defeats recovery rather than the perimeter, and no grant set can shrink it (§3.2).

### #2 — Swarm leadership: root without a port

Measured on kavure: `docker node ls` → `kavure Leader`, `Psicopompo` and `ybyra` `Ready/Active` workers; 3 nodes, 1 manager. `docker service create` is a manager command and must run on a manager ([docker service create](https://docs.docker.com/reference/cli/docker/service/create/)), and by default its tasks land on any node in the cluster. The flags that decide what those tasks may do are in this engine's own help output (`docker service create --help`, v29.10.1): `--cap-add`, `--mount type=bind,source=/,target=/host`. A task with `SYS_ADMIN` and the host root mounted is root on psicopompo — with no listening port, without the socket proxy, without touching 2375.

One correction inside the correction: `--privileged` is **not** a flag of `docker service create` in v29.10.1. The help output has no such option (`docker run --privileged` is a different command). The mechanism is `--cap-add` + `--mount`, documented in the same output. The end-to-end scheduling was **not executed** in this measurement — a documentation note does not justify creating a service on the live cluster — so mark the exploit `não verificado` and the capability verified.

Two aggravating facts, both measured. `docker info --format '{{.Swarm.Cluster.Spec.EncryptionConfig}}'` → `{"AutoLockManagers":false}`: the raft key sits unencrypted on disk, so a copy of `/var/lib/docker/swarm` is a manager. And kavure carries `tag:edge` and `tag:exit-node` — the host with the public Funnel ingress and the exit-node role is the one holding cluster admin, and it is also the only host allowed to reach 2375.

### #3 — 2375: a read-only door that hands over credentials

The proxy is not the socket, and this is where the morning version was wrong in the other direction — it called the socket root-equivalent and left the reader to infer that the proxy was too. Measured env: `POST=0`, `EXEC=0`, `START=0`, `STOP=0`, `RESTARTS=0`, `SECRETS=0`, `SWARM=0`, `SERVICES=0`, `VOLUMES=0`, `IMAGES=0`, `BUILD=0`. It cannot act. But `GET=1` and `CONTAINERS=1`, and the API it proxies returns the full container config at `/containers/{id}/json`, `Config.Env` included. Read through `http://127.0.0.1:2375` on psicopompo:

```text
8 containers listed; 47 env names matching PASS|TOKEN|SECRET|KEY
40 of them carry a value that is not a filesystem path
/steniorec  42: BLUESKY_APP_PASSWORD, BORG_PASSPHRASE, CROWDSEC_CAPI_PASSWORD,
                 GEMINI_API_KEY, GH_PUSH_TOKEN, GOOGLE_CLIENT_SECRET, HF_TOKEN, …
```

The same read against kuaray (proxy on `127.0.0.1:2375`, also bound to `100.94.209.99`, which ports.md documents) returns `miracena-mariadb: MYSQL_ROOT_PASSWORD`, `miracena-frappe-db-1: MARIADB_ROOT_PASSWORD`, `miracena-mariadb: MYSQL_PASSWORD`, `miracena-n8n: N8N_ENCRYPTION_KEY`, `miracena-tunnel: TS_AUTH_KEY`, `miracena-stenio: STENIO_MCP_TOKEN`.

The count in this morning's audit was 39; this pass reports 47 matched names, 40 of them with a value that is not a path. Same measurement, slightly different filter — neither number changes the conclusion.

The correct framing is not "root on psicopompo". It is: one compromised dashboard host reads the database root password, the Borg passphrase and a GitHub push token. Those are the keys to the systems the ACL is meant to protect — and the Borg passphrase is the key to the off-box backup itself.

### #4 — Grant 5 (what this note said this morning)

Still true, now ranked fourth: any `tag:server` reaches every TCP port but 2375, every UDP port and every ICMP type of every other server. It is why a single foothold is enough for #1–#3 to matter, but it is not a path to root on its own and it is not the top of the list.

Two honest limits, kept from the morning version: family devices are constrained by grant 1's port catalogue, so a stolen phone cannot reach `:2049`; and the export list pins four client IPs, so a newly tagged server cannot mount the share. The second limit is weaker than it reads — the four pinned IPs are exactly kavure, kuaray, ybyra and ybytu: the cluster leader, the public edge, and the two application hosts.

The blast-radius sentence therefore changes. It is no longer "one bad afternoon on a game server can quietly invalidate the backups" as a downstream effect of grant 5. It is that, **directly**, because the game server already has write access to the backup.

## 3. What port policy cannot fix

This is the section the first draft lacked. Three of the four risks above survive any grant set, and saying so is the difference between hardening and the appearance of it.

### 3.1 Swarm leadership

The cluster needs `2377` (raft), `7946` (gossip) and `4789` (VXLAN) between its own nodes. The proposed diff keeps all three, deliberately (`policy.hujson.proposed`: `tag:server:2377`, `tag:server:7946`, `udp:4789`). Closing them does not lock an attacker out — it breaks the cluster. The control is not a port: it is how many managers exist, who holds a manager token, whether `AutoLockManagers` is on, and whether the leader also carries `tag:edge`. Today: one manager, autolock off, and the leader is internet-facing — `tailscale funnel status` on kavure prints `https://kavure.chimaera-heptatonic.ts.net:10000 (Funnel on)` — and it is also the only host allowed to reach 2375. The cluster admin, the public ingress and the credential reader are the same machine.

### 3.2 NFS write scope

The ACL can only say *who may reach 2049*. The four hosts that must reach it are the four that write to it, so every correct policy satisfies the rule — including the proposed one, which pins `100.82.51.112:2049` and opens it to all of `tag:server`. "Pinned per destination" pins the server, not the client: any server, including a newly tagged one, may mount it.

The fix lives in the export, not in the policy: `ro` for consumers that only read, one rw export per writer on its own subtree, or a push model in which each client writes only its own directory and the server never accepts a general rw mount. `sec=sys` with `all_squash` has no per-user authentication by design; `sec=krb5` is the protocol answer and is a project, not a rule.

### 3.3 Secret exposure by reading

A read-only API is still a credential reader. Narrowing 2375 to one host reduces *who* can read, not *what* is readable: the dashboard host — kavure, `:3003`, not `ybytu` ([`tailnet-census.md`](tailnet-census.md) §9.1) — reads the database root password and the Borg passphrase because they live in `Config.Env`. The fix is configuration — Docker secrets, or `env_file` at 0600 combined with an `inspect` that does not expose them, or a proxy trimmed to the endpoints Homepage actually calls, or a Unix socket only that container mounts.

### 3.4 Why configuration comes first

ACL work bounds reach; configuration work bounds the value of reaching. Done in the other order, the policy produces a closed-looking diagram in which the three worst paths remain: the backup is still writable by four hosts, the leader still schedules containers with host root, and the read-only proxy still hands out the MariaDB root password. Configuration changes are also testable per host, one at a time, and reversible without touching the mesh; a policy merge is cluster-wide in seconds and hides its gaps until something breaks.

The corollary for GB-555: merging (b) is still right and still cheap, but it must not be reported as "the server class is contained". The audit of 2026-12-04 counted 11 high-value doors and the diff closes 4; it leaves `2049` (rw), `2375` (credential read) and `2377/7946/4789` (cluster admin) open — two by necessity, one by the export's design.

### 3.5 The dashboard is on kavure, and the catalogue grant does not list its port

Three statements were wrong, all measured on 2026-12-04, and none of them is a policy opinion — they are addresses.

| Claim | Where it was written | What the hosts say |
|---|---|---|
| "Homepage runs on ybytu" | `service-topology.md:250` and the grant-11 comment at `policy.hujson:305-310` | kavure: `docker ps` → `homepage 100.124.146.77:3003->3000/tcp`; `ss -lntp` → `100.124.146.77:3003` and `127.0.0.1:3003` |
| "the catalogue is granted on `3000/3001/3002`" | grant 1, `policy.hujson:64-70` | `rg -n '3003' policy.hujson` → no match; `:3001` on kavure is `zomboid-panel`, not Homepage |
| "the bridge talks to the dashboard host" | `alertmanager-ntfy/config.yml` on kavure | it posts to `http://ybytu…:8083` — **ntfy**, which genuinely is on ybytu; this is the line that keeps the two hosts confused. Homepage is on kavure, the notification sink is on ybytu |

The consequence is not cosmetic. Grant 1 is the member catalogue: the ports a phone is allowed to open on any `tag:server`. It grants `tcp:3001`, which on kavure is a game admin panel, and denies `tcp:3003`, which is the dashboard the family actually uses. A grant keyed on a bare port number cannot tell those two apart — that is the collision failure recorded in [`tailnet-census.md`](tailnet-census.md) §5, in its most concrete form.

The `policy.hujson:305-310` comment is corrected in the note, not in the file. The repository is applied by the GitOps path with console lockout active (`tailscale.md` §policy-file management), and the local clone at `/mnt/NVME_PCI/homelab/mnemocine-acl` is behind `main`, so an edit there changes nothing on the tailnet. The fix belongs in the same PR as the grant change: add `tcp:3003`, retire or re-point `tcp:3001`, and rewrite the comment to say kavure.

## 4. The LAN is not filtered — measured 2026-12-04

The sentence "the fleet is filtered" is true for the tailnet and false for the house.

```text
dig @192.168.3.1 doubleclick.net       → 142.250.79.206   (real address)
dig @100.100.100.100 doubleclick.net   → 0.0.0.0          (blocked by the tailnet resolver)
```

`192.168.3.1` is the default gateway (`ip route` → `default via 192.168.3.1 dev eno1`). The tailnet resolver filters; the LAN resolver forwards. So any device on `192.168.3.0/24` — phones before Tailscale, consoles, IoT, a guest laptop — resolves and reaches the real internet with no filter at all. Every server also holds a LAN address (`psicopompo 192.168.3.100`, `kavure 192.168.3.41`, `kuaray 192.168.3.200`), and one export already takes the LAN path (`nfs.md`: `/mnt/BACKUP/miracena-server-kavure` to `192.168.3.200`).

The ACL says nothing about any of that; it is a tailnet control. Host firewalls are what cover the LAN (`ports.md` §4: psicopompo `DROP`, kavure UFW tailnet-only, ybyra nft). The honest conclusion: the policy file protects the mesh, not the house, and any statement about "the fleet" has to name which network it means. Whether `192.168.3.1` should keep forwarding unfiltered is an open decision, not a defect this note can close — no measurement of the router's configuration was taken today (`não verificado`).

## 5. What it costs to have no Tailnet Lock

Tailnet Lock makes peers verify a signature on a new node's key before they will talk to it; without it, the coordination server's word is the only thing admitting a node ([Tailnet Lock](https://tailscale.com/docs/features/tailnet-lock)). Today a copied `tailscaled.state` file from any device is a working identity:

- from an untagged phone or laptop, the copy joins as **that member** and inherits grant 1 — Grafana `:3002`, hl-infer `:9095`, Syncthing UI `:8384`, ComfyUI `:8188`, the game ports;
- from a server, the copy joins as **`tag:server`** and inherits grant 5 — the entire server class, no signature, no second factor.

The second case is why the two findings belong in one item. No lock plus grant 5 means a single stolen file is the whole wing. Lock alone would not stop re-use of an already-signed key — the key material lives on the device and a compromised device yields it ([Limitations](https://tailscale.com/docs/features/tailnet-lock)) — but it forces the attacker to steal an existing signed state file instead of minting a node, and it makes the *new* node visible as "locked out" until a human signs it.

The expiry detail makes this sharper: node keys expire by default at 180 days and stop working without re-authentication ([Key expiry](https://tailscale.com/docs/features/access-control/key-expiry)), but applying a tag disables that expiry by default ([Tags](https://tailscale.com/docs/features/tags)). The five servers — the devices whose keys unlock the most — are exactly the ones that never expire on their own. Revocation has to be a deliberate act.

Version floor is not a blocker here: lock requires client v1.46.1 or later ([Tailnet Lock](https://tailscale.com/docs/features/tailnet-lock)), and the two ends measured are well above it (`tailscale version` → 1.104.7 on psicopompo, 1.104.5 on kururu, the oldest hardware). Android cannot be a signing node, at least two signing nodes are required, and the cap is 20 signing nodes ([Limitations](https://tailscale.com/docs/features/tailnet-lock)) — this design uses two and has room to spare.

## 6. Three levels of rigour

| | (a) Status quo | (b) Explicit ports | (c) Explicit ports + Tailnet Lock |
|---|---|---|---|
| **What changes** | Nothing | GB-555 diff: 30 grants replacing grant 5, 22 policy tests (`policy.hujson.proposed`) | (b) plus `tailscale lock init` with two signing nodes |
| **What it stops** | Nothing new | The doors with no consumer: `2375` between servers, `2049`/`5000` anywhere but psicopompo, game ports and the Sentinel UI from a server, and the long tail of `tcp:1-2374` | Rogue enrolment: a stolen key that is not already signed cannot join, and shows as "locked out" |
| **What it still allows** | Every port of every server, from any server | Every port that is genuinely used, from any server — NFS and the registry are pinned per destination, the rest stays class-wide | The same allowed ports, and re-use of an already-signed stolen state file |
| **What it does NOT fix** | NFS rw to four clients; the Swarm leader scheduling a container with host root; `Config.Env` readable through 2375; rogue enrolment; LAN DNS | The same three: `2049` stays open (pinned to psicopompo, open to every `tag:server`), `2377/7946/4789` stay open, `2375` stays open to kavure. Plus rogue enrolment and LAN DNS | NFS write scope, Swarm leadership, credential-by-read, LAN DNS. It fixes enrolment and nothing else |
| **Cost** | Zero | One PR, one lockout risk, tests as the guard; revertible with `git revert` | Secret custody (10 disablement secrets, shown once), two signing nodes kept reachable, per-new-node signature, one-way door |
| **Owner decision of 2026-10-19** | Was this level | Supersedes it deliberately | Supersedes it deliberately |
| **Verdict** | Acceptable only while every server is equally trusted and the backup path is expendable — neither is true | **Minimum acceptable. Adopt first.** | **Target state. Adopt after (b), with the secret already stored.** |

Read the last row first. No level in this table touches the top three risks — that is §3, and it is a separate track with its own decisions. A level without the configuration track produces a tidier diagram, not a safer house.

Why (b) before (c): (b) is reversible in one merge and shrinks what a stolen or copied key can reach *even while the lock is still off*. (c) is a one-way door — the disablement secrets are displayed only during `lock init`, and if they are lost without a copy given to Tailscale support the tailnet cannot be recovered ([Tailnet Lock](https://tailscale.com/docs/features/tailnet-lock)). Doing the reversible change first means the irreversible one is not rushed.

Why not stop at (b): it still lets any server reach NFS, Loki and the hub if those ports are on the allow list, and it does nothing about how a node joins. The two controls answer different questions — *what may a member reach* and *who may become a member* — and the homelab needs both.

## 7. Recommendation

This is an order, not a menu.

1. **Configuration track, first.** Three changes, each shippable alone and testable on one host: (i) NFS — `ro` for consumers that only read, and stop exporting `configs-homelab` and `repos/git` rw to the Swarm leader and the public edge (§3.2); (ii) Swarm — `AutoLockManagers` on, and a decision on whether the sole manager may also carry `tag:edge` (§3.1); (iii) secrets — move the 40 value-bearing `Config.Env` entries out of env and trim the proxy to the endpoints Homepage calls (§3.3). Each is reversible on its own.
2. **Then (b)** — merge the GB-555 diff, watch the 22 tests, keep git history as the rollback artifact. Report it as what it is: unused doors closed, not the class contained.
3. **Then (c)** — Tailnet Lock in a scheduled window, with the owner present and the sops store prepared, because the secret exists for exactly one terminal session.
4. **Never (a)** as the resting state.

The 2026-10-19 decision treated the tailnet as "a trusted mesh — members join only by authorization, and every tagged server is one the owner runs". Measurement today shows that assumption failing in three places a policy file cannot reach. The ACL stays necessary; it stops being the control that matters most.

## 8. Tailnet Lock, step by step

The order matters: the disablement secrets are printed once, so the store is prepared so that nothing is lost between `lock init` and the encryption step.

1. **Preconditions.** Every node on v1.46.1 or later (measured: psicopompo 1.104.7, kururu 1.104.5). Choose two signing nodes that will not be offline together — `psicopompo` and `kavure` — neither of them Android ([Limitations](https://tailscale.com/docs/features/tailnet-lock)).
2. **Open the console.** Device management → Enable Tailnet Lock → add the two signing nodes → copy the `tailscale lock init …` command. Do not run it yet. Decide whether to also send a disablement secret to Tailscale support; without one, a lost secret means an unrecoverable tailnet.
3. **Capture the output to a 0600 file, not to the scrollback.** In a shell that no agent is recording:
   ```bash
   umask 077
   tailscale lock init <flags from the console> | tee /mnt/NVME_PCI/secrets/.tl-init.txt
   ```
   `lock init` signs every existing node in one operation, so the 15 current nodes need no individual work; the per-node signature starts with the next device that joins.
4. **Write the ten secrets into the master store before anything else.**
   ```bash
   rg -o 'Disablement secret [0-9]+: \S+' /mnt/NVME_PCI/secrets/.tl-init.txt
   ```
   The output labels each secret in turn — check the first and last label against the file before trusting the extraction, then append them to `/mnt/NVME_PCI/secrets/secrets.env` as `TS_TAILNET_LOCK_DISABLEMENT_SECRET_01` … `_10` (see §9 for the exact naming).
5. **Encrypt and verify, still in the same session.**
   ```bash
   cd /mnt/NVME_PCI/agentic-ai/mnemocine
   sops --encrypt --input-type dotenv --output-type dotenv \
     /mnt/NVME_PCI/secrets/secrets.env > secrets.enc.env
   rg -c 'sops_age__list_[0-9]+__map_recipient=' secrets.enc.env   # must print 2
   sops -d secrets.enc.env | rg -c '^TS_TAILNET_LOCK_DISABLEMENT_SECRET_'   # must print 10
   ```
   Never pass `--age` on the command line: it overrides `mnemocine/.sops.yaml` and silently drops the kavure recipient.
6. **Shred the capture and only then close the terminal.**
   ```bash
   shred -u /mnt/NVME_PCI/secrets/.tl-init.txt
   ```
7. **Verify the lock from two nodes.**
   ```bash
   tailscale lock status
   ```
   Both must report the same signing keys, matching the two signing nodes. Do the same on the other four servers.
8. **Sign the next node that joins.** It appears with a "Locked out" badge; sign it from a signing node (`tailscale lock sign nodekey:…`) or from the desktop/iOS app ([Tailnet Lock](https://tailscale.com/docs/features/tailnet-lock)). Node-key rotation after expiry re-signs automatically and needs no human.
9. **Drill the disable path once, deliberately.** Use the tenth secret in a maintenance window: `tailscale lock disable <secret>`, confirm the tailnet still works, then re-enable with a fresh `lock init`. A used secret is distributed to every node and must be considered public ([Tailnet Lock](https://tailscale.com/docs/features/tailnet-lock)), so it is retired afterwards — which is exactly why ten exist. A recovery path that has never been walked is not a recovery path.

## 9. Where the secret lives — and why the ACL is not a secret

Two artifacts, two different homes. Conflating them is the usual mistake.

| Artifact | Home | Why there |
|---|---|---|
| Tailnet policy (grants, tests) | `MNEMOCINE-ACL`, `policy.hujson`, reviewable by PR | It is policy, not a credential. It must be diffable, testable and revertible; hiding it would remove the review and the policy tests that protect against lockout |
| Tailnet Lock disablement secrets | `mnemocine/secrets.enc.env`, keys `TS_TAILNET_LOCK_DISABLEMENT_SECRET_01` … `_10` | A recovery credential: whoever holds it can turn the lock off. It is the only copy that matters if the tailnet must be unlocked |
| Master plaintext | `/mnt/NVME_PCI/secrets/secrets.env`, `0600`, never synchronised | The documented write path for every secret ([`secrets-centralizados.md`](../guides/secrets-centralizados.md)) |
| Cold copy | KeePass entry, same pattern as the age key (HB-064) | Losing this secret is unrecoverable; the store alone is a single point |

The store is a flat dotenv, so "where" means the key name and the existing `TS_` block. It currently holds `TS_API_TOKEN`, `TS_AUDIENCE`, `TS_AUTH_KEY`, `TS_EDGE_AUTH_KEY`, `TS_OAUTH_ID`, `TS_TAILNET`; the ten new keys belong in that block, upper-snake with the `TS_` prefix, numbered `01`–`10` so a burned secret is retired without renumbering the rest. The store is Syncthing-synchronised ciphertext: safe to sync, because only the two age recipients (psicopompo, kavure) can decrypt it.

Never in `MNEMOCINE-ACL`: that repository is read by the GitOps action that applies the policy, and a recovery credential there would be readable by the CI identity and by anyone with repository access. Never in `MNEMOCINE-CONFIGS`, the config mirror. Never in chat, a terminal history or an agent transcript — which is why step 3 writes to a `0600` file and step 6 shreds it.

On the ACL itself, one correction to the brief that commissioned this note: the repository is **private**, not public. Its own header says so ("This repository is PRIVATE: the policy contains PII"), and `gh repo view ceduardorodrig/MNEMOCINE-ACL --json visibility` returns `PRIVATE`. That does not change the argument — the policy is still not a secret in the sense that matters, it is a map rather than a key, and versioning it is correct practice. What makes the repository private is the owner's login inside the file, which is a reason to keep the repository private, not a reason to move the policy into the sops store.

## 10. Rollback, per level

| Level | Rollback | What it does not undo |
|---|---|---|
| (a) Status quo | None needed | — |
| (b) Explicit ports | `git revert` the merge commit in `MNEMOCINE-ACL`, open the PR, merge; the policy re-applies to every node within seconds. Verify with a probe to a port that should be closed and one that should be open | Nothing; git history keeps the previous policy as the known-good artifact |
| (c) Explicit ports + lock | `tailscale lock disable <secret>` from any node, or the console with the same secret. If no secret is at hand: `tailscale lock local-disable` on each node, which makes that node ignore the lock. Last resort: `lock init` again with fresh secrets | Node keys and ACLs are untouched by disabling the lock; the two layers are independent. `local-disable` is per node and leaves the rest of the tailnet still locked |

## 11. Open decisions

- [ ] NFS: decide the rw/ro split per client for `configs-homelab` and `repos/git`; today all four write as uid 1000 (§3.2).
- [ ] Swarm: turn `AutoLockManagers` on, and record whether kavure keeps `tag:edge` while it is the only manager (§3.1).
- [ ] Secrets: inventory the 40 value-bearing `Config.Env` entries on psicopompo and the MariaDB/Frappe set on kuaray, then move them out of env (§3.3).
- [ ] LAN DNS: decide whether `192.168.3.1` keeps forwarding unfiltered, and record the answer here (§4).
- [ ] Merge (b) — the GB-555 diff — before any new device is tagged `tag:server`, and state in the PR that it closes 4 of 11 high-value doors, not the class.
- [ ] Fix the catalogue grant in the same PR: add `tcp:3003` (Homepage on kavure), retire or re-point `tcp:3001` (`zomboid-panel` today), and rewrite the grant-11 comment at `policy.hujson:305-310`, which still says ybytu (§3.5).
- [ ] Decide the two signing nodes and keep both reachable; note that Android cannot sign.
- [ ] Decide on the Tailscale-support disablement copy before `lock init`, not after.
- [ ] Tag the remaining service-capable untagged node (`kururu`) or record why it stays a probe; a tag removes the user identity and is effectively irreversible ([Tags](https://tailscale.com/docs/features/tags)).
- [ ] Schedule the one-time disable drill (§8 step 9).
- [ ] Consider a Tailscale Service (`svc:`) for the one address that must survive a host move — NFS or the registry — instead of pinning a `/32`. `svc:` is a valid grant destination, the host must be tagged, and the name stays stable across hosts ([Tailscale Services](https://tailscale.com/docs/features/tailscale-services), [serve](https://tailscale.com/docs/reference/tailscale-cli/serve)). It is an addressing convenience, not a security control.

## Sources

- [ACLs — deny-by-default, directional, locally enforced](https://tailscale.com/docs/features/access-control/acls)
- [Grants — least privilege and zero trust](https://tailscale.com/docs/features/access-control/grants)
- [Grants syntax — union of matching grants, more specific does not override](https://tailscale.com/docs/reference/syntax/grants)
- [Tags — tag vs user identity, key expiry disabled by default, cannot remove all tags](https://tailscale.com/docs/features/tags)
- [Tailnet Lock — signature verification, disablement secrets, v1.46.1, signing-node limits](https://tailscale.com/docs/features/tailnet-lock)
- [Key expiry — 180-day default, revocation](https://tailscale.com/docs/features/access-control/key-expiry)
- [Tailscale Services — stable name, tagged host](https://tailscale.com/docs/features/tailscale-services)
- [tailscale serve — expose a local service to the tailnet](https://tailscale.com/docs/reference/tailscale-cli/serve)
- [Zero Trust — lateral motion](https://tailscale.com/docs/concepts/zero-trust)
- [docker service create — manager-only, `--cap-add`, `--mount`](https://docs.docker.com/reference/cli/docker/service/create/)

Local evidence: [`tailnet-census.md`](tailnet-census.md) (per-host listeners with owner and bind scope, the port-collision table, the alert bridge end to end), [`ports.md`](ports.md) §1 (tailnet traffic filtered by the ACL, owner decision 2026-10-19) and §4 (host-firewall exceptions, LAN path), [`nfs.md`](nfs.md) (exports and AUTH_SYS), [`tailscale.md`](tailscale.md) (tag map), [`secrets-centralizados.md`](../guides/secrets-centralizados.md) (store workflow and recipients).

Measured on 2026-12-04 and cited inline: `sudo exportfs -v` (psicopompo, the rw export options and the four client IPs), `docker node ls` (kavure — role and manager count), `docker info --format '{{.Swarm.Cluster.Spec.EncryptionConfig}}'` (`AutoLockManagers:false`), `docker inspect dockerproxy` (`POST=0`, `EXEC=0`, `GET=1`, `CONTAINERS=1`), `GET /containers/{id}/json` on psicopompo and kuaray (47 matched env names, 40 with values; MariaDB root password), `docker service create --help` v29.10.1 (`--cap-add`, `--mount` present; `--privileged` absent), `tailscale status --json` (tags per node), `tailscale funnel status` on kavure (public Funnel on `:10000`), `dig @192.168.3.1` / `dig @100.100.100.100 doubleclick.net`, `ip route`. Not measured: the router's DNS filtering configuration; whether a manager-scheduled `--cap-add SYS_ADMIN` task actually yields host root on a worker was **not executed**.
