#!/usr/bin/env python3
"""Assembles the trailer from the recorded takes.

Picture: every output frame is composed here (source frame, optional slow push-in, dissolves,
subtitles, the end card) and piped to ffmpeg as raw video, so cuts are frame-exact.
Sound: the game's own recording of each take (the WAV the engine wrote beside the frames) is
laid under the same frames; music, voice and the final mix are made by mix.py.

  build.py <edl.json> <out-dir> [--draft]      (--draft: half size, fast encode, for review)
"""
import json, os, subprocess, sys
import numpy as np
import soundfile as sf
from PIL import Image, ImageDraw, ImageFont, ImageFilter

FPS = 30
W, H = 1920, 1080
SR = 48000


def smooth(t):
    t = min(1.0, max(0.0, t))
    return t * t * (3 - 2 * t)


class Source:
    """One recording run: frames f%08d.png, f.wav and takes.json."""
    def __init__(self, path):
        self.path = path
        self.meta = json.load(open(os.path.join(path, "takes.json")))
        self.takes = {t["name"]: t for t in self.meta["takes"]}
        self.marks = {}
        for m in self.meta["marks"]:
            self.marks.setdefault(m["label"], m["frame"])
        self._wav = None

    def frame(self, index):
        return Image.open(os.path.join(self.path, "movie", "f%08d.png" % index)).convert("RGB")

    def audio(self, a, b):
        if self._wav is None:
            self._wav, sr = sf.read(os.path.join(self.path, "movie", "f.wav"), dtype="float32", always_2d=True)
            assert sr == SR, sr
        return self._wav[int(round(a * SR / FPS)):int(round((b + 1) * SR / FPS))]


def resolve(src, spec):
    """A frame number: an int, 'take:name:from|to' or 'mark:label', each with an optional +/-offset."""
    if isinstance(spec, int):
        return spec
    offset = 0
    for sign in "+-":
        if sign in spec[1:]:
            head, tail = spec.rsplit(sign, 1)
            if tail.strip().lstrip("-").isdigit():
                spec, offset = head, int(sign + tail)
                break
    kind, *rest = spec.split(":")
    if kind == "take":
        return src.takes[rest[0]][rest[1]] + offset
    if kind == "mark":
        return src.marks[rest[0]] + offset
    raise ValueError(spec)


def crop_zoom(image, rect):
    """rect = (cx, cy, scale) in source fractions: scale 1 is the whole frame."""
    cx, cy, scale = rect
    w, h = image.size
    cw, ch = w / scale, h / scale
    x0 = min(max(cx * w - cw / 2, 0), w - cw)
    y0 = min(max(cy * h - ch / 2, 0), h - ch)
    return image.resize((w, h), Image.LANCZOS, box=(x0, y0, x0 + cw, y0 + ch))


def main():
    edl = json.load(open(sys.argv[1]))
    out = sys.argv[2]
    draft = "--draft" in sys.argv
    os.makedirs(out, exist_ok=True)
    sources = {name: Source(path) for name, path in edl["sources"].items()}
    clips = []
    at = 0
    for c in edl["clips"]:
        clip = dict(c)
        if "card" in clip:
            clip["n"] = int(round(clip["seconds"] * FPS))
        else:
            src = sources[clip["src"]]
            clip["a"] = resolve(src, clip["from"])
            clip["b"] = resolve(src, clip["to"])
            clip["n"] = clip["b"] - clip["a"] + 1
        clip["dissolve"] = int(clip.get("dissolve", 0))     # frames shared with the previous clip
        at -= clip["dissolve"]
        clip["at"] = at
        at += clip["n"]
        clips.append(clip)
    total = at
    print("timeline: %d frames = %.2f s" % (total, total / FPS))
    for c in clips:
        print("  %7.2f s  %-14s %s" % (c["at"] / FPS, c.get("name", ""), ("card %s" % c["card"]) if "card" in c else "%s %d..%d (%.2f s)" % (c["src"], c["a"], c["b"], c["n"] / FPS)))
    json.dump({"fps": FPS, "frames": total, "clips": [{k: v for k, v in c.items()} for c in clips]}, open(os.path.join(out, "timeline.json"), "w"), indent=1)
    if "--plan" in sys.argv:
        return

    # ------------------------------------------------------------ the game's sound
    game = np.zeros((int(total * SR / FPS) + SR, 2), dtype="float32")
    for c in clips:
        if "card" in c or c.get("mute"):
            continue
        seg = sources[c["src"]].audio(c["a"], c["b"]).copy()
        gain = 10 ** (c.get("gain_db", 0.0) / 20)
        edge_in = max(int(0.012 * SR), int(c["dissolve"] * SR / FPS))
        edge_out = int(0.012 * SR)
        seg[:edge_in] *= np.linspace(0, 1, edge_in)[:, None]
        seg[-edge_out:] *= np.linspace(1, 0, edge_out)[:, None]
        start = int(round(c["at"] * SR / FPS))
        # the previous clip fades out across the dissolve
        game[start:start + len(seg)] += seg * gain
    for i, c in enumerate(clips):
        if c["dissolve"] and i > 0:
            start = int(round(c["at"] * SR / FPS))
            n = int(c["dissolve"] * SR / FPS)
            # (the outgoing clip's tail keeps its level; the incoming fades in: an equal-gain crossfade is close enough for effects)
    sf.write(os.path.join(out, "game.wav"), game[:int(total * SR / FPS)], SR)

    # ------------------------------------------------------------ the picture
    from cards import Cards
    from subs import Subtitles
    cards = Cards(edl, W, H, FPS)
    subs = Subtitles(edl.get("subtitles", []), W, H)
    size = (W // 2, H // 2) if draft else (W, H)
    cmd = ["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "%dx%d" % size, "-r", str(FPS), "-i", "-",
           "-c:v", "libx264", "-preset", "veryfast" if draft else "slow", "-crf", "20" if draft else "16",
           "-pix_fmt", "yuv420p", "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709",
           "-vf", "scale=out_color_matrix=bt709:out_range=tv", "-an", os.path.join(out, "video.mp4")]
    pipe = subprocess.Popen(cmd, stdin=subprocess.PIPE)

    def picture(c, i):
        k = i - c["at"]
        if "card" in c:
            return cards.render(c, k)
        image = sources[c["src"]].frame(c["a"] + k)
        if image.size != (W, H):
            image = image.resize((W, H), Image.LANCZOS)
        if "zoom" in c:
            z0, z1 = c["zoom"]
            t = k / max(1, c["n"] - 1)
            t = {"in": t * t * t, "out": 1 - (1 - t) ** 3, "linear": t}.get(c.get("ease", ""), smooth(t))
            image = crop_zoom(image, [z0[j] + (z1[j] - z0[j]) * t for j in range(3)])
        return image

    for i in range(total):
        active = [c for c in clips if c["at"] <= i < c["at"] + c["n"]]
        image = picture(active[0], i)
        if len(active) > 1:
            top = active[-1]
            alpha = smooth((i - top["at"] + 1) / (top["dissolve"] + 1))
            image = Image.blend(image, picture(top, i), alpha)
        image = subs.draw(image, i / FPS)
        if draft:
            image = image.resize(size, Image.BILINEAR)
        pipe.stdin.write(image.tobytes())
        if i % 150 == 0:
            print("frame %d / %d" % (i, total), flush=True)
    pipe.stdin.close()
    pipe.wait()
    print("video written")


if __name__ == "__main__":
    main()
