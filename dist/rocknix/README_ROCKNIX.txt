======================================================================
  FAR MERIDIAN — ROCKNIX / RETROID POCKET 6 BUILD (LINUX ARM64)
  Snapshot: Milestone 10.1 (Cargo Manifest, Ground Fab & Frontier Charter)
======================================================================

QUICK INSTALL ON ROCKNIX (SD CARD OR SFTP/SMB)
----------------------------------------------------------------------
1. Extract `FarMeridian_ROCKNIX_ARM64.zip`.
2. Copy BOTH of these into `/storage/roms/ports/` on your ROCKNIX SD card:
     - `FarMeridian.sh`
     - `far_meridian/`   (contains `FarMeridian.arm64`)
3. On your Retroid Pocket 6 in EmulationStation:
     Press [START] -> Game Settings -> Update Games Lists
4. Open the **Ports** system and launch **FarMeridian**!
   - Saves & settings are stored inside `/storage/roms/ports/far_meridian/savedata/`
     so they survive ROCKNIX OS updates.
   - Launch log is saved to `/storage/roms/ports/far_meridian/far_meridian.log`
     if we ever need to inspect anything!

CONNECTING TO YOUR LIVE CO-OP SERVER (ZERO KEYBOARD NEEDED!)
----------------------------------------------------------------------
- Boots directly into Handheld Mode (gamepad glyphs + fullscreen +
  glowing Right-Stick Virtual Cursor active immediately!).
- Pre-configured for your home Wi-Fi server (`http://192.168.68.55:8787`).
- Click the **PRESET** button next to CONNECT (point w/ Right Stick + [A])
  to 1-click cycle between:
    * LAN:       http://192.168.68.55:8787
    * TAILSCALE: http://100.110.8.12:8787
    * LOCAL:     http://127.0.0.1:8787
- Press [A] on LAUNCH to jump straight into space!
(Tip: Make sure Windows Firewall allows inbound TCP port 8787 on Private
networks if connecting over home Wi-Fi; Tailscale works automatically.)

RETROID POCKET 6 / GAMEPAD CONTROLS
----------------------------------------------------------------------
* All HUD prompts automatically show controller glyphs ([A], [B], [X],
  [Y], [LB], [LT], [RT], [L3], [R3], [VIEW], [MENU])!
* Right Stick automatically drives a glowing cyan Virtual Mouse Cursor
  across menus, modals, stations, maps, and planets — press [A] to click!

[GLOBAL OVERLAYS]
  Hold LT + Y        Open / Close Cargo Manifest & Frontier Charter!
  View (Select)      Open / Close Galaxy Map (or Planetary Map on foot)
  Menu (Start)       Pilot Profile & Server Menu

[ORBITAL FLIGHT]
  Left Stick         Thrust Up/Down & Rotate Left/Right
  Hold LT + L-Stick  Precision RCS Mode + LATERAL STRAFE Left/Right!
  Right Stick        Virtual Mouse Cursor (point & [A] click!)
  D-Pad Up / Down    Zoom In / Zoom Out
                     (LT + D-Pad Up: Citadel Lightbar | LT + D-Pad Down: Board Capship)
  D-Pad Left / Right Cycle Nav Target & Landing Zones
                     (LT + D-Pad Right: Switch Weapon | LT + D-Pad Left: Tow-Cable)
  L3 (Click L-Stick) Auto-Path to Target / Recenter Camera
  R3 (Click R-Stick) Engage / Release Orbit Lock & Lagrange Hold
  A                  Dock / Land / Salvage Wreck / Click UI or Planet
  B (Hold)           Retrograde SAS Brake
  X (Hold)           Mine Asteroid Belt / Fire Weapon
  Y                  Open Citadel Hangar
  RT (Hold/Release)  Charge & Fire Blink Warp
  LB                 Toggle Live Supercruise

[DOCKED AT SPACE STATION]
  Right Stick        Virtual Mouse Cursor ([A] clicks buttons & '+' sockets)
  Hold LT + R-Stick  Pan across multi-wing stations
  D-Pad Up / Down    Zoom In / Zoom Out
  L3                 Center Camera on Station Core
  Y                  Toggle Build Mode
  D-Pad Left / Right Cycle Station Module (in Build Mode)
  R3                 Toggle Salvage Mode
  B                  Exit Salvage -> Exit Build Mode -> Undock

[PLANET SURFACE & SEISMIC CAVES — TWIN-STICK!]
  Left Stick         Walk / Pilot Hover-Skiff across N/S/E/W Continent
  Right Stick        360-degree Blaster Aim (or Virtual Cursor in UI/Map)
  L3 (Click L-Stick) Deploy / Stow Hover-Skiff
  RT                 Fire Pulse Blaster / Arc Scatter
  D-Pad Right        Switch Weapon
  LB                 Bio-Scan Sonar Pulse
  X (Hold)           Mine Ore Outcrop or Pulse-Drill Through Cliff Walls
  A                  Interact (Launch / Cave / Ground Fabricator / Collect)
  Y                  Toggle Colony & Ground Fabricator Build Mode
  D-Pad Left / Right Cycle Building (in Build Mode)
  B                  Exit Build Mode / Close Map / Exit Cave
======================================================================
