---
tags: [homelab, service, zomboid, gaming, checklist]
---

# Living Hordes — Secret 30-Year Scenario (`Ciclo de Knox 30 Anos`)

> [!summary] Admin Reference (Hidden From Players)
> Deployed on **2026-12-19** to `kavure:/srv/data/zomboid/data/Server/pzserver_SandboxVars.lua` (`ScenarioVisible = false`, `11,972` bytes encoded via `ZM_ScenarioCodec.encode` and round-trip verified in Lua 5.1 against `ZM_Scenario.lua`). Activates automatically on the scheduled **05:00 BRT** restart (without interrupting active players). Regular players cannot see the timeline; they only experience emergent seasonal shifts and unexplained patterns across Knox County.

## 1. Ecological Design: 30-Year Rise → Apex → Slow Decay

Calibrated for our live map scan on `kavure` (`totalDensity = 151.436`, `741` cells, `9,923` buildings, `45` border entry points — verified `2026-12-19`, `server-console.txt:39405-39419`).

Living Hordes replaces vanilla spawning completely (`Zombies = 6`, `PopulationMultiplier = 0`) and replenishes wandering hordes from the **geographic map borders** using its auto-regulated formula (`ZM_PopulationManager.lua:102-109`, `ZM_Config.lua:666-673`):

$$\text{pressure} = \max\left(0,\; 1 - \frac{\text{pop}}{\text{POPULATION\_MAX}}\right), \qquad \text{hordes/game-hour} = \text{SpawnChance} \times \text{pressure} \times 13.9$$

With our world starting at **65% fill** (`275,613` total zombies = `129,773` building residents + `145,840` street hordes on a `424,020` initial cap), this 30-year curve ensures border arrivals outpace player kills in the early years, plateau at a peak, and gradually thin out over decades as the outside world runs dry:

| Era | In-Game Years | `PopulationPerDensity` | Map Cap (`×151.44`) | Border Replenishment | `SpawnChance` | Autumn Mega-Horde % | Summer Sprinters | Ecological Balance |
|---|---|---|---|---|---|---|---|---|
| **1a — Initial Surge** | Year 1 (days `0–364`) | `2800` | `~424k` | Spring + Autumn | `0.14` (Spr) / `0.08` (Aut) | `60%` | `2%` | Strong net growth (~700–1,100 arrivals/day in Spring at 65% fill) |
| **1b — Expansion** | Year 2 (days `365–729`) | `3200` | `~485k` | Spring + Autumn | `0.14` (Spr) / `0.08` (Aut) | `60%` | `2%` | Continues climbing faster than group kills |
| **2 — Plague Apex** | Years 3–6 (days `730–2189`) | `3500` | `~530k` | Spring + Autumn | `0.12` (Spr) / `0.06` (Aut) | `65%` | `2%` | Peak saturation and largest autumn migrating columns |
| **3 — Stabilization** | Years 7–12 (days `2190–4379`) | `2800` | `~424k` | Spring only | `0.06` | `60%` | `2%` | Replenishment roughly balances an active survivor group |
| **4 — Slow Decline** | Years 13–20 (days `4380–7299`) | `1800` | `~273k` | Spring only | `0.03` | `45%` | `1%` | Cleared towns stay quiet longer; external supply fades |
| **5a — Twilight** | Years 21–25 (days `7300–9124`) | `1100` | `~167k` | Spring only | `0.01` | `30%` | `1%` | Sparse wanderers from outside Knox County |
| **5b — Extinction** | Years 26–30 (days `9125–10950`) | `800` | `~121k` | Disabled (`false`) | `0.00` | `20%` | `1%` | No new border spawns; only remaining Knox County dead |

## 2. Annual 4-Season Rhythm & `ZombieLore` Shifts

Line 1 (`presets`, `len = 10950`, `loop = false`, `fade = 10` days, `120` calendar-aligned points from Day 0 = July 9) blends numeric Living Hordes parameters smoothly over 10 in-game days and flips `ZombieLore` at each season start (`SEASON_START = {40, 102, 242, 305}`):

| Season | Year 1 Day | `ZombieSpeed` | `SoundRadiusMult` | `Speed` & `SprinterPercentage` | `Toughness` | `ActiveOnly` | `DisableFakeDead` | `DoorOpeningPercentage` |
|---|---|---|---|---|---|---|---|---|
| **Summer** *(start)* | Day `0` (Jul 9) / `278+365y` | `0.65` | `1.00` | `4` (Random) · **`2%`** (`1%` Y13+) | `3` (Fragile) | `2` (Nocturnal) | `1` (World only) | `0%` |
| **Autumn** | Day `53+365y` (Sep 1) | `0.50` | **`1.25`** | `4` (Random) · **`1%`** | `4` (Random) | `1` (Day & Night) | `1` (World only) | **`1%`** *(unlocked doors!)* |
| **Winter** | Day `116+365y` (Nov 2) | `0.35` | `1.00` | `3` (Shamblers) · **`0%`** *(frozen)* | `1` (Tough) | `3` (Diurnal) | **`2`** *(Fake Dead ON)* | `0%` |
| **Spring** | Day `216+365y` (Feb 10) | `0.50` | `1.00` | `4` (Random) · **`1%`** | `4` (Random) | `1` (Day & Night) | `1` (World only) | `0%` |

- **Unchanged group rules year-round:** `Transmission = 2` (Saliva Only), `Strength = 2` (Normal), `Mortality = 5` (2–3 days).
- Note: `SprinterPercentage` only takes effect when `Speed = 4` (Random); setting `Speed = 3` in Winter intentionally freezes sprinters out during cold months.

## 3. Secret Event Lines (Lines 2–3 + On-Demand Blackout Wave)

| Line | Name | Type & Loop | Trigger / Schedule | Behavior |
|---|---|---|---|---|
| **Line 2** | **Pulso de Knox** | `random`, `loop = true` (`len = 45` days) | Day `22 ± 12` (`10–34` per cycle) | Randomly selects `wave`, `rally` (top-5 player POIs), or `deserted` town with random size & duration |
| **Line 3** | **Eco de Sangue** | `mega`, `loop = true` (`len = 30` days) | Day `25 ± 4`, condition `kills >= 800` in cycle | If the server kills `>= 800` zombies within the 30-day cycle, spawns a `700`-zombie mega-horde (`14` days) routing between the top-5 visited POIs |
| **Staged (On-Demand)** | **Êxodo do Apagão** | `wave`, one-shot (`len = 365`, `loop = false`) | Injected on manual blackout day (`day = <current_day>`, `fz = 2`, `len = 10`, `size = 450`, `edge = r`, `?power~eq~1`) | Parked until admin manually triggers power shutoff (`ElecShutModifier`); fires `450` border zombies over `10` days right as lights go out |

## 4. Admin Operations: Monitoring, Tweaking, Manual Blackout & Rollback

- **Inspect live progress in-game (admin only):** `Esc > Living Hordes > Scenario` shows current day, active era/season, and active events (hidden from non-admins because `ScenarioVisible = false`).
- **Inspect in server logs:** `ssh kavure 'grep "\[Scenario\]" /srv/data/zomboid/data/server-console.txt | tail -n 20'`.
- **Manual Staged Water & Power Shutoff (verified 2026-12-21):**
  - `pzserver_SandboxVars.lua` is parked at `WaterShut = 9`, `ElecShut = 9` (`Disabled`) and `WaterShutModifier = 3650`, `ElecShutModifier = 3650` (10 in-game years = `5,475` active hours; dedicated MP has no `map_sand.bin` overriding it).
  - **Phase A (Power Cut):** Read current world day `X` from `[Scenario] jour X`, set `ElecShutModifier = X + 2` (or `X`), and append `;L=w,365,0,0,g,<X+2>:1:10:450:r?power~eq~1` to `Scenario` (activates via `retouch()` on the 05:00 BRT restart).
  - **Phase B (Water Cut, 5–7 real days later):** Read current world day `Y` and set `WaterShutModifier = Y + 2` (or `Y`).
- **Tweak without wiping:** Edit the scenario string in `pzserver_SandboxVars.lua` (or in-game `Esc > Living Hordes > Scenario`). Living Hordes automatically invokes `retouch()` (`ZM_Scenario.lua:747`), preserving the current world day and keeping in-flight events running while applying the updated curve.
- **Disable cleanly without wiping:** Set `Scenario = ""` in `pzserver_SandboxVars.lua` (or clear it in-game); the mod clears `ModData("ZombieMigrationScenario")` and keeps current settings in place.
- **Important retouch rule:** Always replace the `Scenario` string directly (never save `Scenario = ""` in between), otherwise `ModData("ZombieMigrationScenario")` resets `origin` to Day 0.

## 5. Calibration Formula & Periodic Log Review

Because player count and kill velocity evolve as friends join and gear up, periodically compare the group's **average kills per in-game day ($K$)** against Living Hordes' **border replenishment rate ($R$)** (`ZM_PopulationManager.lua:102-109`):

$$R \;\text{(arrivals/in-game day)} \approx 20{,}000 \times \text{SpawnChance} \times \left(1 - \frac{\text{PopAtual}}{\text{Cap}}\right)$$

*(Assuming ~60 zombies per incoming border horde; Year 1 baseline at 65% fill = `~980/day` in Spring at `SpawnChance = 0.14`, `~560/day` in Autumn at `0.08`.)*

### Tuning Rules of Thumb

| Observed Ratio | Meaning | Recommended Adjustment |
|---|---|---|
| **$K < 0.5 \times R$** | World fills faster than the group clears (desired in Years 1–3) | Keep as-is unless FPS or combat density feels excessive; if too dense, lower `PopulationPerDensity` or `SpawnChance` |
| **$K \approx R$** | Tense equilibrium; cleared towns stay quiet for weeks until columns migrate | Ideal mid-game balance — no change needed |
| **$K > 1.5 \times R$** | Group clears faster than borders replenish (e.g., 6–10 active players) | Raise `SpawnChance` (e.g. `0.14 → 0.25`) or add player/kill-gated waves (`?players~gt~4`, `?kills~gt~1500`) via `retouch()` |

### Periodic Check-In Commands (`kavure`, Read-Only)

```bash
# Active scenario transitions, active events, and Living Hordes population logs
ssh kavure 'grep -iE "\[Scenario\]|\[ZM\].*(Initial population|Mega|Wave|Rally|Deserted)" /srv/data/zomboid/data/server-console.txt | tail -n 30'

# Live player count & PanelBridge health
ssh kavure 'head -c 400 /srv/data/zomboid/data/mod_storage/zcpb/panelbridge/pzserver/status.json.txt; echo'
```

In-game (admin only), read exact `PopAtual / Cap`, `st.kills` (total kills since scenario start), and active events from **`Esc > Living Hordes > Scenario`**.

### Calibration Log

| Real Date | In-Game Day / Season | Active Players | `PopAtual` / `Cap` | Cumulative Kills (`st.kills`) | Notes / Tweaks |
|---|---|---|---|---|---|
| `2026-12-19` | Day `0` (Summer Y1, Jul 9) | `2` (`edu`, `zepp`) | `275,613` / `424,020` (`65%`) | `0` *(scenario starts at 05:00 BRT boot)* | Baseline launch of `Ciclo de Knox 30 Anos` (`ScenarioVisible = false`) |
| `2026-12-22` | ~Day `10.24+` (Summer Y1) | `1` (`chris`) | — | — | Anti-store-spawner tuning (`11,848` bytes, all 28 sets + SandboxVars + RCON `reloadoptions`): `ZombieDensity=85`, `ResidentEntry=0`, `ResidentFloorMoves=0`, `CategoryWeightCommercial=0.4` |
| `2026-12-24` | Day `33.79` (Summer Y1) | `2` (`Oxelytrum`, `Kinzim`) | `260,944` / `424,020` (`61.5%`) | `3,122` *(~92 kills/in-game day)* | Within Year 1 Summer target (`K < 0.5 × R` once Autumn `0.08` border arrivals begin at Day 53) |

## References

- Season 2 blueprint: [`season2-blueprint.md`](season2-blueprint.md)
- Server architecture: [`project-zomboid.md`](project-zomboid.md)
- Mod source on `kavure`: `/srv/data/zomboid/pz-server/steamapps/workshop/content/108600/3691686404/mods/ZombieMigration/42/media/lua/` (`shared/ZM_ScenarioCodec.lua`, `server/ZM_Scenario.lua`, `server/ZM_PopulationManager.lua`)
