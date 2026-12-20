"""Grille dessinée sur un plan : taille des cases et décalage, en pixels.

Les traits fins et suivis sont projetés sur chaque axe, puis comparés à des
peignes de pas régulier. Le même pas doit ressortir nettement sur les deux axes ;
sinon rien n'est rendu : mieux vaut un plan à calibrer qu'un faux calibrage.

Usage : grid.py IMAGE
Sortie : {"cw", "ch", "ox", "oy"} en JSON, ou null.
"""
import json
import sys

import cv2
import numpy as np

LOW, HIGH = 11, 80  # pas cherché (px)
MIN_SCORE, MIN_MARGIN = 4.8, 1.1


def lines(gray, axis):
    # Traits sombres fins (4 px au plus), suivis sur 18 px au moins.
    kernel = np.ones((1, 7) if axis == 0 else (7, 1), "uint8")
    dark = cv2.morphologyEx(gray, cv2.MORPH_BLACKHAT, kernel).astype("float32")
    run = cv2.blur(np.minimum(dark, 18), (1, 19) if axis == 0 else (19, 1))
    long = np.ones((25, 1) if axis == 0 else (1, 25), "uint8")
    mask = cv2.morphologyEx((run > 3).astype("uint8"), cv2.MORPH_OPEN, long)
    return mask * np.minimum(run, 8)


def profile(gray, axis):
    p = lines(gray, axis).sum(axis)
    p[:12] = p[-12:] = 0
    p = p - cv2.blur(p.reshape(1, -1).astype("float32"), (61, 1)).ravel()
    p = np.clip(p / (np.sqrt((p**2).mean()) + 1e-6), -1, 4)
    # Un trait peut tomber un pixel à côté.
    wide = np.maximum(p, np.maximum(np.roll(p, 1), np.roll(p, -1)))
    return wide - wide.mean()


def comb(p, step):
    """(score, décalage, équilibre entre traits pairs et impairs) du pas `step`."""
    offsets = np.arange(0, step, 0.5)
    at = offsets[:, None] + np.arange(int(len(p) / step))[None] * step
    v = np.interp(at.ravel(), np.arange(len(p)), p).reshape(at.shape)
    total = v.sum(1) / np.sqrt(at.shape[1])
    j = total.argmax()
    even, odd = v[j][::2].mean(), v[j][1::2].mean()
    return total[j], offsets[j], min(even, odd) / (max(even, odd) + 1e-6)


def refine(p, step):
    tries = [(*comb(p, s), s) for s in np.arange(step * 0.99, step * 1.01, 0.01)]
    best = max(t[0] for t in tries)
    top = [t for t in tries if t[0] > best * 0.985]
    score, offset, _, s = top[len(top) // 2]
    return s, offset, score


def detect(image):
    gray, factor = cv2.cvtColor(image, cv2.COLOR_BGR2GRAY), 1
    if gray.shape[1] > 2500:
        factor = 4
        gray = cv2.resize(gray, None, fx=0.25, fy=0.25, interpolation=cv2.INTER_AREA)
    if min(gray.shape) < 200:
        return None

    axes = [profile(gray, 0), profile(gray, 1)]
    steps, s = [], float(LOW)
    while s < HIGH:
        steps.append(s)
        s += s * s / len(axes[0]) * 0.06
    found = np.array([[comb(p, s) for s in steps] for p in axes])
    scores = found[:, :, 0] * (found[:, :, 2] > 0.25)
    both = np.minimum(*scores) + 0.35 * np.maximum(*scores)

    order = np.argsort(-both)
    first = order[0]
    # Deuxième pas possible, vraiment différent.
    other = next((i for i in order if abs(steps[i] / steps[first] - 1) > 0.02), None)
    margin = both[first] - (both[other] if other is not None else 0)

    (cw, ox, sx), (ch, oy, sy) = (refine(p, steps[first]) for p in axes)
    if "-v" in sys.argv:
        print(round(cw, 2), round(ch, 2), round(sx, 1), round(sy, 1), round(margin, 1), file=sys.stderr)
    if min(sx, sy) < MIN_SCORE or margin < MIN_MARGIN or abs(cw / ch - 1) > 0.015:
        return None
    # La position est le milieu du trait : un demi-pixel plus loin que son indice.
    return {
        "cw": float(cw * factor),
        "ch": float(ch * factor),
        "ox": float((ox + 0.5) * factor),
        "oy": float((oy + 0.5) * factor),
    }


if __name__ == "__main__":
    picture = cv2.imread(sys.argv[1], 1)
    print(json.dumps(None if picture is None else detect(picture)))
