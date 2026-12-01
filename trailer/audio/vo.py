#!/usr/bin/env python3
"""In-character voice for the DRENOVAR trailer, placed like the reference's battle barks.

Each line in vo.json is either synthesised ("text" + "voice": Kokoro-82M, Apache-2.0, through kokoro-onnx; the game's
own story voices are Kokoro too: Ostap = bm_lewis, Danko = am_michael) or taken from the game ("file": a voice file of
the published build, optionally "trim": [start, end] seconds).
Processing per line: high-pass 85 Hz, gentle low-mid cut, presence lift (2.5–4 kHz), compression, level to a common
loudness; "shout": pitch up, more presence, drive and a faster compressor for battle calls; a short outdoor
ambience so the voices sit in the battle.

    python3 vo.py vo.json <kokoro.onnx> <voices.npz> <out_dir> [<game project dir, for "file" lines>]
"engine": "chatterbox" lines need "chatterbox_dir" in vo.json (the ONNX model folder, see cb_tts.py); their voice is
cloned from "ref_files" (the character's own lines in the build). "cine": the film-trailer chain (chest, diction, drive,
compression); "double": two detuned copies left/right; "hall_db": send to a large hall; "sub_db": octave-down undertone.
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


def cine(y, drive=1.6):
    """Film-trailer voice: chest, clarity, air, drive and a firm compressor."""
    y = sosfilt(butter(2, 70, "highpass", fs=SR, output="sos"), y)
    y = peaking(y, 140, 2.5, 0.9)          # chest
    y = peaking(y, 420, -2.5, 1.1)         # boxiness out
    y = peaking(y, 3000, 3.5, 0.9)         # diction
    y = peaking(y, 8000, 2.0, 0.7)         # air
    y = y / (np.abs(y).max() + 1e-9)
    y = np.tanh(drive * y) / np.tanh(drive)
    return compress(y, -24, 4.0, att=0.003, rel=0.10)


def pitch(y, semis):
    p, q = "/tmp/_vo_p_in.wav", "/tmp/_vo_p_out.wav"
    sf.write(p, y / (np.abs(y).max() * 1.2), SR)
    subprocess.run(["sox", "-V1", p, q, "pitch", str(int(semis * 100))], check=True)
    return sf.read(q)[0]


def main():
    spec = json.load(open(sys.argv[1]))
    spec_dir = os.path.dirname(os.path.abspath(sys.argv[1]))
    from kokoro_onnx import Kokoro
    k = Kokoro(sys.argv[2], sys.argv[3])
    out_dir = sys.argv[4]
    game_dir = sys.argv[5] if len(sys.argv) > 5 else os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                                   "..", "..", "godot", "project")
    os.makedirs(os.path.join(out_dir, "vo_lines"), exist_ok=True)
    length = float(spec["length"])
    track = np.zeros(int(length * SR) + SR)
    send = np.zeros_like(track)                  # reverb send (hall)
    wide = np.zeros((len(track), 2))             # doublers
    cb, cb_dir = None, spec.get("chatterbox_dir", "")
    target = float(spec.get("line_lufs", -18.0))
    report = []
    for i, line in enumerate(spec["lines"]):
        shout = bool(line.get("shout", False))
        if line.get("engine") == "chatterbox":
            # expressive take in the character's own game voice: reference = the character's lines from the build
            ref = os.path.join(spec_dir, line["ref"]) if "ref" in line else os.path.join(out_dir, "ref_%s.wav" % line["who"])
            if "ref" not in line and not os.path.exists(ref):
                parts = []
                for f in line["ref_files"]:
                    r, rsr = sf.read(os.path.join(game_dir, f), always_2d=True)
                    parts += [resample_poly(r.mean(axis=1), 24000, rsr), np.zeros(int(0.3 * 24000))]
                sf.write(ref, np.concatenate(parts[:-1]).astype(np.float32), 24000)
            if cb is None:
                from cb_tts import Chatterbox
                cb = Chatterbox(cb_dir)
            y, sr = cb.synth(line.get("say", line["text"]), ref, float(line.get("exaggeration", 0.5)),
                             int(line.get("seed", 1)))
            label = line["text"]
        elif "file" in line:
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
        if line.get("cine"):
            y = resample_poly(y, SR, sr) if sr != SR else y
            y = cine(y, 2.2 if shout else 1.6)
        else:
            y = process(y, sr, shout)
        semis = float(line.get("pitch", 0))
        if semis:
            y = pitch(y, semis)
        if line.get("sub_db") is not None:       # an octave-down undertone (the warden)
            low = pitch(y, -12.0)
            low = low[: len(y)] if len(low) >= len(y) else np.pad(low, (0, len(y) - len(low)))
            y = y + low * 10 ** (float(line["sub_db"]) / 20) * np.abs(y).max() / (np.abs(low).max() + 1e-9)
        if line.get("cine"):
            # level on the speech itself (frames within 30 dB of the loudest), so pauses inside a call do not
            # inflate the gain; then a soft ceiling
            fr = int(0.02 * SR)
            r = np.array([np.sqrt(np.mean(y[i:i + fr] ** 2)) for i in range(0, len(y) - fr, fr)])
            act = r[r > r.max() * 10 ** (-30 / 20)]
            level = 20 * np.log10(np.sqrt(np.mean(act ** 2)) + 1e-9)
            y = y * 10 ** ((float(line.get("lufs", target)) + 3.0 - level) / 20)
            y = np.tanh(y / 0.95) * 0.95
        else:
            lufs = loudness_lufs(y)
            y = y * 10 ** ((float(line.get("lufs", target)) - lufs) / 20)
        y = y * float(line.get("gain", 1.0))
        sf.write(os.path.join(out_dir, "vo_lines", "%02d.wav" % i), y.astype(np.float32), SR, subtype="FLOAT")
        start = float(line["t"])
        s = int(start * SR)
        n = len(track) - s
        if line.get("double"):                   # a doubled battle call: two detuned copies, left and right
            for semis_d, d_ms, ch, g in ((0.12, 18, 0, 0.32), (-0.12, 27, 1, 0.30)):
                dub = pitch(y, semis_d) * np.abs(y).max() * 1.2
                d = int(d_ms * SR / 1000)
                wide[s + d:s + d + len(dub), ch] += dub[: max(0, len(track) - s - d)] * g
        track[s:s + len(y)] += y[:n]
        send[s:s + len(y)] += y[:n] * 10 ** (float(line.get("hall_db", spec.get("hall_db", -60))) / 20)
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
    st = st + sosfilt(butter(2, 2500, "lowpass", fs=SR, output="sos"), ref, axis=0) + wide
    if np.abs(send).max() > 0:                   # a big hall behind the voices, and a battlefield slap
        p, q = os.path.join(out_dir, "_send.wav"), os.path.join(out_dir, "_hall.wav")
        sf.write(p, np.stack([send, send], axis=1).astype(np.float32), SR, subtype="FLOAT")
        subprocess.run(["sox", "-V1", p, q, "reverb", "-w", "70", "40", "100", "100", "30", "0"], check=True)
        hall, _ = sf.read(q, always_2d=True)
        hall = hall[: len(st)] if len(hall) >= len(st) else np.pad(hall, ((0, len(st) - len(hall)), (0, 0)))
        st = st + hall
        slap = int(0.14 * SR)
        st[slap:] += np.stack([send[:-slap] * 0.5, send[:-slap] * 0.6], axis=1)
    st = st[: int(length * SR)]
    sf.write(os.path.join(out_dir, "vo.wav"), st.astype(np.float32), SR, subtype="FLOAT")
    json.dump(report, open(os.path.join(out_dir, "vo_timing.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
