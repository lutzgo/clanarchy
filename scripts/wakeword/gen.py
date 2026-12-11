"""Generate 16 kHz clips with German Piper voices: gen.py <voices_dir> <out_dir> <count> <pos|neg>"""
import random
import sys
import wave
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np
from scipy.signal import resample_poly

POS = ["Hallo Ernst", "Hallo Ernst!", "Hallo, Ernst.", "Hallo Ernst?", "hallo ernst", "Hallo Ernst,", "Hallo, Ernst!"]
NEG = ["Hallo", "Ernst", "Hallo Erna", "Hallo Ernie", "Hallo Herbst", "Hallo Kunst", "Hallo, erst",
       "Halt, Ernst", "Hallo Ernesto", "Also Ernst", "Hallo Horst", "Hallo Ernte", "Hallo zusammen",
       "Hallo Erde", "Ganz im Ernst", "Im Ernst?", "Hallo Elsa", "Hallo Erik", "Na, alles klar?",
       "Hallo Fenster", "Alle Ernten", "Hallo Ines", "Hallo Mama", "Hallo Papa", "Hallo Bernd"]
# (voice, weight, speakers)
VOICES = [("de_DE-thorsten-high", 0.12, 1), ("de_DE-thorsten-medium", 0.08, 1),
          ("de_DE-thorsten_emotional-medium", 0.25, 8), ("de_DE-kerstin-medium", 0.15, 1),
          ("de_DE-eva_k-x_low", 0.1, 1), ("de_DE-ramona-low", 0.1, 1), ("de_DE-karlsson-low", 0.1, 1),
          ("de_DE-pavoque-low", 0.1, 1)]

_voices = {}


def _voice(vdir, name):
    from piper import PiperVoice
    if name not in _voices:
        _voices[name] = PiperVoice.load(f"{vdir}/{name}.onnx")
    return _voices[name]


def job(args):
    vdir, out, idx, seed, kind = args
    from piper import SynthesisConfig
    rnd = random.Random(seed)
    name, _, speakers = rnd.choices(VOICES, weights=[v[1] for v in VOICES])[0]
    text = rnd.choice(POS if kind == "pos" else NEG)
    voice = _voice(vdir, name)
    cfg = SynthesisConfig(speaker_id=rnd.randrange(speakers) if speakers > 1 else None,
                          length_scale=rnd.uniform(0.75, 1.25), noise_scale=rnd.uniform(0.3, 1.0),
                          noise_w_scale=rnd.uniform(0.4, 1.2))
    audio = np.concatenate([c.audio_int16_array for c in voice.synthesize(text, syn_config=cfg)])
    sr = voice.config.sample_rate
    if sr != 16000:
        g = np.gcd(sr, 16000)
        audio = np.clip(resample_poly(audio.astype(np.float32), 16000 // g, sr // g), -32768, 32767).astype(np.int16)
    with wave.open(str(Path(out) / f"{idx:06d}.wav"), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000); w.writeframes(audio.tobytes())
    return f"{idx:06d}\t{name}\t{cfg.speaker_id}\t{text}"


if __name__ == "__main__":
    vdir, out, count, kind = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
    Path(out).mkdir(parents=True, exist_ok=True)
    base = 1000 if kind == "pos" else 900000
    todo = [(vdir, out, i, base + i, kind) for i in range(count) if not (Path(out) / f"{i:06d}.wav").exists()]
    with ProcessPoolExecutor(16) as ex, open(Path(out) / "index.tsv", "a") as idx:
        for line in ex.map(job, todo, chunksize=20):
            idx.write(line + "\n")
    print(f"{kind}: {count} clips in {out}")
