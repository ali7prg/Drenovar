#!/bin/bash
# One capture session of the published Windows build under Wine (see CAPTURE.md).
#   run_session.sh <name> <server port|offline> <shots script> <shots,comma,list> [extra director args...]
# Frames: /home/user/trailer_work/sessions/<name>/take########.png (+ take.wav, marks.txt), pruned live by
# frame_keeper.py; afterwards the takes are extracted to /home/user/trailer_work/takes.
set -u
name=$1; port=$2; script=$3; shots=$4; shift 4
W=/home/user/trailer_work
CAP=/home/user/Drenovar/trailer/capture
S=$W/sessions/$name
mkdir -p "$S"
python3 $CAP/frame_keeper.py "$S" > "$S/keeper.log" 2>&1 &
keeper=$!
export XDG_RUNTIME_DIR=/run/user/0 WINEPREFIX=$W/wineprefix DISPLAY=:99 WINEDEBUG=-all
export DRENOVAR_PC_GRAPHICS=balanced DRENOVAR_PC_WINDOW=keep
if [ "$port" = offline ]; then server=(--offline); else server=(--server=http://127.0.0.1:$port); fi
cp $CAP/override.cfg $W/win/DRENOVAR/override.cfg
cd $W/win/DRENOVAR
timeout 43200 wine DRENOVAR.exe --rendering-driver vulkan --fixed-fps 30 --write-movie "Z:$S/take.png" -- \
  "${server[@]}" --fps=30 --session="Z:$S" --main=Z:$CAP/trailer_main.gd --shots_script=Z:$CAP/$script \
  --shots="$shots" --level=balanced --aa=smaa --scale3d=0.77 "$@" > "$S/stdout.log" 2>&1
echo "exit $?" >> "$S/stdout.log"
kill $keeper 2>/dev/null
python3 $CAP/frame_keeper.py "$S" --once
python3 $CAP/extract_takes.py "$S" $W/takes --fps 30 >> "$S/extract.log" 2>&1
echo "SESSION DONE $name" >> "$S/stdout.log"
