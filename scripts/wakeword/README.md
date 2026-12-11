# Wake word "Hallo Ernst"

Trains `assets/wakeword/hallo_ernst.tflite` with [microWakeWord](https://github.com/kahrendt/microWakeWord) at 4665173c.
Runs on ernst in a throwaway `python:3.11-bookworm` podman container, work dir `/srv/state/wakeword-train` (= `/w`), with a venv holding microWakeWord, `datasets<4`, tensorboard, piper-tts 1.3, faster-whisper; `venv-psg` holds piper-sample-generator (git) with torch CPU.

- `gen.py`: German Piper voices (not `mls`: it speaks gibberish), positives and near-miss negatives.
- `filter.py`: keeps only clips Whisper hears as "Hallo Ernst" (German 84 %, English LibriTTS 70 %).
- `prep.py`: augmentation data, features, config. `run.sh`: all stages, resumable. `train_v2.sh` + `v2cfg.py`: the shipped model (40k steps, SpecAugment).

Run with `podman run --pids-limit=-1 …`: the default limit starves onnxruntime of threads.
Test (noisy, synthetic): 16 % missed at 0 false accepts/h, cutoff 0.85.
