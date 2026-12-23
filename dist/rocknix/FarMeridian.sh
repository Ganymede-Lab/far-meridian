#!/bin/bash
# Far Meridian — ROCKNIX (Linux ARM64) Handheld Port Launcher
# Uses native Wayland + Turnip Vulkan 1.4 (`mobile` renderer) to bypass XWayland & Mesa Zink!

PORTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GAMEDIR="$PORTS_DIR/far_meridian"
BIN="$GAMEDIR/FarMeridian.arm64"
LOG="$GAMEDIR/far_meridian.log"

mkdir -p "$GAMEDIR/savedata/data" "$GAMEDIR/savedata/config" "$GAMEDIR/savedata/cache"
export XDG_DATA_HOME="$GAMEDIR/savedata/data"
export XDG_CONFIG_HOME="$GAMEDIR/savedata/config"
export XDG_CACHE_HOME="$GAMEDIR/savedata/cache"
export GODOT_SILENCE_ROOT_WARNING=1

# Auto-detect ROCKNIX Wayland socket when launched over SSH
if [ -z "$XDG_RUNTIME_DIR" ] && [ -d /run/0-runtime-dir ]; then
  export XDG_RUNTIME_DIR=/run/0-runtime-dir
fi
if [ -z "$WAYLAND_DISPLAY" ] && [ -n "$XDG_RUNTIME_DIR" ]; then
  WL_SOCK="$(ls "$XDG_RUNTIME_DIR" 2>/dev/null | grep -E '^wayland-[0-9]+$' | head -n 1)"
  export WAYLAND_DISPLAY="${WL_SOCK:-wayland-1}"
fi

# Force Handheld Mode (gamepad glyphs, fullscreen, virtual cursor, LAN server default)
export FAR_MERIDIAN_HANDHELD=1
export FAR_MERIDIAN_DEFAULT_SERVER="http://192.168.68.55:8787"

chmod +x "$BIN" 2>/dev/null || true
cd "$GAMEDIR" || exit 1

{
  echo "=== Far Meridian ROCKNIX Handheld Launch $(date) ==="
  echo "ARCH: $(uname -m) | XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-unset} | WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-unset} | DISPLAY=${DISPLAY:-unset}"
} > "$LOG"

# 1. Primary: Native Wayland + Turnip Vulkan Mobile renderer (bypasses XWayland & Mesa Zink!)
# Pass --log-file directly to Godot so logs flush cleanly even on hard crashes or buffered release builds!
START_TS=$(date +%s)
"$BIN" --fullscreen --log-file "$LOG" --display-driver wayland --rendering-method mobile --rendering-driver vulkan >> "$LOG" 2>&1
RC=$?
ELAPSED=$(( $(date +%s) - START_TS ))

# 2. Fallback: Default display + GLES3 compatibility if Wayland/Vulkan fails immediately
if [ "$RC" -ne 0 ] && [ "$ELAPSED" -lt 6 ]; then
  echo "Wayland+Vulkan launch exited ($RC) after ${ELAPSED}s — falling back to gl_compatibility (opengl3_es)..." >> "$LOG"
  "$BIN" --fullscreen --log-file "$LOG" --rendering-method gl_compatibility --rendering-driver opengl3_es >> "$LOG" 2>&1
  RC=$?
fi

exit "$RC"
