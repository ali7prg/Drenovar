#!/bin/bash
# Final deliverables from the assembled picture (<prefix>_video.mkv) and mix (<prefix>_mix.wav):
#   DRENOVAR_Trailer_master_1080p30.mp4  — H.264 High 4:2:0, two-pass slow at the highest bitrate that stays under a
#                                          400 MiB attachment (~36 Mb/s), AAC-LC 320 kb/s 48 kHz
#   DRENOVAR_Trailer_iPhone.mp4          — HEVC (hvc1) two-pass, sized to stay under 30,000,000 bytes, AAC 160 kb/s
set -euo pipefail
prefix=$1; out=$2
mkdir -p "$out"
master="$out/DRENOVAR_Trailer_master_1080p30.mp4"
phone="$out/DRENOVAR_Trailer_iPhone.mp4"
vdur=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "${prefix}_video.mkv")
# budget: 395,000,000 bytes (under 400 MiB = 419,430,400) minus 320 kb/s audio and ~1 % container
mk=$(python3 -c "d=$vdur; print(int((395e6*8/d-320e3)*0.99/1000))")
echo "master video bitrate ${mk}k"
x264common="-c:v libx264 -preset slow -b:v ${mk}k -maxrate $((mk*2))k -bufsize $((mk*2))k -profile:v high -pix_fmt yuv420p -r 30 -g 60 -color_primaries bt709 -color_trc bt709 -colorspace bt709"
(cd "$out" && ffmpeg -v error -y -i "${prefix}_video.mkv" -map 0:v $x264common -pass 1 -passlogfile master2pass -an -f null /dev/null)
(cd "$out" && ffmpeg -v error -y -i "${prefix}_video.mkv" -i "${prefix}_mix.wav" -map 0:v -map 1:a $x264common -pass 2 -passlogfile master2pass \
  -c:a aac -b:a 320k -ar 48000 -movflags +faststart -metadata title="DRENOVAR — gameplay trailer" "$master")
rm -f "$out"/master2pass*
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
