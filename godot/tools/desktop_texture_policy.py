#!/usr/bin/env python3
"""PC builds (Windows, macOS, Linux): the best compression the desktop GPUs read for 3D textures.

The committed .import files are written for the iPhone build: 3D textures VRAM-compressed with
`compress/high_quality=false` (ETC2 on iOS, which is S3TC/DXT1-5 on a desktop GPU). The desktop
export pipeline (.github/workflows/desktop-builds.yml) runs this script on its own checkout
before the import, so the committed files and the iOS pack stay as they are:

  * every VRAM-compressed 3D texture (compress/mode=2, the directories of texture_import_policy.py)
    gets compress/high_quality=true: BPTC (BC7, 8 bits per texel) instead of DXT (4-8 bits), at the
    original resolution, mipmaps kept;
  * the project imports only the desktop formats (import_etc2_astc=false), which halves the import.

Usage: python3 desktop_texture_policy.py <godot/project> [--check]
"""
import glob
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from texture_import_policy import THREE_D, TWO_D, TWO_D_NAMES  # noqa: E402


def apply(project, check=False):
    changed = 0
    for path in glob.glob(os.path.join(project, "assets", "**", "*.import"), recursive=True):
        rel = os.path.relpath(path, os.path.join(project, "assets"))
        text = open(path).read()
        if 'importer="texture"' not in text:
            continue
        if rel.startswith(TWO_D) or not rel.startswith(THREE_D) or any(n in os.path.basename(rel) for n in TWO_D_NAMES):
            continue
        if not re.search(r"^compress/mode=2$", text, flags=re.M):
            continue
        new = re.sub(r"^compress/high_quality=.*$", "compress/high_quality=true", text, flags=re.M)
        if new != text:
            changed += 1
            if not check:
                open(path, "w").write(new)
    settings = os.path.join(project, "project.godot")
    text = open(settings).read()
    new = text.replace("textures/vram_compression/import_etc2_astc=true", "textures/vram_compression/import_etc2_astc=false")
    if not check and new != text:
        open(settings, "w").write(new)
    print("DESKTOP_TEXTURES bc7=%d%s" % (changed, " (check only)" if check else ""))
    return 0


if __name__ == "__main__":
    sys.exit(apply(sys.argv[1], "--check" in sys.argv))
