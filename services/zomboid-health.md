---
tags: [homelab, service, zomboid, gaming]
---

# zomboid-health

**Native HTTP endpoint** reporting whether the **Project Zomboid** dedicated server answers Valve `A2S_INFO` queries on UDP `16261`. Provides the **Homepage** dashboard status chip with the *true state of the game server* — not the `zomboid-panel` container's state.

**Server:** kavure  
**Port:** `100.124.146.77:9098` (HTTP, kavure tailnet IP — re-bound from `0.0.0.0` on 2026-10-13, HB-047)  
**Service:** `hl-zomboid-health.service` (systemd, native) · binary `/usr/local/bin/zomboid-health`  
**Source:** `MNEMOCINE-OPS/provisioning/zomboid-health/` (Rust, zero dependencies)  

## API Contract

| Method | Game Running | Game Stopped |
|---|---|---|
| `GET /` | **200** `up` | **503** `down` |
| `HEAD /` | **200**, identical headers to GET, **no body** | **503**, identical headers, no body |
| other | **405** | **405** |

- Plaintext payload with `Content-Length`; `Connection: close` (no persistent keep-alive).

## Why it exists (13/10/2026)

The `Project Zomboid` Homepage tile had **no honest status source**:

- The game runs in the **`pz-server` container** (`danixu86/project-zomboid-dedicated-server`), which publishes
  `27015/tcp` (RCON) and `16261-16262/udp`. When the game is stopped, `zomboid-stop` runs `docker compose down`,
  which **removes** the container — so a Docker chip on `pz-server` would render "not found" rather than a red
  "down".
- A chip on the **`zomboid-panel`** manager would be **false uptime**: the panel stays up while the game is down,
  and its API is auth-gated (`/api/servers/status` → `401`).

Following the Homepage status convention (a game server with a custom binary protocol gets a lightweight HTTP
status endpoint + `siteMonitor`), this endpoint is the sibling of [`minecraft-status`](minecraft-status.md)
(`:9095`) and [`unbound`](unbound.md) (`:9097`): same shape, same HEAD-without-body care (RFC 7231 §4.3.2).

## Probe

- **Current (`v2.0.0`, deployed & verified 2026-12-19):** Sends a **Valve `A2S_INFO` UDP query** (`\xff\xff\xff\xffTSource Engine Query\0`) to `127.0.0.1:16261` (overridable via `ZOMBOID_QUERY_ADDR`), completes the standard `0x41` challenge handshake, and verifies a `0x49` info response.
  - **Why UDP `A2S_INFO` instead of TCP `27015`:** Inside the `zomboid-panel` All-in-One container, publishing `127.0.0.1:27015` via `docker-proxy` accepts TCP handshakes even while PZ is stopped (false-positive `200 up`). UDP is connectionless, so `docker-proxy` cannot synthesize a reply when the JVM is down (`503 down`).
  - **Why UDP `A2S_INFO` instead of PanelBridge `status.json.txt`:** With `PauseEmpty=true` and `0` players online, PZ pauses Lua ticks and `status.json.txt` goes stale (`panelBridge.js:1722`). Steamworks answers `A2S_INFO` 24/7 while the game server is up and accepting players, with zero secrets required.
- **Historical (`v1.0.0`, 2026-10-13):** Plain TCP connect to `127.0.0.1:27015` against the legacy standalone `pz-server` (`danixu86`) container.

## Operation

```bash
systemctl status hl-zomboid-health
curl -s -w " [%{http_code}]" http://100.124.146.77:9098/    # up|down + 200|503
journalctl -u hl-zomboid-health -n 30 --no-pager
```

Rebuild & deploy: `cargo build --release` in `MNEMOCINE-OPS/provisioning/zomboid-health/` →
`install -m 755 target/release/zomboid-health /usr/local/bin/` (kavure) → restart systemd unit. Or via the
installer: `MNEMOCINE-OPS/provisioning/scripts/install-homelab-tools.sh --host kavure zomboid-health`.

## References

- Game & management: [`zomboid/project-zomboid.md`](zomboid/project-zomboid.md) · Dashboard: [`homepage.md`](homepage.md)
- Systemd unit definition in `MNEMOCINE-OPS`: `provisioning/systemd/hl-zomboid-health.service`
