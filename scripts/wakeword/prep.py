"""Augmentation data, spectrogram features and the training config, after microWakeWord's
basic_training_notebook. prep.py data | features <clip_dir> <name> | config"""
import os
import subprocess
import sys
from pathlib import Path

import numpy as np
import scipy.io.wavfile


def wav16(src_glob, out_dir):
    import datasets
    from tqdm import tqdm
    Path(out_dir).mkdir(exist_ok=True)
    ds = datasets.Dataset.from_dict({"audio": [str(p) for p in Path(".").glob(src_glob)]})
    ds = ds.cast_column("audio", datasets.Audio(sampling_rate=16000))
    for row in tqdm(ds):
        try:
            a = row["audio"]
        except Exception:  # noqa: BLE001 - a few FMA files are broken
            continue
        name = Path(a["path"]).stem + ".wav"
        scipy.io.wavfile.write(os.path.join(out_dir, name), 16000, (a["array"] * 32767).astype(np.int16))


def data():
    import datasets
    from tqdm import tqdm
    sh = lambda c: subprocess.run(c, shell=True, check=True)  # noqa: E731
    if not Path("mit_rirs/.done").exists():
        Path("mit_rirs").mkdir(exist_ok=True)
        for row in tqdm(datasets.load_dataset("davidscripka/MIT_environmental_impulse_responses", split="train", streaming=True)):
            scipy.io.wavfile.write(f"mit_rirs/{row['audio']['path'].split('/')[-1]}", 16000,
                                   (row["audio"]["array"] * 32767).astype(np.int16))
        Path("mit_rirs/.done").touch()
    hf = "https://huggingface.co/datasets"
    if not Path("audioset_16k/.done").exists():
        import io
        import pyarrow.parquet as pq
        import soundfile as sf
        from scipy.signal import resample_poly
        Path("audioset").mkdir(exist_ok=True)
        Path("audioset_16k").mkdir(exist_ok=True)
        for part in ("00", "01"):
            f = Path(f"audioset/{part}.parquet")
            if not f.exists():
                sh(f"curl -sfL -o {f} {hf}/agkphysics/AudioSet/resolve/main/data/bal_train/{part}.parquet")
            for batch in tqdm(pq.ParquetFile(f).iter_batches(columns=["audio"], batch_size=200)):
                for a in batch.column("audio").to_pylist():
                    try:
                        x, sr = sf.read(io.BytesIO(a["bytes"]), dtype="float32", always_2d=True)
                    except Exception:  # noqa: BLE001 - skip undecodable clips
                        continue
                    x = x.mean(axis=1)
                    if sr != 16000:
                        g = np.gcd(sr, 16000)
                        x = resample_poly(x, 16000 // g, sr // g)
                    scipy.io.wavfile.write(f"audioset_16k/{Path(a['path']).stem}.wav", 16000,
                                           (np.clip(x, -1, 1) * 32767).astype(np.int16))
            f.unlink()
        Path("audioset_16k/.done").touch()
    if not Path("fma_16k/.done").exists():
        Path("fma").mkdir(exist_ok=True)
        sh(f"cd fma && curl -sfL -o fma_xs.zip {hf}/mchl914/fma_xsmall/resolve/main/fma_xs.zip && unzip -q -o fma_xs.zip && rm fma_xs.zip")
        wav16("fma/fma_small/**/*.mp3", "fma_16k")
        Path("fma_16k/.done").touch()
    Path("negative_datasets").mkdir(exist_ok=True)
    for f in ("dinner_party", "dinner_party_eval", "no_speech", "speech"):
        if not Path(f"negative_datasets/{f}").exists():
            sh(f"curl -sfL -o negative_datasets/{f}.zip {hf}/kahrendt/microwakeword/resolve/main/{f}.zip"
               f" && unzip -q negative_datasets/{f}.zip -d negative_datasets && rm negative_datasets/{f}.zip")


def features(clip_dir, name):
    from mmap_ninja.ragged import RaggedMmap
    from microwakeword.audio.augmentation import Augmentation
    from microwakeword.audio.clips import Clips
    from microwakeword.audio.spectrograms import SpectrogramGeneration
    clips = Clips(input_directory=clip_dir, file_pattern="*.wav", max_clip_duration_s=None,
                  remove_silence=False, random_split_seed=10, split_count=0.1)
    aug = Augmentation(
        augmentation_duration_s=3.2,
        augmentation_probabilities={"SevenBandParametricEQ": 0.2, "TanhDistortion": 0.1, "PitchShift": 0.3,
                                    "BandStopFilter": 0.1, "AddColorNoise": 0.2, "AddBackgroundNoise": 0.75,
                                    "Gain": 1.0, "RIR": 0.5},
        impulse_paths=["mit_rirs"], background_paths=["fma_16k", "audioset_16k"],
        background_min_snr_db=-5, background_max_snr_db=10, min_jitter_s=0.195, max_jitter_s=0.205)
    for split, split_name, rep, slide in (("training", "train", 2, 10), ("validation", "validation", 1, 10),
                                          ("testing", "test", 1, 1)):
        out = Path("features") / name / split / "wakeword_mmap"
        if out.exists():
            continue
        out.parent.mkdir(parents=True, exist_ok=True)
        gen = SpectrogramGeneration(clips=clips, augmenter=aug, slide_frames=slide, step_ms=10)
        RaggedMmap.from_generator(out_dir=str(out), sample_generator=gen.spectrogram_generator(split=split_name, repeat=rep),
                                  batch_size=100, verbose=True)


def config():
    import yaml
    feat = lambda d, w, truth, trunc: {"features_dir": d, "sampling_weight": w, "penalty_weight": 1.0,  # noqa: E731
                                        "truth": truth, "truncation_strategy": trunc, "type": "mmap"}
    cfg = {
        "window_step_ms": 10, "train_dir": "trained_models/hallo_ernst",
        "features": [feat("features/positive", 2.0, True, "truncate_start"),
                     feat("features/hardneg", 4.0, False, "truncate_start"),
                     feat("negative_datasets/speech", 10.0, False, "random"),
                     feat("negative_datasets/dinner_party", 10.0, False, "random"),
                     feat("negative_datasets/no_speech", 5.0, False, "random"),
                     feat("negative_datasets/dinner_party_eval", 0.0, False, "split")],
        "training_steps": [20000], "positive_class_weight": [1], "negative_class_weight": [20],
        "learning_rates": [0.001], "batch_size": 128,
        "time_mask_max_size": [0], "time_mask_count": [0], "freq_mask_max_size": [0], "freq_mask_count": [0],
        "eval_step_interval": 500, "clip_duration_ms": 1500,
        "target_minimization": 0.9, "minimization_metric": None, "maximization_metric": "average_viable_recall",
    }
    yaml.dump(cfg, open("training_parameters.yaml", "w"))


if __name__ == "__main__":
    {"data": data, "features": lambda: features(sys.argv[2], sys.argv[3]), "config": config}[sys.argv[1]]()
