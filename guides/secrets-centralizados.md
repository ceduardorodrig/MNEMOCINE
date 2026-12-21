---
tags: [homelab, env, sops, backup, secrets]
pending: [HB-026, HB-115, HB-131]
---

# Centralized Secrets Management (.env) with SOPS/age

Standard for consolidating distributed `.env` files and credentials into a **single encrypted store** using SOPS and age, with automated per-service generation. Established on **2026-08-09**.

## Architecture

```
age Private Keys — TWO recipients since 2026-10-13 (DR "Rota A"), NEVER synchronized
  psicopompo  ~/.config/sops/age/keys.txt  ← primary (same-host convenience copy: /mnt/NVME_PCI/secrets/age-keys-backup.txt)
  kavure      ~/.config/sops/age/keys.txt  ← 2nd recipient: the store stays decryptable if psicopompo is LOST
  (the store decrypts with EITHER key; off-host copy: /mnt/BACKUP/secrets-escrow/age-keys-*.gpg, passphrase-protected, created and verified 2026-11-23 — see recovery/psicopompo-loss.md §2 G1 / HB-064)

Central Master Store (psicopompo, plaintext, permissions 0600, NEVER synchronized)
  /mnt/NVME_PCI/secrets/secrets.env  ← Master source for all environment keys

Encrypted Store (SYNCHRONIZED via Syncthing — safe because it is ciphertext)
  mnemocine/secrets.enc.env          ← Managed via rules in mnemocine/.sops.yaml

Operational Helpers (psicopompo, permissions 0700)
  /mnt/NVME_PCI/secrets/sops-decrypt.sh   # Extracts values: sops-decrypt.sh <VAR>
  /mnt/NVME_PCI/secrets/gen-envs.sh       # Generates per-service .env files into secrets/generated/
```

> ⚠️ **age Private Key = access to ALL secrets.** The store is encrypted to **two** age recipients
> — **psicopompo** and **kavure** (since 2026-10-13) — so it decrypts with **either** key: losing
> one host no longer loses the vault. `age-keys-backup.txt` (psicopompo) is a same-host convenience
> copy, **not** an off-host backup; the **off-host copy** is the passphrase-protected `age-keys-YYYY-MM-DD.gpg` in `/mnt/BACKUP/secrets-escrow/`
> (created and verified 2026-11-23 with `scripts/age-keys-escrow.sh`; `sops-store-guard` check 7 watches it; a KeePassXC/USB copy is unverified) — see [`../recovery/psicopompo-loss.md`](../recovery/psicopompo-loss.md) §2 G1 · HB-064.

## Workflow

**Extracting a Single Value** (e.g., during script deployment):
```bash
/mnt/NVME_PCI/secrets/sops-decrypt.sh CRAFTY_API_KEY
```

**Adding or Updating a Secret:**
1. Edit `/mnt/NVME_PCI/secrets/secrets.env` (plaintext, permissions `0600`).
2. Re-encrypt into the vault repository — **let `mnemocine/.sops.yaml` supply the recipients**:
   ```bash
   cd /mnt/NVME_PCI/agentic-ai/mnemocine        # run from here: SOPS discovers .sops.yaml from the CWD
   sops --encrypt --input-type dotenv --output-type dotenv \
     /mnt/NVME_PCI/secrets/secrets.env > secrets.enc.env
   ```
   > ⚠️ **Never pass `--age` on the command line.** A CLI recipient **overrides** `mnemocine/.sops.yaml`
   > (SOPS docs: *"the configuration file is ignored when … parameters are passed on the SOPS command
   > line"*), which would re-encrypt to a **single** key and silently **drop the kavure recipient** —
   > re-breaking host-loss recovery (HB-064). `.sops.yaml` is the single source of truth for recipients.
   > After re-encrypting, confirm the store still lists **both** recipients:
   > `rg -c 'sops_age__list_[0-9]+__map_recipient=' secrets.enc.env` → **2**.
3. Run `/mnt/NVME_PCI/secrets/gen-envs.sh` → regenerates service-specific `.env` bundles.

**Deploying Generated Environment Files:**
```bash
scp secrets/generated/zomboid.env   kavure:/srv/data/zomboid/.env        # + chown kavure:kavure
scp secrets/generated/homepage.env  ybytu:/home/ubuntu/homelab/homepage/config/.env
scp secrets/generated/sumaenima.env kavure:/srv/data/sumaenimahub/SUMAENIMA-HUB/.env
cp  secrets/generated/sumaenima.env /mnt/NVME_PCI/homelab/sumaenimahub/sumaenima-hub/.env
scp secrets/generated/sumaenima.env ybyra:/home/ubuntu/homelab/sumaenima/.env   # Sumænimá edge/SPA subset
```

## How to verify this worked

The store's invariant is **two** age recipients — one on psicopompo, one on kavure — so losing a host does not lose the secrets. One reading:

```fish
cd /mnt/NVME_PCI/agentic-ai/mnemocine; rg -c 'sops_age__list_[0-9]+__map_recipient=' secrets.enc.env
```

Expected (2026-12-06 19:01 -03): `2`. A `1` means a re-encrypt ran with `--age`, or from a directory that did not see `.sops.yaml`, and the kavure recipient was dropped — HB-064.

The second key is real, not just declared: `ssh root@kavure 'ls -l /home/kavure/.config/sops/age/keys.txt'` shows the file on 2026-12-06, and the off-host copy `ls -l /mnt/BACKUP/secrets-escrow/age-keys-2026-11-23.gpg` shows `-rw-------` and 618 bytes. Neither reading proves **decryption** — that needs the passphrase and belongs to the drill in [`../recovery/psicopompo-loss.md`](../recovery/psicopompo-loss.md) §2 G1, not to an agent's verification.

## Secret Inventory

| Service | Target File | Present in Store? | Variable Prefix |
|---|---|---|---|
| Sumænimá sae-core | `SUMAENIMA-HUB/.env` (psicopompo + kavure) | ✅ | Direct |
| Sumænimá edge/SPA | `/home/ubuntu/homelab/sumaenima/.env` (ybyra) | ✅ Strict Least-Privilege (HB-082) | `TS_EDGE_AUTH_KEY`, `UMAMI_DB_PASSWORD` |
| Zomboid | `/srv/data/zomboid/.env` (kavure) | ✅ | `ZOMBOID_*` |
| Homepage | `config/.env` (ybytu) | ✅ | `CRAFTY_API_KEY` |
| Zomboid Panel | `/srv/data/zomboid-panel/.env` (kavure) | ⚠️ Config only (no secrets) | — |
| Minecraft (crafty) | Config in `crafty.sqlite` | N/A (SQLite, not .env) | — |
| n8n (Homelab) | `/srv/data/n8n/.env` (kavure) | ✅ | `N8N_*` |
| n8n (Miracena) | `/srv/data/miracena/.env` (kuaray) | ✅ 2026-12-10 | `MIRACENA_N8N_ENCRYPTION_KEY` (verified equal to the live container; `N8N_ENCRYPTION_KEY` is the kavure value) |
| SearXNG | `/srv/data/searxng/.env` (kavure) | ✅ | `SEARXNG_*` |
| Monitoring | `/srv/data/monitoring/.env` (kavure) | ✅ | `GRAFANA_ADMIN_PASSWORD` |
| LG webOS Dev Mode (friend's TV) | read by the renewal call, no `.env` | ✅ 2026-12-18 | `LG_WEBOS_DEVMODE_SESSION_TOKEN` (see [`lg-webos-nuvio-devmode.md`](lg-webos-nuvio-devmode.md)) |
| **Docker Registry** (psicopompo) | `~/homelab/registry/auth/htpasswd` (bcrypt — derived) | ✅ 2026-09-29 | `REGISTRY_USER`, `REGISTRY_PASSWORD` |
| Git Push GitHub (config mirror) | `~/.git-credentials` (edu, 0600) | ✅ 2026-09-21 | `GH_PUSH_TOKEN` |
| **Tailscale — ACL GitOps** | Secrets in `MNEMOCINE-ACL` repo (GitHub Actions) | ✅ 2026-09-29 | `TS_OAUTH_ID`, `TS_AUDIENCE`, `TS_TAILNET` |
| Migration Archive | `zomboid-server-kavure/archive/migration-20260805/.env` | N/A (historical archive) | — |
| **Oracle Cloud (OCI)** | `~/.oci/config` + private key (psicopompo) | ✅ 2026-10-08 | `OCI_*` |
| **Tailscale — Funnel Auth Key (edge)** | `edge.yml` via `${TS_AUTH_KEY}` | ✅ 2026-10-08 | `TS_AUTH_KEY` |
| **Miracena — previous platform static token** | Was referenced from `services/miracena-stack.md` (platform retired 31/10/2026; key record kept) | ✅ 2026-10-13 | `MIRACENA_DIRECTUS_TOKEN` |
| **StenioSentinel remote MCP** | `/srv/data/miracena/env/stenio.env` (kuaray); client reads the store through `~/.local/bin/stenio-mcp-header` (psicopompo) | ✅ 2026-11-27 | `STENIO_MCP_TOKEN` |

## Non-.env Secret Handling (Migrated 2026-08-28)

Credentials in structured configurations (XML, JSON, YAML) are backed up inside the SOPS store and restored via `inject-secrets.sh` (located in `/mnt/NVME_PCI/secrets/`):

| Target Secret | Store Variable | Source Configuration | Restoration Method |
|---|---|---|---|
| Lidarr API Key | `LIDARR_API_KEY` | kuaray `config.xml` (`<ApiKey>`) | `inject-secrets.sh` |
| Prowlarr API Key | `PROWLARR_API_KEY` | kuaray `config.xml` (`<ApiKey>`) | `inject-secrets.sh` |
| Transmission RPC | `TRANSMISSION_RPC_PASSWORD` | kuaray `settings.json` (`rpc-password`, salt/hash) | `inject-secrets.sh` |
| Home Assistant | `HA_SOME_PASSWORD` | kavure `secrets.yaml` (`some_password`) | `inject-secrets.sh` |
| rclone / GDrive | `RCLONE_GDRIVE_REFRESH_TOKEN`, `_CLIENT_ID`, `_CLIENT_SECRET` | psicopompo `~/.config/rclone/rclone.conf` | `inject-secrets.sh` (local) |
| CrowdSec LAPI | `CROWDSEC_LAPI_LOGIN`, `_PASSWORD` | ybytu `crowdsec/config/local_api_credentials.yaml` | `inject-secrets.sh` |
| CrowdSec CAPI | `CROWDSEC_CAPI_LOGIN`, `_PASSWORD` | ybytu `crowdsec/config/online_api_credentials.yaml` | `inject-secrets.sh` |

> **Why rclone stores `refresh_token` instead of full `token`:** The `token` block contains transient access tokens refreshed every 60 minutes. The durable credential is the `refresh_token`. The restore script builds a minimal configuration, prompting rclone to acquire a new access token on first connection.

**Non-Secret Invariants (Verified 2026-08-28):**
- **slskd.yml** (kuaray) — **Not empty (corrected 2026-12-20):** `/home/kuaray/docker/slskd/slskd.yml` is 361 bytes, mode `0600`, and holds the Soulseek account and the web API key for Soularr (`ls -l` on kuaray). The 0-byte file is `slskd.db`. Its values are not in the sops store (not verified whether they should be).
- **soularr/config.ini** (kuaray) — Non-existent (`compose.yml` only).
- **Uptime Kuma / AdGuard** (ybytu) — Passwords stored as irreversible bcrypt/sha hashes in databases/configs; recovered via password resets if needed.

> **Helper Usage:** `inject-secrets.sh` (supports dry-run: `--dry-run`) injects credentials into target configurations while retaining `.bak` backups. It is executed strictly during recovery drills.
> Since 2026-11-27 the versioned form is `provisioning/scripts/inject-secrets [--dry-run] [--host NAME]` in the private repository `MNEMOCINE-OPS` (PR #30): values travel on the stdin of `bash -s`, with no `/tmp` payload file on the target (the old pair wrote one). Verified with a synthetic test and a dry run on `psicopompo`; not yet run against remote hosts.

## Oracle Cloud (OCI) API Key Integration (2026-10-08)

Oracle Cloud VMs (`ybytu`, `ybyra`) are managed via API directly from the terminal. The credential is an RSA key pair: the private key resides on **psicopompo**, with only the public key uploaded to OCI. The encrypted store manages `OCI_USER_ID`, `OCI_TENANCY_ID`, `OCI_FINGERPRINT`, `OCI_REGION`, and `OCI_PRIVATE_KEY_B64`.

**Restoration Helper:**
```bash
/mnt/NVME_PCI/secrets/oci-restore.sh
```

## Secret Hygiene Findings (HB-051) — 2026-10-13

> **Verified 2026-11-26 (names and permissions only, no values) — supersedes parts of (a) and (c) below.**
> - **(a)** `docker service inspect sae-edge_tunnel` (and `-standby`) on kavure lists the variable
>   `TS_EDGE_AUTH_KEY`, no `TS_AUTH_KEY`/`TS_AUTHKEY`, and no Docker secret. The official image reads only
>   `TS_AUTHKEY` or `TS_AUTH_KEY`
>   ([containerboot](https://github.com/tailscale/tailscale/blob/main/cmd/containerboot/main.go)), so since the
>   2026-10-13 rename the value is **exposed in the spec and never consumed**: a tunnel with empty or logged-out
>   state cannot authenticate by itself (affects a rebuild and possibly the failover standby; failover not tested).
>   Fix in [SUMAENIMA-HUB PR #83](https://github.com/ceduardorodrig/SUMAENIMA-HUB/pull/83) (Docker secret through
>   `TS_AUTHKEY=file:`, `TS_AUTH_ONCE=true`, repository gate) — **not merged, not deployed**.
> - **(c)** kuaray `~/.ssh/authorized_keys` has two entries: the current key and **one** stale `edu@Psicopompo`
>   (`SHA256:GLg5fhcl…`); the duplicate is gone. The stale entry was not removed.
> - **HB-103 permissions:** kavure `/srv/data/sumaenimahub/SUMAENIMA-HUB/.env` is `0640 kavure:1001`; kavure has
>   no user or group named for id 1001, and one `python3` process runs with that id (whether it can reach the
>   file: not verified). ybytu `homelab/homepage/docker-compose.yml` is `0664 ubuntu:ubuntu` (group of the owner
>   only) and a literal-secret pattern matched nothing in it. Neither was changed.
>
> **Applied 2026-11-27 (owner approved) — supersedes (c) and the HB-103 bullet above.**
> - **(c)** the stale `edu@Psicopompo` entry on kuaray is **commented out**, not deleted. Before and after,
>   OpenSSH on kuaray (reached on its loopback through Tailscale SSH) answered `Server accepts key` for the
>   current key, and Tailscale SSH still logs in. A full OpenSSH login was not made (the key has a
>   passphrase). Rollback: `cp -p ~/.ssh/authorized_keys.prev-o1 ~/.ssh/authorized_keys` on kuaray.
> - **HB-103:** the id 1001 on the kavure `.env` is **in use**: the `sae-core_backup` container runs as
>   `appuser` (1001:1001), mounts that file read-only at `/app/.env`, and its group bit is its only read
>   access. `0640 kavure:1001` is therefore kept; `chgrp kavure` plus `chmod 600` would cut the backup off.
>   No user or group of the host has id 1001. The ybytu compose file is now `0644`
>   (rollback: `chmod 664`).
> - **HB-115:** the `OPENAI_API_KEY` line was removed from `~/.hermes/.env` on psicopompo (it held the
>   OpenCode Go key under a second name; no `OPENAI_BASE_URL`, and the store has no such key). Hermes
>   `stt` has no explicit provider, so the `openai`/`whisper-1` block is only a fallback and now has no key.
>   Rollback: `~/.hermes/.env.prev-o1` (mode 0600, remove once validated).

> **Re-verified 2026-12-04 (HB-051c, HB-115):** kuaray `~/.ssh/authorized_keys` is two lines — the disabled stale
> entry and the current `U3VF75dsd…` key — and `ssh-keygen -lf` lists only the current one, so no key was lost when
> the duplicate was commented out. `rg OPENAI_API_KEY ~/.hermes/.env` on psicopompo returns nothing (only
> `OPENCODE_GO_API_KEY`), and kavure `/srv/data/sumaenimahub/SUMAENIMA-HUB/.env` still reads `0640 kavure:1001`,
> which is the barrier the `sae-core_backup` container needs. HB-051 now stands only on (a), the inline
> `TS_AUTH_KEY` the owner declined to rotate twice.

Reconnaissance recorded three secret-hygiene gaps. The previous platform's token is remediated here; the
`TS_AUTH_KEY` was rotated the same day, but the replacement value was then exposed in a chat
session (see (a)) — the owner **accepted that exposure risk on 2026-10-13** instead of rotating a
second time; the `authorized_keys` cleanup is a recommendation only (files deliberately
untouched).

### (a) `TS_AUTH_KEY` in the running `sae-edge_tunnel` service spec — rotated 2026-10-13; second rotation declined (risk accepted)

**Finding.** The `sae-edge` stack passes the Tailscale auth key as an *inline environment
variable* (`TS_AUTH_KEY: ${TS_AUTH_KEY}` in `provisioning/stacks/edge.yml`, services `tunnel`
and `tunnel-standby`). `docker stack deploy` bakes the resolved value into the service spec, so it
is readable by anyone with Docker API access (`docker service inspect`) and persisted in the
Swarm **Raft log** — and therefore in every manager snapshot/backup.

Verified 2026-10-13 (key **name** only — the value is never printed):

```bash
ssh kavure 'docker service inspect sae-edge_tunnel \
  --format "{{range .Spec.TaskTemplate.ContainerSpec.Env}}{{println .}}{{end}}"'
# → TS_AUTH_KEY=<redacted>  (61-char tskey…), TS_HOSTNAME, TS_STATE_DIR, TS_USERSPACE, TS_SERVE_CONFIG
```

> ✅ **Rotated 2026-10-13 (14:10).** A replacement key was generated, written to the master
> `secrets.env` **and** the encrypted store, and the `sae-edge` stack was redeployed: the running
> spec's key now **matches the store** (compared by SHA-256 of the value — never by value). A
> **new `TS_API_TOKEN`** was added to the store the same day. The pre-rotation store is kept as
> `mnemocine/secrets.enc.env.bak-rotacao-2026-10-13-1410` (rollback point — delete once stable;
> it still contains the **old** key, so it is itself a hygiene item).
>
> ⚠️ **Exposure risk accepted — no second rotation (owner decision, 2026-10-13).** The replacement
> values were **pasted into a chat session**, so they are treated as exposed. The advice to rotate
> again **stands and remains valid**, but the owner has **deliberately chosen not to** follow it
> here. What the exposed key implies while it stays in place: its value is known to anyone with
> access to that chat thread (transcript, logs, tool history), and it remains embedded **inline**
> in the service spec and the Swarm Raft log/snapshots as described above — so the exposure window
> and blast radius are unchanged until a future rotation. This is a **documented, reversible
> decision**: reverting it is cheap and carries no architectural change — run the procedure below
> at any time to generate and deploy a fresh key. The durable fix (moving the key out of the
> inline environment into a Docker secret) remains the hardening step in *Proposed hardening*.

**Rotation procedure (owner + operator):**

1. **Console (owner).** Create a new auth key tagged `tag:edge`; mark it **ephemeral** for the
   standby so a decommissioned failover leaves no orphan node. Never click *"Disable key expiry"*
   on an already-expired device (see `tailnet-acl-runbook.md` §8).
2. **Store.** Update `TS_AUTH_KEY` in the SOPS store (never inline it) through the master
   `secrets.env` + re-encrypt workflow above.
3. **Redeploy.** `docker stack deploy -c edge.yml sae-edge` from the provisioning directory so the
   containers re-authenticate with the new key.
4. **Revoke.** Delete the old key in the console **after** the stack re-authenticates.
5. **Verify.** `docker exec <tunnel-task> tailscale status` shows the node as tagged and connected;
   confirm the old key is gone from the console.

**Proposed hardening (text only — NOT applied).** Stop passing the key inline and inject it as a
**Docker secret** materialised from the SOPS store at deploy time. The Tailscale container natively
reads the key from a file via `TS_AUTHKEY_FILE` (or `TS_AUTHKEY=file:/…`), so no entrypoint shim is
needed on current images:

```yaml
# edge.yml (proposed)
services:
  tunnel:
    environment:
      TS_AUTH_KEY_FILE: /run/secrets/ts_auth_key
    secrets:
      - ts_auth_key
secrets:
  ts_auth_key:
    external: true   # create once: printf %s "$(/mnt/NVME_PCI/secrets/sops-decrypt.sh TS_AUTH_KEY)" | docker secret create ts_auth_key -
```

Apply the same to `tunnel-standby`. This keeps the value **out of the service spec, the Raft log
and `docker service inspect`**; the secret is still readable inside the container at runtime, but
the exposure window and blast radius shrink substantially. Coordinate the compose change with the
edge stack owner before deploying.

### (b) Static token of the previous platform moved out of the vault — remediated 2026-10-13

The literal token previously inlined in `services/miracena-stack.md` was moved to the SOPS store
under the key **`MIRACENA_DIRECTUS_TOKEN`**; the note now references the key name only. Retrieve it
with `/mnt/NVME_PCI/secrets/sops-decrypt.sh MIRACENA_DIRECTUS_TOKEN`. The same value was added to
the master `secrets.env` to keep the re-encrypt workflow lossless.

> 🧹 **2026-11-02 — `MIRACENA_DIRECTUS_*` keys removed from the store** (owner-approved, previous
> platform retired 31/10/2026): `MIRACENA_DIRECTUS_TOKEN`, `_KEY`, `_SECRET` and `_ADMIN_PASSWORD`
> were removed from `secrets.enc.env` (`sops unset`) and from the master `secrets.env`; derived
> `generated/*.env` were regenerated and the old `.bak-*` copies that held them were shredded.
> The records above are kept as history only; the key no longer resolves.

> ✅ **Master-store drift — reconciled 2026-10-13 (HB-056).** The master `secrets.env` was found
> **behind** the encrypted store by three keys (`GEMINI_API_KEY`, `BLUESKY_HANDLE`,
> `BLUESKY_APP_PASSWORD`), so running the re-encrypt step from the master as-is would have
> **dropped** them from the store. All three have live consumers — `hl-autopilot` injects them
> from the SOPS store at runtime (`provisioning/scripts/hl-autopilot`; `autopilot-publish` /
> `autopilot-providers`). The master was **backfilled from the store**, proved by **key name +
> SHA-256 of each value** (never by value). Both stores now carry the **same 93 keys** with **no
> value divergence** (`comm` of key names is empty; perms stay `0600`).
>
> **Guard against recurrence.** The trap is the blind `>` redirect in step 2 of *Adding or Updating
> a Secret*. After editing the master, confirm the re-encrypt **never shrinks** the store — compare
> key names before and after (`cut -d= -f1 | sort -u`), or merge additively instead of overwriting.
> A key that exists only in the store and not in the master is the signal to reconcile before
> encrypting.

> ➕ **2026-11-06 — `OPENCODE_GO_API_KEY` entered the store (108 keys), and the drift it exposed.**
> The key used by Hermes and by the OpenCode harness on psicopompo existed **only** in
> `~/.hermes/.env` (plaintext) and `~/.local/share/opencode/auth.json` — byte-identical in both
> (same length and value SHA-256) — while the master and the encrypted store each held 107 keys and
> **no** `OPENCODE*` name. It was added to the master from that authoritative copy and re-encrypted
> with the documented step (never `--age` on the CLI; **2 recipients** confirmed after). The key also
> makes `https://opencode.ai/zen/go/v1/models` answer **200 with 30 models**, which is how a keyed
> provider can replace a free tier that rate-limits. Two consequences worth remembering:
> 1. **kavure's mirror was stale** — `~/.config/mnemocine/secrets.enc.env` dated `2026-10-13 18:10`
>    against a `2026-11-05 20:16` vault copy, so the second host could not have used a key added to
>    the store. Refreshed today (0600, `kavure:kavure`); the previous file is kept as
>    `secrets.enc.env.bak-20261106` for rollback and should be shredded once the change is settled.
> 2. **Nothing detects this class of drift.** The store, the master, the mirrors and the live
>    consumers are never compared, so a key can live outside the store indefinitely. Guard: **GB-177**
>    (name + per-key value-hash comparison across master / encrypted / mirror).
>
> Consumers that need this key must read it **by name** (`sops-decrypt OPENCODE_GO_API_KEY`), never
> from a checked-in `.env`; `hl-autopilot`'s `AUTOPILOT_SECRETS` remains the place to declare it.

### (c) SSH `authorized_keys` inventory — recommendation only (files NOT modified)

Fingerprints of the current client key and of every `authorized_keys` entry across the three
nodes, verified 2026-10-13:

| Host | File | Fingerprint (SHA256) | Comment | Assessment |
|---|---|---|---|---|
| psicopompo (current client key) | `~/.ssh/id_ed25519.pub` | `U3VF75dsdtt+CY4F96oS71X06g6FozSvs4PQA3xaSIs` | `edu@psicopompo` | — |
| psicopompo | `~/.ssh/authorized_keys` | `/Ry7XvbkZczypEogPEaIodholanjrb9BVuB6s/44s4k` | `kavure` | **Legitimate** — kavure's own user key (matches kavure `~/.ssh/id_ed25519.pub`); keep |
| kuaray | `~/.ssh/authorized_keys` | `GLg5fhclnN5FjgxdlrGTsrKf0VAGOjxrm0MheTLYnuE` | `edu@Psicopompo` | **Vestigial** — the line now carries the prefix `# disabled 2026-11-27 (HB-051c)`; re-verified 2026-12-04: one active key, no duplicate |
| kuaray | `~/.ssh/authorized_keys` | `U3VF75dsdtt+CY4F96oS71X06g6FozSvs4PQA3xaSIs` | `edu@psicopompo` | **Current key** — keep |
| kavure | `~/.ssh/authorized_keys` | `U3VF75dsdtt+CY4F96oS71X06g6FozSvs4PQA3xaSIs` | `edu@psicopompo` | **Current key** — keep |

**Verified behaviour.** A forced login with the current key succeeds on both LAN nodes:
`ssh -o IdentitiesOnly=yes -i ~/.ssh/id_ed25519 kuaray` → OK and `… kavure` → OK. Loopback to
`psicopompo` is refused **by design** (no inbound sshd for self). This contradicts the earlier
"LAN key login refused" note — the current key *is* authorised on kuaray and kavure.

**Recommendation.** Do **not** authorise a new key — it already works. Delete the two stale
`edu@Psicopompo` duplicates from **kuaray**'s `authorized_keys`, keeping the current `U3VF75ds…`
entry, to remove an obsolete credential from an exposed file. Keep kavure's and psicopompo's
entries unchanged. The removal is a host change and was deliberately **not** performed here.

## Security Enforcement

- Syncthing ignore patterns (`.stignore`) strictly exclude `.env`, `.env.*`, and `secrets/`.
- Vault markdown notes must never contain raw credentials.

### Automated Governance Enforcement (`SEC-SECRETS` Rule)

StenioSentinel (v4.14.0) enforces `SEC-SECRETS` and `SEC-PLAINTEXT-SECRET` across the `homelab`, `vault` and `fork` scopes. Any unencrypted credential in a markdown or configuration file triggers an immediate fatal error during pre-commit passes. Coverage:

- Files: markdown, YAML, JSON, shell and compose files, plus `.env`, `.env.*`, `*.env`, `*.pem`, `*.key` and the phone-synced `.obsidian/*.json` and `.pandoc/*.json`, including git-ignored ones.
- Shapes, in any file type: GitHub (`gh[opsur]_`, `github_pat_`), AWS (`AKIA`), Tailscale (`tskey-auth-`, `tskey-api-`), Google (`AIza`), Slack (`xox[baprs]-`), GitLab (`glpat-`), JWT, `Authorization: Bearer` and SSH/EC/DSA/RSA private-key headers; plus keys named `*_PASSWORD`, `*_PASS`, `*_PWD`, `*_SECRET`, `*_SECRET_KEY`, `*_API_KEY`, `*_ACCESS_KEY`, `*PRIVATE_KEY`, `*_AUTHKEY`, `*_AUTH_KEY`, `*_CREDENTIALS` and `*_TOKEN` with a literal value (every hit is reported).
- `SEC-PERM-LEAK`: `.env`, `*.env`, `*.pem`, `*.key` and `.docker/config.json` must not be group-writable or readable by others; `secrets.env`, `keys.txt` and SSH keys must be 0600.
- SOPS ciphertext (`ENC[AES256_GCM,...]`, `sops_mac=`, `sops_version=`) never fires.
- **Remaining limit:** the git history is not scanned by default. A secret committed and later deleted is still public once pushed; run `stenio --history --path <repo>` (opt-in, slow) to scan `git log -p --all`. Details: [`governance/stenio-troubleshooting.md`](../../governance/stenio-troubleshooting.md) section 9.

### Minimum File Permissions

Sensitive configuration files must strictly enforce permissions `0600` (read/write by owner only):

| Host | Path | Enforcement |
|---|---|---|
| kavure | `/srv/data/miracena/.env` | `0600` |
| kavure | `/srv/data/zomboid-panel/.env` | `0600` |
| kavure | `/srv/data/homeassistant/config/secrets.yaml` | `0600` |
| ybyra | `/home/ubuntu/homelab/sumaenima/.env` | `0600` |
| ybytu | `/home/ubuntu/homelab/changedetection/data/secret.txt` | `0600` |
| psicopompo | `~/.hermes/.hermes_history` | `0600` (was `0644`; HB-131, 2026-12-04) |
| psicopompo | `~/.hermes/logs/gateway.log` | `0600` (was `0644`; HB-131, 2026-12-04) |

### Scanner Allowlist: Third-Party Source Trees (HB-131, 2026-12-04)

Two directories under the Hermes scratch cache hold **third-party source code**, not credentials of this homelab. `SEC-SECRETS` and `SEC-SECRET-WRITTEN-TO-DISK` fire on their example fixtures (`Config.Env` dumps, `password = "..."` in docs and tests), so both paths are allowlisted **by absolute path**, never by content:

| Path | Origin | Why it fires | Action |
|---|---|---|---|
| `~/.hermes/cache/scratch/frappe-src/` | Frappe/ERPNext source tree, cloned for reading | framework examples and test fixtures carry literal `password`/`secret` fields | keep; exclude from scans; never copy into the vault |
| `~/.hermes/cache/scratch/ntfy/` | ntfy source tree, cloned for reading | example config and test fixtures with token-shaped values | keep; exclude from scans; never copy into the vault |

Deleting them is not remediation: the values belong to upstream projects and were never valid here. The allowlist is scoped to the disposable scratch cache; if either tree is re-cloned somewhere else, the finding returns and must be judged again.

Also part of HB-131: 15 `docker inspect` spill findings live in `~/.hermes/cache/terminal-output/*.log` (7-day TTL, disposable), plus `~/.hermes/.env.prev-*`/`.env.bak.*` copies and one tool backup carrying `ZOMBOID_ADMINPASSWORD`. Their destruction is `shred -u`, which `GATE-STORAGE` denies to agents: it stays an **owner action** (`stenio gate override --rule GATE-STORAGE --for 1h --reason "HB-131 spill wipe"`, then the wipe). File permissions and this allowlist are done; the wipe is not.

---

## ⚠️ The `.sops.yaml` mirror in the `MNEMOCINE` git repo is **frozen** (2026-10-13, HB-072)

> **✅ Resolved — verified 2026-11-26.** The unified `homelab-docs-sync` rsyncs the whole `mnemocine/` tree
> (its excludes do not match `.sops.yaml`), so the mirror follows the vault daily: `cmp` of both copies is
> identical, both list 2 recipients, the store has 2 `sops_age__list_N__map_recipient` entries, and mirror commit
> `a972b58` (2026-11-23) changed `.sops.yaml` automatically. The text below is the 2026-10-13 history. A vault
> change reaches the mirror at the next 04:45 run, and encrypt runs still belong in `mnemocine/`.

`/mnt/NVME_PCI/homelab/mnemocine/.sops.yaml` (repo `ceduardorodrig/MNEMOCINE`, fed from the vault by
the `docs(homelab): auto-sync documentation updates` job) holds a **second copy of the encryption
rules**. Two facts make it dangerous:

1. **The auto-sync copies only `*.md`** — verified in the commit stat: 44 files, all `.md`. So this
   `.sops.yaml` has been **frozen since the initial public release**, and it still carried **one**
   age recipient (`age1fgqzpez…`) while the vault copy gained the kavure key on 2026-10-13.
2. **`sops` discovers `.sops.yaml` from the current working directory.** An encrypt run started in
   that repo would re-encrypt `secrets.enc.env` for psicopompo's key **only**, silently dropping
   kavure and undoing the whole recovery net (HB-064 / G1) — with **no error and no warning**.

**Fixed 2026-10-13:** the mirror now matches the source of truth (2 recipients) and carries a header
saying *do not edit it here*. Repo commit `f4fffe7`. No secret was ever in that file — age
recipients are **public** keys (and the repo's `.env.template` holds variable **names** only).

**Source of truth:** the **vault** copy, `mnemocine/.sops.yaml`. Always run the re-encrypt from
inside `mnemocine/` so the vault's rules are the ones `sops` picks up, and **never** pass `--age`
(it overrides the file).

**Still open (HB-072):** the sync should either include non-`.md` governance files, or this mirror
should be **removed** so it can never mislead — a stale copy of a *security* rule is worse than none.
Until then: after any recipient change, **verify both copies** (and the store's
`sops_age__list_N__map_recipient` count) instead of assuming the mirror followed.
