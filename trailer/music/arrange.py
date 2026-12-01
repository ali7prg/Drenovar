#!/usr/bin/env python3
"""Fit a licensed track to the trailer's cut: time-stretch it onto the cut's 129 BPM grid, then lay its own sections
under the trailer's blocks (driving bars under the fights, its break under the calm army section, its build into the
re-entry under the decision, its final hit on the end card), with the reference's two hard stops, and add the trailer's
hits layer (impacts, braams, risers on the cuts and titles) on top.

    python3 arrange.py arrangement.json <source.mp3> <hits stem_fx.wav> <out_dir>
Writes <out_dir>/music.wav (48 kHz stereo float) and <out_dir>/track_only.wav.
"""
import json
import os
import subprocess
import sys

import numpy as np
import soundfile as sf

SR = 48000


def main():
    spec = json.load(open(sys.argv[1]))
    src_path, hits_path, out_dir = sys.argv[2:5]
    os.makedirs(out_dir, exist_ok=True)
    tempo = float(spec["target_bpm"]) / float(spec["source_bpm"])          # < 1: slower
    stretched = os.path.join(out_dir, "source_stretched.wav")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", src_path, "-af",
                    "aresample=%d,rubberband=tempo=%.6f:transients=crisp:detector=compound:pitchq=quality" % (SR, tempo),
                    "-ac", "2", "-c:a", "pcm_f32le", stretched], check=True)
    src, _ = sf.read(stretched, always_2d=True)
    scale = 1.0 / tempo                       # source seconds -> stretched seconds
    ph, per = float(spec["source_phase"]), 60.0 / float(spec["source_bpm"])

    def beat(k):                              # source beat k, in stretched seconds
        return (ph + k * per) * scale

    def bar(n):                               # source bar n (downbeats at beats 2 + 4n)
        return beat(int(spec.get("downbeat_beat", 2)) + 4 * n)

    length = float(spec["length"])
    out = np.zeros((int((length + 4) * SR), 2))
    for seg in spec["segments"]:
        t0, t1 = float(seg["t0"]), float(seg["t1"])
        # anchor: a source bar / beat from the fitted grid, or (src_s) a measured time in the stretched source where
        # the grid drifts (the finale's beats sit ~0.18 s after the whole-track fit)
        anchor_src = float(seg["src_s"]) if "src_s" in seg else (bar(seg["bar"]) if "bar" in seg else beat(seg["beat"]))
        s0 = anchor_src - (float(seg["anchor_t"]) - t0)     # source time placed at t0
        tail = float(seg.get("tail", 0.03))
        n = int((t1 - t0 + tail) * SR)
        a = int(round(s0 * SR))
        piece = src[max(0, a): max(0, a) + n].copy()
        if len(piece) < n:
            piece = np.pad(piece, ((0, n - len(piece)), (0, 0)))
        fi = max(1, int(float(seg.get("fade_in", 0.006)) * SR))
        piece[:fi] *= np.linspace(0, 1, fi)[:, None]
        fo = max(1, int(tail * SR))
        piece[-fo:] *= np.linspace(1, 0, fo)[:, None] ** 2
        piece *= 10 ** (float(seg.get("db", 0.0)) / 20)
        o = int(round(t0 * SR))
        out[o:o + len(piece)] += piece[: len(out) - o]
    for st in spec.get("stops", []):          # hard stops: the music drops out, 20 ms edges
        a, b = int(st[0] * SR), int(st[1] * SR)
        e = int(0.02 * SR)
        out[a:a + e] *= np.linspace(1, 0, e)[:, None]
        out[a + e:b] = 0
    f0, f1 = spec.get("fade_out", [length - 2, length])
    a, b = int(f0 * SR), int(f1 * SR)
    out[a:b] *= np.linspace(1, 0, b - a)[:, None] ** 1.5
    out[b:] = 0
    out = out[: int(length * SR)]
    sf.write(os.path.join(out_dir, "track_only.wav"), out.astype(np.float32), SR, subtype="FLOAT")
    # the trailer's hits layer (cut and title accents) on top of the track
    hits, hsr = sf.read(hits_path, always_2d=True)
    hits = hits[: len(out)] if len(hits) >= len(out) else np.pad(hits, ((0, len(out) - len(hits)), (0, 0)))
    track_rms = np.sqrt(np.mean(out ** 2)) + 1e-9
    mix = out + hits * 10 ** (float(spec.get("hits_db", -4.0)) / 20)
    # same loudness as the score it replaces, so the mix levels in the EDL still hold
    mix *= 10 ** (float(spec.get("gain_db", 0.0)) / 20)
    sf.write(os.path.join(out_dir, "music.wav"), mix.astype(np.float32), SR, subtype="FLOAT")
    print("track rms %.1f dBFS, mix peak %.2f" % (20 * np.log10(track_rms), np.abs(mix).max()))


if __name__ == "__main__":
    main()
