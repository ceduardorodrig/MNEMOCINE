---
tags: [homelab, service, zomboid, zomboid-panel, gaming, checklist]
---

# Project Zomboid — Season 2 Living Blueprint (Build 42 MP)

> [!summary] Executive Summary
> Deployed blueprint for **Season 2** of the **Project Zomboid Build 42.23.0 Multiplayer** server (`VaiMorreSim` / `pzserver`) on `kavure`, running inside **Zomboid Control Panel All-in-One (`v2026.12.4`)** with **165 Workshop items** (added `TooltipLib` `3694097672` + `Timber! - Working Chainsaw` `3810638546` / `batman_TimberChainsaw` on 2026-12-21, and `Become Desensitized [B42.19 Unofficial]` `3738669352` / `BecomeDesensitizedB42Unofficial` [`1000`–`3000` kills] on 2026-12-26), verified live and running (`0` Lua stack traces, RCON + Workshop PanelBridge `3809901056` online).

## 1. Infrastructure & Operations (ZCP All-in-One on `kavure`)

| Component | Season 2 Standard | Rationale / Lesson Learned |
|---|---|---|
| **Orchestration** | ZCP All-in-One (`v2026.12.4` + `zomboid-panel-updater`) on `kavure` | Eliminates the `danixu86` split, 7 CLI scripts, and `zomboid-playercount` Python/sudoers hack; enables start/stop/restart, SteamCMD updates, wipes, mod management, and panel updates in the Web UI |
| **Panel Access** | `100.124.146.77:3001` (Tailscale exclusive) | Never expose `0.0.0.0`; `CORS_ORIGINS` allows Tailscale IP and MagicDNS |
| **Game Ports** | `16261-16262/udp` (internal RCON `127.0.0.1:27015`) | Keeps public/Tailnet gameplay access without exposing RCON |
| **JVM / Memory** | ZCP native `extraJvmArgs`: `-XX:+UseZGC -XX:SoftMaxHeapSize=4g -XX:+ZUncommit -XX:ZUncommitDelay=60`, `minMemory=2`, `maxMemory=6` | Survives SteamCMD updates natively in ZCP; leaves headroom on 12 GB `kavure` (+ 11.5 GB `zram`); never run concurrently with Minecraft or Valheim |
| **Watchtower** | Disabled for ZCP (`com.centurylinklabs.watchtower.enable=false`) | Prevents 03:00 BRT container restarts while players are online; panel updates run on demand via the UI updater |
| **Mandatory Restart** | 1x daily at **05:00 BRT** via ZCP Scheduler (`scheduled_tasks[0]`) | Clears heap fragmentation off-peak |
| **Mod-Update Auto-Restart** | ZCP `modChecker` native: `modAutoRestartEnabled=true`, `modCheckInterval=5m`, **`modDelayIfPlayersOnline=true`**, `modMaxDelayMinutes=60`, `modRestartWarningMinutes=5` | Eliminates manual restarts and 4x/day timers: restarts immediately if 0 players are online, or waits up to 60 min for players to log off |
| **Backups** | ZCP scheduled backup (`0 4 * * *`, `backupMaxCount=7`, `backupOnlyWhenOnline=true`) + `hl-zomboid-backup.timer` (`05:15 BRT`, NFSv4 to `psicopompo`) | `.ini` sets `BackupsOnStart=false`, `BackupsPeriod=0`, `BackupsOnVersionChange=true` to avoid double backups |
| **PanelBridge** | Official Workshop delivery (`3809901056` / `ZCPB` v1.7.81) | Required on B42.23.0 (vanilla loose Lua `getFileWriter` is blocked); live telemetry at `mod_storage/zcpb/panelbridge/pzserver/` |
| **Homepage Probe** | `hl-zomboid-health.service` (`100.124.146.77:9098`, `v2.0.0`) probing Valve `A2S_INFO` on UDP `127.0.0.1:16261` | Reports true game UP/DOWN state independent of panel container uptime, with zero `docker-proxy` false positives and full `PauseEmpty=true` compatibility |
| **Secrets** | Rotate `RCONPASSWORD` and `ADMINPASSWORD` in SOPS | Closes historical spill exposure (`HB-131`) and complies with `*.env` guard (`GB-285`) |

## 2. Production `.ini` & Performance Best Practices (Build 42 MP)

| Setting (`.ini` / `SandboxVars`) | Recommended Value | Rationale |
|---|---|---|
| `PauseEmpty` | `true` | Freezes world clock, food spoilage, generator fuel, and zombie/animal simulation when 0 players are online (previously `false`) |
| `SaveWorldEveryMinutes` | `15` | Limits crash rollback without introducing `<5` min disk I/O stutter |
| `BloodSplatLifespanDays` | `30` (both `.ini` and `SandboxVars`) | Default `0` never clears blood decals; `30` in-game days (~11 real days at 4h/day) keeps battlefields atmospheric while protecting long-save FPS/RAM |
| `SafeHouseRemovalTime` | `720` (30 real days) | Default `144` (6 days) expires a player's safehouse after a single week away; `720` hours keeps bases safe across vacations (`SafehouseAllowNonResidential=true`, `AnnounceDeath=true`, `FactionPlayersRequiredForTag=1`, `MouseOverToSeeDisplayName=true`, `DisplayUserName=false`, `ShowFirstAndLastName=true`, `MaxPlayers=32`) |
| `HoursForCorpseRemoval` | `72.0` to `120.0` | Keep `RemovePlayerCorpsesOnCorpseRemoval=false` so players can recover death loot |
| `HoursForWorldItemRemoval` | `24.0` (`TrashDeleteAll=true`) | Purges ground junk automatically |
| `ZombiesCountBeforeDelete` | `300` | Prevents tick-rate collapse during dense hordes |
| `PingLimit` | `0` (disabled) | Owner decision (2026-12-19): trusted friends over Tailscale P2P; disables ping kicks |
| `BackupsOnStart` / `BackupsPeriod` | `false` / `0` (`BackupsOnVersionChange=true`) | Avoids double backups alongside ZCP |
| `DoLuaChecksum` | `true` with Workshop PanelBridge — or `false` if **ZombieBuddy** (First Person / *Can You Copy?!?*) is enabled | PZ 42.23+ blocks local PanelBridge; ZombieBuddy requires `DoLuaChecksum=false` or `mod_approvals.json` |
| `AntiCheat*` (B42 numeric) | `AntiCheatSpeed=3` (or `4`), `AntiCheatMovement=3`, `AntiCheatHit=3`, `AntiCheatNoClip=4`, `AntiCheatPacketException=4` | Avoids false kicks with fast vehicles, hordes, and heavy mods (`3` = log only, `4` = disabled) |

## 3. Gameplay Settings: Legacy vs. `Apocalypse 5x.cfg` vs. Group Consensus

Comparison across the legacy `kavure` save, Christiano's `Apocalypse 5x.cfg` preset, and the group's 2026-12-19 discussion:

| Setting | Legacy Server | `Apocalypse 5x.cfg` (Christiano) | Group Decision / Status |
|---|---|---|---|
| **Infection (`Transmission`)** | `2` (Saliva Only) | `1` (Blood + Saliva) | **Decided: `2` (Saliva Only)** — pairs with *Zombie Virus Vaccine* (`3615135168`) |
| **Multihit (`MultiHitZombies`)** | `true` | `true` | **Decided: `true`** |
| **Population + XP** | `0.85` (Normal) + `2.2x` XP | `High` (`1.2`, peak `1.5`) + `5.0x` XP | **Deployed:** `Zombies=3` (High, `1.2x` / peak `1.5x` day 28) + `5.0x` XP |
| **Sprinters (`SprinterPercentage`)** | `2%` | `0%` | **Deployed: `1%`** |
| **Reading Speed (`MinutesPerPage`)** | `0.1` (~1m22s per 220p book on 90m day) | `0.2` (~2m45s per 220p book on 90m day) | **Deployed: `0.2`** |
| **MP Sleep (`SleepAllowed` / `SleepNeeded`)** | `true` / `false` | (in `.ini`) | **Deployed:** `SleepAllowed=true`, `SleepNeeded=true`, `FastForwardMultiplier=5.0` + **True Sleep (`3781533687`)** |
| **Day Length (`DayLength`)** | `7` (4 hours) | `4` (1h 30m — B42 default) | **Deployed: `4`** (1h 30m) · **Farming (`2026-12-26`):** `FarmingSpeedNew=3.0` (`PlantGrowingSeasons=true`) |
| **Water & Power Shutoff** | Disabled (`9`) | `14` in-game days | **Deployed (Manual Hold, 2026-12-21):** `PauseEmpty=true`, `WaterShut=9`, `ElecShut=9`, `WaterShutModifier=3650`, `ElecShutModifier=3650` (10 in-game yrs = never auto-cuts; staged manual blackout runbook in [`living-hordes-scenario.md`](living-hordes-scenario.md)) |
| **Hordes & Zombie Respawn** | Respawn off (`0`) | Respawn off (`0`) | **Deployed (Tuned 2026-12-22):** Respawn off (`0`) + **[B42] Living Hordes (`3691686404` / `ZombieMigration`)** + secret 30-year scenario [`living-hordes-scenario.md`](living-hordes-scenario.md) (`ScenarioVisible=false`); tuned to `ZombieDensity=85`, `ResidentEntry=0`, `ResidentFloorMoves=0`, `CategoryWeightCommercial=0.4` |
| **Proximity Chat + Radio** | `VoiceMaxDistance=300` | (in `.ini`) | **Deployed:** `VoiceEnable=true`, `Voice3D=true`, **`VoiceMinDistance=20.0`**, **`VoiceMaxDistance=100.0`** |
| **Blind Spawn + Coordinate Meetup** | `Spawn Selector` + `MapRemotePlayerVisibility=1` | `AllowMiniMap=false`, `MapAllKnown=false` | **Deployed:** `MapRemotePlayerVisibility=1`, `AllowMiniMap=false`, `MapAllKnown=false` + custom `Aleatorio (Knox County)` (**`500` outdoor `ParkingStall`/`Nav` spawn points across 13 B42 regions**: 30% Easy [150: Echo Creek, Rosewood, Fallas Lake], 40% Medium [200: Riverside, Muldraugh, Ekron, Dixie], 25% Hard [125: Brandenburg, Irvington, West Point, March Ridge], 5% Wildcard [25: Valley Station, Louisville Outskirts]; 14 OP bases/traps excluded; `0` houses blocked from safehouses) |
| **Loot / Starter Kit / Free Points** | Loot `1.0`, `StarterKit=false`, `+10` pts | B42 default (`0.6`-`0.8`, guns `1.2`), `StarterKit=false`, `0` pts | **Deployed (`2026-12-21`):** B42 loot (`0.6` Rare, `FoodLootNew=0.8`, `OtherLootNew=0.8`, `KeyLootNew=0.4`) tuned to **`RangedWeaponLootNew=0.8` + `AmmoLootNew=0.8`** (`StarterKit=false`, takes effect on next restart) |
| **Skill Recovery Journal** | *Burd's Survival Journals* | *Skill Recovery Journal* (`100%`, passives `0`) | **Deployed:** `Skill Recovery Journal` (`2503622437`, `RecoveryPercentage=100`, `RecoverPassiveSkills=0`, `RecoverRecipes=true`) |
| **Optional First Person (`ZombieBuddy`)** | Not configured | Not configured | **Deployed:** `DoLuaChecksum=false` + `AntiCheatChecksum=4` (optional client-side install; not required for others) |

## 4. Steam Collection Audit (`3849824585`) vs. Legacy Server

Collection `3849824585` (*PZ Server Mods*) contains **161 items** (**3.57 GB** total), sharing **94 items** with the legacy server's `122` items (`82` KI5 vehicles + `2` KI5 trailers/campers + `10` core UI/QoL/libs).

### 4.1 Hard Blockers (Must Remove Before Launch)

| Workshop ID | Mod | Finding | Action |
|---|---|---|---|
| `3822887316` | *Server Additions* | Hidden/private/removed (`result=9` in Steam API) — breaks anonymous `steamcmd` | Remove |
| `2884278892` | *Hayes Customs* | Hidden/private/removed (`result=9` in Steam API) — breaks anonymous `steamcmd` | Remove |
| `2840805724` | *SOTO (Simple Overhaul: Traits and Occupations)* | Author explicitly warns at top of page: broken in B42 Multiplayer | Remove |
| `3666137359` | *Rocco's Tiles* (19.9 MB) | No-op tile pack because the collection has zero map mods | Remove |
| `3746603021` | *True Ragdolls & Tripping Zombies [B42]* | Causes annoying random zombie tripping (flagged by Christiano) and conflicts with `Proper Ragdolls` (`3821280085`) | Remove |

### 4.2 Conflicts, RAM Impact & Missing Group Requests

- **Ragdoll Resolution:** Removing `3746603021` leaves only **Proper Ragdolls (`3821280085`)** (MP supported, clean).
- **Server RAM vs. Client Weight (Clothing ~980 MB + 98 KI5 Vehicles ~1.5+ GB):** Because the dedicated server runs headless (`-Djava.awt.headless=true`), 3D meshes and textures do **not** consume server GPU/VRAM — the heavy GB footprint mainly impacts **client download time, disk, and client VRAM**. On `kavure` (`-Xmx6g`), server RAM is driven by Lua item/outfit tables and active spawned vehicles (kept safe by `CarSpawnRate=3` Low and `ZombiesCountBeforeDelete=300`, matching Season 1's 85-car baseline).
- **Vanilla Cars Toggle (`2535461640` *No Vanilla Vehicles (B42)*):** Present in `3849824585` so only the 96 KI5 models spawn. Remove `2535461640` if vanilla vehicles should spawn alongside KI5.
- **Proximity Inventory (`2847184718`):** **Already included** in `3849824585` (and carried over from the legacy server).
- **Firearms Stack (`GoM - Gunz of Marz` `3722134990` + `Gunworks` `3722064198` + `Reload Your Weapons Again` `3837229266` + `Visible Magazine Reloads` `3841515530`):** Coherent December 2026 B42 MP stack replacing *Rain's Firearms*. Optional enhancement: *Hot Brass* (`3610677934`).
- **Requested Gameplay Mods Not Yet in `3849824585`:**
  - **Late-game Horde (B42 MP):** *Horde Night Blood Moon* (`3838587849`), *Horde Night Fixed B42* (`3518609649`), *Here They Come [B42.20]* (`3787895035`), or *Wandering Zombies* (`2983905789`).
  - **Async MP Sleep (B42 MP):** *True Sleep* (`3781533687`) **or** *Stay Awake Longer + MP Fast Sleep [B42]* (`3745725324`).
  - **Blind Random Spawns:** *Spawn Point Overhaul* (`3709109042`).
  - **RV Interior:** Intentionally omitted from `3849824585` (aligns with keeping survival tense).
  - **First Person (`Project Viewpoint` `3809306528` + `ZombieBuddy` `3619862853`):** Omitted; requires per-client `ZombieBuddyInstaller.exe` + Steam launch options and `DoLuaChecksum=false`.
  - **Legacy Gems Worth Reconsidering:** *Better Auto Mechanics* (`3635856965`, newer than `3387539308`), *Vehicle Repair Overhaul* (`2757712197`), *Item Condition Overlay* (`3641048285`) or *Weapon Condition Indicator B42* (`3412262177`), and *Bicycle!* (`3461415167`). *(Note: crowbar prying is already covered by `ST Additions - Pry Open` `3579640010`.)*

## Sources

- `mnemocine/services/zomboid/project-zomboid.md` and `mnemocine/services/zomboid/zomboid-control-panel.md` (kavure deployment specification)
- `kavure:/srv/data/zomboid/data/Server/pzserver.ini` and `pzserver_SandboxVars.lua` (legacy season baseline, verified 2026-12-19)
- `/home/edu/Downloads/Apocalypse 5x.cfg` (Christiano's Build 42 sandbox preset)
- Steam Web API (`GetCollectionDetails/v1`, `GetPublishedFileDetails/v1`) for `https://steamcommunity.com/sharedfiles/filedetails/?id=3849824585` (verified 2026-12-19)
- Zomboid Control Panel `v2026.12.4`: `https://github.com/fpsacha/zomboid-control-panel/blob/main/docs/install/docker.md`
- PZ Wiki: `https://pzwiki.net/wiki/Server_settings`, `https://pzwiki.net/wiki/Sandbox_settings`, `https://pzwiki.net/wiki/Sleep`
