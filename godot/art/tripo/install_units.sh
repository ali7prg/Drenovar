#!/bin/bash
# Copy rebuilt troops06 units into the game project (old per-unit textures are replaced).
# usage: install_units.sh <out_root> <project> ENG-01 ENG-02 ...
set -e
OUT=$1; PRJ=$2; shift 2
for u in "$@"; do
  D=$PRJ/assets/army/troops06
  rm -rf "$D/$u-textures"
  cp -r "$OUT/$u/$u-textures" "$D/"
  for l in lod1 lod2; do cp "$OUT/$u/$u-$l.gltf" "$OUT/$u/$u-$l.bin" "$D/"; done
  echo "installed $u"
done
