#!/usr/bin/env python3
"""The narrator: every line of script.json spoken by Kokoro-82M (Apache-2.0 model and voices, run
locally through kokoro-onnx), lightly finished (high-pass, gentle compression, level), and timed:
the words' own times (faster-whisper) give the subtitle cues.

  voice.py <script.json> <out-dir>      script.json: {"voice", "speed", "lines": [{"id", "text", "say"?, "subs"?}]}
`say` is what the model reads when a name needs a respelling; `subs` splits the line into cues.
"""
import json, os, re, sys
import numpy as np
import soundfile as sf
import librosa
import scipy.signal as ss

MODEL = os.environ.get("KOKORO_DIR", "/opt/drenovar-cap/tts")
SR_OUT = 48000


def finish(y, sr):
    y = librosa.resample(y.astype("float32"), orig_sr=sr, target_sr=SR_OUT)
    b, a = ss.butter(2, 85 / (SR_OUT / 2), "high")
    y = ss.filtfilt(b, a, y).astype("float32")
    # gentle 2.5:1 compression above -22 dBFS on a 10 ms envelope, so quiet word ends stay audible under music
    env = np.sqrt(ss.filtfilt(*ss.butter(1, 30 / (SR_OUT / 2), "low"), y ** 2).clip(1e-9))
    level = 20 * np.log10(env)
    over = np.maximum(0.0, level + 22.0)
    y = y * 10 ** (-(over * (1 - 1 / 2.5)) / 20)
    return (y / np.abs(y).max() * 10 ** (-3.0 / 20)).astype("float32")


def main():
    script = json.load(open(sys.argv[1]))
    out = sys.argv[2]
    os.makedirs(out, exist_ok=True)
    from kokoro_onnx import Kokoro
    k = Kokoro(os.path.join(MODEL, "kokoro-v1.0.onnx"), os.path.join(MODEL, "voices-v1.0.bin"))
    voice, speed = script["voice"], script.get("speed", 1.0)
    lang = "en-gb" if voice.startswith("b") else "en-us"
    from faster_whisper import WhisperModel
    asr = WhisperModel("small.en", device="cpu", compute_type="int8", cpu_threads=2)
    report = []
    for line in script["lines"]:
        audio, sr = k.create(line.get("say", line["text"]), voice=voice, speed=line.get("speed", speed), lang=lang)
        idx = np.where(np.abs(audio) > 0.008)[0]
        audio = audio[max(0, idx[0] - int(0.03 * sr)): idx[-1] + int(0.12 * sr)]
        y = finish(audio, sr)
        path = os.path.join(out, line["id"] + ".wav")
        sf.write(path, y, SR_OUT, subtype="PCM_24")
        y16 = librosa.resample(y, orig_sr=SR_OUT, target_sr=16000)
        segs, _ = asr.transcribe(y16, language="en", word_timestamps=True, beam_size=5)
        words = [(w.start, w.end, w.word.strip()) for s in segs for w in s.words]
        heard = " ".join(w[2] for w in words)
        # Cue times: each cue of `subs` takes as many heard words as it has written words.
        cues = []
        parts = line.get("subs", [line["text"]])
        at = 0
        for part in parts:
            n = len(part.split())
            chunk = words[at:at + n] or words[-1:]
            cues.append({"text": part, "start": round(chunk[0][0], 3), "end": round(chunk[-1][1], 3)})
            at += n
        report.append({"id": line["id"], "file": path, "seconds": round(len(y) / SR_OUT, 3), "text": line["text"], "heard": heard,
                       "words_written": len(line["text"].split()), "words_heard": len(words), "cues": cues})
        print("%-4s %.2f s | %s" % (line["id"], len(y) / SR_OUT, heard))
    json.dump({"voice": voice, "speed": speed, "lines": report}, open(os.path.join(out, "voice.json"), "w"), indent=1)
    print("words: %d, speech: %.1f s" % (sum(r["words_written"] for r in report), sum(r["seconds"] for r in report)))


if __name__ == "__main__":
    main()
