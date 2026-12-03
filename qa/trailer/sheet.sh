#!/bin/bash
# sheet.sh <run-dir> <first movie frame> <last> <step> <cols> <out.jpg> [tile width=480]
R=$1; A=$2; B=$3; STEP=$4; COLS=$5; OUT=$6; TW=${7:-480}
TMP=$(mktemp -d); i=0
for f in $(seq $A $STEP $B); do
  src=$(printf "$R/movie/f%08d.png" $f); [ -f "$src" ] || continue
  ln -s "$src" $(printf "$TMP/%05d.png" $i); i=$((i+1))
done
ROWS=$(( (i + COLS - 1) / COLS ))
ffmpeg -v error -y -framerate 1 -i "$TMP/%05d.png" -vf "scale=$TW:-1,tile=${COLS}x${ROWS}" -frames:v 1 -q:v 3 "$OUT"
rm -rf $TMP; echo "$i tiles -> $OUT"
