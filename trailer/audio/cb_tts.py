#!/usr/bin/env python3
"""Chatterbox TTS (Resemble AI, MIT) through ONNX Runtime: zero-shot voice from a reference clip, with the model's
emotion-exaggeration control — used for the trailer's battle calls (intense, shouted delivery in a character's voice).

Model files: onnx-community/chatterbox-ONNX (speech_encoder, embed_tokens, language_model, conditional_decoder + tokenizer.json).
Sampling follows the original Chatterbox defaults (temperature 0.8, min-p 0.05, repetition penalty 1.2) with a fixed seed,
so a chosen take can be regenerated exactly.

    python3 cb_tts.py <model_dir> <reference.wav> "<text>" <out.wav> [exaggeration] [seed]
"""
import os
import sys

import numpy as np

SR = 24000
START_SPEECH = 6561
STOP_SPEECH = 6562
LAYERS, KV_HEADS, HEAD_DIM = 30, 16, 64


class Chatterbox:
    def __init__(self, model_dir, threads=4):
        import onnxruntime as ort
        from tokenizers import Tokenizer
        so = ort.SessionOptions()
        so.intra_op_num_threads = threads
        p = lambda n: os.path.join(model_dir, "onnx", n + ".onnx")
        self.enc = ort.InferenceSession(p("speech_encoder"), so)
        self.emb = ort.InferenceSession(p("embed_tokens"), so)
        self.lm = ort.InferenceSession(p("language_model"), so)
        self.dec = ort.InferenceSession(p("conditional_decoder"), so)
        self.tok = Tokenizer.from_file(os.path.join(model_dir, "tokenizer.json"))
        self._ref_cache = {}

    def reference(self, ref_path):
        if ref_path not in self._ref_cache:
            import librosa
            a, _ = librosa.load(ref_path, sr=SR)
            a = a[np.newaxis, :].astype(np.float32)
            self._ref_cache[ref_path] = self.enc.run(None, {"audio_values": a})
        return self._ref_cache[ref_path]

    def synth(self, text, ref_path, exaggeration=0.5, seed=0, temperature=0.8, min_p=0.05, rep=1.2, max_tokens=400):
        rng = np.random.default_rng(seed)
        cond_emb, prompt_token, ref_x_vector, prompt_feat = self.reference(ref_path)
        ids = np.array([self.tok.encode(text).ids], dtype=np.int64)
        pos = np.where(ids >= START_SPEECH, 0, np.arange(ids.shape[1])[np.newaxis, :] - 1)
        feed = {"input_ids": ids, "position_ids": pos, "exaggeration": np.array([exaggeration], dtype=np.float32)}
        generated = [START_SPEECH]
        past = None
        mask = None
        for i in range(max_tokens):
            x = self.emb.run(None, feed)[0]
            if i == 0:
                x = np.concatenate((cond_emb, x), axis=1)
                past = {f"past_key_values.{l}.{kv}": np.zeros([1, KV_HEADS, 0, HEAD_DIM], dtype=np.float32)
                        for l in range(LAYERS) for kv in ("key", "value")}
                mask = np.ones((1, x.shape[1]), dtype=np.int64)
            logits, *present = self.lm.run(None, dict(inputs_embeds=x, attention_mask=mask, **past))
            z = logits[0, -1, :].astype(np.float64)
            # repetition penalty on tokens already generated
            g = np.array(generated)
            s = z[g]
            z[g] = np.where(s < 0, s * rep, s / rep)
            z = z / temperature
            pr = np.exp(z - z.max())
            pr /= pr.sum()
            pr[pr < min_p * pr.max()] = 0.0
            pr /= pr.sum()
            nxt = int(rng.choice(len(pr), p=pr))
            generated.append(nxt)
            if nxt == STOP_SPEECH:
                break
            feed = {"input_ids": np.array([[nxt]], dtype=np.int64), "position_ids": np.array([[i + 1]], dtype=np.int64),
                    "exaggeration": np.array([exaggeration], dtype=np.float32)}
            mask = np.concatenate([mask, np.ones((1, 1), dtype=np.int64)], axis=1)
            for j, k in enumerate(past):
                past[k] = present[j]
        speech = np.array([[t for t in generated[1:] if t < START_SPEECH]], dtype=np.int64)
        speech = np.concatenate([prompt_token, speech], axis=1)
        wav = self.dec.run(None, {"speech_tokens": speech, "speaker_embeddings": ref_x_vector,
                                  "speaker_features": prompt_feat})[0]
        return np.squeeze(wav, axis=0).astype(np.float32), SR


if __name__ == "__main__":
    import soundfile as sf
    md, ref, text, out = sys.argv[1:5]
    ex = float(sys.argv[5]) if len(sys.argv) > 5 else 0.5
    seed = int(sys.argv[6]) if len(sys.argv) > 6 else 0
    cb = Chatterbox(md)
    w, sr = cb.synth(text, ref, ex, seed)
    sf.write(out, w, sr)
    print(out, "%.2f s" % (len(w) / sr))
