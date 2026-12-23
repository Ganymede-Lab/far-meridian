#!/bin/bash
# Far Meridian — Steam Deck (SteamOS Linux x86_64) Launcher
# Uses native AMD RADV Vulkan (`mobile` renderer) for smooth 60fps station & flight rendering,
# with automatic fallback to `gl_compatibility` if Vulkan fails on launch.

GAMEDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN="$GAMEDIR/FarMeridian.x86_64"
LOG="$GAMEDIR/far_meridian.log"

export FAR_MERIDIAN_HANDHELD=1
export FAR_MERIDIAN_DEFAULT_SERVER="${FAR_MERIDIAN_DEFAULT_SERVER:-http://192.168.68.55:8787}"

chmod +x "$BIN" 2>/dev/null || true
cd "$GAMEDIR" || exit 1

{
  echo "=== Far Meridian Steam Deck Launch $(date) ==="
  echo "ARCH: $(uname -m) | DISPLAY=${DISPLAY:-unset} | WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-unset}"
} > "$LOG"

# 1. Primary: Native AMD RADV Vulkan Mobile renderer (eliminates OpenGL batch-flush stutter on large stations!)
START_TS=$(date +%s)
"$BIN" --fullscreen --log-file "$LOG" --rendering-method mobile --rendering-driver vulkan "$@" >/dev/null 2>&1
RC=$?
ELAPSED=$(( $(date +%s) - START_TS ))

# 2. Fallback: GL Compatibility OpenGL3 if Vulkan exits immediately
if [ "$RC" -ne 0 ] && [ "$ELAPSED" -lt 6 ]; then
  echo "Vulkan launch exited ($RC) after ${ELAPSED}s -- falling back to gl_compatibility..." >> "$LOG"
  "$BIN" --fullscreen --log-file "$LOG" --rendering-method gl_compatibility "$@" >/dev/null 2>&1
  RC=$?
fi

exit "$RC"
