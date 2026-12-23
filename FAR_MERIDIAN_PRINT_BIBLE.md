# FAR MERIDIAN — Printable Production Bible, Feature Tiers & Sprite Art Sheet

> **Build Snapshot:** 2026-12-20 — Milestone 10.1B + Track A–D Complete (Co-op Combat, Audio T3, UI/Modal/Deck/ROCKNIX Polish & Full Security/Client Audit)  
> **Engine & Server:** Godot 4.7.2 (GDScript, GL Compatibility) + Node.js v24.19.0 Live Universe Server (SQLite WAL)  
> **Printable Tip:** For clean paper / PDF printing with page breaks & crisp tables, open `FAR_MERIDIAN_PRINT_BIBLE.html` in your browser and press **Ctrl + P** (US Letter, Portrait or Landscape).

---

## PART 1: GAME FEATURE MATURITY AUDIT (T1 / T2 / T3)

### Maturity Tier Legend
- **T1 — Intro Feature:** Core mechanic works in-game, but is early/basic and needs deeper gameplay loops, UI refinement, or expansion.
- **T2 — Feature Polish:** Full playable loop verified end-to-end; needs hand-drawn sprite replacement, balance/drop-rate tuning, or secondary polish.
- **T3 — Feature Complete:** Production-grade architecture, verified with automated tests, resilient and structurally ready for v1.0.

### 1A. Flight, Navigation & Ship Fleet

| Feature / System | Tier | Current State | What Moves It to Next Tier |
| :--- | :---: | :--- | :--- |
| **Newtonian 2D Flight & RCS Controls** | **T3** | Thrust, reverse, `Q`/`E` rotate, `A`/`D` strafe, inertial brake, Cruise `[V]`, Orbit-Hold `[O]`, L-Hold, and Steam Deck/gamepad analog flight. | Complete (minor gamepad strafe polish on Deck/Retroid). |
| **Apollo `BURN_BABY_BURN` Orbital Descent & Ascent** | **T3** | Planet-frame Verlet de-orbit (`orbital_descent.gd`), rim LZ pins + wild longitude drops, ship-ring Prograde/Retrograde chevrons, manual burn-window cue & DSKY countdown, **4-hull normalized AGC `BURN_BABY_BURN`** (verified `8/8` across Explorer/Miner/Hauler/Interceptor on TinyMoon & SuperEarth!), **Co-op WS Reentry Plasma Shock-Cone & Ascent Plume sync**, **Deck/Retroid controller chords** (`[D-Pad L/R]` LZ pick, `[A/L3]` AGC arm, `[R3]` circularize, `[LT+B]/[VIEW]` abort), low-fuel liftoff `8.0` RCS reserve, origin-continuous gravity-turn ascent & DSKY audio. | **Complete!** |
| **Blink-Warp & Interstellar Galaxy Map** | **T3** | Momentum-preserving Micro-Blink (WS-synced, Descent-locked, pre-check), Hyper-Warp fuel guard (`8F/LY`) + Fuel Range Ring, bit-exact `hasStar()` void guard, **Bayer-dithered pixel-art stars** matching `pixel_star.gdshader`, smooth cursor zoom (`0.45×–2.20×`), `[HOME]/[SHIP]/[CITADEL]` pills, `[?]` Symbol Legend, and `WarpTransitOverlay`. | **Complete!** *(Future expansion: dark miasma sectors.)* |
| **Solar System Scale & Parallax** | **T3** | Multi-tier parallax (`0.58×` static `SolarStarfield`, frustum-culled `PlanetVisualLayer` at `z=-10`), `~42,700px` grand scale, **GPU PixelJunk-style metaball & Bayer-dithered solar prominence arches (`pixel_star.gdshader`) + tapered CME plasma darts**, cinematic exposed flare heat vignette/tint/rumble, parallax-aligned Shadow Cones behind planets, and **zoom-adaptive orbit/label LOD**. | **Complete!** *(Future expansion: dark miasma / ion storms.)* |
| **Ship Classes (Explorer, Miner, Hauler, Interceptor)** | **T2** | Data-driven `ships.json` w/ `size_class` (`small`/`medium`/`capital`) & `pad_scale`, **10-layer Procreate `Frontier Explorer` (`ExplorerRenderer`)**, Progression `unlock_interceptor`, fixed Capship cargo & Interceptor mining, graphical Ship Selector `[U]`. | **T3 Checklist:** (1) Add signature Explorer/Interceptor Fabricator upgrades; (2) Drop in Procreate PNGs for Miner, Hauler & Interceptor. |
| **Citadel Carrier (Mobile Orbital Base)** | **T2** | 9-layer animated Procreate V1 (`CitadelRenderer`: live reactor, flexing canards, nav strobes) + volumetric Forward Lightbar (`[K]`), **2-ship Citadel hangar cap**, 5-day orbit/berth parking w/ TTL & tandem mooring, shuttle flight-deck glide. | **T3 Checklist:** Drop in Kevin's V2 Procreate Citadel layers. *(Future: tie Lightbar `[K]` to dark miasma regions.)* |
| **Sovereign Capital Ship & Drydock** | **T2** | Separate flagship entity, 3+ gantry Drydock slipway + airlock terminal, 6 snap-socket hardpoints (fixed salvage refund), 6 walkable co-op decks (`/api/capship/:slug`, clean bay), Citadel ↔ Capship shuttle bay transfers. | **T3 Checklist:** (1) **Flagship Scale & Physicalized 8-Berth Launch Bay:** enlarge exterior (`~260×136`, Procreate `384×208`) & interior into a grand 4-Port + 4-Starboard Launch Bay with physical parked player ships, taxi/launch animations & separate Crew Shuttle Disembarkation room (legacy `Dart Explorer`); (2) Free-space parked `(x,y,vx,vy)` persistence in `/api/capship/:slug`; (3) Slot-specialized/tiered hardpoints; (4) Procreate Capship + 6 pod PNGs. *(Future: multi-crew & alliance ownership.)* |

### 1B. Planetary Exploration, Caves & Base Building

| Feature / System | Tier | Current State | What Moves It to Next Tier |
| :--- | :---: | :--- | :--- |
| **Continental Torus Planet Maps** | **T2** | Seamless N/S/E/W torus-wrapped continents (`512×512` Moons, `1536×1536` Medium, `2560×2560` Large = 6.55M tiles), 96-chunk LRU cache, `fill_tile_window`, 5 regional archetypes w/ **biome-shifted Lush tree clusters & flora palettes, regional ground cues, Region-Entry HUD Banner & click-to-pin `[M]` custom waypoints**, Signal Relays, Survey Beacons. | **T3 Checklist (Art Only!):** Drop in hand-drawn Procreate POI sprites (Table F). |
| **On-Foot, Zephyr Chase Skiff & Ground Vehicles** | **T2** | Astronaut movement, **5-layer Procreate `Zephyr Chase` Walkable Coasting Skiff (`SkiffRenderer`)** (offloads off ship/FOB ramp, boat-like repulsor coasting & rudder drift, `[V]` releases Bow Helm so you walk freely along the open rails firing 360° while it coasts, `[E]` dismounts/boards, physical parking w/ radar & map markers, 30-unit **Skiff Saddlebag** wired into `[J]`), bio-scanner, outcrops, monoliths, persisted LZ resume. | **T3 Checklist:** Procreate Astronaut sprite (Table F); *(Future expansion: add nimble 1-person **Solo Surface Speeder** recon bike separate from the multi-crew coasting Skiff flatboat).* |
| **Underground Caves & Drillable Walls** | **T2** | Hourly server-synced `seismic_cycle_id` w/ live rollover evacuation + persisted regional `dungeon_id`, 8-light headlamp shader, vent shield damage (`-14 SHD`), Crystal Blooms, WS-synced Pulse Drill w/ **rock-fracture SFX & subterranean cavern echo ambience**, Quantum Core drops. | **T3 Checklist (Art Only!):** Drop in custom Procreate cave prop/ruin art (Table F). *(Future: Level 2 Deep Shafts.)* |
| **Planetary Outposts & Ground Fabricator** | **T2** | 10 shared structures (`buildings.json`), **12-tile local Solar power micro-grids** + conduits + Survey Beacon power check, offline ledgers w/ `tx_id` collect, Ground Fabricator Station Kits (draws from local Silo), **Wild FOB Landing Pad terminal parity** (collect + Skiff Saddlebag unload/offload), active Turrets & Shield Domes, `403` owner/NPC + `64/planet` cap guards. | **T3 Checklist (Art Only!):** Drop in Procreate building sprites (Table E). |
| **Planetary Fauna & Apex Bosses** | **T2** | 10 data-driven biome species (chunk-streamed, co-op room-host synced, **crisp Charger lane & Spitter windup telegraphs**, **WS-synced co-op Defense Turret VFX**) + 26-layer articulated **Toxic Hulk** boss w/ **HP-threshold & roar-cycle Toxic Broodling spawns**, FK scorpion tail, Sovereign Core & Capship BP drops. | **T3 Checklist (Art + Future Bosses):** Procreate sprites for 10 standard fauna (Table G) + future biome apex bosses. |

### 1C. Space Stations, Progression, Economy & Logistics

| Feature / System | Tier | Current State | What Moves It to Next Tier |
| :--- | :---: | :--- | :--- |
| **Modular Space Station Exterior** | **T2** | 14 snap-grid modules w/ strict parent rules, exterior clearance keep-out zones, BFS load-bearing salvage guard, `403` owner guards, Build Mode `[B]`, docked drag-pan, 3+ inline Drydock, free-berth priority + auto-unberth on salvage, 8h reinforcement locks, and **Post-Siege Station Shield Repair** (ore-funded, open to all non-criminal pilots; criminal/outlaw `403` blocked). | **T3 Checklist (Art Only!):** Swap in 14 Procreate module PNGs (Table C). *(Future: rating-based station service restrictions.)* |
| **Walkable Station Interiors & Docking Hubs** | **T2** | 1:1 navigable rooms, **Alliance-scalable Sub-Deck Hangar Storage (`4× piers`)**, `[S]/[M]/[L]` bay classes, **2-Stage Same-Pad Hydraulic Elevator** (`lowering -> raising`), **Physicalized Hangar Blast-Door Fly-Out**, Fleet Dispatch, BFS floor guide-lights, strictly walk-in boarding, demolished-room evacuation, `409` slot guard, `tx_id` research. | **T3 Checklist:** Replace interior icon-boxes w/ room-blended Procreate props (Table D) + deck ambience/crew life. |
| **Physicalized Cargo Manifest & Kits** | **T2** | Location-scoped `[J]` Cargo Manifest (Active Ship / **Hover-Skiff Saddlebag** / Orbiting Citadel / Station Vault), Ground Fabricator Station Kits, Orbital Fabricator bypass, immediate `save_profile(true)`, atomic SQLite `tx_id` transfers, and **1-click `TRANSFER ALL` / `KITS` / `FILL HOLD` / `CITADEL → STATION` shortcuts**. | **T3 Checklist:** (1) Wire future Capship Vault into `[J]`; (2) Procreate item icons (Table I). |
| **Frontier Charter (10-Tier Objectives)** | **T2** | 10 progressive tiers (`items.json`: Harvest → Colony → Kits → Station → Logistics → Apollo Descent → Apex Hunter → Frontier Combat → Sovereign Flagship → Commander), strict `player_name` ownership isolation (ignores NPCs/other pilots), overflow ore -> Citadel vault, `drop_rates` w/ Q-Core pity. | **T3 Checklist:** Playtest-tune drop rates & rewards across solo/co-op runs; optional narrative codex lore missions. |
| **Living NPC Factions** | **T2** | Zero-token lazy universal-clock `0.12×` growth across ~18% real-star frontier sectors (4 distinct factions, Stage 3 cap, clear-apron outposts, compliant stations, Galaxy Map emblems, faction trade premiums, PvE escorts, strict `is_npc` protection). | **T3 Checklist:** Faction-specific Procreate ship sprites (Table B), dynamic standing/diplomacy hooks, optional PvE bounties/raids. |
| **Automated Logistics Couriers** | **T2** | Zero-CPU universal-clock Bezier orbital couriers (Fuel Tankers & Ore Couriers), bit-exact multi-client sync, strict per-player ownership (`6/pilot`, `403` recall guard). | **T3 Checklist:** Procreate courier sprites (Table A); clean route-filter overview in Logistics Panel. *(Future: convoy escort/pirate interception.)* |
| **Orbital Trade Market & Blueprints** | **T1** | Trade Concourse 4-commodity market (`economy.json`, 15m deterministic windows), NPC faction premiums, Brokerage buffs, 6 Exotic Blueprints & Frontier Richness scaling. | **T2/T3 Checklist:** Dynamic supply/demand reaction, player-to-player station market orders, deeper blueprint crafting trees. |

### 1D. Combat, Multiplayer, Polish & Platforms

| Feature / System | Tier | Current State | What Moves It to Next Tier |
| :--- | :---: | :--- | :--- |
| **Space Combat, Factions & Security** | **T2** | Pulse Laser, Railgun (Newtonian recoil), Seeker Missiles, Point-Defense, Tow-Cable, Outlaw Drone (`drone_raider.png`), 3 Frontier Alien Factions + Bosses, NPC faction patrols, Security standing & patrols, and **Room-Host WS Co-op Sync** (`space_enemy_sync`/`hit`/`kill`/`shot` with shared HP & Boss assist credit/BP!). | **T3 Checklist (Art Only!):** Swap in Procreate faction ships & bosses (Table B). |
| **Dedicated Live Server & Persistence** | **T3** | Zero-dependency Node.js v24 WS/REST + SQLite WAL (`world_math.mjs`, `stations_routes.mjs`, `npc_factions.mjs`), atomic `tx_id` ledger, bit-exact `hasStar()` across ALL routes, server-authoritative bounty/standing & rate-limit guards, 50-player WS backpressure + eviction (`54K` frames/4s), `41/41` adversarial security scenarios PASS (`15/15` gnarly + `10/10` R2 + `11/11` chaos + `5/5` deep). | Automated DB backup rotation, alliance permissions, free-space Capship orbit persistence. |
| **Audio (SFX & BGM)** | **T3** | Procedural `SynthAudio` (thrusters, weapons, Apollo PDI/Contact/Reentry cues, Hulk roar/whip, `rock_fracture`/`cavern_drip` cave SFX, skiff hum), `Void Glider` BGM, **persisted SFX/BGM Volume Sliders**, **Mute-on-Unfocus**, and **Dynamic Combat / Boss Synth Tension Layer** with smooth BGM ducking. | **Complete!** |
| **Visuals & Shaders** | **T2** | Pixel Planet & Metaball Star Shader Engine (keeper!), CRT/Bloom toggles, 3/4 biome tilesets, velvety 8-light cave headlamp shader, `WorldFxHelper`. | **T3 Checklist:** Complete Procreate sprite rollout across non-planet entities; unified color-palette pass. |
| **UI, Menus & Modal Layout Polish** | **T3** | Unified `TerminalUI` retro-terminal theme, **viewport-clamped centered modals + backdrop dimmers**, scrollable Trade/Capship/Fabricator/Station modals, high-contrast 2px gamepad focus rings, `QuickBar`-safe top-left HUD clearance (`48px`), `HFlowContainer` Action Dock wrap, `720p`-safe `ProfilePanel` w/ Audio Mixer, and auto-hidden bottom docks during Descent/Modals. | **Complete!** |
| **Steam Deck / Gamepad Controls** | **T3** | 41 mapped `InputBindings` actions, Right-Stick virtual cursor on modals, dynamic gamepad glyphs, zero-`RB` layout (`Hold [LT] + L-Stick` strafe), **Apollo Descent controller chords**, and **1-command Steam Deck SSH deploy (`deploy_steamdeck.ps1`)**. | **Complete!** |
| **ROCKNIX / Retroid Pocket 6 (ARM64)** | **T2** | Native Linux `arm64` Wayland + Turnip Vulkan 1.4 launch + frustum culling (smooth flight & Toxic Hulk playtest verified!), 1-command SSH deploy (`deploy_rocknix.ps1`), viewport-clamped HUD/modals + Descent controller chords, and **fixed `--log-file` remote log capture (`dist/rocknix/FarMeridian.sh`)**. | **T3 Checklist:** Live Retroid Pocket 6 on-device smoke test of Track D HUD scaling & remote log capture. |

---

## PART 2: PROCREATE ART & EXPORT STANDARDS

Keep these rules next to your iPad so every PNG drops straight into Godot cleanly:

1. **Orientation / Facing:**
   - **All Ships, Couriers & Hover-Skiff:** Top-down view, **nose pointing RIGHT (`+X`)**, symmetrical across the horizontal center line.
   - **Space Station Exterior Modules:** Top-down square canvas; cardinal docking collars centered cleanly on the **N / S / E / W** edges so adjacent modules weld seamlessly.
   - **Outpost Buildings & Interior Props:** Top-down (or slight 3/4 top-down matching your tilesets), centered with a subtle 1–2px dark grounded shadow underneath.
   - **Fauna & Bosses:** Side or 3/4 profile facing **RIGHT (`+X`)** (matching your `Toxic_Hulk`) — Godot automatically mirrors horizontally when moving left!
2. **Canvas & Pixel Crispness:**
   - Use a **1px binary/pixel brush** (no anti-aliasing, no soft airbrush glow on pixel edges).
   - **Transparent PNG** background (never white/black fill).
   - **Outline:** 1px dark navy/charcoal outline (`#121824` to `#19212e`) so sprites pop over both deep space and bright desert/ice terrain.
   - **Multi-Layer Animated Assets** (like `Citadel` and `Toxic_Hulk`): Export every layer at the **exact same canvas dimensions** so pivots and offsets line up automatically in Godot.
3. **Recommended Resolution Multiplier:**
   - Canvas sizes below are **1× native crisp pixel-art** (or **1.5×–2× supersampled** for flagship/boss detail). Drawing at the suggested canvas size keeps pixel density consistent with your `drone_raider.png` and `Citadel` V1!

---

## PART 3: MASTER SPRITE REPLACEMENT TABLES

> **Status Key:**  
> - `HAND-DRAWN V1` = Already uses Kevin's Procreate art (optional V2 polish only).  
> - `REPLACE (AI)` = AI concept placeholder — replace with Kevin's hand-drawn art.  
> - `REPLACE (PROC)` = Currently ASCII/pixel-grid JSON or geometric shapes — replace with Kevin's hand-drawn art.

### Table A: Player Ships, Capital Ship Pods & Logistics Couriers (14 Assets)

| Done | Object / ID | Suggested Canvas (W × H px) | In-Game Size | View / Facing | Layer / Animation Notes | Status | Target Path (`client/assets/sprites/...`) |
| :---: | :--- | :---: | :---: | :--- | :--- | :---: | :--- |
| ☑ | **Frontier Explorer** (`explorer`) | `40 × 40` | `32 × 22` | Top-down, nose `+X` | **10-layer Procreate V1 DONE (`ExplorerRenderer`)** — 6 base + 4 livery layers. Legacy `Dart Explorer` preserved in `sprites.json` for Capship shuttle! | **HAND-DRAWN V1** | `ships/explorer/*.png` |
| ☐ | **Prospector Miner** (`miner`) | `48 × 48` | `30 × 30` | Top-down, nose `+X` | Industrial mining prongs at front | REPLACE (PROC) | `ships/miner.png` |
| ☐ | **Atlas Hauler** (`hauler`) | `64 × 48` | `36 × 30` | Top-down, nose `+X` | Twin side cargo pods, bulky bow | REPLACE (PROC) | `ships/hauler.png` |
| ☐ | **Viper Interceptor** (`interceptor`) | `48 × 32` | `26 × 22` | Top-down, nose `+X` | Swept combat wings, narrow profile | REPLACE (PROC) | `ships/interceptor.png` |
| ☑ | **Citadel Carrier** (`carrier`) | `128 × 96` *(V2)* | `64 × 42` | Top-down, nose `+X` | **V1 Done (9 layers incl. lightbar)**. V2: larger/deeper shading | **HAND-DRAWN V1** | `ships/citadel/*.png` |
| ☐ | **Sovereign Capital Ship** (`capship`) | `384 × 208` *(enlarged)* | `260 × 136` | Top-down, nose `+X` | Sized for **4-Port + 4-Starboard internal Launch Bay**; multi-layer ideal: `hull`, `engines`, `bay_doors`, `lights`, `bridge` | **REPLACE (AI)** | `ships/capship/hull.png` |
| ☐ | Capship Pod: **Aegis Shield Wing** (`shield_wing`) | `48 × 32` | `32 × 22` | Top-down `+X` | Bolts onto wing/bow socket; cyan emitter trim | REPLACE (PROC) | `ships/capship/mod_shield_wing.png` |
| ☐ | Capship Pod: **Broadside Rail Battery** (`rail_battery`) | `48 × 32` | `32 × 22` | Top-down `+X` | Twin rail barrels pointing forward/broadside | REPLACE (PROC) | `ships/capship/mod_rail_battery.png` |
| ☐ | Capship Pod: **Point-Defense Array** (`pd_array`) | `48 × 32` | `32 × 22` | Top-down `+X` | Compact rotary turret dome + green sensors | REPLACE (PROC) | `ships/capship/mod_pd_array.png` |
| ☐ | Capship Pod: **Fusion Thruster Nacelle** (`thruster_nacelle`) | `48 × 32` | `32 × 22` | Top-down `+X` | Rear exhaust bell + blue coolant fins | REPLACE (PROC) | `ships/capship/mod_thruster_nacelle.png` |
| ☐ | Capship Pod: **Armored Vault Pod** (`cargo_bay`) | `48 × 32` | `32 × 22` | Top-down `+X` | Ribbed gold/steel bulk cargo container | REPLACE (PROC) | `ships/capship/mod_cargo_bay.png` |
| ☐ | Capship Pod: **Mobile Refinery Core** (`refinery_core`) | `48 × 32` | `32 × 22` | Top-down `+X` | Glowing violet plasma furnace + pipes | REPLACE (PROC) | `ships/capship/mod_refinery_core.png` |
| ☐ | **Helios Fuel Tanker** (`courier_fuel`) | `32 × 32` | `18 × 18` | Top-down, nose `+X` | Automated drone w/ emerald fuel cylinders | REPLACE (PROC) | `ships/courier_fuel.png` |
| ☐ | **Mule Ore Courier** (`courier_ore`) | `32 × 32` | `18 × 18` | Top-down, nose `+X` | Automated drone w/ amber ore hopper | REPLACE (PROC) | `ships/courier_ore.png` |

---

### Table B: Enemy, Alien Faction & Security Space Ships (8 Assets)

| Done | Object / ID | Suggested Canvas (W × H px) | In-Game Size | View / Facing | Layer / Animation Notes | Status | Target Path (`client/assets/sprites/...`) |
| :---: | :--- | :---: | :---: | :--- | :--- | :---: | :--- |
| ☑ | **Outlaw Drone Raider** (`drone_raider`) | `32 × 32` | `24 × 24` | Top-down, nose `+X` | Your original hand-drawn enemy fighter! | **HAND-DRAWN V1** | `enemies/drone_raider.png` |
| ☐ | **Security Patrol Drone** (`security_patrol`) | `32 × 32` | `24 × 24` | Top-down, nose `+X` | Sleek cyan/white law-enforcement interceptor | REPLACE (PROC) | `enemies/security_patrol.png` |
| ☐ | **Vexari Raider** (`vexari_raider`) | `36 × 36` | `26 × 26` | Top-down, nose `+X` | Crimson/orange aggressive serrated silhouette | REPLACE (PROC) | `enemies/vexari_raider.png` |
| ☐ | **Vexari Dread-Corvette** *(Boss)* | `80 × 56` | `52 × 38` | Top-down, nose `+X` | Crimson torpedo bays, jagged forward mandibles | REPLACE (PROC) | `enemies/vexari_boss.png` |
| ☐ | **Kethril Drone** (`kethril_drone`) | `36 × 36` | `26 × 26` | Top-down, nose `+X` | Violet/cyan crystalline organic hive craft | REPLACE (PROC) | `enemies/kethril_drone.png` |
| ☐ | **Kethril Arch-Cruiser** *(Boss)* | `80 × 56` | `54 × 40` | Top-down, nose `+X` | Faceted crystal ring cruiser w/ glowing core | REPLACE (PROC) | `enemies/kethril_boss.png` |
| ☐ | **Aurelian Lancer** (`aurelian_lancer`) | `36 × 36` | `26 × 26` | Top-down, nose `+X` | Gold/ivory armored needle fighter | REPLACE (PROC) | `enemies/aurelian_lancer.png` |
| ☐ | **Aurelian Siege Frigate** *(Boss)* | `88 × 56` | `56 × 38` | Top-down, nose `+X` | Heavy gilded railgun prow, armored plating | REPLACE (PROC) | `enemies/aurelian_boss.png` |

---

### Table C: Space Station Exterior Modules (14 Assets — Snap Grid 36×36 px)

> **Design Note:** Draw all 14 on a **`48 × 48` px** square canvas (or `64 × 64` for higher detail). Keep pressurized airlock collars centered vertically (`Y = 24`) on left/right edges and horizontally (`X = 24`) on top/bottom edges so rotated modules snap together flush!

| Done | Module / ID | Suggested Canvas (W × H px) | Sockets | Visual Identity & Accents | Status | Target Path (`client/assets/sprites/station/...`) |
| :---: | :--- | :---: | :---: | :--- | :---: | :--- |
| ☐ | **Station Core Hub** (`core_hub`) | `48 × 48` | N/S/E/W | Central octagonal command core, cyan holo-dome | REPLACE (PROC) | `station/core_hub.png` |
| ☐ | **Pressurized Corridor** (`corridor`) | `48 × 48` | E/W | Straight horizontal bulkhead tube w/ cyan ribs | REPLACE (PROC) | `station/corridor.png` |
| ☐ | **Quad Junction Hub** (`cross_hub`) | `48 × 48` | N/S/E/W | 4-way armored atrium intersection | REPLACE (PROC) | `station/cross_hub.png` |
| ☐ | **Orbital Solar Wing** (`solar_wing`) | `48 × 48` | E/W | Central spine + copper/amber photovoltaic wings N & S | REPLACE (PROC) | `station/solar_wing.png` |
| ☐ | **Shuttle Docking Pier** (`docking_pier`) | `48 × 48` | W (throat E) | Open recessed landing throat + green approach lights | REPLACE (PROC) | `station/docking_pier.png` |
| ☐ | **Citadel Capital Berth** (`citadel_berth`) | `48 × 48` | W (arm E) | Heavy twin clamp umbilical arms + gold/cyan beacons | REPLACE (PROC) | `station/citadel_berth.png` |
| ☐ | **Capital Drydock Gantry** (`capship_drydock`) | `48 × 48` | E/W (chains 3+) | Heavy violet/amber scaffold rails that tile linearly | REPLACE (PROC) | `station/capship_drydock.png` |
| ☐ | **Orbital Cargo Vault** (`orbital_vault`) | `48 × 48` | E/W | Reinforced yellow/gold bulk mineral silos | REPLACE (PROC) | `station/orbital_vault.png` |
| ☐ | **Cryo Fuel Depot** (`fuel_depot`) | `48 × 48` | E/W | Emerald/cyan pressurized spherical fuel tanks | REPLACE (PROC) | `station/fuel_depot.png` |
| ☐ | **Orbital Fabricator Bay** (`fabricator_bay`) | `48 × 48` | E/W | Violet foundry bay w/ warm orange forge skylight | REPLACE (PROC) | `station/fabricator_bay.png` |
| ☐ | **Orbital Trade Concourse** (`trade_concourse`) | `48 × 48` | W (terminal) | Wide gilded promenade dome w/ glowing emerald market ring | REPLACE (PROC) | `station/trade_concourse.png` |
| ☐ | **Habitat & Crew Deck** (`hab_module`) | `48 × 48` | W (terminal) | Bioluminescent green dome windows + warm interior lights | REPLACE (PROC) | `station/hab_module.png` |
| ☐ | **Quantum Jump Gate** (`jump_gate`) | `48 × 48` | W (ring E) | Open violet/cyan energy ring (optional animated glow frame) | REPLACE (PROC) | `station/jump_gate.png` |
| ☐ | **Security & Sensor Spire** (`security_spire`) | `48 × 48` | W (dish E) | Red/cyan radar array + defensive point-defense emitter | REPLACE (PROC) | `station/security_spire.png` |

---

### Table D: Space Station & Capship Interior Props (12 Assets)

> **Design Note:** Currently drawn as flat geometric boxes with Unicode icons. Replacing these with `48 × 48` top-down props will make every room feel lived-in and blended into the deck!

| Done | Interior Prop / ID | Suggested Canvas (W × H px) | Room(s) Used In | Visual Identity | Status | Target Path (`client/assets/sprites/interior/...`) |
| :---: | :--- | :---: | :--- | :--- | :---: | :--- |
| ☐ | **Solar Power Inverter** (`solar_inverter`) | `48 × 48` | Solar Walkway, Cryo | Copper transformer coils + pulsing amber capacitor banks | REPLACE (PROC) | `interior/solar_inverter.png` |
| ☐ | **Bulkhead Shield Emitter** (`shield_emitter`) | `48 × 48` | Bridge, Docks, Gate, Ops | Heavy armored projector pylon + red/cyan field ring | REPLACE (PROC) | `interior/shield_emitter.png` |
| ☐ | **Commodity Brokerage Desk** (`trade_ticker`) | `48 × 48` | Trade Promenade | Curved gold terminal desk + holographic market graph | REPLACE (PROC) | `interior/trade_ticker.png` |
| ☐ | **Quantum Research Core** (`research_core`) | `48 × 48` | Bridge, Fab, Gate, Ops | Glass containment cylinder + floating blue data core | REPLACE (PROC) | `interior/research_core.png` |
| ☐ | **Deep-Space Interferometer** (`deep_scanner_node`) | `48 × 48` | Bridge, Fab, Gate, Ops | Star-chart holo table + violet sensor dishes | REPLACE (PROC) | `interior/deep_scanner_node.png` |
| ☐ | **Nano-Assembly Lathe** (`fabricator_lathe`) | `48 × 48` | Docks, Vault, Cryo, Fab | Robotic 3D-printer gantry arm + glowing weld bed | REPLACE (PROC) | `interior/fabricator_lathe.png` |
| ☐ | **Zero-G Crew Lounge** (`crew_lounge`) | `48 × 48` | Corridors, Atrium, Hab, Trade | Curved sofa booths, low table, warm espresso/ambient lamp | REPLACE (PROC) | `interior/crew_lounge.png` |
| ☐ | **Hydroponics Bio-Pod** (`hydroponics_bay`) | `48 × 48` | Corridors, Atrium, Hab, Trade | Illuminated glass planter beds w/ lush green alien crops | REPLACE (PROC) | `interior/hydroponics_bay.png` |
| ☐ | **Command Bridge Holo-Table** | `64 × 48` | Command Bridge / Capship | Central tactical star-system projection desk | REPLACE (PROC) | `interior/bridge_console.png` |
| ☐ | **Airlock Boarding Terminal** | `32 × 32` | Docking Bay / Airlocks | Glowing green airlock control kiosk | REPLACE (PROC) | `interior/airlock_terminal.png` |
| ☐ | **Research Wing Console** | `32 × 32` | Ops / Trade / Fab / Gate | Dual-monitor terminal kiosk (tinted per wing) | REPLACE (PROC) | `interior/research_terminal.png` |
| ☐ | **Deck Bulkhead Door (Open/Closed)** | `48 × 24` | All room thresholds | Heavy sci-fi sliding pressure door (2 frames) | REPLACE (PROC) | `interior/bulkhead_door.png` |

---

### Table E: Planetary Outpost Buildings (10 Assets — 44×44 px Tile Footprint)

| Done | Building / ID | Suggested Canvas (W × H px) | In-Game Size | Layer / Animation Notes | Status | Target Path (`client/assets/sprites/buildings/...`) |
| :---: | :--- | :---: | :---: | :--- | :---: | :--- |
| ☐ | **Solar Array** (`solar_array`) | `48 × 48` | `44 × 44` | Angled blue photovoltaic panels on metallic frame | REPLACE (PROC) | `buildings/solar_array.png` |
| ☐ | **Ore Extractor** (`ore_extractor`) | `48 × 48` | `44 × 44` | Heavy orange drill rig w/ hopper (optional 2-frame drill bob) | REPLACE (PROC) | `buildings/ore_extractor.png` |
| ☐ | **Fuel Refinery** (`fuel_refinery`) | `48 × 48` | `44 × 44` | Emerald chemical tanks, pipes & vent stack | REPLACE (PROC) | `buildings/fuel_refinery.png` |
| ☐ | **Storage Silo** (`storage_silo`) | `48 × 48` | `44 × 44` | Quad cylindrical yellow/steel ore silos | REPLACE (PROC) | `buildings/storage_silo.png` |
| ☐ | **Orbital Warp Relay** (`warp_relay`) | `48 × 48` | `44 × 44` | Tall violet/cyan parabolic spire dish | REPLACE (PROC) | `buildings/warp_relay.png` |
| ☐ | **Shield Dome** (`shield_dome`) | `48 × 48` | `44 × 44` | Central cyan dome emitter pedestal (energy bubble stays shader/draw) | REPLACE (PROC) | `buildings/shield_dome.png` |
| ☐ | **Defense Turret** (`defense_turret`) | `48 × 48` | `44 × 44` | **2 layers:** `base.png` (stationary) + `barrel.png` (rotates `+X`!) | REPLACE (PROC) | `buildings/defense_turret_base.png` + `_barrel.png` |
| ☐ | **Wild FOB Landing Pad** (`fob_pad`) | `64 × 64` | `56 × 56` | Reinforced octagonal pad w/ teal H-markings & corner beacons | REPLACE (PROC) | `buildings/fob_pad.png` |
| ☐ | **Planetary Survey Beacon** (`survey_beacon`) | `48 × 48` | `44 × 44` | Tripod telemetry mast w/ rotating cyan radar bar | REPLACE (PROC) | `buildings/survey_beacon.png` |
| ☐ | **Ground Fabricator** (`ground_fabricator`) | `48 × 48` | `44 × 44` | Violet-accented prefab assembly pad + gantry cranes + console | REPLACE (PROC) | `buildings/ground_fabricator.png` |

---

### Table F: On-Foot Character, Vehicles & Surface / Cave POIs (14 Assets)

| Done | Object / ID | Suggested Canvas (W × H px) | In-Game Size | View / Facing | Layer / Animation Notes | Status | Target Path (`client/assets/sprites/...`) |
| :---: | :--- | :---: | :---: | :--- | :--- | :---: | :--- |
| ☐ | **Explorer Astronaut** (`astronaut`) | `48 × 64` *(3–3.5 heads tall)* | `~26 × 34` | 3/4 top-down / upright | **Articulated multi-layer rig:** separate `torso`, `hips`, `legs`, `bicep`, `forearm`, `hand`, `helmet/visor` layers (leaves open modular armor upgrades later!) | REPLACE (PROC) | `world/astronaut/*.png` |
| ☑ | **Zephyr Chase Skiff** (`hover_skiff`) | `50 × 30` | `64 × 38` | Top-down, nose `+X` | **5-layer Procreate V1 DONE (`SkiffRenderer`)** — 3 base + 2 `Sand Frontier` livery layers; walkable open coasting combat deck! | **HAND-DRAWN V1** | `vehicles/zephyr_chase/*.png` |
| ☐ | **Solo Surface Speeder** (`surface_speeder`) *(Future)* | `48 × 32` | `42 × 26` | Top-down, nose `+X` | Nimble 1-person fast recon bike (tight arcade steering, companion to the boat-coasting Zephyr Chase skiff) | REPLACE (PROC) | `vehicles/surface_speeder.png` |
| ☐ | **Colony Command Terminal** | `32 × 32` | `28 × 28` | Top-down / 3/4 | Glowing cyan outpost hub kiosk near landing pad | REPLACE (PROC) | `world/colony_terminal.png` |
| ☐ | **Cave Entrance Shaft** | `64 × 64` | `56 × 56` | Top-down / 3/4 | Rocky subterranean fissure w/ glowing ladder/beacon | REPLACE (PROC) | `world/cave_entrance.png` |
| ☐ | **Ancient Monolith Relic** | `48 × 64` | `44 × 56` | 3/4 upright | Floating/carved obsidian obelisk w/ violet runes | REPLACE (PROC) | `world/monolith.png` |
| ☐ | **Signal Triangulation Tower** | `48 × 64` | `44 × 56` | 3/4 upright | Weathered frontier comm-spire w/ blinking amber light | REPLACE (PROC) | `world/signal_tower.png` |
| ☐ | **Apex Downed Ship Wreck** | `96 × 64` | `84 × 56` | Top-down / 3/4 | Crashed derelict hull guarded by Toxic Hulk boss | REPLACE (PROC) | `world/downed_wreck.png` |
| ☐ | **Wild Iron Outcrop** | `32 × 32` | `28 × 28` | Top-down / 3/4 | Rust-grey metallic ore boulders | REPLACE (PROC) | `world/outcrop_iron.png` |
| ☐ | **Wild Titanium Outcrop** | `32 × 32` | `28 × 28` | Top-down / 3/4 | Pale steel-blue angular ore cluster | REPLACE (PROC) | `world/outcrop_titanium.png` |
| ☐ | **Wild Crystal Outcrop** | `32 × 32` | `28 × 28` | Top-down / 3/4 | Glowing violet/magenta crystal spires | REPLACE (PROC) | `world/outcrop_crystal.png` |
| ☐ | **Cave Ore / Crystal Vein** | `32 × 32` | `32 × 32` | Top-down | Glowing wall-embedded ore deposit (Fe/Ti/Cry variants) | REPLACE (PROC) | `world/cave_vein.png` |
| ☐ | **Cave Ancient Ruins Chest/Altar** | `48 × 48` | `40 × 40` | Top-down / 3/4 | Alien pedestal holding Quantum Cores & loot | REPLACE (PROC) | `world/cave_ruin.png` |
| ☐ | **Cracked Drillable Rock Wall** | `48 × 48` | `44 × 44` | Top-down | Fractured cliff seam signaling Pulse Drill `[X]` breach | REPLACE (PROC) | `world/drillable_wall.png` |

---

### Table G: Planetary Fauna & Apex Bosses (11 Assets)

> **Facing:** Side or 3/4 profile facing **RIGHT (`+X`)**, matching your `Toxic_Hulk`. Even a single clean sprite works great (Godot adds procedural walk bob, recoil & flip); 2–4 frame walk/attack sheets or segmented layers make them shine!

| Done | Species / ID | Biome | Archetype | Suggested Canvas (W × H px) | In-Game Size | Notes | Status | Target Path (`client/assets/sprites/enemies/...`) |
| :---: | :--- | :--- | :--- | :---: | :---: | :--- | :---: | :--- |
| ☐ | **Sand Stalker** (`sand_stalker`) | Rocky / Desert | Skitter | `32 × 32` | `26 × 26` | Fast ochre/sandy arachnid-lizard | REPLACE (PROC) | `enemies/sand_stalker.png` |
| ☐ | **Canyon Goliath** (`canyon_goliath`) | Rocky / Desert | Charger | `48 × 48` | `40 × 40` | Heavy rust-plated armored charging beast | REPLACE (PROC) | `enemies/canyon_goliath.png` |
| ☐ | **Thorn Strider** (`thorn_strider`) | Lush | Skitter | `32 × 32` | `26 × 26` | Agile emerald barbed mantis/hopper | REPLACE (PROC) | `enemies/thorn_strider.png` |
| ☐ | **Spore Spitter** (`spore_spitter`) | Lush | Spitter | `40 × 40` | `32 × 32` | Bulbous lime-green acid plant-crawler | REPLACE (PROC) | `enemies/spore_spitter.png` |
| ☐ | **Frost Crawler** (`frost_crawler`) | Ice | Skitter | `32 × 32` | `26 × 26` | Pale cyan chitinous ice-crab | REPLACE (PROC) | `enemies/frost_crawler.png` |
| ☐ | **Cryo Mite** (`cryo_mite`) | Ice | Spitter | `40 × 40` | `32 × 32` | Translucent frost-blue darting spitter | REPLACE (PROC) | `enemies/cryo_mite.png` |
| ☐ | **Cinder Beetle** (`cinder_beetle`) | Volcanic | Charger | `48 × 48` | `40 × 40` | Magma-cracked obsidian rhino beetle | REPLACE (PROC) | `enemies/cinder_beetle.png` |
| ☐ | **Pyro Wyrm** (`pyro_wyrm`) | Volcanic | Spitter | `48 × 40` | `36 × 32` | Coiled amber/lava fire-spitting serpent | REPLACE (PROC) | `enemies/pyro_wyrm.png` |
| ☐ | **Prism Beetle** (`prism_beetle`) | Crystal | Skitter | `32 × 32` | `26 × 26` | Faceted amethyst/violet crystal scarab | REPLACE (PROC) | `enemies/prism_beetle.png` |
| ☐ | **Resonance Sentinel** (`resonance_sentinel`) | Crystal | Guardian | `48 × 48` | `42 × 42` | Floating pink/violet crystalline construct | REPLACE (PROC) | `enemies/resonance_sentinel.png` |
| ☑ | **Toxic Hulk** (`toxic_hulk`) | Apex Boss | Boss | `128 × 96` | `96 × 72` | **26-layer articulated rig DONE!** | **HAND-DRAWN V1** | `enemies/toxic_hulk/Toxic_Hulk-*.png` |

---

### Table H: Space Environment Props & Salvage (8 Assets)

| Done | Object / ID | Suggested Canvas (W × H px) | In-Game Size | Notes | Status | Target Path (`client/assets/sprites/space/...`) |
| :---: | :--- | :---: | :---: | :--- | :---: | :--- |
| ☐ | **Iron Asteroid (Small / Med / Large)** | `32×32`, `48×48`, `64×64` | `24`–`56 px` | Cratered grey/rust rocky chunks (3 variants) | REPLACE (PROC) | `space/asteroid_iron_1..3.png` |
| ☐ | **Titanium Asteroid (Small / Med / Large)** | `32×32`, `48×48`, `64×64` | `24`–`56 px` | Angular pale steel-blue veined asteroids (3 variants) | REPLACE (PROC) | `space/asteroid_ti_1..3.png` |
| ☐ | **Crystal Asteroid (Small / Med / Large)** | `32×32`, `48×48`, `64×64` | `24`–`56 px` | Dark rock pierced by glowing violet crystal shards | REPLACE (PROC) | `space/asteroid_cry_1..3.png` |
| ☐ | **Warp Beacon** (`warp_beacon`) | `32 × 32` | `22 × 22` | Compact cyan/gold tri-antenna orbital buoy | REPLACE (PROC) | `space/warp_beacon.png` |
| ☐ | **Drifting Salvage Wreck (Scout)** | `48 × 32` | `38 × 26` | Broken blackened scout hull w/ faint sparks | REPLACE (PROC) | `space/wreck_scout.png` |
| ☐ | **Drifting Salvage Wreck (Freighter)** | `64 × 48` | `52 × 36` | Cracked hauler midsection + exposed ribs | REPLACE (PROC) | `space/wreck_freighter.png` |
| ☐ | **Drifting Salvage Wreck (Warship)** | `80 × 48` | `64 × 38` | Shattered frontier frigate hull | REPLACE (PROC) | `space/wreck_warship.png` |
| ☐ | **Towable Salvage Cargo Pod** | `24 × 24` | `18 × 18` | Hexagonal glowing yellow/cyan recovery pod | REPLACE (PROC) | `space/salvage_pod.png` |

---

### Table I: Inventory, Cargo Manifest & HUD Icons (12 Assets — `32 × 32` px)

| Done | Icon / Item ID | Suggested Canvas (W × H px) | Color Theme | Notes | Status | Target Path (`client/assets/sprites/icons/...`) |
| :---: | :--- | :---: | :--- | :--- | :---: | :--- |
| ☐ | **Iron Ore** (`iron`) | `32 × 32` | Rust / Steel | Chunky raw iron ore nugget | REPLACE (PROC) | `icons/ore_iron.png` |
| ☐ | **Titanium Ore** (`titanium`) | `32 × 32` | Pale Blue / Silver | Refined angular titanium ingot/shard | REPLACE (PROC) | `icons/ore_titanium.png` |
| ☐ | **Crystal Ore** (`crystal`) | `32 × 32` | Neon Violet | Glowing faceted crystal cluster | REPLACE (PROC) | `icons/ore_crystal.png` |
| ☐ | **Quantum Core** (`quantum_core`) | `32 × 32` | Violet / Cyan | Suspended energy orb inside dark geometric cage | REPLACE (PROC) | `icons/item_quantum_core.png` |
| ☐ | **Station Core Kit** (`station_core_kit`) | `32 × 32` | Cyan / White | Compact folded station core crate w/ holo-seal | REPLACE (PROC) | `icons/item_station_core_kit.png` |
| ☐ | **Station Frame Kit** (`station_module_kit`) | `32 × 32` | Emerald / Steel | Bundled modular orbital truss crate | REPLACE (PROC) | `icons/item_station_module_kit.png` |
| ☐ | **Capship Blueprint Fragment** | `32 × 32` | Violet / Gold | Glowing schematic data-chip (collectible piece) | REPLACE (PROC) | `icons/item_capship_bp.png` |
| ☐ | **Vexari Overdrive Blueprint** | `32 × 32` | Crimson | Alien tech schematic chip (Vexari) | REPLACE (PROC) | `icons/bp_vexari.png` |
| ☐ | **Kethril Phase Matrix Blueprint** | `32 × 32` | Violet / Cyan | Alien tech schematic chip (Kethril) | REPLACE (PROC) | `icons/bp_kethril.png` |
| ☐ | **Aurelian Siege Rail Blueprint** | `32 × 32` | Gold | Alien tech schematic chip (Aurelian) | REPLACE (PROC) | `icons/bp_aurelian.png` |
| ☐ | **Fuel Cell / Plasma Canister** | `32 × 32` | Cyan / Green | Pressurized fuel cylinder icon | REPLACE (PROC) | `icons/fuel_cell.png` |
| ☐ | **Frontier Credits (`Cr`)** | `32 × 32` | Gold | Crisp hexagonal credit chit icon | REPLACE (PROC) | `icons/credits.png` |

> **Keep As-Is (No Replacement Needed Unless Desired Later):**  
> - **Planets & Moons:** Powered by your procedural **Pixel Planet Shader Engine** (already looks awesome and generates infinite biome variety!).  
> - **Planetary Terrain & Cave Tilesets:** Currently using the imported sprite packs (`client/assets/tilesets/`). Replace only if you later want 100% bespoke ground tiles.

---

## PART 4: SUIT ARCHETYPES & TECH-CASTING (FUTURE RPG LOADOUTS)

> **Design Pillar — Clarke's Third Law ("Sufficiently Advanced Tech Feels Like Magic"):**  
> Rather than traditional fantasy magic, melee, and ranged classes, Far Meridian builds character progression around **swappable Suit Rig Archetypes** powered by Quantum Cores, Kethril Phase Matrices, Verlet gravity manipulators, and hard-light emitters. Archetypes are **loadout-swappable** (zero permanent character lock-in) and layer directly onto the `48 × 64` articulated astronaut rig (`Joints.png` + `Armor_Markers.png` 1-pixel marker pipeline).

| Archetype / Build | Visual Silhouette & Armor Style | Core Role | Signature Tech-Casting Kit |
| :--- | :--- | :--- | :--- |
| **Phase-Scribe / Conduit** *(Tech-Warlock)* | Hooded desert/void **dust cloak & poncho** over sleek cobalt-visor exo-frame, floating Kethril holo-prism over shoulder | **Mid-Range Beam & Field Controller** *(Destiny Warlock energy)* | **(1) Arc / Phase Beam:** continuous channeled beam that forks between nearby fauna/hostiles; **(2) Verlet Singularity Well:** gravity pulse that pulls enemies & bends incoming projectiles; **(3) Personal Blink-Step:** short-range phase-dash leaving an electric afterimage. |
| **Kinetic-Templar / Arc-Blade** *(Tech Spellsword)* | **Over-teched armored exo-frame** — bolted ceramic shoulder/shin plates, glowing forearm capacitor coils, hard-light glaive/gauntlet emitters | **Close-Quarters Bruiser & Breacher** | **(1) Hard-Light Cleave:** sweeping plasma-blade arc that carves fauna & fractures soft cave rock; **(2) Aegis Pulse Parry:** directional hard-light barrier reflecting acid/blaster fire; **(3) EVA Thruster-Slam:** short-burn shoulder-jet dash + kinetic shockwave. |
| **Frontier Artificer / Scout** *(Classic Explorer)* | Classic **armored EVA flight suit** + twin-pod modular utility backpack & visor optics | **Ranged Marksman & Tactical Support** | **(1) Pulse / Arc Scatter Mastery:** overcharged blaster cycling & extended cooling; **(2) Pocket Hover-Drone / Micro-Turret:** deployable flanker drawing local battery; **(3) Bio-Scan Weakpoint Mark:** highlights crit targets & boosts squad damage. |

> **Sprite & Rig Integration Path (`48 × 64` px):**  
> - **Base Rig:** Shared articulated mannequin (`Torso`, `Hips`, `Head`, `Upper/Lower Arms`, `Hands`, `Thighs/Calves/Feet`) driven by exact 1-pixel RGB pivot markers in `Joints.png`.  
> - **Archetype Cosmetics & Armor Sockets:** Drawn in matching `48 × 64` Procreate canvas and anchored to 1-pixel markers in `Armor_Markers.png` (`Cloak_Collar`, `Cloak_Hem_Verlet`, `Shoulder_L/R`, `Forearm_Emitter`, `Backpack_Pod`) — allowing the Phase-Scribe's cloak hem to sway dynamically via a 3-node **Verlet cloth chain** while walking or riding the Zephyr Chase skiff, and leaving room for an expandable roster of future suit classes!
> - **Future Phase-Matter Synthesis Table & Cube Spell Crafting (Phase-Scribe):** A physical sci-fi workbench (Station Interior / Outpost / Capship — Far Meridian's answer to an enchanting table) where pilots program their floating **Kethril Cube** across two fundamental schools + hybrid combos:
>   - **Dark Energy (Flux / Phase):** Channeled beams, arc forks, shield-siphon fields, and **Blink-Step** phase dashes.
>   - **Dark Matter (Mass / Gravity):** Localized mass-spikes, **Verlet Singularity Wells**, dense matter-armor shells, and heavy **Grav-Slam** shockwaves — allowing Scribes to break out of the "glass cannon" mold into close-quarters brute-force **Blink-Step + Grav-Slam** brawler builds!
>   - **Hard-Light Weapons & Shields:** Use a 2-layer `Hardware Frame + Solid White Mask` pipeline driven by pixel-snapped Godot shaders.
> - **Dark Miasma Regions & Story Tie-In (Future Endgame Arc):** Pitch-black Dark Energy / Dark Matter miasma sectors (pierced by the **Citadel Carrier Lightbar `[K]`**) are home to alien orders wielding these exact Phase-Casting, Dark-Matter, Hard-Light, and pure-melee combat styles — letting players discover the universe's deeper lore by venturing into the miasma, surviving alien class-wielders, and reverse-engineering their tech at the **Phase-Matter Synthesis Table**.
> - **3-Tier Living Base Hub Vision (No "Set & Forget" Bases):**
>   - **Planetary Compound *(Expedition Staging Hub)*:** Built intentionally around rare planetary resources, deep caves, or Dark Miasma pockets — grows into solo/alliance compounds where players actually spend time gearing up, tuning Phase-Cubes, swapping armor rigs, and prepping vehicles before expeditions.
>   - **Orbital Space Station *(Regional Fleet & Alliance Hub)*:** Rewarding, active interior customization (hangars, trade, drydock, labs) balanced between accessibility and meaningful depth — never prohibitively grindy and never a passive stat box.
>   - **Citadel / Sovereign Capship *(Mobile Strike Flagship)*:** Brings forward hangar & expedition staging power to uncharted space and Dark Miasma frontiers.
> - **Late-Stage UI/UX & Friendly Language Overhaul:** Current sim-jargon (`BURN_BABY_BURN`, `PDI`, `L-PTS`, dense telemetry abbreviations) and flat HUD boxes are temporary functional scaffolding. Once the 32-bit UI sprite kit (9-slice frames, segmented bars, `16×16` pixel icons, pixel font) is chosen/drawn, execute one unified **32-bit UI/UX + plain-English player-friendly language pass** alongside expanded RPG/sandbox inventory depth.

---

## PART 5: PRE-PUBLIC-MULTIPLAYER TRUST-BOUNDARY & SERVER-AUTHORITY ROADMAP

> **Core Security Rule ("Never Trust Client Files"):** Local saves (`user://profiles/*.json`) and `client/data/*.json` are always player-editable. Rather than fighting client-side DRM/obfuscation, multiplayer integrity is enforced at the **Live Universe Server trust boundary**.
> - **Implemented Now (Quick Wins #1 & #2):**
>   - **Opaque `session_token` Auth (`POST /api/auth/session` + `Authorization: Bearer`):** Cryptographic 32-byte tokens stored hashed (`SHA-256`) on the server and persisted per-server on the client; locks token-bound pilots against REST & WS impersonation (`401`) and supports `STRICT_AUTH=1` for public servers.
>   - **SHA-256 `client/data/*.json` Catalog Digest Handshake (`X-Catalog-Digest` + WS `join`):** Bit-exact LF-normalized SHA-256 digest across all 19 gameplay-critical JSON catalogs; mismatched or tampered clients are rejected with `426 Upgrade Required` (and `STRICT_CATALOG=1` enforces it on public servers).
> - **Day-1 Rule for Upcoming Systems (RPG Classes, Phase-Cube Crafting, Dark Miasma Drops):** Never store new progression/crafting currencies or items in client-writable `POST /api/player/:pid` blobs — route all new progression through server-authoritative intent endpoints backed by SQLite `tx_id`.
> - **Staged Pre-Public Migration Order:**
>   1. **Stage 1 — Server-Canonical Login:** Hydrate online profiles from `GET /api/player/me` on login (stop local disk overwriting live server balances; stop `fetch_system()` auto-uploading offline `system_deltas`).
>   2. **Stage 2 — Authoritative Economy & Crafting:** Move `/api/trade`, `/api/fabricate`, `/api/charter/claim`, `outposts/collect`, and `events/claim-wreck` credit/item payouts 100% server-side.
>   3. **Stage 3 — Authoritative Construction & Capships:** Enforce canonical JSON costs server-side for outposts, stations, logistics, and granular Capship actions.
>   4. **Stage 4 — Harvesting & Movement Envelopes:** Validate WS max speed (`ships.json` + `flight_tuning.json`), blink cooldowns, and mining/drilling proximity server-side.
>   5. **Stage 5 — Combat Arbitration:** Move PvP hit/cooldown confirmation and on-demand room AI loops (`0` idle CPU) onto the server, retiring client-asserted `/security/report`.

---

## PART 6: RETROID POCKET 6 / ROCKNIX (LINUX ARM64) TESTING CHECKLIST

Running **ROCKNIX** on your **Retroid Pocket 6** means Far Meridian runs natively as a **Linux `arm64` (`aarch64`)** port (no Android SDK/APK needed!):

- ☑ **1. Copy Port to SD Card:** Automated via 1-command SSH deploy (`deploy_rocknix.cmd`) into `/storage/roms/ports/`.
- ☑ **2. Launch from EmulationStation:** Verified launching cleanly from Ports via native Wayland + Turnip Vulkan 1.4.
- ☑ **3. GPU / Renderer Check:** Verified smooth flight & Toxic Hulk combat after frustum culling + Vulkan 1.4 switch.
- ☑ **4. Gamepad Controls Verification:** Verified left-stick flight/walk, scatter blaster combat, and zero-`RB` layout.
- ☑ **5. Live Universe Server Connection:** Verified live connection over LAN/Tailscale on port `8787`.
- ☑ **6. 16:9 Handheld HUD Scale, Chords & Log Capture Pass:** Viewport-clamped HUD/modals, Apollo Descent controller chords, and `--log-file` log capture shipped in Track D (`dist/rocknix/FarMeridian.sh` + `deploy_steamdeck.ps1`). Ready for on-device Retroid smoke test!

---
*Total Tracked Art Assets: **103 objects** (`5 Hand-Drawn V1 Done` • `1 AI Hull to Replace` • `97 Procedural/Placeholder Assets to Replace`)*
