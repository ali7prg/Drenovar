#!/usr/bin/env python3
"""In-character voice for the DRENOVAR trailer, placed like the reference's battle barks.

Each line in vo.json is either synthesised ("text" + "voice": Kokoro-82M, Apache-2.0, through kokoro-onnx; the game's
own story voices are Kokoro too: Ostap = bm_lewis, Danko = am_michael) or taken from the game ("file": a voice file of
the published build, optionally "trim": [start, end] seconds).
Processing per line: high-pass 85 Hz, gentle low-mid cut, presence lift (2.5–4 kHz), compression, level to a common
loudness; "shout": pitch up, more presence, drive and a faster compressor for battle calls; a short outdoor
ambience so the voices sit in the battle.

    python3 vo.py vo.json <kokoro.onnx> <voices.npz> <out_dir> [<game project dir, for "file" lines>]
Writes <out_dir>/vo.wav (48 kHz stereo, timeline length) and vo_lines/*.wav.
"""
import json
import os
import subprocess
import sys

import numpy as np
import soundfile as sf
from scipy.signal import butter, sosfilt, resample_poly

SR = 48000


def peaking(x, f0, gain_db, q):
    """RBJ peaking EQ."""
    from scipy.signal import lfilter
    a = 10 ** (gain_db / 40)
    w0 = 2 * np.pi * f0 / SR
    alpha = np.sin(w0) / (2 * q)
    b = [1 + alpha * a, -2 * np.cos(w0), 1 - alpha * a]
    aa = [1 + alpha / a, -2 * np.cos(w0), 1 - alpha / a]
    return lfilter(np.array(b) / aa[0], np.array(aa) / aa[0], x)


def compress(x, thr_db=-24, ratio=3.0, att=0.004, rel=0.12):
    env = np.zeros_like(x)
    a_a, a_r = np.exp(-1 / (att * SR)), np.exp(-1 / (rel * SR))
    e = 0.0
    ax = np.abs(x)
    for i in range(len(x)):
        c = a_a if ax[i] > e else a_r
        e = c * e + (1 - c) * ax[i]
        env[i] = e
    db = 20 * np.log10(env + 1e-9)
    g = np.minimum(0.0, (thr_db - db) * (1 - 1 / ratio))
    return x * 10 ** (g / 20)


def loudness_lufs(x):
    """Integrated loudness via ffmpeg ebur128 (mono file)."""
    path = "/tmp/_vo_l.wav"
    sf.write(path, x, SR)
    out = subprocess.run(["ffmpeg", "-nostats", "-i", path, "-af", "ebur128", "-f", "null", "-"],
                         capture_output=True, text=True).stderr
    for line in out.splitlines()[::-1]:
        if line.strip().startswith("I:"):
            return float(line.split()[1])
    return -70.0


def process(y, sr_in, shout=False):
    y = resample_poly(y, SR, sr_in) if sr_in != SR else y
    y = sosfilt(butter(2, 110 if shout else 85, "highpass", fs=SR, output="sos"), y)
    y = peaking(y, 300, -3.0 if shout else -2.0, 1.0)
    y = peaking(y, 3200, 5.0 if shout else 3.0, 0.9)
    y = peaking(y, 7500, 1.5, 0.8)
    if shout:
        y = y / (np.abs(y).max() + 1e-9)
        y = np.tanh(2.2 * y) / np.tanh(2.2)          # vocal-cord edge
        y = compress(y, -22, 4.0, att=0.002, rel=0.08)
    else:
        y = compress(y, -26, 3.0)
    return y


def pitch(y, semis):
    p, q = "/tmp/_vo_p_in.wav", "/tmp/_vo_p_out.wav"
    sf.write(p, y / (np.abs(y).max() * 1.2), SR)
    subprocess.run(["sox", "-V1", p, q, "pitch", str(int(semis * 100))], check=True)
    return sf.read(q)[0]


def main():
    spec = json.load(open(sys.argv[1]))
    from kokoro_onnx import Kokoro
    k = Kokoro(sys.argv[2], sys.argv[3])
    out_dir = sys.argv[4]
    game_dir = sys.argv[5] if len(sys.argv) > 5 else os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                                   "..", "..", "godot", "project")
    os.makedirs(os.path.join(out_dir, "vo_lines"), exist_ok=True)
    length = float(spec["length"])
    track = np.zeros(int(length * SR) + SR)
    target = float(spec.get("line_lufs", -18.0))
    report = []
    for i, line in enumerate(spec["lines"]):
        shout = bool(line.get("shout", False))
        if "file" in line:
            path = line["file"] if os.path.isabs(line["file"]) else os.path.join(game_dir, line["file"])
            y, sr = sf.read(path, always_2d=True)
            y = y.mean(axis=1)
            if "trim" in line:
                a0, a1 = line["trim"]
                y = y[int(a0 * sr): int(a1 * sr)]
            fade = int(0.01 * sr)
            y = y.copy()
            y[:fade] *= np.linspace(0, 1, fade)
            y[-fade:] *= np.linspace(1, 0, fade)
            label = line.get("text", os.path.basename(path))
        else:
            voice = line.get("voice", spec["voice"])
            speed = float(line.get("speed", spec.get("speed", 0.95)))
            lang = "en-gb" if voice.startswith("b") else "en-us"
            if "phonemes" in line:     # names the phonemiser gets wrong (Drenovar, Velkor)
                y, sr = k.create(line["phonemes"], voice=voice, speed=speed, lang=lang, is_phonemes=True)
            else:
                y, sr = k.create(line["text"], voice=voice, speed=speed, lang=lang)
            label = line["text"]
        y = np.asarray(y, dtype=np.float64)
        # trim leading/trailing silence
        a = np.abs(y)
        nz = np.where(a > 0.01 * a.max())[0]
        y = y[max(0, nz[0] - int(0.02 * sr)): nz[-1] + int(0.12 * sr)]
        y = process(y, sr, shout)
        semis = float(line.get("pitch", 0))
        if semis:
            y = pitch(y, semis)
        lufs = loudness_lufs(y)
        y = y * 10 ** ((float(line.get("lufs", target)) - lufs) / 20)
        y = y * float(line.get("gain", 1.0))
        sf.write(os.path.join(out_dir, "vo_lines", "%02d.wav" % i), y.astype(np.float32), SR)
        start = float(line["t"])
        s = int(start * SR)
        track[s:s + len(y)] += y[: len(track) - s]
        report.append({"i": i, "t": start, "end": round(start + len(y) / SR, 2), "text": label,
                       "who": line.get("who", "")})
        print("%5.2f-%5.2f %-8s %s" % (start, start + len(y) / SR, line.get("who", ""), label))
    # a little early-reflection room (stereo) so the voice is not dry against the score
    st = np.stack([track, track], axis=1)
    ref = np.zeros_like(st)
    for d_ms, g, ch in [(11, 0.18, 0), (17, 0.16, 1), (29, 0.10, 0), (37, 0.09, 1), (63, 0.07, 0), (89, 0.06, 1),
                        (131, 0.04, 0), (173, 0.03, 1)]:
        d = int(d_ms * SR / 1000)
        ref[d:, ch] += track[:-d] * g
    st = st + sosfilt(butter(2, 2500, "lowpass", fs=SR, output="sos"), ref, axis=0)
    st = st[: int(length * SR)]
    sf.write(os.path.join(out_dir, "vo.wav"), st.astype(np.float32), SR, subtype="FLOAT")
    json.dump(report, open(os.path.join(out_dir, "vo_timing.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
