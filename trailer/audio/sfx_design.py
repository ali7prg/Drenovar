#!/usr/bin/env python3
"""Battle sound-design layer for the DRENOVAR trailer.

Two parts, both written to one stereo track on the trailer's timeline:
1. Reinforcement, in sync by construction: in every battle clip the take's own game sound is searched for the game's
   sound events (template matching of the build's CC0 sound files - clash, shield, flesh, swing, bow, arrow hit, creature
   roar/hurt/death, war cry ...; three pitch variants because the game varies pitch by +-4 %). Each detected event gets a
   heavier, more detailed layer from the matching pool (CC0 Freesound library + the game's own files): blades on blades,
   arrows into hide, the beast's voice of that clip's creature.
2. Hand-placed cues from sfx.json: war horn, the archers' volley, hooves, roars on the visible attacks, the Forebear's
   stomps, lunge and fall, battle cries of the squad.

    python3 sfx_design.py sfx.json edl.json <takes_dir> <sfx_lib_dir> <game project dir> <out.wav>
"""
import json
import os
import sys

import numpy as np
import soundfile as sf
from scipy.signal import fftconvolve, resample_poly, butter, sosfilt

SR = 48000
AN = 16000           # analysis rate for event detection
FPS = 30

# game sound files to look for in the takes (relative to <game>/assets/audio/sfx), and what each one means
GAME_EVENTS = {
    "clash": ["combat/clash_%d.ogg" % i for i in range(6)],
    "shield": ["combat/shield_%d.ogg" % i for i in range(3)],
    "flesh": ["combat/flesh_%d.ogg" % i for i in range(4)],
    "swing": ["combat/swing_%d.ogg" % i for i in range(3)],
    "bow": ["combat/bow_%d.ogg" % i for i in range(3)] + ["combat/crossbow_%d.ogg" % i for i in range(2)],
    "arrow_hit": ["combat/arrow_hit_%d.ogg" % i for i in range(3)],
    "roar": ["combat/creature_roar_%d.ogg" % i for i in range(3)] + ["forest/roar_%d.ogg" % i for i in range(2)],
    "growl": ["forest/growl_%d.ogg" % i for i in range(3)],
    "hurt": ["combat/creature_hurt_%d.ogg" % i for i in range(3)],
    "death": ["combat/creature_death_%d.ogg" % i for i in range(2)],
    "fall": ["combat/fall_%d.ogg" % i for i in range(2)],
    "warcry": ["voice/war_cry_%d.ogg" % i for i in range(3)],
    "soldier_hurt": ["voice/soldier_hurt_%d.ogg" % i for i in range(3)] + ["voice/soldier_death_%d.ogg" % i for i in range(3)],
}

# design pools: Freesound ids (CC0, sfx_lib/manifest.json) or "game:<path under assets/audio/sfx>"
POOLS = {
    "clash": ["471095", "275159", "334169", "442769", "434896", "30248", "439538", "175949"],
    "shield": ["370203", "138487", "641896", "641895"],
    "flesh": ["276600", "399183", "528834", "385966"],
    "swing": ["268227", "268226", "367182", "420670", "147290"],
    "bow": ["536068", "394179"],
    "arrow_fly": ["427823", "789389"],
    "volley": ["394004"],
    "arrow_hit": ["205938", "536066", "161098"],
    "grunt": ["464485", "661242"],
    "warcry": ["521831", "521830", "521832"],
    "hooves": ["382026", "322448"],
    "neigh": ["269571", "826753"],
    "horn": ["539956", "392180"],
    "stomp": ["841139", "531725"],
    "bodyfall": ["504626", "640204"],
    "debris": ["319222", "536766"],
    # creature voices per creature
    "forebear_roar": ["85568", "320345", "410343", "398908", "476083"],
    "forebear_snarl": ["466830", "147527", "233284"],
    "forebear_death": ["276577"],
    "velkor_roar": ["769934", "469123", "366837"],
    "velkor_snarl": ["222523", "342204"],
    "velkor_pain": ["559621"],
    "tenerys_roar": ["559600", "263115"],
    "tenerys_snarl": ["342204", "190595"],
    "tenerys_pain": ["407474", "559621"],
}
# how each pool is played: [gain dB, pitch semitones (centre), pitch jitter, max length s]
PLAY = {
    "clash": [-9, 0, 1.5, 0.7], "shield": [-11, -1, 1.5, 0.6], "flesh": [-10, -2, 1.5, 0.6], "swing": [-15, 0, 2, 0.5],
    "bow": [-12, 0, 1, 0.5], "arrow_fly": [-14, 0, 1, 0.8], "volley": [-8, 0, 0, 3.5], "arrow_hit": [-11, -1, 1.5, 0.5],
    "grunt": [-13, -1, 1.5, 0.8], "warcry": [-10, -1, 1.0, 2.5], "hooves": [-12, 0, 0, 3.0], "neigh": [-13, 0, 1, 1.6],
    "horn": [-7, -2, 0, 4.5], "stomp": [-7, -3, 1, 1.4], "bodyfall": [-5, -3, 0, 1.8], "debris": [-11, -2, 1, 1.5],
    "forebear_roar": [-6, -5, 1, 3.0], "forebear_snarl": [-8, -4, 1, 2.2], "forebear_death": [-5, -4, 0, 4.0],
    "velkor_roar": [-8, -3, 1, 2.4], "velkor_snarl": [-10, -3, 1, 1.8], "velkor_pain": [-10, -4, 1, 1.0],
    "tenerys_roar": [-8, -2, 1, 2.0], "tenerys_snarl": [-9, -3, 1, 1.6], "tenerys_pain": [-10, -3, 1, 1.0],
}
# game event -> design pools layered on it (creature events use the clip's creature)
LAYER = {
    "clash": ["clash"], "shield": ["shield"], "flesh": ["flesh"], "swing": ["swing"], "bow": ["bow", "+arrow_fly"],
    "arrow_hit": ["arrow_hit"], "roar": ["*_roar"], "growl": ["*_snarl"], "hurt": ["*_pain"], "death": ["*_pain"],
    "fall": ["bodyfall"], "warcry": ["warcry"], "soldier_hurt": ["grunt"],
}
CREATURE = {"h_boss_b": "forebear", "h_boss_c": "forebear", "f_boss_a": "forebear", "c_fight_velkor": "velkor",
            "c_fight_velkor_drift": "velkor", "c_fight_tenerys_city": "tenerys", "e_guardian_tenerys": "tenerys"}
COOLDOWN = {"roar": 1.6, "growl": 1.2, "hurt": 0.8, "death": 2.0, "warcry": 1.2, "soldier_hurt": 0.5, "bow": 0.12,
            "fall": 0.4}


class Lib:
    def __init__(self, lib_dir, game_sfx):
        self.lib_dir, self.game_sfx = lib_dir, game_sfx
        self.manifest = json.load(open(os.path.join(lib_dir, "manifest.json")))
        self.cache = {}

    def load(self, key, sr=SR):
        k = (key, sr)
        if k not in self.cache:
            import librosa
            path = os.path.join(self.game_sfx, key[5:]) if key.startswith("game:") else \
                os.path.join(self.lib_dir, self.manifest[key]["file"])
            y, _ = librosa.load(path, sr=sr, mono=True)
            self.cache[k] = y.astype(np.float64)
        return self.cache[k]


def oneshot(y, maxlen, sr=SR):
    """From the loudest attack: 15 ms before it to maxlen, faded out; peak-normalised."""
    env = np.abs(y)
    hop = int(0.005 * sr)
    fr = np.array([env[i:i + hop].max() for i in range(0, max(1, len(env) - hop), hop)])
    if len(fr) == 0:
        return y
    thr = 0.3 * fr.max()
    start = int(np.argmax(fr > thr)) * hop
    start = max(0, start - int(0.015 * sr))
    seg = y[start:start + int(maxlen * sr)].copy()
    f = min(len(seg) // 3, int(0.12 * sr))
    if f > 0:
        seg[-f:] *= np.linspace(1, 0, f) ** 2
    return seg / (np.abs(seg).max() + 1e-9)


def pitched(y, semis):
    if abs(semis) < 0.05:
        return y
    r = 2 ** (semis / 12)                      # resample = pitch + speed, like a sampler
    up, down = int(round(1000 / r)), 1000
    return resample_poly(y, up, down)


def place(out, y, t, db, pan=0.0):
    s = int(round(t * SR))
    if s >= len(out) or s + len(y) <= 0:
        return
    if s < 0:
        y, s = y[-s:], 0
    y = y[: len(out) - s] * 10 ** (db / 20)
    l, r = np.cos((pan + 1) * np.pi / 4), np.sin((pan + 1) * np.pi / 4)
    out[s:s + len(y), 0] += y * l * 1.414
    out[s:s + len(y), 1] += y * r * 1.414


def play(out, lib, pool, t, rng, db=0.0, pitch=None, pan=None, maxlen=None, sid=None):
    g, p0, pj, ml = PLAY[pool]
    key = sid or POOLS[pool][rng.integers(len(POOLS[pool]))]
    y = oneshot(lib.load(key), maxlen or ml)
    semis = (p0 if pitch is None else pitch) + (rng.uniform(-pj, pj) if pitch is None else 0.0)
    y = pitched(y, semis)
    place(out, y, t, g + db, rng.uniform(-0.35, 0.35) if pan is None else pan)


def ncc(sig, tpl):
    """Normalised cross-correlation of tpl against sig (valid part)."""
    tpl = tpl - tpl.mean()
    nt = np.linalg.norm(tpl) + 1e-9
    c = fftconvolve(sig, tpl[::-1], mode="valid")
    e = np.sqrt(np.maximum(fftconvolve(sig ** 2, np.ones(len(tpl)), mode="valid"), 1e-12))
    return c / (e * nt)


def detect(seg, templates, thr):
    """seg: analysis-rate mono. Returns [(time s, category, score)] after per-category peak picking."""
    found = []
    for cat, tpls in templates.items():
        best = None
        for tpl in tpls:
            if len(tpl) >= len(seg):
                continue
            c = ncc(seg, tpl)
            best = c if best is None else np.maximum(best[: len(c)], c[: len(best)])
        if best is None:
            continue
        dist = int(0.09 * AN)
        i = 0
        while i < len(best):
            if best[i] > thr:
                j = min(len(best), i + dist)
                k = i + int(np.argmax(best[i:j]))
                found.append((k / AN, cat, float(best[k])))
                i = k + dist
            else:
                i += 1
    # where two categories hit the same moment keep the stronger
    found.sort()
    merged = []
    for ev in found:
        if merged and ev[0] - merged[-1][0] < 0.05:
            if ev[2] > merged[-1][2]:
                merged[-1] = ev
        else:
            merged.append(ev)
    return merged


def build_templates(game_sfx):
    import librosa
    tpls = {}
    for cat, files in GAME_EVENTS.items():
        for f in files:
            p = os.path.join(game_sfx, f)
            if not os.path.exists(p):
                continue
            y, _ = librosa.load(p, sr=AN, mono=True)
            y = oneshot(y, 0.35 if cat in ("roar", "growl", "death", "warcry", "hurt") else 0.18, AN)
            for pf in (0.96, 1.0, 1.04):
                tpls.setdefault(cat, []).append(resample_poly(y, int(1000 * pf), 1000))
    return tpls


def main():
    spec = json.load(open(sys.argv[1]))
    edl = json.load(open(sys.argv[2]))
    takes, lib_dir, game, out_path = sys.argv[3:7]
    game_sfx = os.path.join(game, "assets", "audio", "sfx")
    lib = Lib(lib_dir, game_sfx)
    rng = np.random.default_rng(int(spec.get("seed", 7)))
    length = float(edl["length"])
    out = np.zeros((int(length * SR) + SR, 2))
    templates = build_templates(game_sfx)
    thr = float(spec.get("threshold", 0.5))
    auto_db = float(spec.get("auto_db", 0.0))
    report = []
    import librosa
    for c in edl["clips"]:
        if c.get("black") or c.get("dim") or c.get("take") not in CREATURE:
            continue
        creature = CREATURE[c["take"]]
        y, sr = librosa.load(os.path.join(takes, c["take"] + ".wav"), sr=AN, mono=True)
        a = int(c.get("in", 0)) / FPS
        seg = y[int(a * AN): int((a + c["dur"]) * AN)]
        if len(seg) < AN // 10:
            continue
        evs = detect(seg, templates, thr)
        last = {}
        density = []
        for t, cat, score in evs:
            tt = c["t"] + t
            if tt - last.get(cat, -9) < COOLDOWN.get(cat, 0.07):
                continue
            density = [d for d in density if tt - d < 1.0]
            if len(density) >= int(spec.get("max_per_second", 7)) and cat not in ("roar", "growl", "death"):
                continue
            last[cat] = tt
            density.append(tt)
            lvl = auto_db + 6 * (score - thr) / (1 - thr) - 3
            for pool in LAYER[cat]:
                delay = 0.0
                if pool.startswith("+"):
                    pool, delay = pool[1:], 0.05
                if pool.startswith("*"):
                    pool = creature + pool[1:]
                play(out, lib, pool, tt + delay, rng, db=lvl)
            report.append({"t": round(tt, 3), "event": cat, "score": round(score, 2), "clip": c["take"]})
    # hand-placed cues
    for cue in spec.get("cues", []):
        n = int(cue.get("count", 1))
        for k in range(n):
            t = float(cue["t"]) + k * float(cue.get("every", 0.0)) + (rng.uniform(0, float(cue.get("jitter", 0))) if n > 1 else 0)
            play(out, lib, cue["pool"], t, rng, db=float(cue.get("db", 0.0)), pitch=cue.get("pitch"),
                 pan=cue.get("pan"), maxlen=cue.get("maxlen"), sid=cue.get("id"))
        report.append({"t": cue["t"], "event": "cue:" + cue["pool"], "note": cue.get("note", "")})
    # glue: low cut, a short room so the layers sit with the game sound, gentle saturation
    out = sosfilt(butter(2, 35, "highpass", fs=SR, output="sos"), out, axis=0)
    room = np.zeros_like(out)
    for d_ms, g, ch in [(13, 0.22, 0), (19, 0.2, 1), (31, 0.14, 0), (43, 0.12, 1), (71, 0.08, 0), (97, 0.07, 1)]:
        d = int(d_ms * SR / 1000)
        room[d:, ch] += out[:-d, 1 - ch] * g
    out = out + sosfilt(butter(2, 3000, "lowpass", fs=SR, output="sos"), room, axis=0)
    out = np.tanh(out / 0.9) * 0.9
    sf.write(out_path, out[: int(length * SR)].astype(np.float32), SR, subtype="FLOAT")
    json.dump(report, open(os.path.splitext(out_path)[0] + "_events.json", "w"), indent=1)
    from collections import Counter
    print("events", Counter(r["event"] for r in report))


if __name__ == "__main__":
    main()
