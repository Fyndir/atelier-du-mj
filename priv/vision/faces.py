"""Visages d'une image (YuNet, OpenCV) : une ligne JSON de boîtes en fractions.

Usage : detect.py <modèle.onnx> <image>
"""
import json
import sys

import cv2


def main(model, path):
    img = cv2.imread(path)
    if img is None:
        print("[]")
        return
    h, w = img.shape[:2]
    scale = min(1.0, 640 / max(w, h))
    small = cv2.resize(img, (max(1, int(w * scale)), max(1, int(h * scale))))
    sh, sw = small.shape[:2]
    det = cv2.FaceDetectorYN.create(model, "", (sw, sh), 0.6, 0.3, 50)
    _, faces = det.detect(small)
    out = []
    for f in faces if faces is not None else []:
        x, y, fw, fh = (float(v) / scale for v in f[:4])
        out.append({"x": x / w, "y": y / h, "w": fw / w, "h": fh / h, "score": float(f[14])})
    print(json.dumps(out))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
