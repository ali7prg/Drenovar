#!/bin/bash
# run.sh <scene> <out-dir> [WxH=1920x1080] [graphics=balanced]
# One recording run: a fresh capture realm (server.mjs), a fresh test profile, the released Linux
# build with the director as an autoload, the frame clock, and --write-movie (PNG frames + WAV).
#   BUILD=/path/to/DRENOVAR (folder with DRENOVAR.x86_64 and DRENOVAR.pck)
#   DRENOVAR_SERVER_ROOT=/path/to/drenovar-server
#   VCLOCK_SO=/path/to/vclock.so   HEADLESS=1 (logic rehearsal, no frames)   FPS=30
set -u
SCENE=$1; OUT=$2; RES=${3:-1920x1080}; LEVEL=${4:-balanced}
HERE="$(cd "$(dirname "$0")" && pwd)"
BUILD=${BUILD:-/opt/drenovar-cap/build/linux/DRENOVAR}
VCLOCK_SO=${VCLOCK_SO:-/opt/drenovar-cap/vclock.so}
FPS=${FPS:-30}
PORT=${CAP_PORT:-$((8800 + RANDOM % 150))}
rm -rf "$OUT"; mkdir -p "$OUT/movie" "$OUT/bin" "$OUT/xdg"
head -c 16 /dev/zero > "$OUT/clock.bin"
# Compiled shaders are kept between runs (the software rasterizer compiles each one for seconds).
CACHE=${CACHE:-/opt/drenovar-cap/cache}; APPDATA="$OUT/xdg/godot/app_userdata/DRENOVAR"
mkdir -p "$CACHE/shader_cache" "$CACHE/vulkan" "$APPDATA"
ln -s "$CACHE/shader_cache" "$APPDATA/shader_cache"; ln -s "$CACHE/vulkan" "$APPDATA/vulkan"
ln "$BUILD/DRENOVAR.x86_64" "$OUT/bin/DRENOVAR.x86_64"; ln "$BUILD/DRENOVAR.pck" "$OUT/bin/DRENOVAR.pck"   # hard links: the engine looks for override.cfg beside the real file
W=${RES%x*}; H=${RES#*x}
cat > "$OUT/bin/override.cfg" <<CFG
[application]

run/flush_stdout_on_print=true

[autoload]

TrailerDirector="*$HERE/director.gd"

[display]

window/size/window_width_override.drenovar_pc=$W
window/size/window_height_override.drenovar_pc=$H
window/size/mode.drenovar_pc=0
CFG
CAP_PORT=$PORT VCLOCK_FILE="$OUT/clock.bin" DRENOVAR_SERVER_ROOT=${DRENOVAR_SERVER_ROOT:-/home/user/drenovar-server} CAP_VERBOSE=1 CAP_ADVENTURE=${CAP_ADVENTURE:-0} \
  node --experimental-sqlite "$HERE/server.mjs" > "$OUT/server.log" 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null' EXIT
for i in $(seq 50); do grep -q CAPTURE_REALM "$OUT/server.log" && break; sleep 0.2; done
cd "$OUT/bin"
export XDG_DATA_HOME="$OUT/xdg" DRENOVAR_LANGUAGE=en DRENOVAR_PC_WINDOW=keep DRENOVAR_PC_GRAPHICS=$LEVEL
export VCLOCK_FILE="$OUT/clock.bin" TRAILER_SCENE=$SCENE TRAILER_OUT="$OUT" TRAILER_FPS=$FPS
date +%s > "$OUT/start"
if [ "${HEADLESS:-0}" = 1 ]; then
  LD_PRELOAD=$VCLOCK_SO timeout ${LIMIT:-900} ./DRENOVAR.x86_64 --headless --fixed-fps $FPS -- --server=http://127.0.0.1:$PORT > "$OUT/game.log" 2>&1
else
  export VK_ICD_FILENAMES=${VK_ICD_FILENAMES:-/opt/lavapipe/lvp_icd.json}
  timeout ${LIMIT:-36000} xvfb-run -a -s "-screen 0 ${RES}x24" env LD_PRELOAD=$VCLOCK_SO ./DRENOVAR.x86_64 --windowed --fixed-fps $FPS \
    --write-movie "$OUT/movie/f.png" -- --server=http://127.0.0.1:$PORT > "$OUT/game.log" 2>&1
fi
CODE=$?
date +%s > "$OUT/end"
echo "exit $CODE, $(( $(cat "$OUT/end") - $(cat "$OUT/start") )) s, $(ls "$OUT/movie" | grep -c png) frames"
exit $CODE
