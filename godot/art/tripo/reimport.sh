#!/bin/bash
# Godot decides a glTF is up to date from the .gltf file's own md5: a rebuild that only changes the
# .bin keeps the stale import. Drop the cached scenes of the given assets, then import (twice, around
# the texture policy that switches new 3D textures to VRAM compression).
# usage: reimport.sh <godot/project> <basename-glob>...
set -e
PRJ=$1; shift
G=${GODOT:-/opt/tools/Godot_v4.6.3-stable_linux.x86_64}
for b in "$@"; do rm -f "$PRJ"/.godot/imported/$b-*; done
(cd "$PRJ" && timeout 1800 $G --headless --path . --import > /dev/null 2>&1 || true)
python3 "$PRJ/../tools/texture_import_policy.py" "$PRJ"
(cd "$PRJ" && timeout 1800 $G --headless --path . --import > /dev/null 2>&1 || true)
