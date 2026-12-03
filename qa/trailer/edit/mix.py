#!/usr/bin/env python3
"""The sound of the trailer: the game's recorded effects (game.wav from build.py), the two themes
from the game's sound bank cut to the picture, and the narrator. Music and effects sit back
while the narrator speaks; the result is levelled for online video (-15 LUFS, peaks under -1 dBTP).

  mix.py <edl.json> <out-dir>
"""
import json, os, subprocess, sys
import numpy as np
import soundfile as sf
import librosa
import pyloudnorm

SR = 48000


def load(path, start=0.0, end=None):
    y, sr = librosa.load(path, sr=SR, mono=False, offset=start, duration=None if end is None else end - start)
    if y.ndim == 1:
        y = np.stack([y, y])
    return y.T.astype("float32")


def db(x):
    return 10 ** (x / 20)


def fade(seg, fade_in, fade_out):
    n = len(seg)
    a = min(n, int(fade_in * SR))
    b = min(n, int(fade_out * SR))
    if a > 0:
        seg[:a] *= np.sin(np.linspace(0, np.pi / 2, a))[:, None] ** 2 if a < SR // 20 else np.sin(np.linspace(0, np.pi / 2, a))[:, None]
    if b > 0:
        seg[-b:] *= np.cos(np.linspace(0, np.pi / 2, b))[:, None]
    return seg


def place(bus, seg, at):
    start = int(round(at * SR))
    if start < 0:
        seg = seg[-start:]
        start = 0
    end = min(len(bus), start + len(seg))
    bus[start:end] += seg[:end - start]


def envelope(x, window=0.05):
    """Short-term level of a stem (mono RMS), one value per sample."""
    mono = x.mean(axis=1) ** 2
    n = int(window * SR)
    kernel = np.ones(n) / n
    return np.sqrt(np.convolve(mono, kernel, mode="same"))


def duck_curve(voice, depth_db, threshold_db=-42.0, attack=0.12, release=0.45, lookahead=0.10, hold=0.25):
    """Gain for a stem that steps back while the narrator speaks."""
    active = (envelope(voice) > db(threshold_db)).astype("float32")
    # hold: bridge the gaps between words
    n = int(hold * SR)
    active = np.minimum(1.0, np.convolve(active, np.ones(n), mode="same"))
    active = (active > 0).astype("float32")
    shift = int(lookahead * SR)
    active = np.concatenate([active[shift:], np.zeros(shift, dtype="float32")])
    out = np.empty_like(active)
    level = 0.0
    up = 1.0 / (attack * SR)
    down = 1.0 / (release * SR)
    # block-wise smoothing (a per-sample Python loop would take minutes)
    block = 48
    for i in range(0, len(active), block):
        target = float(active[i:i + block].max())
        level = min(target, level + up * block) if target > level else max(target, level - down * block)
        out[i:i + block] = level
    return db(depth_db * out)[:, None]


def main():
    edl = json.load(open(sys.argv[1]))
    out = sys.argv[2]
    timeline = json.load(open(os.path.join(out, "timeline.json")))
    total = timeline["frames"] / timeline["fps"]
    n = int(total * SR)
    game, sr = sf.read(os.path.join(out, "game.wav"), dtype="float32", always_2d=True)
    game = game[:n]
    music = np.zeros((n, 2), dtype="float32")
    voice = np.zeros((n, 2), dtype="float32")
    extra = np.zeros((n, 2), dtype="float32")
    for m in edl.get("music", []):
        seg = load(m["file"], m.get("start", 0.0), m.get("end")) * db(m.get("gain_db", 0.0))
        place(music, fade(seg, m.get("fade_in", 0.01), m.get("fade_out", 0.01)), m["at"])
    for v in edl.get("voice", []):
        seg = load(v["file"]) * db(v.get("gain_db", 0.0))
        place(voice, fade(seg, 0.005, 0.02), v["at"])
    for s in edl.get("sfx", []):
        seg = load(s["file"], s.get("start", 0.0), s.get("end")) * db(s.get("gain_db", 0.0))
        place(extra, fade(seg, s.get("fade_in", 0.003), s.get("fade_out", 0.03)), s["at"])
    levels = edl.get("levels", {})
    game = game * db(levels.get("game_db", 0.0))
    music = music * db(levels.get("music_db", -6.0))
    # Automation: [[time, dB], ...] per stem, linear between points.
    for stem, name in ((game, "game"), (music, "music")):
        points = edl.get("automation", {}).get(name)
        if points:
            t = np.arange(n) / SR
            curve = np.interp(t, [p[0] for p in points], [p[1] for p in points])
            stem *= db(curve)[:, None].astype("float32")
    music_duck = duck_curve(voice, levels.get("music_duck_db", -9.0))
    game_duck = duck_curve(voice, levels.get("game_duck_db", -4.0))
    mix = game * game_duck + extra * game_duck + music * music_duck + voice
    meter = pyloudnorm.Meter(SR)
    target = levels.get("lufs", -15.0)
    loud = meter.integrated_loudness(mix)
    mix *= db(target - loud)
    sf.write(os.path.join(out, "premaster.wav"), mix, SR, subtype="FLOAT")
    for name, stem in (("stem_game", game * game_duck + extra * game_duck), ("stem_music", music * music_duck), ("stem_voice", voice)):
        sf.write(os.path.join(out, name + ".wav"), stem * db(target - loud), SR, subtype="PCM_24")
    # True-peak limiter (4x oversampled inside ffmpeg's alimiter) and the final measure.
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", os.path.join(out, "premaster.wav"), "-af",
                    "alimiter=limit=%.3f:attack=4:release=60:level=disabled:asc=1" % db(levels.get("ceiling_db", -1.5)),
                    "-ar", str(SR), "-c:a", "pcm_s24le", os.path.join(out, "mix.wav")], check=True)
    final, _ = sf.read(os.path.join(out, "mix.wav"), dtype="float32", always_2d=True)
    print("mix: %.1f LUFS before limiting, %.1f LUFS after, sample peak %.2f dBFS" % (
        loud + (target - loud), meter.integrated_loudness(final), 20 * np.log10(np.abs(final).max() + 1e-9)))
    for name, stem in (("voice", voice), ("music", music * music_duck), ("game", game * game_duck)):
        active = stem[np.abs(stem).max(axis=1) > 1e-4]
        if len(active) > SR:
            print("  %s: %.1f LUFS while sounding (in the mix: %+.1f dB)" % (name, meter.integrated_loudness(active), target - loud))


if __name__ == "__main__":
    main()
