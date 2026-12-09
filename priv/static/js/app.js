// L'Atelier du MJ — client LiveView et détection de grille.
// Pas de bundler : Phoenix et LiveView sont chargés comme scripts globaux
// (voir root.html.heex), ce fichier est servi tel quel.
(function () {
  "use strict";

  // ---------------------------------------------------------------------------
  // Détection de grille
  //
  // On mesure, pour chaque colonne (resp. ligne), la somme des variations de
  // luminosité horizontales (resp. verticales). Les lignes d'une grille forment
  // des pics réguliers dans ces profils ; leur période (autocorrélation) donne
  // la taille d'une case et leur phase la position d'une ligne de grille.
  // ---------------------------------------------------------------------------

  const MAX_DIM = 1600;
  const MIN_CONFIDENCE = 0.3;

  function grayscale(img) {
    const w0 = img.naturalWidth, h0 = img.naturalHeight;
    const scale = Math.min(1, MAX_DIM / Math.max(w0, h0));
    const w = Math.max(1, Math.round(w0 * scale));
    const h = Math.max(1, Math.round(h0 * scale));
    const canvas = document.createElement("canvas");
    canvas.width = w;
    canvas.height = h;
    const ctx = canvas.getContext("2d", { willReadFrequently: true });
    ctx.drawImage(img, 0, 0, w, h);
    const data = ctx.getImageData(0, 0, w, h).data;
    const gray = new Float32Array(w * h);
    for (let i = 0, j = 0; i < gray.length; i++, j += 4) {
      gray[i] = 0.299 * data[j] + 0.587 * data[j + 1] + 0.114 * data[j + 2];
    }
    return { gray, w, h, scaleX: w / w0, scaleY: h / h0 };
  }

  function profiles({ gray, w, h }) {
    const cols = new Float64Array(w);
    const rows = new Float64Array(h);
    for (let y = 1; y < h; y++) {
      for (let x = 1; x < w; x++) {
        const v = gray[y * w + x];
        cols[x] += Math.abs(v - gray[y * w + x - 1]);
        rows[y] += Math.abs(v - gray[(y - 1) * w + x]);
      }
    }
    return { cols, rows };
  }

  // Retire la tendance lente (moyenne glissante) pour ne garder que les pics.
  function detrend(p, half) {
    const n = p.length, out = new Float64Array(n);
    let sum = 0, count = 0, lo = 0, hi = -1;
    for (let i = 0; i < n; i++) {
      while (hi < Math.min(n - 1, i + half)) { hi++; sum += p[hi]; count++; }
      while (lo < i - half) { sum -= p[lo]; lo++; count--; }
      out[i] = p[i] - sum / count;
    }
    return out;
  }

  function autocorr(p, maxLag) {
    const n = p.length, ac = new Float64Array(maxLag + 1);
    for (let lag = 0; lag <= maxLag; lag++) {
      let s = 0;
      for (let i = 0; i + lag < n; i++) s += p[i] * p[i + lag];
      ac[lag] = s / (n - lag);
    }
    const a0 = ac[0] || 1;
    for (let lag = 0; lag <= maxLag; lag++) ac[lag] /= a0;
    return ac;
  }

  // Position d'un pic affinée par interpolation parabolique.
  function refine(ac, i) {
    if (i <= 0 || i >= ac.length - 1) return i;
    const a = ac[i - 1], b = ac[i], c = ac[i + 1];
    const d = a - 2 * b + c;
    return d === 0 ? i : i + 0.5 * (a - c) / d;
  }

  function localPeak(ac, around, radius) {
    let best = -1, bestV = -Infinity;
    for (let i = Math.max(1, Math.floor(around - radius)); i <= Math.min(ac.length - 2, Math.ceil(around + radius)); i++) {
      if (ac[i] > bestV) { bestV = ac[i]; best = i; }
    }
    return best;
  }

  function findPeriod(profile, minLag) {
    const n = profile.length;
    const maxLag = Math.min(Math.floor(n / 3), 600);
    if (maxLag <= minLag + 2) return null;
    const p = detrend(profile, 15);
    const ac = autocorr(p, maxLag);

    const peaks = [];
    for (let i = minLag; i < maxLag; i++) {
      if (ac[i] > ac[i - 1] && ac[i] >= ac[i + 1] && ac[i] > 0) peaks.push(i);
    }
    if (!peaks.length) return null;
    const best = Math.max(...peaks.map((i) => ac[i]));
    // La plus petite période dont le pic est presque aussi fort que le meilleur
    // (évite de prendre un multiple de la vraie taille de case).
    const first = peaks.find((i) => ac[i] >= 0.75 * best);
    let period = refine(ac, first);

    // Affinage : les pics aux multiples de la période donnent plus de précision.
    let weighted = period, weights = 1;
    for (let k = 2; k * period < maxLag - 2; k++) {
      const i = localPeak(ac, k * period, Math.max(2, period * 0.1));
      if (i > 0 && ac[i] > 0.5 * ac[first]) {
        // Le pic k-ième est à k × période : Σ positions / Σ k estime la période.
        weighted += refine(ac, i);
        weights += k;
      }
    }
    period = weighted / weights;
    return { period, confidence: ac[first], profile: p };
  }

  // Phase de la grille : décalage qui aligne le mieux un peigne de période P sur les pics.
  function findPhase(profile, period) {
    let bestPhase = 0, bestScore = -Infinity;
    for (let phase = 0; phase < period; phase += 0.25) {
      let s = 0;
      for (let x = phase; x < profile.length; x += period) s += profile[Math.round(x)] || 0;
      if (s > bestScore) { bestScore = s; bestPhase = phase; }
    }
    return bestPhase;
  }

  function detectGrid(img) {
    const g = grayscale(img);
    const { cols, rows } = profiles(g);
    const px = findPeriod(cols, 6);
    const py = findPeriod(rows, 6);
    if (!px || !py) return null;

    const confidence = Math.min(px.confidence, py.confidence);
    const ratio = (px.period / g.scaleX) / (py.period / g.scaleY);
    const enoughCells = g.w / px.period >= 3 && g.h / py.period >= 3;
    if (confidence < MIN_CONFIDENCE || ratio < 0.9 || ratio > 1.1 || !enoughCells) return null;

    return {
      cell_w: px.period / g.scaleX,
      cell_h: py.period / g.scaleY,
      offset_x: findPhase(px.profile, px.period) / g.scaleX,
      offset_y: findPhase(py.profile, py.period) / g.scaleY,
      confidence: confidence,
    };
  }

  function whenLoaded(img) {
    return new Promise((resolve, reject) => {
      if (img.complete && img.naturalWidth) return resolve(img);
      img.addEventListener("load", () => resolve(img), { once: true });
      img.addEventListener("error", reject, { once: true });
    });
  }

  // ---------------------------------------------------------------------------
  // Hook LiveView : détection automatique + tracé manuel de la case étalon.
  // ---------------------------------------------------------------------------

  const GridCalibrator = {
    mounted() {
      this.img = this.el.querySelector("#map-image");
      this.layer = this.el.querySelector("#drag-layer");
      this.handleEvent("detect", () => this.runDetect());
      if (this.el.dataset.detect === "true") this.runDetect();

      this.el.addEventListener("pointerdown", (e) => this.onDown(e));
      this.el.addEventListener("pointermove", (e) => this.onMove(e));
      this.el.addEventListener("pointerup", (e) => this.onUp(e));
      this.el.addEventListener("pointercancel", () => this.clearDrag());
    },

    updated() {
      if (this.el.dataset.mode !== "manual") this.clearDrag(true);
    },

    runDetect() {
      whenLoaded(this.img)
        .then(() => new Promise((r) => setTimeout(r, 30)))
        .then(() => {
          let result = null;
          try {
            result = detectGrid(this.img);
          } catch (err) {
            console.error("[Atelier du MJ] détection impossible", err);
          }
          if (result) this.pushEvent("auto_detected", result);
          else this.pushEvent("auto_failed", {});
        })
        .catch(() => this.pushEvent("auto_failed", {}));
    },

    toNatural(e) {
      const r = this.img.getBoundingClientRect();
      const x = Math.min(Math.max(e.clientX - r.left, 0), r.width);
      const y = Math.min(Math.max(e.clientY - r.top, 0), r.height);
      return { x: (x * this.img.naturalWidth) / r.width, y: (y * this.img.naturalHeight) / r.height };
    },

    onDown(e) {
      if (this.el.dataset.mode !== "manual" || e.button !== 0) return;
      e.preventDefault();
      this.el.setPointerCapture(e.pointerId);
      this.start = this.toNatural(e);
      this.box = document.createElement("div");
      this.box.className = "drag-box";
      this.layer.replaceChildren(this.box);
      this.draw(this.start);
    },

    onMove(e) {
      if (this.start) this.draw(this.toNatural(e));
    },

    onUp(e) {
      if (!this.start) return;
      const end = this.toNatural(e);
      const rect = this.rect(this.start, end);
      this.start = null;
      this.pushEvent("manual_rect", rect);
    },

    rect(a, b) {
      return {
        x: Math.min(a.x, b.x),
        y: Math.min(a.y, b.y),
        w: Math.abs(a.x - b.x),
        h: Math.abs(a.y - b.y),
      };
    },

    draw(p) {
      const r = this.rect(this.start, p);
      const W = this.img.naturalWidth, H = this.img.naturalHeight;
      Object.assign(this.box.style, {
        left: (100 * r.x) / W + "%",
        top: (100 * r.y) / H + "%",
        width: (100 * r.w) / W + "%",
        height: (100 * r.h) / H + "%",
      });
    },

    clearDrag(all) {
      this.start = null;
      if (all && this.layer) this.layer.replaceChildren();
    },
  };

  window.AtelierMJ = { detectGrid };

  window.addEventListener("DOMContentLoaded", () => {
    const meta = document.querySelector("meta[name='csrf-token']");
    if (!meta || !window.LiveView) return;
    const liveSocket = new LiveView.LiveSocket("/live", Phoenix.Socket, {
      params: { _csrf_token: meta.getAttribute("content") },
      hooks: { GridCalibrator },
    });
    liveSocket.connect();
    window.liveSocket = liveSocket;
  });
})();
