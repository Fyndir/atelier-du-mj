// L'Atelier du MJ — client LiveView et détection de grille.
// Pas de bundler : Phoenix et LiveView sont chargés comme scripts globaux
// (voir root.html.heex), ce fichier est servi tel quel.
(function () {
  "use strict";

  // ---------------------------------------------------------------------------
  // Détection de grille
  //
  // 1. On repère les pixels qui appartiennent à une ligne fine (plus sombres ou
  //    plus clairs que leurs deux voisins à 2 px), et on les compte par colonne
  //    et par ligne. Une grille, même pâle et limitée aux sols, crée des pics
  //    réguliers dans ces profils ; les contours des dessins, eux, sont irréguliers.
  // 2. L'autocorrélation de chaque profil révèle la période. On cherche la taille
  //    de case P qui aligne le mieux un « peigne » P, 2P, 3P… sur les deux axes
  //    à la fois (cases carrées), puis on vérifie les sous-multiples P/2…P/8
  //    pour ne pas retenir un multiple de la vraie case.
  // 3. La phase du peigne donne la position d'une ligne de grille.
  // ---------------------------------------------------------------------------

  const MAX_DIM = 3000;
  const MIN_CELL = 6;
  const LINE_CONTRAST = 6;
  const MIN_CONFIDENCE = 0.12;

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
    return { gray, w, h, scale: w / w0 };
  }

  // Nombre de pixels « sur une ligne fine » par colonne (cols) et par ligne (rows).
  function lineProfiles({ gray, w, h }) {
    const cols = new Float64Array(w);
    const rows = new Float64Array(h);
    const lineness = (c, a, b) => Math.max(Math.min(a, b) - c, c - Math.max(a, b));
    for (let y = 0; y < h; y++) {
      const o = y * w;
      for (let x = 0; x < w; x++) {
        const c = gray[o + x];
        if (x >= 2 && x < w - 2 && lineness(c, gray[o + x - 2], gray[o + x + 2]) > LINE_CONTRAST) cols[x]++;
        if (y >= 2 && y < h - 2 && lineness(c, gray[o - 2 * w + x], gray[o + 2 * w + x]) > LINE_CONTRAST) rows[y]++;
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
    const n = p.length, ac = new Float64Array(maxLag + 2);
    for (let lag = 0; lag < ac.length; lag++) {
      let s = 0;
      for (let i = 0; i + lag < n; i++) s += p[i] * p[i + lag];
      ac[lag] = s / (n - lag);
    }
    const a0 = ac[0] || 1;
    for (let lag = 0; lag < ac.length; lag++) ac[lag] /= a0;
    return ac;
  }

  // Score moyen de l'autocorrélation aux multiples de P (interpolation linéaire).
  function comb(ac, period) {
    const k = Math.min(12, Math.floor((ac.length - 2) / period));
    if (k < 3) return -1;
    let s = 0;
    for (let i = 1; i <= k; i++) {
      const x = i * period, j = Math.floor(x), f = x - j;
      s += ac[j] * (1 - f) + ac[j + 1] * f;
    }
    return s / k;
  }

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
    const { cols, rows } = lineProfiles(g);
    const dx = detrend(cols, 15), dy = detrend(rows, 15);
    const ax = autocorr(dx, Math.min(Math.floor(g.w / 2), 600));
    const ay = autocorr(dy, Math.min(Math.floor(g.h / 2), 600));
    const score = (p) => (comb(ax, p) + comb(ay, p)) / 2;

    const maxCell = Math.min(g.w, g.h) / 4;
    if (maxCell <= MIN_CELL) return null;

    let best = MIN_CELL, bestScore = -Infinity;
    for (let p = MIN_CELL; p < maxCell; p += 0.05) {
      const s = score(p);
      if (s > bestScore) { bestScore = s; best = p; }
    }
    // Une vraie case donne un score proche à ses multiples : on garde la plus petite.
    let period = best;
    for (let k = 2; k <= 8 && best / k >= MIN_CELL; k++) {
      if (score(best / k) >= 0.7 * bestScore) period = best / k;
    }
    // Affinage au centième de pixel.
    let refined = period, refinedScore = score(period);
    for (let p = period - 0.5; p <= period + 0.5; p += 0.01) {
      const s = score(p);
      if (s > refinedScore) { refinedScore = s; refined = p; }
    }

    const confidence = Math.min(comb(ax, refined), comb(ay, refined));
    if (!(confidence >= MIN_CONFIDENCE)) return null;

    const cell = refined / g.scale;
    return {
      cell_w: cell,
      cell_h: cell,
      offset_x: findPhase(dx, refined) / g.scale,
      offset_y: findPhase(dy, refined) / g.scale,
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
