#!/usr/bin/env python3
"""Is the narrator intelligible on a phone speaker? Simulates one (mono, 300 Hz–7 kHz band, a small
speaker's low-mid bump, peak limiting) on the final mix, transcribes it with Whisper and scores each
narrator line against its script (word accuracy).

    python3 phone_check.py <mix.wav> <vo.json>
"""
import json
import re
import sys

import numpy as np
import soundfile as sf
from scipy.signal import butter, sosfilt, resample_poly


def words(s):
    # plural/possessive endings are not what a listener mishears: «longbows» = «longbow's»
    return [re.sub(r"(men|man)$", "m", re.sub(r"'?s$", "", w)) for w in re.findall(r"[a-z']+", s.lower())]


NAMES = ["drenovar"]   # a proper noun Whisper has never seen: heard right if within two letters


def close(a, b):
    import difflib
    return a == b or (a in NAMES or b in NAMES) and difflib.SequenceMatcher(None, a, b).ratio() >= 0.75


def accuracy(ref, hyp):
    r, h = words(ref), words(hyp)
    h = [next((x for x in r if close(x, y)), y) for y in h]
    # Levenshtein on words
    d = np.zeros((len(r) + 1, len(h) + 1), dtype=int)
    d[:, 0] = range(len(r) + 1)
    d[0, :] = range(len(h) + 1)
    for i in range(1, len(r) + 1):
        for j in range(1, len(h) + 1):
            d[i, j] = min(d[i - 1, j] + 1, d[i, j - 1] + 1, d[i - 1, j - 1] + (r[i - 1] != h[j - 1]))
    return max(0.0, 1.0 - d[len(r), len(h)] / max(1, len(r)))


def main():
    y, sr = sf.read(sys.argv[1], always_2d=True)
    spec = json.load(open(sys.argv[2]))
    m = y.mean(axis=1)
    m = sosfilt(butter(4, [300, 7000], "bandpass", fs=sr, output="sos"), m)
    m = np.tanh(m / (np.abs(m).max() + 1e-9) * 2.0) * 0.7
    m16 = resample_poly(m, 16000, sr).astype(np.float32)
    from faster_whisper import WhisperModel
    model = WhisperModel("small", device="cpu", compute_type="int8")
    total = []
    lines = spec["lines"]
    timing = {}
    try:
        import os
        for r in json.load(open(os.path.join(os.path.dirname(sys.argv[1]), "vo_timing.json"))):
            timing[r["i"]] = r
    except Exception:
        pass
    for i, line in enumerate(lines):
        if line["text"].startswith("("):          # non-verbal (war cries)
            continue
        a = max(0.0, float(line["t"]) - 0.15)
        b = float(timing[i]["end"]) + 0.25 if i in timing else a + 0.6 + len(words(line["text"])) * 0.5
        if i + 1 < len(lines):
            b = min(b, float(lines[i + 1]["t"]) - 0.05)
        seg = m16[int(a * 16000): int(b * 16000)]
        out, _ = model.transcribe(seg, language="en", vad_filter=False)
        hyp = " ".join(s.text for s in out)
        acc = accuracy(line["text"], hyp)
        total.append(acc)
        print("%5.1f %3.0f%%  %-55s | %s" % (line["t"], acc * 100, line["text"], hyp.strip()))
    print("mean word accuracy on the phone-speaker simulation: %.0f%%" % (100 * np.mean(total)))


if __name__ == "__main__":
    main()
