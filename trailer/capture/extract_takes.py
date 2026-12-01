#!/usr/bin/env python3
"""Turns a finished Movie Maker session into source takes.

For every REC_ON/REC_OFF pair in <session>/marks.txt:
  <takes>/<take>.mkv  — the recorded PNG frames, lossless-quality H.264 (CRF 8, yuv444p), exact fps
  <takes>/<take>.wav  — the game's own sound for exactly those frames, cut from Movie Maker's take.wav
  <takes>/<take>.json — session, PNG range, frame count, realm time at the first frame
A take name already in <takes> gets a numeric suffix (_2, _3 …): retakes never overwrite.

    python3 extract_takes.py <session_dir> <takes_dir> [--fps 30] [--keep-png]
"""
import json
import os
import struct
import subprocess
import sys

import numpy as np


def read_wav(path):
    """Movie Maker's WAV may lack a final header size if the run was cut short: read the data chunk raw."""
    data = open(path, "rb").read()
    assert data[:4] == b"RIFF" and data[8:12] == b"WAVE"
    pos, fmt = 12, None
    while pos + 8 <= len(data):
        cid, size = data[pos:pos + 4], struct.unpack("<I", data[pos + 4:pos + 8])[0]
        body = pos + 8
        if cid == b"fmt ":
            fmt = struct.unpack("<HHIIHH", data[body:body + 16])
        elif cid == b"data":
            end = len(data) if size == 0 or body + size > len(data) else body + size
            raw = data[body:end]
            tag, channels, rate, _, _, bits = fmt
            if bits == 16:
                a = np.frombuffer(raw[: len(raw) // (2 * channels) * 2 * channels], dtype="<i2").astype(np.float32) / 32768
            elif bits == 32 and tag == 3:
                a = np.frombuffer(raw[: len(raw) // (4 * channels) * 4 * channels], dtype="<f4")
            elif bits == 32:
                a = np.frombuffer(raw[: len(raw) // (4 * channels) * 4 * channels], dtype="<i4").astype(np.float32) / 2 ** 31
            else:
                raise SystemExit("unsupported wav %s" % str(fmt))
            return a.reshape(-1, channels), rate
        pos = body + size + (size & 1)
    raise SystemExit("no data chunk")


def main():
    session, takes = sys.argv[1], sys.argv[2]
    fps = int(sys.argv[sys.argv.index("--fps") + 1]) if "--fps" in sys.argv else 30
    os.makedirs(takes, exist_ok=True)
    marks = [l.split() for l in open(os.path.join(session, "marks.txt")) if l.strip()]
    audio, rate = read_wav(os.path.join(session, "take.wav"))
    per_frame = rate / fps
    import soundfile as sf
    open_take = None
    for m in marks:
        if m[0] == "REC_ON":
            open_take = (m[1], int(m[2]), m[3] if len(m) > 3 else "")
        elif m[0] == "REC_OFF" and open_take:
            name, first, vms = open_take
            end = int(m[2])
            out = name
            k = 2
            while os.path.exists(os.path.join(takes, out + ".mkv")):
                out = "%s_%d" % (name, k)
                k += 1
            missing = [i for i in range(first, end) if not os.path.exists(os.path.join(session, "take%08d.png" % i))]
            if missing:
                print("WARN %s: %d missing frames (first %d)" % (name, len(missing), missing[0]))
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-framerate", str(fps), "-start_number", str(first),
                            "-i", os.path.join(session, "take%08d.png"), "-frames:v", str(end - first),
                            "-c:v", "libx264", "-preset", "slow", "-crf", "8", "-pix_fmt", "yuv444p",
                            "-r", str(fps), os.path.join(takes, out + ".mkv")], check=True)
            a, b = int(round(first * per_frame)), int(round(end * per_frame))
            sf.write(os.path.join(takes, out + ".wav"), audio[a:b], rate, subtype="PCM_24")
            json.dump({"take": out, "session": session, "png_first": first, "png_end": end, "frames": end - first,
                       "fps": fps, "vms": vms, "audio_rate": rate, "missing": len(missing)},
                      open(os.path.join(takes, out + ".json"), "w"), indent=1)
            print("take %s: %d frames (%.2f s), audio %d samples" % (out, end - first, (end - first) / fps, b - a))
            if "--keep-png" not in sys.argv:
                for i in range(first, end):
                    p = os.path.join(session, "take%08d.png" % i)
                    if os.path.exists(p):
                        os.remove(p)
            open_take = None


if __name__ == "__main__":
    main()
