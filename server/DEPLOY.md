# Verlet Frontier — Server Deployment Guide

Zero external npm dependencies (`node:http`, `node:crypto`, and Node 24 built-in `node:sqlite`). Empty sectors use 0 CPU because WebSocket rooms spin up on-demand.

## Environment Variables
| Variable | Default | Description |
|---|---|---|
| `HOST` | `127.0.0.1` | Bind interface (use `0.0.0.0` for LAN or VPS hosting) |
| `PORT` | `8787` | HTTP + WebSocket (`/ws`) port |
| `STORAGE_DRIVER` | `json` | `json` (local file) or `sqlite` (recommended for VPS/Docker) |
| `STATE_PATH` | `server/universe_state.json` | Path to `.json` or `.sqlite` state file |
| `UNIVERSE_SEED` | `4209173` | Deterministic seed for a brand-new universe |
| `SEISMIC_CYCLE_SECONDS` | `3600` | Cave refresh cadence in seconds |

---

## 1. Local LAN / Wi-Fi Play (PC + Friends / Tablets)
```powershell
$env:HOST="0.0.0.0"
$env:STORAGE_DRIVER="sqlite"
node server/server.mjs
```
Then enter `http://<YOUR-LAN-IP>:8787` in the **SERVER** box on the Godot Pilot Profile screen (`[P]`).

## 2. Docker / Hetzner / Any $5 VPS
```bash
docker compose up -d --build
```
Check status:
```bash
curl http://127.0.0.1:8787/health
```
State persists safely in the `verlet_data` volume at `/data/universe.sqlite`.

## 3. Fly.io (~$3-5/mo, HTTPS + WSS Automatic)
```bash
fly launch --no-deploy --copy-config
fly volumes create verlet_data --size 1 --region iad
fly deploy
```
Enter `https://<your-app>.fly.dev` in the Godot **SERVER** box — the client automatically upgrades WebSockets to `wss://<your-app>.fly.dev/ws`.

## 4. Railway
Point Railway at this repository, set Dockerfile path to `server/Dockerfile`, attach a Volume mounted at `/data`, and expose port `8787`.
