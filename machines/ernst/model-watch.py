"""Tell the household when a model that could replace the resident one is published.

Once a day, list the newest GGUF repositories on Hugging Face from the uploaders that quantise
everything worth running within days of release (`AUTHORS`). A repository is a CANDIDATE when its
name says it fits ernst's card next to the TV's reserve (`fits`), and is announced once over ntfy.
Its weights are not on disk yet, or it would not be new.

The first run only remembers what exists, so switching this on does not announce a backlog.
Nothing here downloads, changes or benchmarks anything: an upgrade is a measured bake-off and a
PR (clan.nix, "ernst: the model set"), and this only says that one may be worth running.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import urllib.request

AUTHORS = ("unsloth",)
STATE = os.environ.get("STATE", "/srv/state/model-watch/seen.json")
MODELS_DIR = os.environ.get("MODELS_DIR", "/srv/state/local-ai/models")
API = "https://huggingface.co/api/models?author={a}&search=GGUF&sort=createdAt&direction=-1&limit=100"

# "Qwen4-35B-A3B", "gemma-4-26B-A4B", "Mistral-Small-3.2-24B": total size, and active size for an MoE.
# Re-uploads and offshoots of a model already announced: the same weights with a speculative-decoding
# head or quantisation-aware training, or a fine-tune for a narrow domain.
_VARIANT = re.compile(r"-MTP|-qat|/med|diffusion|abliterat|uncensor|distill", re.IGNORECASE)

_SIZE = re.compile(r"(?<![\d.])(\d+(?:\.\d+)?)B(?:-A(\d+(?:\.\d+)?)B)?(?![a-z])", re.IGNORECASE)


def fits(name: str) -> bool:
    """Plausible on a 24 GiB card at ~4 bit with the TV's 1.6 GiB reserve, and fast enough to talk to.

    An MoE of 20-60B total (experts can sit in RAM, `--n-cpu-moe`), or a dense model of 14-36B.
    Below that it is not an upgrade; above it it does not load. A name with no size is skipped,
    and so is a variant of a model (`_VARIANT`).
    """
    if _VARIANT.search(name):
        return False
    sizes = _SIZE.findall(name)
    if not sizes:
        return False
    total, active = float(sizes[-1][0]), sizes[-1][1]
    if active:
        return 20 <= total <= 60 and float(active) <= 12
    return 14 <= total <= 36


def family(name: str) -> str:
    """'unsloth/Qwen3.6-35B-A3B-GGUF' -> 'qwen3.6-35b-a3b', for comparison with files on disk."""
    return name.split("/")[-1].lower().removesuffix("-gguf")


def on_disk() -> set[str]:
    try:
        names = os.listdir(MODELS_DIR)
    except OSError:
        return set()
    return {n.lower() for n in names if n.lower().endswith(".gguf")}


def latest(author: str) -> list[dict]:
    req = urllib.request.Request(API.format(a=author), headers={"User-Agent": "model-watch"})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)


def notify(title: str, body: str, url: str) -> None:
    subprocess.run(
        [os.environ["NOTIFY"], title, body, url],
        check=False,
    )


def main() -> int:
    try:
        with open(STATE) as fh:
            seen = set(json.load(fh))
        first = False
    except FileNotFoundError:
        seen, first = set(), True

    disk = on_disk()
    resident = sorted(f for f in disk if not f.startswith("mmproj"))
    fresh = []
    for author in AUTHORS:
        for repo in latest(author):
            rid = repo.get("id") or repo.get("modelId") or ""
            if not rid or rid in seen:
                continue
            seen.add(rid)
            if not fits(rid):
                continue
            if any(f.startswith(family(rid)) for f in disk):
                continue
            fresh.append((rid, (repo.get("createdAt") or "")[:10]))

    os.makedirs(os.path.dirname(STATE), exist_ok=True)
    with open(STATE + ".tmp", "w") as fh:
        json.dump(sorted(seen), fh)
    os.replace(STATE + ".tmp", STATE)

    if first:
        print(f"first run: remembered {len(seen)} repositories, announced none")
        return 0
    for rid, created in fresh:
        body = (f"{rid.split('/')[-1]} was published on {created} and could fit ernst's card. "
                f"On disk now: {', '.join(resident) or 'nothing'}. An upgrade is a measured "
                "bake-off (VRAM under load, tok/s, tool calls) before any switch; ask Claude to run it.")
        notify(f"New local model: {rid.split('/')[-1]}", body, f"https://huggingface.co/{rid}")
        print("announced", rid)
    if not fresh:
        print("nothing new that fits")
    return 0


if __name__ == "__main__":
    sys.exit(main())
