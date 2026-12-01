#!/usr/bin/env python3
"""Keeps only the recorded frames of a Movie Maker session.

Godot's Movie Maker (PNG + WAV writer) saves every frame from the first one, loading included.
The director script (director.gd) writes take marks to <session>/marks.txt:
    REC_ON  <take> <first png index>
    REC_OFF <take> <png index after the last one>
This loop deletes PNGs outside the recorded ranges as the session runs (the disk would otherwise
fill with loading and set-up frames). It never touches the newest few frames.

    python3 frame_keeper.py <session_dir> [--once]
"""
import os
import re
import sys
import time

session = sys.argv[1]
once = "--once" in sys.argv
pattern = re.compile(r"^take(\d{8})\.png$")


def ranges():
    out, open_at = [], None
    path = os.path.join(session, "marks.txt")
    if not os.path.exists(path):
        return out, None
    for line in open(path):
        parts = line.split()
        if len(parts) >= 3 and parts[0] == "REC_ON":
            open_at = int(parts[2])
        elif len(parts) >= 3 and parts[0] == "REC_OFF" and open_at is not None:
            out.append((open_at, int(parts[2])))
            open_at = None
    return out, open_at


while True:
    kept, open_at = ranges()
    names = [n for n in os.listdir(session) if pattern.match(n)]
    if names:
        newest = max(int(pattern.match(n).group(1)) for n in names)
        for n in names:
            i = int(pattern.match(n).group(1))
            if i >= newest - 3:
                continue
            if open_at is not None and i >= open_at:
                continue
            if any(a <= i < b for a, b in kept):
                continue
            try:
                os.remove(os.path.join(session, n))
            except FileNotFoundError:
                pass
    if once:
        break
    time.sleep(5)
