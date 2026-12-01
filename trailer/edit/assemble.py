#!/usr/bin/env python3
"""Assembles the DRENOVAR trailer from the edit decision list (edl.json).

Picture: every clip is cut from a recorded take (1920x1080, 60 fps, frame-exact), optionally dimmed
for a title, joined by hard cuts / fades; title cards and the end card are composited on top.
Sound: game sound of each clip (the take's own Movie Maker audio, sample-exact to its frames), the
score (music.wav) and the narrator (vo.wav), mixed with the music ducked under the voice.

    python3 assemble.py edl.json <takes_dir> <titles_dir> <music.wav> <vo.wav|-> <out_prefix> [--draft]
Writes <out_prefix>_video.mkv (picture only), <out_prefix>_mix.wav, <out_prefix>_stems/*.wav and
<out_prefix>.mp4 (master: H.264 High, CRF 14, AAC 320k) — or a quick 960x540 draft with --draft.
"""
import json
import os
import subprocess
import sys

import numpy as np
import soundfile as sf

SR = 48000
FPS = 30


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        print(" ".join(cmd))
        print(r.stderr[-3000:])
        raise SystemExit(1)
    return r


def fr(t):
    return int(round(t * FPS))


def build_picture(edl, takes, titles, out, draft):
    w, h = (960, 540) if draft else (1920, 1080)
    seg_dir = out + "_segs"
    os.makedirs(seg_dir, exist_ok=True)
    listing = []
    for i, c in enumerate(edl["clips"]):
        n = fr(c["t"] + c["dur"]) - fr(c["t"])      # frame-exact on the 60 fps timeline
        seg = os.path.join(seg_dir, "%03d.mkv" % i)
        vf = []
        missing = not c.get("black") and not os.path.exists(os.path.join(takes, c["take"] + ".mkv"))
        if c.get("black") or missing:
            src = ["-f", "lavfi", "-i", "color=c=%s:s=%dx%d:r=%d" % ("0x301010" if missing else "black", w, h, FPS)]
            if missing:
                vf.append("drawtext=text='%s':x=40:y=40:fontsize=%d:fontcolor=white" % (c["take"], 28 if draft else 56))
        else:
            path = os.path.join(takes, c["take"] + ".mkv")
            src = ["-i", path]
            start = int(c.get("in", 0))
            meta = os.path.join(takes, c["take"] + ".json")
            if os.path.exists(meta) and start + n > json.load(open(meta))["frames"]:
                print("WARN clip %d (%s): needs frames %d..%d, the take has %d" % (i, c["take"], start, start + n, json.load(open(meta))["frames"]))
            vf.append("trim=start_frame=%d:end_frame=%d,setpts=PTS-STARTPTS" % (start, start + n))
            if c.get("reverse"):
                vf.append("reverse")
            if c.get("crop"):
                # a punch-in on a 1920x1080 take: [x, y, width] (height follows 16:9)
                cx, cy, cw = c["crop"]
                vf.append("crop=%d:%d:%d:%d" % (cw, round(cw * 9 / 16), cx, cy))
            vf.append("scale=%d:%d:flags=lanczos" % (w, h))
            if edl.get("grade"):
                vf.append(edl["grade"])
            if c.get("dim"):
                k = float(c["dim"])
                vf.append("eq=brightness=%.3f:saturation=%.3f,vignette=PI/4" % (-0.18 * k, 1 - 0.35 * k))
                if c.get("blur"):
                    vf.append("gblur=sigma=%.1f" % float(c["blur"]))
            if c.get("grade"):
                vf.append(c["grade"])
        if c.get("fade_in"):
            vf.append("fade=t=in:st=0:d=%.3f" % float(c["fade_in"]))
        if c.get("fade_out"):
            vf.append("fade=t=out:st=%.3f:d=%.3f" % (n / FPS - float(c["fade_out"]), float(c["fade_out"])))
        vf.append("fps=%d,tpad=stop_mode=clone:stop_duration=3,format=yuv444p" % FPS)   # a take shorter than its clip holds its last frame (flagged below)
        run(["ffmpeg", "-v", "error", "-y"] + src + ["-frames:v", str(n), "-vf", ",".join(vf), "-an",
             "-c:v", "libx264", "-preset", "veryfast" if draft else "medium", "-crf", "20" if draft else "8",
             "-pix_fmt", "yuv444p", seg])
        listing.append("file '%s'" % os.path.abspath(seg))
    open(seg_dir + "/list.txt", "w").write("\n".join(listing) + "\n")
    joined = out + "_joined.mkv"
    run(["ffmpeg", "-v", "error", "-y", "-f", "concat", "-safe", "0", "-i", seg_dir + "/list.txt", "-c", "copy", joined])
    # overlays: titles, logo, end card (PNG sequences with alpha)
    inputs = ["-i", joined]
    chain = "[0:v]null[v0]"
    k = 0
    for o in edl.get("overlays", []):
        k += 1
        seq = os.path.join(titles, o["name"], "%04d.png")
        inputs += ["-framerate", str(FPS), "-i", seq]
        scale = "scale=%d:%d," % (w, h) if draft else ""
        chain += ";[%d:v]%ssetpts=PTS-STARTPTS+%.4f/TB[o%d];[v%d][o%d]overlay=eof_action=pass:enable='between(t,%.4f,%.4f)'[v%d]" % (
            k, scale, o["t"], k, k - 1, k, o["t"], o["t"] + o["dur"], k)
    video = out + "_video.mkv"
    run(["ffmpeg", "-v", "error", "-y"] + inputs + ["-filter_complex", chain, "-map", "[v%d]" % k,
         "-c:v", "libx264", "-preset", "veryfast" if draft else "slow", "-crf", "20" if draft else "10",
         "-pix_fmt", "yuv420p", "-r", str(FPS), video])
    return video


def load(path, length):
    y, sr = sf.read(path, always_2d=True)
    if sr != SR:
        from scipy.signal import resample_poly
        y = resample_poly(y, SR, sr, axis=0)
    if y.shape[1] == 1:
        y = np.repeat(y, 2, axis=1)
    n = int(length * SR)
    return y[:n] if len(y) >= n else np.pad(y, ((0, n - len(y)), (0, 0)))


def game_sound(edl, takes, length):
    out = np.zeros((int(length * SR), 2))
    for c in edl["clips"]:
        if c.get("black") or c.get("mute") or not os.path.exists(os.path.join(takes, c["take"] + ".mkv")):
            continue
        wav = os.path.join(takes, c["take"] + ".wav")
        if not os.path.exists(wav):
            continue
        y, sr = sf.read(wav, always_2d=True)
        start = int(c.get("in", 0)) / FPS
        a, b = int(start * sr), int((start + c["dur"]) * sr)
        seg = y[a:b]
        if sr != SR:
            from scipy.signal import resample_poly
            seg = resample_poly(seg, SR, sr, axis=0)
        if seg.shape[1] == 1:
            seg = np.repeat(seg, 2, axis=1)
        # every clip's game sound to a common level (the takes were mixed by the game for a player at
        # different zooms): RMS to -24 dBFS, boost capped at +22 dB, then the clip's own trim
        rms = np.sqrt(np.mean(seg ** 2)) + 1e-9
        seg = seg * min(10 ** (22 / 20), 10 ** (-24 / 20) / rms)
        f = min(len(seg) // 2, int(0.006 * SR))
        if f > 0:
            ramp = np.linspace(0, 1, f)[:, None]
            seg[:f] *= ramp
            seg[-f:] *= ramp[::-1]
        g = 10 ** (float(c.get("sfx_db", 0.0)) / 20)
        t0 = int(c["t"] * SR)
        out[t0:t0 + len(seg)] += seg[: len(out) - t0] * g
    return out


def envelope(x, att, rel):
    from scipy.signal import lfilter
    level = np.max(np.abs(x), axis=1) if x.ndim == 2 else np.abs(x)
    a = np.exp(-1.0 / (rel * SR))
    return lfilter([1 - a], [1, -a], level)


def mix(edl, takes, music_path, vo_path, out, fx_path=None):
    length = float(edl["length"])
    music = load(music_path, length)
    sfx = game_sound(edl, takes, length)
    vo = load(vo_path, length) if vo_path != "-" else np.zeros_like(music)
    fx = load(fx_path, length) if fx_path else np.zeros_like(music)      # battle sound-design layer
    lv = edl.get("levels", {})
    music *= 10 ** (lv.get("music_db", 0.0) / 20)
    sfx *= 10 ** (lv.get("sfx_db", -6.0) / 20)
    fx *= 10 ** (lv.get("fx_db", 0.0) / 20)
    vo *= 10 ** (lv.get("vo_db", 0.0) / 20)
    # duck music and game sound under the narrator (sidechain, 6 dB / 4 dB)
    env = envelope(vo, 0.01, 0.35)
    env = env / (env.max() + 1e-9)
    duck = np.clip(env * 4, 0, 1)
    from scipy.ndimage import uniform_filter1d
    duck = uniform_filter1d(duck, size=int(0.12 * SR))
    music *= (10 ** (-lv.get("duck_db", 6.0) * duck / 20))[:, None]
    sfx *= (10 ** (-4.0 * duck / 20))[:, None]
    fx *= (10 ** (-lv.get("fx_duck_db", 4.0) * duck / 20))[:, None]
    ceiling = float(lv.get("sfx_ceiling", 0.5))
    sfx = np.tanh(sfx / ceiling) * ceiling
    fx = np.tanh(fx / 0.8) * 0.8
    stems_dir = out + "_stems"
    os.makedirs(stems_dir, exist_ok=True)
    for name, s in (("music", music), ("game_sound", sfx), ("battle_fx", fx), ("narrator", vo)):
        sf.write(os.path.join(stems_dir, name + ".wav"), s.astype(np.float32), SR, subtype="FLOAT")
    total = music + sfx + fx + vo
    path = out + "_mix_raw.wav"
    sf.write(path, total.astype(np.float32), SR, subtype="FLOAT")
    # loudness to -14 LUFS integrated, true peak -1 dBTP (two-pass loudnorm)
    r = run(["ffmpeg", "-nostats", "-i", path, "-af", "loudnorm=I=-14:TP=-1.0:LRA=11:print_format=json", "-f", "null", "-"])
    meas = json.loads(r.stderr[r.stderr.rfind("{"): r.stderr.rfind("}") + 1])
    final = out + "_mix.wav"
    run(["ffmpeg", "-v", "error", "-y", "-i", path, "-af",
         "loudnorm=I=-14:TP=-1.0:LRA=11:measured_I=%s:measured_TP=%s:measured_LRA=%s:measured_thresh=%s:offset=%s:linear=true,aresample=48000" % (
             meas["input_i"], meas["input_tp"], meas["input_lra"], meas["input_thresh"], meas["target_offset"]),
         "-c:a", "pcm_s24le", final])
    return final


def main():
    edl = json.load(open(sys.argv[1]))
    takes, titles, music, vo, out = sys.argv[2:7]
    opts = dict(a[2:].split("=", 1) for a in sys.argv[7:] if a.startswith("--") and "=" in a)
    draft = "--draft" in sys.argv
    # --video=<file>: reuse an already built picture (sound-only revisions); --fx=<wav>: battle sound-design layer
    video = opts.get("video") or build_picture(edl, takes, titles, out, draft)
    audio = mix(edl, takes, music, vo, out, opts.get("fx"))
    if "--no-master" in sys.argv:
        print("wrote", audio)
        return
    master = out + ".mp4"
    run(["ffmpeg", "-v", "error", "-y", "-i", video, "-i", audio, "-map", "0:v", "-map", "1:a",
         "-c:v", "libx264", "-preset", "veryfast" if draft else "slow", "-crf", "23" if draft else "14",
         "-profile:v", "high", "-pix_fmt", "yuv420p", "-r", str(FPS), "-g", "120",
         "-c:a", "aac", "-b:a", "192k" if draft else "320k", "-ar", "48000", "-movflags", "+faststart",
         "-t", str(edl["length"]), master])
    print("wrote", master)


if __name__ == "__main__":
    main()
