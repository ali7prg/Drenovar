#!/bin/bash
# first-launch.sh <out-dir> <skip-at seconds> [extra args...]: a clean first launch of the PC build
# (software OpenGL under xvfb, 1280x720) against the local accounts server, autopilot accounts/first.
OUT=$1; SKIP=$2; shift 2
rm -rf "$OUT"; mkdir -p "$OUT/xdg"
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE/../../project"
XDG_DATA_HOME="$OUT/xdg" VK_ICD_FILENAMES=${VK_ICD:-} MESA_SHADER_CACHE_DISABLE=true DRENOVAR_PC=1 DRENOVAR_LANGUAGE=en timeout 1500 xvfb-run -a -s "-screen 0 1280x720x24" \
  ${GODOT:-godot} --rendering-driver ${DRIVER:-opengl3} --resolution 1280x720 --path . -- \
  --server=http://127.0.0.1:8419 --hosted --autoplay=accounts --autoplay-step=first --autoplay-out="$OUT" \
  --autoplay-quit --autoplay-skip-at="$SKIP" "$@" > "$OUT/godot.log" 2>&1
echo "exit $?"
grep -E "AUTOPLAY_(CHECK FAIL|RESULT|NOTE)|skip timing" "$OUT/godot.log" | head -20
