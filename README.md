# Verlet Frontier

A 2D orbital sandbox built in **Godot 4.7.2 (GDScript)** using a direct 1:1 port of [`Ganymede-Lab/Verlet`](https://github.com/Ganymede-Lab/Verlet)'s Velocity Verlet symplectic integrator, paired with a zero-dependency **localhost Live Universe Server** (`Node.js`).

## 4 Connected Scales
1. **Galaxy Map (`M`)** — Deterministic seeded starfield with thousands of systems, live discoveries, outpost/beacon indicators, and Hyper-Warp jumping.
2. **Solar System (Velocity Verlet)** — 32-bit mini-ship, live predictive Verlet Ghost Arc, Momentum-Preserving Blink Warp (`RMB` / `Space`), Mass-Lock rings, Retrograde SAS (`R`), Time-Warp (`1/2/3`), Solar/Gas Fuel Scooping, and live orbiting Warp Beacons (`B`).
3. **Planetary Surface (`E` to land)** — Top-down 2D on-foot exploration (gravity-scaled stride) + modular planetary Outpost building (`Solar Array`, `Ore Extractor`, `Fuel Refinery`) synced to the live server.
4. **Seismic-Cycle Caves (`E` at cave entrance)** — Top-down procedural mining caverns seeded by the server's hourly `seismic_cycle_id` so ore veins and tunnels automatically refresh across the live universe.

## Quick Start

### 1. Start the Live Localhost Server (Optional — game also works offline)
```powershell
node server/server.mjs
```
Runs at `http://127.0.0.1:8787` and persists universe deltas to `server/universe_state.json`.

### 2. Run the Godot 4.7.2 Client
Open `client/project.godot` in Godot 4.7.2 and press **F5**, or run directly:
```powershell
godot --path client
```

## Controls
- **Solar System:**
  - `W` / `S` (or `Up` / `Down`): Main Thruster / Reverse RCS
  - `A` / `D` (or `Left` / `Right`): Rotate Ship
  - `R` (hold): Retrograde SAS Auto-Align (makes braking & orbit insertion effortless)
  - `Right-Click` or `Space` (hold & release): Momentum-Preserving Blink Warp (shows exit Ghost Arc!)
  - `B`: Deploy live Orbiting Warp Beacon
  - `E`: Land on planet when inside its green ring at low relative speed
  - `M`: Open / Close Galaxy Map
  - `Mouse Wheel` or `[` `]`: Smooth Zoom (ship close-up ↔ system map)
  - `1` / `2` / `3`: Time-Warp (`1x` / `3x` / `8x`)
- **Planet Surface (Top-Down):**
  - `WASD`: Walk on foot
  - `1` / `2` / `3` + `Left-Click`: Place Solar Array / Ore Extractor / Fuel Refinery
  - `E`: Launch back to orbit (at ship) or enter Seismic Cave (at cave mouth)
- **Seismic Cave:**
  - `WASD`: Explore tunnels
  - `F` or `Left-Click` (hold): Mine glowing Ferrite / Titanium / Warp Crystal veins
  - `E` (at ladder) or `Esc`: Return to surface

