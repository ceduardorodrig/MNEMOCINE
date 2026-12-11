---
tags: [homelab, network]
pending: [GB-555]
date: 2026-12-04
---

# Tailnet census — node, tag, IP, listeners, and who answers on each port

> [!summary] For the owner — measured 2026-12-04, 19:54–20:07 BRT
> The tailnet has 15 nodes, 8 of them untagged, and only five hosts are reachable by SSH, so this census separates what was measured from what was inferred from configuration. It exists because a grant written from a port number alone gives the wrong service: `:9091` is Prometheus on kavure and Transmission on Kuaray, `:9096` is three different daemons on three hosts, and the Homepage dashboard is on kavure `:3003`, a port that appears in no grant. A per-IP policy also cannot see the Stenio ingress, which listens on `127.0.0.1:8797` only, nor the orphan `0.0.0.0:9092` that is open on the LAN on two hosts. Read §6 before writing or reviewing any grant.

1. [[#1. Method and what it can prove|Method]]
2. [[#2. Node, tag, IP — 15 nodes, 8 untagged|Node, tag, IP]]
3. [[#3. Listeners per host — TCP and UDP|Listeners per host]]
4. [[#4. Who hosts what, with the proof|Who hosts what]]
5. [[#5. One port, six services — the collision table|Port collisions]]
6. [[#6. What a per-IP policy gets wrong|What a per-IP policy gets wrong]]
7. [[#7. The alert bridge, end to end|The alert bridge]]
8. [[#8. Hosts not reachable by SSH|Not reachable]]
9. [[#9. Corrections this census forces on existing docs|Corrections]]
10. [[#10. Open decisions|Open decisions]]

## 1. Method and what it can prove

The primary source is `tailscale status --json` (`.Self` plus `.Peer[]`), complemented per host by `tailscale ip -4`, `ss -lntp` and `ss -lnup` (sudo where available), `docker ps` and `docker inspect`, and a read of `policy.hujson`, `alertmanager.yml`, `alertmanager-ntfy/config.yml`, `services.yaml` and `exportfs -v`. No token, key or password was printed.

Three classes of statement appear below and they are not interchangeable. **Measured** means a command ran and its output is quoted. **Attributed** means the listener was seen but the process column was empty — `ybytu-vnic` answered `ss -lntu` without root — so the owner was resolved from `services.yaml`, the bridge config or the container name. **Inferred** means the host was unreachable and the entry rests on configuration alone; those rows are marked.

Ports omitted on purpose: ephemeral `tailscaled`, `containerd`, `steam`, `avahi` sockets and everything above 32768 unless it carries a service. Ports below 1024 appear only when the bind is not loopback.

## 2. Node, tag, IP — 15 nodes, 8 untagged

| HostName | Tailscale IP | OS | Tags | Online | Key expiry |
|---|---|---|---|---|---|
| **Psicopompo** (self) | `100.82.51.112` | linux | `tag:registry`, `tag:server` | true | null (never) |
| A55 de Anna | `100.76.81.36` | android | **none** | true | 2027-03-23 |
| A73 de Izabele | `100.79.220.54` | android | **none** | true | 2027-05-30 |
| Anansi | `100.71.232.79` | android | **none** | true | 2027-01-22 |
| DESKTOP-3J1Q05G | `100.72.116.114` | windows | **none** | false | 2027-05-18 |
| kavure | `100.124.146.77` | linux | `tag:edge`, `tag:exit-node`, `tag:monitoring`, `tag:server`, `tag:subnet-router` | true | null |
| Kuaray | `100.94.209.99` | linux | `tag:server` | true | null |
| kururu | `100.127.188.45` | linux (Alpine) | **none** | true | null |
| miracena | `100.106.106.95` | linux | `tag:edge` | true | null |
| morfosear | `100.71.31.1` | linux | **none** | false | 2027-03-23 |
| Pira-Nuya | `100.89.208.75` | android | **none** | true | 2027-01-21 |
| sumaenima | `100.75.200.18` | linux | `tag:edge` | true | null |
| Tab S10 FE de Izabele | `100.77.238.97` | android | **none** | false | **2026-11-20 (expired)** |
| ybyra | `100.66.224.34` | linux | `tag:edge`, `tag:server` | true | null |
| ybytu-vnic (DNS `ybytu`) | `100.115.253.109` | linux | `tag:exit-node`, `tag:server` | true | null |

`null` expiry means a tagged node key that does not expire. The eight untagged nodes are the ones that carry a date — and the tablet's date has passed: it expired 2026-11-20 and has been offline since 2026-08-11T10:10Z.

**The eight without a tag**, explicitly: `A55 de Anna` (`.36`), `A73 de Izabele` (`.54`), `Anansi` (`.79`), `DESKTOP-3J1Q05G` (`.114`), `kururu` (`.45`), `morfosear` (`.1`), `Pira-Nuya` (`.75`), `Tab S10 FE de Izabele` (`.97`).

Seven of them are member devices and land in `autogroup:member` / `autogroup:self`. `kururu` is the exception that matters to the policy: a 24/7 WoL relay and `node_exporter` host that is infrastructure in everything but the tag, which is why the policy needs literal pins on `100.127.188.45` (`policy.hujson:292-304` and `612-614`).

### What each tag means

Read from `tagOwners` and the application comment at `policy.hujson:32-48`: **tags describe purpose, never owner**; the owner is `autogroup:admin` (an empty owner list means admin).

| Tag | Meaning in the policy | Live carriers |
|---|---|---|
| `tag:server` | hosts a service; target of the catalogue, SSH, scrape and server↔server grants | Psicopompo, kavure, Kuaray, ybyra, ybytu-vnic |
| `tag:edge` | may open a public **Funnel** (`nodeAttrs` funnel, `policy.hujson:448-459`) | kavure, miracena, sumaenima, ybyra |
| `tag:subnet-router` | advertises `192.168.3.0/24` | kavure |
| `tag:exit-node` | usable as internet egress (`autogroup:internet`) | kavure, ybytu-vnic |
| `tag:monitoring` | the only class that reads `:2375` (grant 5a) | kavure |
| `tag:registry` | hosts the image registry on `:5000` | Psicopompo |

One consequence the policy depends on and a reader forgets: **applying a tag removes the user identity** (`policy.hujson:219-228`). A tagged node matches neither `autogroup:member` nor `autogroup:self`, so "the owner's laptop" and "the owner's server" are different principals even when the owner is the same person.

## 3. Listeners per host — TCP and UDP

Six hosts answered. Five over SSH: psicopompo (local), kavure, Kuaray, ybyra, kururu. `ybytu-vnic` answered `ss -lntu` once without root and then timed out during banner exchange; `sumaenima` and `miracena` expose no `:22`.

### Psicopompo — `100.82.51.112` (`tag:server`, `tag:registry`)

| proto | port | bind | process |
|---|---|---|---|
| tcp | 22 | — (no sshd) | **Tailscale SSH** (`RunSSH=true`; `systemctl is-active ssh` → inactive) |
| tcp | 2049 | `100.82.51.112` | kernel NFS (`rpc.mountd` on 20048) |
| tcp | 5000 | `100.82.51.112` + `127.0.0.1` | docker-proxy → `registry` (registry:3, TLS) |
| tcp | 9090 | `100.82.51.112` + `127.0.0.1` | docker-proxy → `steniorec` |
| tcp | 9095 | `100.82.51.112` + `127.0.0.1` | `hl-infer` (pid 3005) |
| tcp | 9096 | `0.0.0.0` | `wol-relay` (pid 3006) |
| tcp | 9100 | `100.82.51.112` | `node_exporter` |
| tcp | 11434 | `100.82.51.112` | systemd socket activation of Ollama |
| tcp | 11434 | `127.0.0.1` | `ollama` (pid 3009) |
| tcp | 2375 | `100.82.51.112` + `127.0.0.1` | docker-proxy → `dockerproxy` (read-only proxy, no auth) |
| tcp | 8384 | `100.82.51.112` (tailscale0) | `tailscaled` proxying Syncthing at `127.0.0.1:8384` |
| tcp | 22000 | `*` | `syncthing` |
| tcp | 47990, 47992, 47993 | `0.0.0.0` | `punktfunk-host` / `bun` (Punktfunk console) |
| tcp | 9092 | `0.0.0.0` | docker-proxy → `ingress-sbox`, **no active service (orphan)**; `curl /` → 404 |
| tcp | 20048 | `0.0.0.0` | `rpc.mountd` |
| tcp | 27036 | `0.0.0.0` | `steam` |
| tcp | 8788, 9080, 5037, 61208 | `127.0.0.1` | `python3`, `promtail`, `adb`, `glances` |
| udp | 9777 | `0.0.0.0` | `punktfunk-host` (QUIC streaming) |
| udp | 22000, 21027 | `*` / `0.0.0.0` | `syncthing` |
| udp | 20048 | `0.0.0.0` | `rpc.mountd` |
| udp | 4789, 7946 | `0.0.0.0` / `*` | Swarm VXLAN / gossip |

### kavure — `100.124.146.77` (`tag:server`, `tag:monitoring`, `tag:edge`, `tag:exit-node`, `tag:subnet-router`)

| proto | port | bind | process / container |
|---|---|---|---|
| tcp | 22 | `0.0.0.0` | systemd `sshd` |
| tcp | 53 | `100.124.146.77` + `127.0.0.1` | `pihole-FTL` (primary DNS) |
| tcp | 80, 443 | `100.124.146.77` + `127.0.0.1` | `pihole-FTL` (admin UI) |
| tcp | 2375 | `127.0.0.1` | docker-proxy → `dockerproxy` |
| tcp | 3000 | `100.124.146.77` | docker-proxy → `aiostreams` |
| tcp | 3001 | `100.124.146.77` | docker-proxy → `zomboid-panel` |
| tcp | 3002 | `100.124.146.77` | docker-proxy → `monitoring-grafana` |
| tcp | 3003 | `100.124.146.77` + `127.0.0.1` | docker-proxy → **`homepage`** (ghcr.io/gethomepage/homepage v2.9.1) |
| tcp | 3100 | `100.124.146.77` | docker-proxy → `monitoring-loki` |
| tcp | 4533 | `100.124.146.77` | docker-proxy → `navidrome` |
| tcp | 5053 | `100.124.146.77` + `127.0.0.1` | `unbound` 1.19.2 (host systemd, not a container) |
| tcp | 5678 | `100.124.146.77` | docker-proxy → `n8n` |
| tcp | 8000 | `100.124.146.77` | docker-proxy → `comet` |
| tcp | 8080 | `100.124.146.77` | docker-proxy → `searxng-core` |
| tcp | 8083 | `100.124.146.77` | docker-proxy → `calibre` |
| tcp | 8123 | `0.0.0.0` | `python3` (Home Assistant, host network) |
| tcp | 8443, 10000 | `100.124.146.77` (tailscale0) | `tailscaled` (Funnel) |
| tcp | 8444 | `100.124.146.77` | docker-proxy → `crafty-controller` |
| tcp | 8797 | **`127.0.0.1`** | **`stenio hub serve`** (user `stenio-hub`, `--allow-host kavure…`) |
| tcp | 9091 | `100.124.146.77` | docker-proxy → `monitoring-prometheus` |
| tcp | 9093 | `100.124.146.77` | docker-proxy → `monitoring-alertmanager` |
| tcp | 9095 | `100.124.146.77` | `minecraft-status` (pid 5708) — **not** `hl-infer` |
| tcp | 9096 | `0.0.0.0` | `wol-relay --daemon 9096` (reports `service: kururu-wol-relay`) |
| tcp | 9097 | `100.124.146.77` | `unbound-status` |
| tcp | 9098 | `100.124.146.77` | `zomboid-health` |
| tcp | 9100 | `100.124.146.77` + `127.0.0.1` | `node_exporter` |
| tcp | 18554 | `127.0.0.1` | `go2rtc` (18555 on `*`) |
| tcp | 25565 | `0.0.0.0` | docker-proxy → `crafty-controller` (Minecraft) |
| tcp | 25575 | `127.0.0.1` | docker-proxy (RCON) |
| tcp | 2377, 7946, 9092 | `*` | `dockerd` (Swarm) |
| udp | 53 | `100.124.146.77` + `127.0.0.1` | `pihole-FTL` |
| udp | 123 | `0.0.0.0` | `pihole-FTL` (NTP) |
| udp | 5053 | `100.124.146.77` + `127.0.0.1` | `unbound` |
| udp | 24454 | `0.0.0.0` | docker-proxy (Minecraft voice) |
| udp | 2456-2458 | `0.0.0.0` | docker-proxy → `valheim-server` |
| udp | 1900, 5353 | `0.0.0.0` | `python3` (Home Assistant SSDP/mDNS) |
| udp | 4789, 7946 | `0.0.0.0` / `*` | Swarm |

### Kuaray — `100.94.209.99` (`tag:server`)

| proto | port | bind | process / container |
|---|---|---|---|
| tcp | 22 | `0.0.0.0` | `sshd` |
| tcp | 81 | `100.94.209.99` | docker-proxy → `miracena-nginx-proxy-manager` (admin) |
| tcp | 8180 | `100.94.209.99` | docker-proxy → NPM `:80` |
| tcp | 8445 | `100.94.209.99` | docker-proxy → NPM `:443` |
| tcp | 3030 | `100.94.209.99` | docker-proxy → `big-bear-vert` |
| tcp | 5030 | `100.94.209.99` | docker-proxy → `slskd` |
| tcp | 5678 | `100.94.209.99` | docker-proxy → `miracena-n8n` |
| tcp | 8085 | `100.94.209.99` | docker-proxy → `miracena-wordpress` |
| tcp | 8191 | `100.94.209.99` | docker-proxy → `flaresolverr` |
| tcp | 8265 | `100.94.209.99` | docker-proxy → `soularr` |
| tcp | 8686 | `100.94.209.99` | docker-proxy → `lidarr` |
| tcp | 9696 | `100.94.209.99` | docker-proxy → `prowlarr` |
| tcp | 9091 | `100.94.209.99` | docker-proxy → **`transmission`** — **not** Prometheus |
| tcp | 9099 | `100.94.209.99` | docker-proxy → `miracena-stenio` (stenio-sentinel:5) |
| tcp | 2375 | `100.94.209.99` + `127.0.0.1` | docker-proxy → `dockerproxy` |
| tcp | 8081 | `127.0.0.1` | docker-proxy → `miracena-frappe-frontend-1` |
| tcp | 8384 | `100.94.209.99` (tailscale0) | `tailscaled` proxying Syncthing at `127.0.0.1:8384` |
| tcp | 8446 | `100.94.209.99` (tailscale0) | `tailscaled` (serve) |
| tcp | 9100 | `100.94.209.99` + `127.0.0.1` | `node_exporter` |
| tcp | 22000 | `*` | `syncthing` |
| tcp | 51413 | `0.0.0.0` | docker-proxy → `transmission` |
| udp | 22000, 21027 | `*` / `0.0.0.0` | `syncthing` |
| udp | 51413 | `0.0.0.0` | docker-proxy → `transmission` |
| udp | 5353, 44502, 41545 | `0.0.0.0` / `[::]` | `avahi-daemon` |

### ybyra — `100.66.224.34` (`tag:server`, `tag:edge`)

| proto | port | bind | process / container |
|---|---|---|---|
| tcp | 22 | `0.0.0.0` | `sshd` |
| tcp | 80 | `0.0.0.0` | docker-proxy → `sae-edge_proxy` (portal nginx) |
| tcp | 2375 | `100.66.224.34` | docker-proxy → `dockerproxy` |
| tcp | 61208 | `100.66.224.34` + `127.0.0.1` | docker-proxy → `glances` |
| tcp | 9092 | `0.0.0.0` | docker-proxy (the same orphan as on psicopompo; no container in `docker ps`) |
| tcp | 9100 | `*` | `node_exporter` |
| tcp | 7946; udp 4789, 7946 | `*` | `dockerd` (Swarm) |

No local `:443`: public TLS terminates in `sae-edge_tunnel` (tailscale/tailscale, Funnel), which forwards to nginx on `:80`. The tunnel log shows `netstack: … connsInFlightByClient[100.82.51.112]`.

### ybytu-vnic — `100.115.253.109` (`tag:server`, `tag:exit-node`)

Collected with `ss -lntu` **without root**, so the process column was empty and every owner below is attributed from `services.yaml`, the bridge configuration or the container name.

| proto | port | bind | owner (attributed) |
|---|---|---|---|
| tcp | 22 | `0.0.0.0` | `sshd` (login `ubuntu`; Tailscale SSH refuses `edu`) |
| tcp | 53 | `100.115.253.109` + `127.0.0.1` | AdGuard Home (DNS failover) |
| tcp | 3000 | `100.115.253.109` | AdGuard Home web — container `adguardhome` |
| tcp | 3002 | `*` | Uptime Kuma — container `uptime-kuma` |
| tcp | 8082 | `100.115.253.109` | changedetection — container `changedetection` |
| tcp | 8083 | `100.115.253.109` | **ntfy** — container `ntfy` (`/v1/health` → `{"healthy":true,"role":"active"}`) |
| tcp | 2375 | `100.115.253.109` | docker-socket-proxy (`dockerproxy`) |
| tcp | 8384 | `127.0.0.1` | Syncthing |
| tcp | 9096 | `100.115.253.109` | **wol-dispatcher** (`/health` → `{"status":"online","service":"wol-dispatcher","kururu":true,"psicopompo":true,"kavure":true}`) |
| tcp | 9100 | `*` | `node_exporter` |
| tcp | 22000 | `100.115.253.109` | Syncthing |
| tcp | 61208 | `100.115.253.109` | Glances |
| tcp | 8443, 36110 | `100.115.253.109` (tailscale0) | `tailscaled` (serve / relay) |
| udp | 53 | `100.115.253.109` + `127.0.0.1` | AdGuard Home |
| udp | 22000 | `100.115.253.109` | Syncthing |
| udp | 40000 | `0.0.0.0` | `tailscaled` (peer relay) |

### kururu — `100.127.188.45` (**no tag**, Alpine, kernel 3.4.5 armv7l)

No `ss` and no `netstat`. Read from `/proc/net/tcp{,6}` and `/proc/net/udp{,6}` with inode→`/proc/<pid>/fd` resolution.

| proto | port | bind | process |
|---|---|---|---|
| tcp | 22 | `0.0.0.0` | `dropbear` (pid 534, `-p 22`) |
| tcp | 9096 | `0.0.0.0` | `kururu-wake` (pid 545) — the 24/7 WoL relay |
| tcp | 9100 | `100.127.188.45` | `node_exporter` (pid 15352, `--web.listen-address=100.127.188.45:9100`) |
| udp | — | — | no service: ephemeral sockets only (60516, 58237) |

`ps` also shows `kururu-metrics` and `kururu-sentinel`. **There is no `:1716` (KDE Connect) listening on kururu.**

## 4. Who hosts what, with the proof

| Service | Host | IP:port | Container / process | Proof |
|---|---|---|---|---|
| **Homepage** | **kavure** | `100.124.146.77:3003` | `homepage` (ghcr.io/gethomepage/homepage v2.9.1) | `docker ps` → `100.124.146.77:3003->3000/tcp`; `compose.yml` publishes `100.124.146.77:3003:3000`; `curl 127.0.0.1:3003` → 200; mounts `docker.sock` read-only and reads the other four hosts over `:2375` from `docker.yaml` |
| Prometheus | kavure | `:9091`→9090 | `monitoring-prometheus` (prom/prometheus v2.55.1) | `docker ps` (label `monitoring`) + docker-proxy in `ss` |
| Alertmanager | kavure | `:9093` | `monitoring-alertmanager` (v0.27.0) | idem; `alertmanager.yml` |
| Loki / Grafana | kavure | `:3100` / `:3002` | `monitoring-loki` / `monitoring-grafana` | `docker ps` |
| **ntfy** | **ybytu-vnic** | `:8083` | container `ntfy` | listener in `ss`; `/v1/health` 200; tile "Ntfy · Ybytu" at `services.yaml:364-369` |
| **AdGuard Home** | **ybytu-vnic** | `:3000` (web) + `:53` | container `adguardhome` | `ss` shows 53 and 3000 on the tailnet IP; `services.yaml:340-345`; grant 8 |
| **Uptime Kuma** | **ybytu-vnic** | `:3002` | container `uptime-kuma` | `ss` (`*:3002`, backlog 511); `services.yaml:352-357` |
| changedetection | ybytu-vnic | `:8082` | `changedetection` | `ss` + `services.yaml:358-363` |
| **unbound** | **kavure** | `:5053` (tcp+udp) | `unbound` 1.19.2, host systemd | `ss -lntup` + `systemctl is-active unbound` → active; `unbound -V` → 1.19.2 |
| Pi-hole | kavure | `:53`, `:80`, `:443` | `pihole-FTL` | `ss -lntp` |
| **Registry** | **Psicopompo** | `:5000` | `registry` (registry:3, TLS) | `docker ps` + `ss`; `curl http://…:5000/v2/` → "Client sent an HTTP request to an HTTPS server" |
| **NFS server** | **Psicopompo** | `:2049` | kernel NFS (`rpc.mountd` at 20048) | `exportfs -v` exports to `.99` and `.77`; `mount` on Kuaray and kavure shows `100.82.51.112:/mnt/BACKUP/...` |
| **hl-infer** | **Psicopompo** | `:9095` | `hl-infer` (pid 3005) | `ss` + `/v1/health` → `ok`; `services.yaml:17-21` |
| **Ollama** | **Psicopompo** | `:11434` + `127.0.0.1:11434` | `ollama` (pid 3009) + systemd socket | `ss` + `systemctl status ollama` active |
| **Stenio ingress** | **kavure** | **`127.0.0.1:8797`** | `stenio hub serve --clients /srv/data/stenio-hub/clients.toml --port 8797 --allow-host kavure…` (user `stenio-hub`) | `ps -o cmd -p 3599896` + `ss` — **loopback only, no tailnet listener** |
| stenio-sentinel (Miracena) | Kuaray | `:9099` | `miracena-stenio` (stenio-sentinel:5) | `docker ps` + `ss` |
| StênioREC | Psicopompo | `:9090` | `steniorec` (sumaenima-server:cuda) | `docker ps` + `ss` |
| Swarm hub (api/umami/db/valkey/backup) | kavure | internal | `sae-core_*` services | `docker ps` (`sae-core_api.1…`, `sae-core_umami-db.1…`) |
| **Portal / edge** | **sumaenima** (`100.75.200.18`) | **`:443` Funnel** | `sae-edge_tunnel` (tailscale/tailscale) | `curl --resolve sumaenima…:443:100.75.200.18 https://sumaenima…/` → **200**, `<title>Sumænimá`; only `:443` open (22/80/8443/10000 closed) |
| Edge secondary / standby | **ybyra** | `:80` local + Funnel `:443` | `sae-edge_proxy` (nginx) + `sae-edge_tunnel` | `docker ps`; nginx conf: `/ → SPA`, `/api/ → api:9090`, `/api/ws/ → GPU worker on psicopompo`; `ss` shows `0.0.0.0:80` |
| Miracena (edge) | **miracena** | `:443` Funnel | `miracena-tunnel` | only `:443` open; online in `tailscale status`; no SSH |
| Miracena (Frappe / WordPress / NPM) | **Kuaray** | `:8085`, `:81`/`:8180`/`:8445`, `:8081` | `miracena-wordpress`, `miracena-nginx-proxy-manager`, `miracena-frappe-*` | `docker ps` on Kuaray |
| WoL dispatcher | ybytu-vnic | `:9096` | `wol-dispatcher` | `/health` → `{"service":"wol-dispatcher","kururu":true,"psicopompo":true,"kavure":true}` |
| WoL relay 24/7 | kururu | `:9096` | `kururu-wake` (pid 545) | `/proc/net/tcp` + inode→pid; `ps` |
| Docker socket proxies | all five servers | `:2375` | `dockerproxy` (tecnativa) | `docker ps` on each host; docker-proxy in `ss` |

## 5. One port, six services — the collision table

A port number is not a service. Read down each column: the same number resolves to a different daemon depending on which host answered.

| Port | kavure `.77` | ybytu-vnic `.109` | Kuaray `.99` | Psicopompo `.112` | kururu `.45` |
|---|---|---|---|---|---|
| 3000 | **AioStreams** | **AdGuard Home (web)** | — | — | — |
| 3002 | **Grafana** | **Uptime Kuma** | — | — | — |
| 8083 | **Calibre** | **ntfy** | — | — | — |
| 9091 | **Prometheus** | — | **Transmission** | — | — |
| 9095 | **minecraft-status** | — | — | **hl-infer** | — |
| 9096 | **wol-relay** (`0.0.0.0`) | **wol-dispatcher** | — | **wol-relay** (`0.0.0.0`) | **kururu-wake** |
| 9090 | — | — | — | **StênioREC** | — |

Three of these are traps a reviewer has already fallen into. `:9096` is **three** different WoL daemons plus a fourth process name on kavure, all answering the same port number. `:9091` is the monitoring stack on kavure and a BitTorrent client on Kuaray, so a grant meant to let Prometheus be scraped opens Transmission to the same reader. `:3000` is the media front-end on one host and the DNS admin UI on the other.

**Conclusion — a grant written per port delivers the wrong service.** A Tailscale grant is a triple of source, destination and port (`dst` names a host or a tag, `ip` names a protocol and port). The port half carries no service identity, so `tcp:9091` to `tag:server` means "Prometheus **and** Transmission", and `tcp:9096` to a single IP means "whichever WoL daemon lives there". Only the pair (destination, port) identifies a service, and only when the destination is a single host — which is exactly what grant 5 stops doing when it opens `tcp:2376-65535` to the whole class. The rule that follows: **pin the destination IP and the port together, name the service in the comment, and re-measure the port on that host before merging** — because a number that was Grafana last quarter can be Kuma today after a migration.

## 6. What a per-IP policy gets wrong

### 6.1 Identity — the address is right, the name is not

| Node | What the netmap calls it | What a document usually calls it | Failure mode |
|---|---|---|---|
| `100.115.253.109` | `HostName=ybytu-vnic`, `DNSName=ybytu.chimaera-heptatonic.ts.net` | "ybytu" | a reader searching HostName for "ybytu" finds nothing and reports the IP as wrong |
| `100.94.209.99` | `HostName=Kuaray` (capital K) | "kuaray" | a name-matched grant, label or metric filter silently misses |
| `100.77.238.97` | `Tab S10 FE de Izabele`, key **expired 2026-11-20** | "the tablet" | any grant to this IP is a dead letter; the device has been offline since 2026-08-11T10:10Z |
| `100.127.188.45` | `kururu`, **no tag** | "a probe" | it runs infrastructure (WoL relay, `node_exporter`); it is reachable only through literal pins |

Four proofs, taken 2026-12-04. `Peer[].HostName=ybytu-vnic` with `DNSName=ybytu.chimaera-heptatonic.ts.net`, `getent hosts ybytu` → `100.115.253.109`, `hostname` inside the host → `ybytu-vnic`. `ssh kuaray 'hostname; tailscale ip -4'` → `Kuaray 100.94.209.99`. `tailscale status --json` reports `KeyExpiry=2026-11-20T…` and `Online=false` for the tablet. And `ps` on kururu shows `kururu-wake`, `kururu-metrics` and `kururu-sentinel` running on an untagged node.

The consequence for policy review: an IP pin is only as stable as the identity behind it. Tagging is the durable identity (`tag:server` survives a host rename); an IP pin does not, and it also silently stops applying when the key expires or the node is replaced. `ybytu-vnic` is the sharpest example — the address has been correct in every document, and the *name* is what two blind reviews flagged as a phantom host.

### 6.2 Port collision — the same number is a different service

Covered in §5. The policy-level statement: `tcp:9091` in a grant to `tag:server` is not "Prometheus", it is "Prometheus on kavure and Transmission on Kuaray". A per-IP policy at least narrows `dst` to one host; a per-port policy across the class does not narrow anything that matters.

### 6.3 Bind scope — a loopback listener is invisible to every grant

Two measured cases, opposite in direction.

**The Stenio ingress cannot be granted.** On kavure, `ss -lntp` shows `LISTEN 127.0.0.1:8797` and `ps -o cmd -p 3599896` shows `stenio hub serve … --port 8797 --allow-host kavure…` running as `stenio-hub`. There is no listener on `tailscale0`, none on `0.0.0.0`. No grant by IP, tag or port reaches it — not because the ACL denies it, but because the packet has no socket to land on. Access today is a local process or an SSH tunnel; if the hub must be reachable across the tailnet, the fix is a bind change plus an explicit `tcp:8797` grant, in that order, and both are decisions rather than configuration drift.

**The orphan `:9092` is open wider than the tailnet.** Psicopompo and ybyra both show `0.0.0.0:9092` (psicopompo also `[::]:9092`) owned by docker-proxy with no service behind it: `docker ps` has no matching container, and `curl /` returns 404. It is a leftover `ingress-sbox` endpoint from the Swarm stack. Because the bind is `0.0.0.0`, it is reachable from the LAN too — the ACL never sees LAN traffic — so any sentence of the form "this port is tailnet-only" is false for `:9092` on those two hosts until the endpoint is removed.

The general lesson: **bind scope decides reachability before the policy does.** A grant is necessary and not sufficient; a `127.0.0.1` bind makes the grant moot, and a `0.0.0.0` bind makes the ACL moot for every network that can route to the host.

## 7. The alert bridge, end to end

The bridge host is **kavure**. Container `monitoring-alertmanager-ntfy` (ghcr.io/alexbakker/alertmanager-ntfy:1.2.1) runs on the compose network `monitoring_default`, address `172.24.0.2`, listening on `:8000` inside that network; its config is mounted from `/srv/data/monitoring/alertmanager-ntfy/config.yml`.

The measured path, in order:

1. **Prometheus** (`monitoring-prometheus`, kavure `:9091`→9090) evaluates the rules and pushes to **Alertmanager** (`monitoring-alertmanager`, kavure `:9093`).
2. `alertmanager.yml` at `/srv/data/monitoring/alertmanager/alertmanager.yml` sets `route.receiver: 'ntfy'`, `group_by: ['alertname']`, `repeat_interval: 24h`; the receiver is a `webhook_configs` entry pointing at `http://alertmanager-ntfy:8000/hook` — the compose service name, not an IP.
3. **The bridge** (`config.yml`) sets `http.addr: :8000`, `ntfy.baseurl: http://ybytu.chimaera-heptatonic.ts.net:8083`, `timeout: 10s`, `topic: alerts`. The POST therefore leaves kavure for **ybytu-vnic `100.115.253.109:8083`**, topic `alerts`, resolved through MagicDNS.
4. **ntfy** on ybytu-vnic delivers to the subscribed app: `critical` firing → priority `urgent` (5), `warning` → `low` (2), `resolved` → `min` (1); tags `rotating_light` / `+1`; `X-Click` carries the `GeneratorURL`, so the notification opens the Prometheus graph.

Proof of life: `curl http://100.115.253.109:8083/v1/health` from kavure → `{"healthy":true,"role":"active"}`. That hop crosses the tailnet kavure → `100.115.253.109:8083` and is covered by the server↔server grant 5, not by the member grant — which is why tightening grant 5 without keeping `8083` between servers would silence every alert at the last hop while the dashboard stayed green.

## 8. Hosts not reachable by SSH

| Host | Address | State (2026-12-04 20:00 BRT) |
|---|---|---|
| `sumaenima` | `100.75.200.18` | UNREACHABLE — `ssh` `:22` timed out; only `:443` Funnel open |
| `miracena` | `100.106.106.95` | UNREACHABLE — same; only `:443` |
| `ybytu-vnic` | `100.115.253.109` | intermittent — `Connection timed out during banner exchange` after the first session; `ss` collected without root; `sudo` and `docker` did not answer |

Services on those three are attributed by listener plus `services.yaml` plus the bridge config, not by a process table. That distinction is carried in §3 and §4 and should be carried into any document that quotes them.

## 9. Corrections this census forces on existing docs

Three statements already in the vault were wrong on 2026-12-04. Each is recorded here with the measurement that settles it, because a correction without a command is a second opinion, not a fact.

| # | Where it was written | What it said | What was measured | Where the fix landed |
|---|---|---|---|---|
| 1 | `service-topology.md:250`; `policy.hujson:64-70` (grant 1) | Homepage runs on ybytu; the member catalogue grants `3000/3001/3002` | `docker ps` on kavure → `homepage … 100.124.146.77:3003->3000/tcp`; `ss` → `100.124.146.77:3003` and `127.0.0.1:3003`; `rg -n 3003 policy.hujson` → no match (exit 1) | `service-topology.md` §Cross-Server Dependencies; §9.1 below |
| 2 | `policy.hujson:305-310` (comment on grant 11) | "The Homepage dashboard (ybytu, tag:server)" | the live container is on kavure; `config.yml` on kavure points at ybytu only as the **ntfy** base URL | documented in §9.2 — the `.hujson` is not edited here |
| 3 | implicit in every grant keyed on a bare port | "port = service" | §5 table: `:3000`, `:3002`, `:8083`, `:9091`, `:9095`, `:9096` each carry two to four different services | §5 of this note |

### 9.1 Homepage is kavure:3003, and `:3003` is in no grant

Measured 2026-12-04 on kavure: `docker ps` returns `homepage  ghcr.io/gethomepage/homepage:latest  100.124.146.77:3003->3000/tcp, 127.0.0.1:3003->3000/tcp`, and `ss -lntp` confirms both binds. Grant 1 (`policy.hujson:64-70`, `src: autogroup:member`, `dst: tag:server`) lists `tcp:3000`, `tcp:3001`, `tcp:3002` and **not** `tcp:3003`; `rg -n '3003' policy.hujson` exits 1 with no output.

So the dashboard the family is meant to open is reachable by no member except through the ports of whatever else shares kavure. `tcp:3001` in that list is itself stale — the container it was written for (`homepage` on ybytu) moved on 2026-11-18 (HB-095), and `:3001` on kavure is now `zomboid-panel`. The catalogue therefore grants a game admin panel and denies the dashboard. That is the port-collision failure in its most concrete form, and it is why §5 ends with "pin IP and port together, and re-measure before merging".

### 9.2 The policy comment at 305-310 is wrong, and the file is not edited from here

`policy.hujson:305-310` introduces grant 11 with "The Homepage dashboard (ybytu, tag:server) health-checks the Sumænimá portal through MagicDNS". The same file, at `:174-175`, already says "Only the Homepage host (kavure, tag:monitoring) reads the Docker socket proxies" — so the file contradicts itself in two comments six hundred lines apart.

The `.hujson` lives in `MNEMOCINE-ACL` and is applied by the GitOps path (console lockout active; manual console edits are overwritten on the next push). Editing the working clone at `/mnt/NVME_PCI/homelab/mnemocine-acl` would change a file that is 11 commits behind `main` and would not reach the tailnet. The correction is therefore recorded here and in the two notes that cite it, with the comment text and line numbers, so the next PR that touches that region fixes it in the same commit as the grant change.

## 10. Open decisions

- [ ] Add `tcp:3003` to grant 1 and drop `tcp:3001` (or re-point it at `zomboid-panel` deliberately), in the same PR that fixes the `:305-310` comment (§9.1).
- [ ] Decide whether the Stenio ingress stays loopback-only or is bound to the tailnet with an explicit `tcp:8797` grant (§6.3).
- [ ] Remove the orphan `0.0.0.0:9092` endpoint on psicopompo and ybyra, or document what it is for (§6.3).
- [ ] Tag `kururu`, or record in the policy why an infrastructure node stays untagged and pinned by literal IP (§2).
- [ ] Decide whether the expired `Tab S10 FE` key is re-authorised or the device and its pins are retired (§6.1).
- [ ] Re-measure `ybytu-vnic` with root once, so the attributed rows in §3 become measured.

## Sources

- [Tailscale ACLs — deny-by-default, evaluated on the destination device](https://tailscale.com/docs/features/access-control/acls)
- [Grants — source, destination and port as one rule](https://tailscale.com/docs/features/access-control/grants)
- [Grants syntax — `ip` accepts one port or range per entry](https://tailscale.com/docs/reference/syntax/grants)
- [Tags — purpose, not owner; applying a tag removes the user identity](https://tailscale.com/docs/features/tags)
- [Key expiry — default 180 days, disabled by default on tagged nodes](https://tailscale.com/docs/features/access-control/key-expiry)
- [tailscale serve — exposing a loopback service to the tailnet](https://tailscale.com/docs/reference/tailscale-cli/serve)

Local evidence, all read on 2026-12-04 between 19:54 and 20:07 BRT: `tailscale status --json` (Self + 14 peers, tags, `KeyExpiry`), `tailscale ip -4` per host, `ss -lntp` / `ss -lnup` on psicopompo, kavure, Kuaray, ybyra and kururu (`/proc/net/*` on kururu, which has no `ss`), `docker ps` and `docker inspect homepage`, `ps -o cmd -p` for `hl-infer`, `wol-relay` and `stenio hub serve`, `curl` against `:3003`, `:8083/v1/health`, `:9096/health` and `:9095/v1/health`, `exportfs -v` on psicopompo, and a read of `policy.hujson` (`:32-48`, `:64-70`, `:174-175`, `:219-228`, `:292-304`, `:305-310`, `:448-459`, `:612-614`), `alertmanager.yml`, `alertmanager-ntfy/config.yml`, `services.yaml` and the nginx conf on ybyra.

Companion documents: [`acl-hardening.md`](acl-hardening.md) (what the policy can and cannot fix, GB-555), [`tailscale.md`](tailscale.md) (netmap and tagging), [`ports.md`](ports.md) (canonical port catalogue), [`service-topology.md`](service-topology.md) (dependency graph).
