#!/bin/bash
# Final deliverables from the assembled picture (<prefix>_video.mkv) and mix (<prefix>_mix.wav):
#   DRENOVAR_Trailer_master_1080p30.mp4  — H.264 High 4:2:0, CRF 13, slow (stays under a 400 MiB attachment), AAC-LC 320 kb/s 48 kHz
#   DRENOVAR_Trailer_iPhone.mp4          — HEVC (hvc1) two-pass, sized to stay under 30,000,000 bytes, AAC 160 kb/s
set -euo pipefail
prefix=$1; out=$2
mkdir -p "$out"
master="$out/DRENOVAR_Trailer_master_1080p30.mp4"
phone="$out/DRENOVAR_Trailer_iPhone.mp4"
ffmpeg -v error -y -i "${prefix}_video.mkv" -i "${prefix}_mix.wav" -map 0:v -map 1:a \
  -c:v libx264 -preset slow -crf 13 -profile:v high -pix_fmt yuv420p -r 30 -g 60 \
  -color_primaries bt709 -color_trc bt709 -colorspace bt709 \
  -c:a aac -b:a 320k -ar 48000 -movflags +faststart -metadata title="DRENOVAR — gameplay trailer" "$master"
dur=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$master")
# budget: 29.0 MB total (margin under 30,000,000 bytes) minus 160 kb/s audio and ~1 % container
vk=$(python3 -c "d=$dur; total=29.0e6*8/d; print(int((total-160e3)*0.985/1000))")
echo "iPhone video bitrate ${vk}k for ${dur}s"
cd "$out"
ffmpeg -v error -y -i "$master" -map 0:v -c:v libx265 -preset slow -b:v ${vk}k -x265-params pass=1:log-level=error -tag:v hvc1 -pix_fmt yuv420p -an -f null /dev/null
ffmpeg -v error -y -i "$master" -map 0:v -map 0:a -c:v libx265 -preset slow -b:v ${vk}k -x265-params pass=2:log-level=error \
  -tag:v hvc1 -pix_fmt yuv420p -c:a aac -b:a 160k -ar 48000 -movflags +faststart -metadata title="DRENOVAR — gameplay trailer" "$phone"
rm -f x265_2pass.log x265_2pass.log.cutree
ls -l "$master" "$phone"
size=$(stat -c %s "$phone"); [ "$size" -lt 30000000 ] && echo "iPhone copy OK: $size bytes" || echo "iPhone copy TOO BIG: $size bytes"
