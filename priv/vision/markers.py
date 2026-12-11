"""Marqueurs numérotés d'un plan (disques blancs à chiffre sombre).

Usage : markers.py <image>. Une ligne JSON : [{"n", "x", "y", "r"}], x et y en
fractions de l'image. Le chiffre est lu par Tesseract.
"""
import json
import os
import subprocess
import sys
import tempfile

import cv2
import numpy as np


def read_number(gray):
    g = cv2.resize(gray, None, fx=4, fy=4, interpolation=cv2.INTER_CUBIC)
    _, t = cv2.threshold(g, 0, 255, cv2.THRESH_BINARY + cv2.THRESH_OTSU)
    h, w = t.shape
    # Hors du disque : blanc (son contour gêne la lecture).
    mask = np.zeros_like(t)
    cv2.circle(mask, (w // 2, h // 2), int(min(w, h) * 0.36), 255, -1)
    t = np.where(mask > 0, t, 255).astype(np.uint8)
    t = cv2.copyMakeBorder(t, 24, 24, 24, 24, cv2.BORDER_CONSTANT, value=255)
    fd, path = tempfile.mkstemp(suffix=".png")
    os.close(fd)
    try:
        cv2.imwrite(path, t)
        out = subprocess.run(
            ["tesseract", path, "stdout", "--psm", "8", "-c", "tessedit_char_whitelist=0123456789"],
            capture_output=True, text=True, timeout=20,
        ).stdout.strip()
    finally:
        os.remove(path)
    return out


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
    return found


if __name__ == "__main__":
    print(json.dumps(markers(sys.argv[1])))
