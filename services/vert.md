---
tags: [homelab, service, vert, media]
---

# Vert

Media content proxy service.

**Server:** kuaray  
**Port:** `3030`  
**URL:** `http://kuaray.chimaera-heptatonic.ts.net:3030`  

## Stack

| Container | Image | Function |
|---|---|---|
| big-bear-vert | ghcr.io/vert-sh/vert:sha-a1b0b15 | Content proxy engine |

> **Verified 2026-12-04 on kuaray:** container is `big-bear-vert` (not `vert`) and the image is pinned to the `sha-a1b0b15` tag, not `:latest`. Compose `/home/kuaray/homelab/vert/compose.yml`; publishes `100.94.209.99:3030 -> 80/tcp`.

## Ports

| Port | Function |
|---|---|
| `3030` | Web UI |
