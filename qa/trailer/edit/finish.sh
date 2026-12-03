#!/bin/bash
# finish.sh <takes-dir> <voice-dir> <work-dir> [--draft]: edit list -> picture -> mix -> MP4, SRT, credits.
set -e
TAKES=$1; VOICE=$2; WORK=$3; DRAFT=${4:-}
HERE="$(cd "$(dirname "$0")" && pwd)"; PY=${PY:-python3}
mkdir -p "$WORK"
$PY "$HERE/make_edl.py" "$TAKES" "$VOICE" "$WORK/edl.json"
if [ "${SOUND_ONLY:-0}" != 1 ]; then $PY "$HERE/build.py" "$WORK/edl.json" "$WORK" $DRAFT | grep -v "^frame"; fi   # SOUND_ONLY=1: a new mix on the picture already built
$PY "$HERE/mix.py" "$WORK/edl.json" "$WORK" 2>&1 | grep -v Warn
NAME=DRENOVAR_Gameplay_Explainer_EN
ffmpeg -v error -y -i "$WORK/video.mp4" -i "$WORK/mix.wav" -c:v copy -c:a aac -b:a 256k -ar 48000 -shortest -movflags +faststart \
  -metadata title="DRENOVAR — Gameplay Explainer" "$WORK/$NAME.mp4"
$PY "$HERE/srt.py" "$WORK/edl.json" "$WORK/$NAME.srt"
$PY "$HERE/credits.py" "$WORK/edl.json" "$WORK/${NAME}_credits.txt"
ffprobe -v error -show_entries format=duration,size:stream=codec_name,profile,pix_fmt,width,height,r_frame_rate,sample_rate,channels -of default=nw=1 "$WORK/$NAME.mp4"
