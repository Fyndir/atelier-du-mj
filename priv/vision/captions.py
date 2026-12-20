"""Légendes manuscrites des illustrations (« Graxis le Minotaure »).

L'OCR des pages lit mal ces lettres cursives posées sur un dessin. Chaque image
est relue seule, à deux échelles, en texte épars.

Usage : captions.py IMAGE…  (chemins lus sur l'entrée standard sans argument)
Sortie : une ligne JSON par image, {"path": …, "texts": [lecture, …]}.
"""
import json
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

import cv2

ENV = {**os.environ, "OMP_THREAD_LIMIT": "1"}


def read(gray, scale):
    big = cv2.resize(gray, None, fx=scale, fy=scale, interpolation=cv2.INTER_CUBIC)
    with tempfile.NamedTemporaryFile(suffix=".png") as f:
        cv2.imwrite(f.name, big)
        out = subprocess.run(
            ["tesseract", f.name, "-", "-l", "fra", "--psm", "11"],
            capture_output=True, text=True, env=ENV, timeout=120,
        ).stdout
    return [" ".join(l.split()) for l in out.splitlines() if l.strip()]


def captions(path):
    gray = cv2.imread(path, 0)
    if gray is None:
        return {"path": path, "texts": []}
    texts = []
    for scale in (1, 1.5, 2, 3):
        try:
            texts += [t for t in read(gray, scale) if t not in texts]
        except (OSError, subprocess.SubprocessError):
            pass
    return {"path": path, "texts": texts}


if __name__ == "__main__":
    paths = sys.argv[1:] or [l.strip() for l in sys.stdin if l.strip()]
    with ThreadPoolExecutor(os.cpu_count() or 2) as pool:
        for r in pool.map(captions, paths):
            print(json.dumps(r, ensure_ascii=False), flush=True)
