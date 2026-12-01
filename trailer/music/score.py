#!/usr/bin/env python3
"""DRENOVAR trailer score — original music, composed in code for this trailer.

Orchestral parts are written as MIDI here and played by FluidSynth with the MuseScore General
soundfont (MIT licence); impacts, braams, risers, whooshes and sub drops are synthesised below.
Everything is driven by the cue sheet (cues.json): the edit decides where the hits land.

    python3 score.py cues.json out_dir

Outputs (48 kHz, stereo, float WAV): stem_orch.wav, stem_perc.wav, stem_fx.wav, music.wav.
"""
import json
import math
import os
import subprocess
import sys

import mido
import numpy as np
import soundfile as sf

SR = 48000
SF2 = "/usr/share/sounds/sf3/MuseScore_General.sf3"
rng = np.random.default_rng(1032)

# ----------------------------------------------------------------------------------------- MIDI

NOTE = {n: i for i, n in enumerate(["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"])}
NOTE.update({"Db": 1, "Eb": 3, "Gb": 6, "Ab": 8, "Bb": 10})


def midi(name):
    """'D3' -> 50."""
    pitch, octave = name[:-1], int(name[-1])
    return 12 * (octave + 1) + NOTE[pitch]


CHORDS = {
    # bass, low pad, upper voicing
    "Dm": ("D2", ["D3", "A3", "D4", "F4", "A4"]),
    "Bb": ("Bb1", ["Bb2", "F3", "Bb3", "D4", "F4"]),
    "F": ("F2", ["F3", "C4", "F4", "A4", "C5"]),
    "C": ("C2", ["C3", "G3", "C4", "E4", "G4"]),
    "Gm": ("G1", ["G2", "D3", "G3", "Bb3", "D4"]),
    "A": ("A1", ["A2", "E3", "A3", "C#4", "E4"]),
    "Am": ("A1", ["A2", "E3", "A3", "C4", "E4"]),
    "Em": ("E2", ["E3", "B3", "E4", "G4", "B4"]),
}
# ostinato cell (16ths) as offsets from the chord's low root (in semitones)
OSTINATO = [0, 0, 12, 0, 7, 0, 12, 0, 0, 0, 12, 0, 7, 10, 12, 7]


class Song:
    def __init__(self, bpm):
        self.bpm = bpm
        self.beat = 60.0 / bpm
        self.events = {}   # track -> list of (time_s, note, vel, dur_s)
        self.programs = {}

    def program(self, track, channel, prog, bank=0, volume=100, pan=64, reverb=40):
        self.programs[track] = (channel, prog, bank, volume, pan, reverb)
        self.events.setdefault(track, [])

    def note(self, track, t, n, vel, dur):
        if isinstance(n, str):
            n = midi(n)
        self.events[track].append((t, n, max(1, min(127, int(vel))), dur))

    def write(self, path, length):
        mid = mido.MidiFile(ticks_per_beat=960)
        tempo = mido.bpm2tempo(120)  # absolute seconds: 120 bpm -> 0.5 s per beat
        tpb = 960

        def ticks(sec):
            return int(round(sec / 0.5 * tpb))

        for track, (ch, prog, bank, vol, pan, rev) in self.programs.items():
            tr = mido.MidiTrack()
            mid.tracks.append(tr)
            tr.append(mido.MetaMessage("set_tempo", tempo=tempo, time=0))
            tr.append(mido.Message("control_change", channel=ch, control=0, value=bank, time=0))
            tr.append(mido.Message("program_change", channel=ch, program=prog, time=0))
            tr.append(mido.Message("control_change", channel=ch, control=7, value=vol, time=0))
            tr.append(mido.Message("control_change", channel=ch, control=10, value=pan, time=0))
            tr.append(mido.Message("control_change", channel=ch, control=91, value=rev, time=0))
            msgs = []
            for t, n, v, d in self.events[track]:
                if t < 0 or t >= length:
                    continue
                msgs.append((ticks(t), 1, n, v))
                msgs.append((ticks(min(t + d, length)), 0, n, 0))
            msgs.sort(key=lambda m: (m[0], m[1]))
            now = 0
            for tk, on, n, v in msgs:
                kind = "note_on" if on else "note_off"
                tr.append(mido.Message(kind, channel=ch, note=n, velocity=v if on else 0, time=tk - now))
                now = tk
        mid.save(path)


def render_midi(mid_path, wav_path, gain=0.6):
    subprocess.run(["fluidsynth", "-ni", "-g", str(gain), "-r", str(SR), "-R", "1", "-C", "1",
                    "-o", "synth.polyphony=512", "-F", wav_path, SF2, mid_path], check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    audio, sr = sf.read(wav_path, always_2d=True)
    assert sr == SR
    return audio.astype(np.float64)


# ----------------------------------------------------------------------------------------- synth

def env_exp(n, tau):
    return np.exp(-np.arange(n) / (tau * SR))


def lowpass(x, cutoff):
    """One-pole low-pass (cutoff may be an array)."""
    cutoff = np.broadcast_to(np.asarray(cutoff, dtype=np.float64), x.shape[:1])
    a = np.exp(-2 * np.pi * cutoff / SR)
    y = np.empty_like(x)
    acc = np.zeros(x.shape[1:]) if x.ndim > 1 else 0.0
    for i in range(len(x)):
        acc = (1 - a[i]) * x[i] + a[i] * acc
        y[i] = acc
    return y


def biquad_bandpass(x, f0, q):
    w0 = 2 * np.pi * f0 / SR
    alpha = np.sin(w0) / (2 * q)
    b0, b1, b2 = alpha, 0.0, -alpha
    a0, a1, a2 = 1 + alpha, -2 * np.cos(w0), 1 - alpha
    from scipy.signal import lfilter
    return lfilter([b0 / a0, b1 / a0, b2 / a0], [1, a1 / a0, a2 / a0], x, axis=0)


def sweep_bandpass(x, f_start, f_end, q=2.0, blocks=64):
    """Band-pass whose centre moves from f_start to f_end (block-wise, cross-faded)."""
    out = np.zeros_like(x)
    n = len(x)
    edges = np.linspace(0, n, blocks + 1).astype(int)
    for b in range(blocks):
        f = f_start * (f_end / f_start) ** ((b + 0.5) / blocks)
        lo, hi = max(0, edges[b] - 2048), min(n, edges[b + 1] + 2048)
        y = biquad_bandpass(x[lo:hi], f, q)
        seg = y[edges[b] - lo: edges[b + 1] - lo]
        out[edges[b]:edges[b + 1]] = seg
    return out


def stereo(x, width=0.0, delay_ms=0.0):
    if x.ndim == 2:
        return x
    d = int(delay_ms * SR / 1000)
    left = x
    right = np.concatenate([np.zeros(d), x[:len(x) - d]]) if d else x
    return np.stack([left * (1 + width * 0.0), right], axis=1)


def impact(dur=2.6, big=1.0):
    n = int(dur * SR)
    t = np.arange(n) / SR
    # pitched-down sub boom
    f = 32 + 70 * np.exp(-t / 0.05)
    phase = 2 * np.pi * np.cumsum(f) / SR
    sub = np.sin(phase) * env_exp(n, 0.9 * big)
    # body thump
    f2 = 60 + 140 * np.exp(-t / 0.02)
    body = np.sin(2 * np.pi * np.cumsum(f2) / SR) * env_exp(n, 0.18)
    # noise crack, low-passed
    noise = rng.standard_normal(n) * env_exp(n, 0.06)
    crack = lowpass(noise, 3500) * 0.6
    x = sub * 0.9 + body * 0.7 + crack
    x = np.tanh(x * 1.6) / np.tanh(1.6)
    l = x
    r = np.concatenate([np.zeros(24), x[:-24]])
    return np.stack([l, r], axis=1) * 0.9


def braam(dur=3.0, root="D1", bright=1.0):
    n = int(dur * SR)
    t = np.arange(n) / SR
    out = np.zeros((n, 2))
    f0 = 440 * 2 ** ((midi(root) - 69) / 12)
    voices = [(1.0, 0.0), (1.0, 0.13), (2.0, -0.09), (2.0, 0.07), (3.0, 0.05), (4.0, -0.04)]
    for i, (mult, det) in enumerate(voices):
        f = f0 * mult * 2 ** (det / 12)
        saw = 2 * ((t * f + rng.random()) % 1.0) - 1
        pan = 0.5 + (0.35 if i % 2 else -0.35)
        out[:, 0] += saw * (1 - pan) / mult ** 0.6
        out[:, 1] += saw * pan / mult ** 0.6
    cutoff = 120 + (1600 * bright) * (1 - np.exp(-t / 0.25)) * np.exp(-t / 1.4)
    out = lowpass(out, cutoff)
    amp = (1 - np.exp(-t / 0.03)) * np.exp(-t / (dur * 0.45))
    out = np.tanh(out * amp[:, None] * 2.2) * 0.55
    return out


def riser(dur, gain=1.0):
    n = int(dur * SR)
    t = np.arange(n) / SR
    noise = rng.standard_normal((n, 2))
    x = sweep_bandpass(noise, 300, 6000, q=1.5)
    ramp = (t / dur) ** 2.2
    tone_f = 110 * 2 ** (3 * t / dur)
    tone = np.sin(2 * np.pi * np.cumsum(tone_f) / SR) * 0.25
    x = x * 0.5 + tone[:, None]
    return x * ramp[:, None] * gain


def whoosh(dur=0.5, up=True, gain=1.0):
    n = int(dur * SR)
    t = np.arange(n) / SR
    noise = rng.standard_normal((n, 2))
    x = sweep_bandpass(noise, 500 if up else 4000, 4000 if up else 400, q=1.2, blocks=24)
    shape = np.sin(np.pi * np.clip(t / dur, 0, 1)) ** 2
    return x * shape[:, None] * 0.7 * gain


def glitch(dur=0.35, gain=1.0):
    """Short digital stutter for the title glitch-in."""
    n = int(dur * SR)
    out = np.zeros((n, 2))
    pos = 0
    while pos < n:
        seg = int(rng.uniform(0.012, 0.045) * SR)
        f = rng.choice([180, 240, 360, 720, 1440, 2880])
        tt = np.arange(min(seg, n - pos)) / SR
        sq = np.sign(np.sin(2 * np.pi * f * tt)) * rng.uniform(0.15, 0.4)
        crush = np.round(rng.standard_normal(len(tt)) * 3) / 3 * rng.uniform(0.0, 0.3)
        out[pos:pos + len(tt), 0] += sq + crush
        out[pos:pos + len(tt), 1] += sq * rng.uniform(0.6, 1.0) - crush
        pos += seg + int(rng.uniform(0.0, 0.02) * SR)
    fade = np.linspace(1, 0.4, n)
    return out * fade[:, None] * gain * 0.5


def sub_drop(dur=1.5):
    n = int(dur * SR)
    t = np.arange(n) / SR
    f = 70 * np.exp(-t / 0.6) + 28
    x = np.sin(2 * np.pi * np.cumsum(f) / SR) * env_exp(n, 0.7)
    return stereo(x * 0.8)


def tick(gain=0.25):
    n = int(0.05 * SR)
    x = rng.standard_normal(n) * env_exp(n, 0.006)
    x = biquad_bandpass(x, 2500, 3)
    return stereo(x * gain * 3)


def envelope(x, attack_ms, release_ms):
    """Peak envelope (instant-ish attack, exponential release) of a stereo signal."""
    from scipy.signal import lfilter
    level = np.max(np.abs(x), axis=1)
    a_r = np.exp(-1.0 / (release_ms * SR / 1000))
    # release smoothing on the running peak: y = max(x, a*y_prev) approximated by filtering a max-pooled signal
    hop = max(1, int(attack_ms * SR / 1000))
    pooled = np.maximum.reduceat(level, np.arange(0, len(level), hop))
    pooled = np.repeat(pooled, hop)[: len(level)]
    return np.maximum(pooled, lfilter([1 - a_r], [1, -a_r], pooled))


def compress(x, threshold_db=-18.0, ratio=3.0, attack_ms=8, release_ms=180, makeup_db=0.0):
    env = envelope(x, attack_ms, release_ms)
    env_db = 20 * np.log10(env + 1e-9)
    over = np.maximum(0.0, env_db - threshold_db)
    gain_db = -over * (1 - 1 / ratio) + makeup_db
    return x * (10 ** (gain_db / 20))[:, None]


def limit(x, ceiling_db=-1.0, release_ms=80):
    """Look-ahead brick-wall limiter (5 ms) followed by a soft clip safety."""
    look = int(0.005 * SR)
    ceiling = 10 ** (ceiling_db / 20)
    env = envelope(np.pad(x, ((0, look), (0, 0)))[look:], 1, release_ms)
    gain = np.minimum(1.0, ceiling / (env + 1e-9))
    from scipy.ndimage import minimum_filter1d
    gain = minimum_filter1d(gain, size=look * 2 + 1)
    y = x * gain[:, None]
    return np.tanh(y / ceiling) * ceiling


def rms_db(x, a=None, b=None):
    seg = x[int((a or 0) * SR): int(b * SR) if b else None]
    return 20 * np.log10(np.sqrt(np.mean(seg ** 2)) + 1e-12)


def mix_in(buf, clip, t, gain=1.0):
    i = int(round(t * SR))
    if i >= len(buf):
        return
    if i < 0:
        clip = clip[-i:]
        i = 0
    j = min(len(buf), i + len(clip))
    buf[i:j] += clip[: j - i] * gain


def reverb(x, room=60, wet_db=-6):
    """sox reverb on a temporary file (wet + dry)."""
    a, b = "/tmp/_rv_in.wav", "/tmp/_rv_out.wav"
    scale = max(1e-9, float(np.max(np.abs(x)))) * 2.5   # headroom: sox works in fixed point
    sf.write(a, x / scale, SR, subtype="FLOAT")
    subprocess.run(["sox", "-V1", a, b, "reverb", "-w", str(room), "50", "100", "100", "20", str(wet_db)], check=True)
    y, _ = sf.read(b, always_2d=True)
    y = y * scale
    n = len(x)
    return y[:n] if len(y) >= n else np.pad(y, ((0, n - len(y)), (0, 0)))


# ----------------------------------------------------------------------------------------- score

def compose(cues, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    length = float(cues["length"])
    bpm = float(cues.get("bpm", 129))
    song = Song(bpm)
    beat = song.beat
    s16 = beat / 4
    song.program("ost_low", 0, 42, volume=110, pan=54, reverb=50)     # cellos
    song.program("ost_mid", 1, 41, volume=96, pan=76, reverb=50)      # violas
    song.program("bass", 2, 43, volume=112, pan=64, reverb=40)        # contrabasses
    song.program("pad", 3, 48, volume=92, pan=64, reverb=80)          # string ensemble
    song.program("brass", 4, 61, volume=108, pan=60, reverb=70)       # brass section
    song.program("horns", 5, 60, volume=100, pan=70, reverb=80)       # french horns
    song.program("choir", 6, 52, volume=88, pan=64, reverb=90)        # choir aahs
    song.program("timp", 7, 47, volume=112, pan=64, reverb=60)        # timpani
    song.program("taiko", 8, 116, volume=120, pan=64, reverb=60)      # taiko
    song.program("trem", 10, 44, volume=80, pan=64, reverb=80)        # tremolo strings
    song.program("perc", 9, 0, bank=0, volume=110, pan=64, reverb=60)   # GM kit on channel 10 (cymbals)

    fx = np.zeros((int((length + 6) * SR), 2))

    def chord_at(t, sec):
        prog = sec.get("chords", ["Dm"])
        per = sec.get("chord_bars", 1) * 4 * beat
        k = int((t - sec["start"]) // per) % len(prog)
        return prog[k]

    # the DRENOVAR theme: a rising minor call and its answer (beats, note, length in beats)
    THEME = [(0, "D4", 1.5), (1.5, "F4", 0.5), (2, "A4", 2), (4, "G4", 1), (5, "F4", 1), (6, "E4", 1.5), (7.5, "F4", 0.5),
             (8, "D4", 3), (12, "A4", 1.5), (13.5, "Bb4", 0.5), (14, "A4", 1), (15, "G4", 1),
             (16, "F4", 2), (18, "E4", 1), (19, "C#4", 1), (20, "D4", 4)]
    for sec in cues["sections"]:
        if not sec.get("theme"):
            continue
        start, end = float(sec["start"]), float(sec["end"])
        shift = int(sec.get("theme_shift", 0))
        loud = float(sec.get("theme_vel", 100))
        voice = sec.get("theme_voice", "horns")
        for b, n, ln in THEME:
            t = start + b * beat
            if t >= end - 0.05:
                break
            song.note(voice, t, midi(n) + shift, loud, min(ln * beat * 0.95, end - t))
            if voice == "brass":
                song.note("horns", t, midi(n) + shift - 12, loud * 0.85, min(ln * beat * 0.95, end - t))
            if sec.get("theme_strings"):
                song.note("trem", t, midi(n) + shift + 12, loud * 0.7, min(ln * beat * 0.95, end - t))

    for sec in cues["sections"]:
        start, end, kind = float(sec["start"]), float(sec["end"]), sec["kind"]
        energy = float(sec.get("energy", 1.0))
        grid = start
        if kind in ("action", "build", "calm", "rush"):
            t = start
            i = 0
            while t < end - 1e-6:
                ch = chord_at(t, sec)
                bass, voicing = CHORDS[ch]
                root = midi(voicing[0])
                # ostinato
                if kind in ("action", "rush") or (kind == "build" and i * s16 >= sec.get("ost_from", 0)):
                    off = OSTINATO[i % 16]
                    acc = 1.0 if i % 4 == 0 else 0.78
                    v = (70 + 40 * energy) * acc
                    if kind == "build":
                        v *= 0.55 + 0.45 * (t - start) / max(0.1, end - start)
                    song.note("ost_low", t, root + off - 12, v, s16 * 0.8)
                    if energy > 0.6:
                        song.note("ost_mid", t, root + off, v * 0.85, s16 * 0.7)
                elif kind == "calm" and i % 8 == 0:
                    song.note("ost_low", t, root - 12, 52 * energy + 20, beat * 1.6)
                # per bar: bass, pad, brass
                if i % 16 == 0:
                    bar_len = min(4 * beat, end - t)
                    song.note("bass", t, bass, 90 + 25 * energy, bar_len * 0.98)
                    if kind != "rush":
                        for n in voicing[:4]:
                            song.note("pad", t, n, 55 + 30 * energy, bar_len)
                    if kind == "action" and energy >= 0.8:
                        for n in voicing[1:4]:
                            song.note("brass", t, n, 85 + 30 * energy, beat * 1.5)
                            song.note("brass", t + beat * 2.5, n, 80 + 25 * energy, beat * 1.2)
                        song.note("choir", t, voicing[2], 70, bar_len)
                        song.note("choir", t, voicing[3], 70, bar_len)
                    if kind == "calm":
                        song.note("horns", t, voicing[2], 62 + 20 * energy, bar_len * 0.95)
                        song.note("horns", t, voicing[3], 55 + 20 * energy, bar_len * 0.95)
                # drums
                if kind in ("action", "rush"):
                    pattern = sec.get("drums", "drive")
                    pos = i % 16
                    hits = {"drive": {0: 1.0, 6: 0.7, 8: 0.9, 11: 0.6, 12: 0.8, 14: 0.7},
                            "half": {0: 1.0, 8: 0.85},
                            "roll": {k: 0.55 + 0.45 * (k % 4 == 0) for k in range(16)}}[pattern]
                    if pos in hits:
                        song.note("taiko", t, 48 if pos % 8 == 0 else 50, 90 + 37 * hits[pos] * energy, 0.4)
                        if pos % 8 == 0:
                            song.note("timp", t, midi(bass) + 12 if midi(bass) + 12 >= 40 else midi(bass) + 24, 100 * energy, 0.6)
                elif kind == "build" and i % 8 == 0:
                    song.note("taiko", t, 48, 60 + 50 * (t - start) / max(0.1, end - start), 0.4)
                elif kind == "build" and sec.get("ticks"):
                    if i % 2 == 0:
                        mix_in(fx, tick(0.12 + 0.18 * (t - start) / max(0.1, end - start)), t)
                t += s16
                i += 1
        elif kind == "drone":
            ch = sec.get("chords", ["Dm"])[0]
            bass, voicing = CHORDS[ch]
            dur = end - start
            song.note("bass", start, bass, 70, dur)
            song.note("pad", start, voicing[0], 50, dur)
            song.note("pad", start, voicing[1], 45, dur)
            song.note("choir", start + 0.2, voicing[2], 55, dur - 0.2)
            song.note("trem", start, voicing[3], 40, dur)
        elif kind == "climax":
            prog = sec.get("chords", ["Dm", "Bb", "Gm", "A"])
            dur = end - start
            seg = dur / len(prog)
            for k, ch in enumerate(prog):
                bass, voicing = CHORDS[ch]
                t0 = start + k * seg
                song.note("bass", t0, bass, 120, seg)
                for n in voicing:
                    song.note("brass", t0, n, 118, seg * 0.95)
                    song.note("pad", t0, n, 100, seg)
                    song.note("trem", t0, n, 90, seg)
                song.note("choir", t0, voicing[2], 105, seg)
                song.note("choir", t0, voicing[3], 105, seg)
                song.note("choir", t0, voicing[4], 100, seg)
            t = start
            i = 0
            while t < end - 1e-6:
                pos = i % 16
                if pos in (0, 3, 6, 8, 10, 12, 14):
                    song.note("taiko", t, 48, 120 if pos in (0, 8) else 100, 0.4)
                if pos % 8 == 0:
                    song.note("timp", t, 50, 120, 0.8)
                ch = prog[min(len(prog) - 1, int((t - start) // seg))]
                root = midi(CHORDS[ch][1][0])
                song.note("ost_low", t, root + OSTINATO[pos] - 12, 115, s16 * 0.8)
                song.note("ost_mid", t, root + OSTINATO[pos], 105, s16 * 0.7)
                t += s16
                i += 1

    # hits, stings and effects from the cue list
    for hit in cues.get("hits", []):
        t, kind = float(hit["t"]), hit["kind"]
        g = float(hit.get("gain", 1.0))
        ch = hit.get("chord", "Dm")
        bass, voicing = CHORDS[ch]
        if kind in ("big", "title", "final"):
            mix_in(fx, impact(3.2 if kind == "final" else 2.4, 1.4 if kind == "final" else 1.0), t, 0.85 * g)
            mix_in(fx, braam(4.5 if kind == "final" else 2.8, "D1" if ch == "Dm" else bass[:-1] + "1", 1.2 if kind != "title" else 0.9), t, 0.7 * g)
            song.note("taiko", t, 48, 127, 0.6)
            song.note("timp", t, 50, 127, 1.2)
            song.note("perc", t, 49, int(110 * g), 3.0)  # crash
            song.note("perc", t, 57, int(100 * g), 3.0)  # crash 2
            for n in voicing[:4]:
                song.note("brass", t, n, int(120 * g), 1.6 if kind != "final" else 3.0)
            song.note("bass", t, bass, 127, 2.0)
            if kind == "title":
                mix_in(fx, glitch(0.4), t - 0.02, 0.6 * g)
        elif kind == "hit":
            mix_in(fx, impact(1.4, 0.6), t, 0.55 * g)
            song.note("taiko", t, 48, int(120 * g), 0.4)
            song.note("timp", t, 50, int(110 * g), 0.6)
        elif kind == "soft":
            mix_in(fx, sub_drop(2.0), t, 0.6 * g)
            song.note("timp", t, 50, int(80 * g), 1.0)
            song.note("perc", t, 52, int(70 * g), 2.5)   # china/cymbal swell
            for n in voicing[:3]:
                song.note("horns", t, n, int(85 * g), 2.6)
        elif kind == "riser":
            d = float(hit.get("dur", 2.0))
            mix_in(fx, riser(d, 0.5 * g), t - d)
            song.note("perc", t - d, 49, 30, d)
        elif kind == "whoosh":
            mix_in(fx, whoosh(float(hit.get("dur", 0.45)), True, g), t - float(hit.get("dur", 0.45)) * 0.7)
        elif kind == "glitch":
            mix_in(fx, glitch(0.35, g), t)
        elif kind == "subdrop":
            mix_in(fx, sub_drop(1.8), t, g)

    mid_path = os.path.join(out_dir, "score.mid")
    song.write(mid_path, length + 4)
    orch = render_midi(mid_path, os.path.join(out_dir, "orch_raw.wav"))
    n = len(fx)
    orch = orch[:n] if len(orch) >= n else np.pad(orch, ((0, n - len(orch)), (0, 0)))
    orch = reverb(orch, room=55, wet_db=-8)
    fxr = reverb(fx, room=70, wet_db=-10)

    # bus levels: the orchestra is levelled to a reference loudness over its action sections, the
    # synthesised hits sit a few dB above it, then the sum goes through a glue compressor
    action = [s for s in cues["sections"] if s["kind"] in ("action", "rush")]
    ref = np.concatenate([orch[int(s["start"] * SR): int(s["end"] * SR)] for s in action]) if action else orch
    orch = compress(orch * 10 ** ((-20.0 - rms_db(ref)) / 20), threshold_db=-22, ratio=2.5, makeup_db=3)
    fx_peak = np.max(np.abs(fxr)) + 1e-9
    fxr = fxr / fx_peak * 10 ** (-7.0 / 20)
    music = orch * 1.0 + fxr * 1.0
    music = compress(music, threshold_db=-14, ratio=2.0, attack_ms=15, release_ms=250)
    # the arc: section levels (dB) after the glue compressor, ramps of 0.25 s between sections
    default_level = {"action": 0.0, "rush": 0.5, "climax": 1.0, "drone": -4.0, "calm": -8.0, "build": -9.0}
    level = np.zeros(len(music))
    for sec in cues["sections"]:
        a, b = int(float(sec["start"]) * SR), int(float(sec["end"]) * SR)
        lv = float(sec.get("level_db", default_level.get(sec["kind"], 0.0)))
        if sec["kind"] == "build":
            level[a:b] = np.linspace(lv, float(sec.get("level_end_db", -2.0)), b - a)
        else:
            level[a:b] = lv
    from scipy.ndimage import uniform_filter1d
    level = uniform_filter1d(level, size=int(0.25 * SR))
    hit_mask = np.zeros(len(music))
    for hit in cues.get("hits", []):
        if hit["kind"] in ("big", "title", "final", "hit"):
            a = int(float(hit["t"]) * SR)
            hit_mask[a:a + int(0.9 * SR)] = 1.0
    hit_mask = uniform_filter1d(hit_mask, size=int(0.1 * SR))
    level = level * (1 - hit_mask)          # hits always at full level
    music *= (10 ** (level / 20))[:, None]
    # hard stops (silence windows) — everything but reverb tails of the stop is muted with short fades
    for stop in cues.get("stops", []):
        a, b = int(stop["from"] * SR), int(stop["to"] * SR)
        fade = int(0.04 * SR)
        keep = float(stop.get("keep", 0.0))
        env = np.ones(len(music))
        env[a:b] = keep
        env[a:a + fade] = np.linspace(1, keep, fade)
        env[b - fade:b] = np.linspace(keep, 1, fade)
        music *= env[:, None]
    # fade out at the end
    fo_a, fo_b = int(cues["fade_out"][0] * SR), int(cues["fade_out"][1] * SR)
    env = np.ones(len(music))
    env[fo_a:fo_b] = np.linspace(1, 0, fo_b - fo_a) ** 1.5
    env[fo_b:] = 0
    music *= env[:, None]
    music = music[: int(length * SR)]
    music = limit(music * 10 ** ((-16.0 - rms_db(music, 0, length - 3)) / 20), ceiling_db=-1.0)
    sf.write(os.path.join(out_dir, "music.wav"), music.astype(np.float32), SR, subtype="FLOAT")
    sf.write(os.path.join(out_dir, "stem_orch.wav"), orch[: len(music)].astype(np.float32), SR, subtype="FLOAT")
    sf.write(os.path.join(out_dir, "stem_fx.wav"), fxr[: len(music)].astype(np.float32), SR, subtype="FLOAT")
    return music


if __name__ == "__main__":
    cues = json.load(open(sys.argv[1]))
    compose(cues, sys.argv[2])
    print("ok")
