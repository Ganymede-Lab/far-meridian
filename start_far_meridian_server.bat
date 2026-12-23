@echo off
title Far Meridian — Live Universe Server
cd /d "%~dp0"
echo ====================================================
echo   FAR MERIDIAN — LIVE UNIVERSE SERVER (TAILSCALE)
echo ====================================================
echo.
set HOST=0.0.0.0
set PORT=8787
node server\server.mjs
pause
