"""Keep only clips Whisper hears as 'Hallo Ernst': filter.py <in_dir> <keep_dir>. Resumable."""
import os
import re
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

GOOD = re.compile(r"^\W*hall?o\W*ernst\W*$")
_model = None


def judge(path):
    global _model
    if _model is None:
        from faster_whisper import WhisperModel
        _model = WhisperModel("medium", device="cpu", compute_type="int8", cpu_threads=4)
    segs, _ = _model.transcribe(path, language="de", beam_size=3, vad_filter=False,
                                condition_on_previous_text=False)
    heard = " ".join(s.text for s in segs).strip()
    return path, heard, bool(GOOD.match(heard.lower()))


if __name__ == "__main__":
    src, keep = Path(sys.argv[1]), Path(sys.argv[2])
    keep.mkdir(parents=True, exist_ok=True)
    log = src / "whisper.tsv"
    done = {l.split("\t")[0] for l in open(log)} if log.exists() else set()
    todo = sorted(str(p) for p in src.glob("*.wav") if str(p) not in done)
    with ProcessPoolExecutor(6) as ex, open(log, "a") as out:
        for path, heard, ok in ex.map(judge, todo, chunksize=8):
            out.write(f"{path}\t{heard}\t{int(ok)}\n"); out.flush()
            if ok:
                dst = keep / f"{src.name}_{Path(path).name}"
                if not dst.exists():
                    os.link(path, dst)
    rows = [l.rstrip("\n").split("\t") for l in open(log)]
    print(f"{src}: kept {sum(r[2] == '1' for r in rows)}/{len(rows)}")
