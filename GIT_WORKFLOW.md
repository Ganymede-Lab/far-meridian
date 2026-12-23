# Far Meridian — Git Workflow & Naming Table

> **Core Principle:** `main` is **always playable, verified, and safe to deploy** to PC, Steam Deck, and Retroid Pocket 6. Big creative pushes (new sprites, 32-bit UI reskin, Dranuva "Golden Hour" polish, RPG classes) happen on short-lived named branches and get tagged once verified.

---

## 1. Branch & Commit Naming Table

| Category | Branch Pattern | Commit Prefix | Example |
| :--- | :--- | :--- | :--- |
| **Golden-Hour Zone Polish** | `zone/<zone-name>` | `zone(<scope>):` | `zone/dranuva-vertical-slice` • `zone(surface): polish Dranuva lush landmarks & pacing` |
| **New Gameplay Feature** | `feat/<short-name>` | `feat(<scope>):` | `feat/phase-scribe-cube` • `feat(rpg): add Phase-Matter Synthesis Table` |
| **Pixel Art & Sprites** | `art/<asset-name>` | `art(<scope>):` | `art/astronaut-base-rig` • `art(rig): wire 48x64 astronaut layers & Joints.png` |
| **32-Bit UI / UX & Language** | `ui/<short-name>` | `ui(<scope>):` | `ui/32bit-hud-reskin` • `ui(hud): swap TerminalUI to 9-slice pixel frames` |
| **Bug / Exploit Fix** | `fix/<bug-name>` | `fix(<scope>):` | `fix/pad-interact` • `fix(surface): prevent terminal hijacking ship pad [E]` |
| **Server Security / Auth** | `sec/<short-name>` | `sec(<scope>):` | `sec/session-auth` • `sec(auth): add multi-device link_code pairing` |
| **Performance / Handheld** | `perf/<target>` | `perf(<scope>):` | `perf/steamdeck-disembark` • `perf(handheld): lazy-build solar modals` |
| **Docs / Bible / Chore** | `chore/<short-name>` | `docs(<scope>):` / `chore(<scope>):` | `chore/git-setup` • `docs(bible): add 3-tier living base vision` |

### Canonical Scopes (`<scope>`)
`flight` · `descent` · `surface` · `caves` · `stations` · `capship` · `skiff` · `combat` · `rpg` · `ui` · `art` · `audio` · `server` · `ws` · `auth` · `handheld` · `bible` · `repo`

---

## 2. Milestone & Release Tagging Table

Tag `main` right **before** risky refactors and right **after** playable milestones so any Steam Deck / Retroid build can be reproduced or rolled back in 5 seconds:

| Tag Format | When to Tag | Examples |
| :--- | :--- | :--- |
| `v0.<minor>.0-<milestone>` | Major playable milestone or pre-overhaul checkpoint | `v0.10.0-baseline`, `v0.11.0-ui-32bit`, `v0.12.0-dranuva-golden-hour`, `v0.13.0-rpg-archetypes` |
| `v0.<minor>.<patch>` | Bug-fix / balance / handheld patch release | `v0.10.1`, `v0.11.2` |

---

## 3. Day-to-Day Solo + AI Agent Workflow

1. **Start a focused task from clean `main`:**
   ```powershell
   git checkout main
   git checkout -b ui/32bit-hud-reskin
   ```
2. **Commit small, verified slices** (run Godot `--debug` + server suites before merging!):
   ```powershell
   git status
   git add -A
   git commit -m "ui(hud): wire 9-slice 32-bit panel frames into TerminalUI"
   ```
3. **Merge back into `main` & push to GitHub:**
   ```powershell
   git checkout main
   git merge --no-ff ui/32bit-hud-reskin
   git push origin main
   ```
4. **Cut a milestone tag** once a major track or handheld deploy is verified:
   ```powershell
   git tag -a v0.11.0-ui-32bit -m "Unified 32-bit pixel UI overhaul"
   git push origin v0.11.0-ui-32bit
   ```
5. **What NEVER goes into Git** (enforced by `.gitignore`):
   - Live player saves (`server/universe_state.sqlite*`, `server/universe_state.json`)
   - Local LAN SSH targets (`.steamdeck_target.json`, `.rocknix_target.json`)
   - Compiled binaries & zips in `dist/` (attach those to GitHub Releases if sharing builds!)
   - Godot's `client/.godot/` cache (keep `*.import` files tracked!)
