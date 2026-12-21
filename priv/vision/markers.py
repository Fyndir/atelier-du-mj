"""Marqueurs numérotés d'un plan (disques clairs à chiffre sombre).

Usage : markers.py <image>. Une ligne JSON : [{"n", "x", "y", "r"}], x et y en
fractions de l'image. Disques blancs isolés (composantes claires et rondes),
puis cercles de Hough de même taille (disque clair posé sur un sol clair) ; le
chiffre est lu par Tesseract. Banc d'essai sur les 35 plans du livre : 56 % des
numéros lus avant, 71 % après ; lecture par vote (deux
chiffres) : 64 % → 79 % des numéros des points d'intérêt, doublons 47 → 15.
"""
import json
import os
import subprocess
import sys
import tempfile

import cv2
import numpy as np


def prepare(gray, mask_ratio):
    g = cv2.resize(gray, None, fx=4, fy=4, interpolation=cv2.INTER_CUBIC)
    _, t = cv2.threshold(g, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)
    h, w = t.shape
    # Hors du disque : blanc (son contour gêne la lecture).
    mask = np.zeros_like(t)
    cv2.circle(mask, (w // 2, h // 2), int(min(w, h) * mask_ratio), 255, -1)
    t = np.where(mask > 0, t, 255).astype(np.uint8)
    return cv2.copyMakeBorder(t, 24, 24, 24, 24, cv2.BORDER_CONSTANT, value=255)


# Tesseract lit mieux ces chiffres en ligne libre qu'avec une liste blanche de
# chiffres (qui rend souvent vide) ; on corrige ensuite les confusions
# courantes : « l », « I », « | », « ! » pour 1, « S » pour 5, ponctuation.
_GLYPHS = str.maketrans({"I": "1", "l": "1", "|": "1", "i": "1", "!": "1", "S": "5"})


def clean(txt):
    txt = txt.strip().strip("()[]{}‘’'\"`.,:;-—_~").translate(_GLYPHS)
    return txt if txt.isdigit() and 1 <= len(txt) <= 2 and int(txt) > 0 else ""


# Un seul essai perd souvent un chiffre d'un nombre à deux chiffres (« 13 »
# lu « 3 ») : on lit le disque de plusieurs façons et on garde la lecture la
# plus fréquente, la plus longue à égalité.
_READS = ((0.30, ["--psm", "7"]), (0.36, ["--psm", "7"]), (0.42, ["--psm", "7"]),
          (0.36, ["--psm", "8", "-c", "tessedit_char_whitelist=0123456789"]))


def read_number(gray):
    votes = {}
    for ratio, args in _READS:
        fd, path = tempfile.mkstemp(suffix=".png")
        os.close(fd)
        try:
            cv2.imwrite(path, prepare(gray, ratio))
            out = subprocess.run(
                ["tesseract", path, "stdout"] + args,
                capture_output=True, text=True, timeout=20,
            ).stdout
        finally:
            os.remove(path)
        n = clean(out)
        if n:
            votes[n] = votes.get(n, 0) + 1
    if not votes:
        return ""
    return max(votes, key=lambda n: (votes[n], len(n)))


def markers(path):
    img = cv2.imread(path, cv2.IMREAD_GRAYSCALE)
    if img is None:
        return []
    h, w = img.shape
    _, bw = cv2.threshold(img, 200, 255, cv2.THRESH_BINARY)
    n, labels, stats, _ = cv2.connectedComponentsWithStats(bw, 8)
    rmin, rmax = w * 0.006, w * 0.03
    found = []
    for i in range(1, n):
        x, y, cw, ch, _ = stats[i]
        if not (rmin * 2 <= cw <= rmax * 2 and rmin * 2 <= ch <= rmax * 2):
            continue
        if abs(cw - ch) > 0.2 * max(cw, ch):
            continue
        comp = (labels[y:y + ch, x:x + cw] == i).astype(np.uint8)
        filled = comp.copy()
        cnts, _ = cv2.findContours(comp, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
        cv2.drawContours(filled, cnts, -1, 1, -1)
        r = (cw + ch) / 4
        area = filled.sum()
        circ = area / (np.pi * r * r)
        holes = area - comp.sum()
        # Un disque plein, percé par le chiffre.
        if circ < 0.8 or circ > 1.15 or holes < 0.05 * area or holes > 0.5 * area:
            continue
        crop = img[max(0, y - 2):y + ch + 2, max(0, x - 2):x + cw + 2]
        txt = read_number(crop)
        if txt.isdigit() and 1 <= len(txt) <= 2 and int(txt) > 0:
            found.append({"n": int(txt), "x": round((x + cw / 2) / w, 4), "y": round((y + ch / 2) / h, 4), "r": r})
    # Les marqueurs d'un plan ont tous la même taille : on écarte les autres.
    # Référence : la taille la plus partagée, la plus petite à égalité.
    if found:
        def peers(m):
            return sum(1 for o in found if 0.75 * m["r"] <= o["r"] <= 1.33 * m["r"])

        ref = min(found, key=lambda m: (-peers(m), m["r"]))["r"]
        found = [m for m in found if 0.75 * ref <= m["r"] <= 1.33 * ref]
    return found + complements(img, found)




def complements(img, found):
    """Disques clairs posés sur un sol clair, que le seuillage fond dans le sol
    (Praxys) : cercles de Hough de la taille des marqueurs déjà lus, retenus
    seulement pour un numéro pas encore trouvé."""
    if not found:
        return []
    h, w = img.shape
    ref = sorted(m["r"] for m in found)[len(found) // 2]
    circles = cv2.HoughCircles(cv2.medianBlur(img, 3), cv2.HOUGH_GRADIENT, dp=1, minDist=ref * 2,
                               param1=120, param2=14, minRadius=int(ref * 0.85),
                               maxRadius=int(ref * 1.2) + 1)
    if circles is None:
        return []
    seen = {m["n"] for m in found}
    extra = []
    for x, y, r in circles[0]:
        if any((x / w - m["x"]) ** 2 * w * w + (y / h - m["y"]) ** 2 * h * h < (ref * 1.5) ** 2
               for m in found + extra):
            continue
        x0, x1, y0, y1 = int(x - r * 0.6), int(x + r * 0.6), int(y - r * 0.6), int(y + r * 0.6)
        if x0 < 0 or y0 < 0 or x1 >= w or y1 >= h:
            continue
        core = img[y0:y1, x0:x1]
        light = np.percentile(core, 80)
        dark = (core < light - 60).mean()
        if light < 170 or dark < 0.04 or dark > 0.6:
            continue
        crop = img[max(0, int(y - r - 2)):int(y + r + 2), max(0, int(x - r - 2)):int(x + r + 2)]
        txt = read_number(crop)
        if txt.isdigit() and 1 <= len(txt) <= 2 and int(txt) > 0 and int(txt) not in seen:
            seen.add(int(txt))
            extra.append({"n": int(txt), "x": round(float(x) / w, 4), "y": round(float(y) / h, 4), "r": float(r)})
    return extra


if __name__ == "__main__":
    print(json.dumps(markers(sys.argv[1])))
