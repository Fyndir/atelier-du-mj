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
    const w0 = img.naturalWidth || img.width, h0 = img.naturalHeight || img.height;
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

  // ---------------------------------------------------------------------------
  // Grille inclinée (plan photographié ou scanné de travers)
  //
  // 1. Histogramme des orientations des contours (Sobel), replié sur 90° : une
  //    grille donne un pic net à son inclinaison.
  // 2. Le pic n'est retenu que si la grille est mieux détectée sur l'image
  //    tournée d'autant (une carte droite aux murs obliques ne bouge pas).
  // 3. L'image est redressée sur un canevas agrandi : rien n'est coupé.
  // ---------------------------------------------------------------------------

  const MIN_TILT = 0.5;
  const TILT_DIM = 1200;
  const COARSE_DIM = 800;
  const MIN_TILT_CONFIDENCE = 0.45;

  function tiltCandidates(img) {
    const w0 = img.naturalWidth || img.width, h0 = img.naturalHeight || img.height;
    const scale = Math.min(1, TILT_DIM / Math.max(w0, h0));
    const w = Math.max(3, Math.round(w0 * scale)), h = Math.max(3, Math.round(h0 * scale));
    const canvas = document.createElement("canvas");
    canvas.width = w;
    canvas.height = h;
    const ctx = canvas.getContext("2d", { willReadFrequently: true });
    ctx.drawImage(img, 0, 0, w, h);
    const d = ctx.getImageData(0, 0, w, h).data;
    const g = new Float32Array(w * h);
    for (let i = 0, j = 0; i < g.length; i++, j += 4) g[i] = 0.299 * d[j] + 0.587 * d[j + 1] + 0.114 * d[j + 2];

    // Quart de degré par case, sur 90°.
    const bins = 360, hist = new Float64Array(bins);
    const mx = Math.round(w * 0.03) + 1, my = Math.round(h * 0.03) + 1;
    for (let y = my; y < h - my; y++) {
      for (let x = mx; x < w - mx; x++) {
        const o = y * w + x;
        const gx = g[o - w + 1] + 2 * g[o + 1] + g[o + w + 1] - g[o - w - 1] - 2 * g[o - 1] - g[o + w - 1];
        const gy = g[o + w - 1] + 2 * g[o + w] + g[o + w + 1] - g[o - w - 1] - 2 * g[o - w] - g[o - w + 1];
        if (gx * gx + gy * gy < 24 * 24) continue;
        let a = (Math.atan2(gy, gx) * 180) / Math.PI;
        a = ((a % 90) + 90) % 90;
        hist[Math.floor(a * 4) % bins] += 1;
      }
    }
    // Lissage circulaire, puis pics.
    const smooth = new Float64Array(bins);
    for (let i = 0; i < bins; i++)
      for (let k = -3; k <= 3; k++) smooth[i] += hist[(i + k + bins) % bins] * (4 - Math.abs(k));
    const mean = smooth.reduce((s, v) => s + v, 0) / bins || 1;
    const peaks = [];
    for (let i = 0; i < bins; i++) {
      const v = smooth[i];
      if (v > smooth[(i + 1) % bins] && v >= smooth[(i - 1 + bins) % bins] && v > 1.5 * mean) {
        let a = i / 4 + 0.125;
        if (a > 45) a -= 90;
        peaks.push({ angle: a, strength: v / mean });
      }
    }
    return peaks.sort((p, q) => q.strength - p.strength).slice(0, 3);
  }

  // Image tournée de `deg` degrés (sens horaire) sur un canevas qui la contient entière,
  // ou de taille `target` ({w, h}, centré) : celui de l'image d'origine tournée de
  // l'angle total, pour qu'une image déjà tournée ne grandisse pas à chaque fois.
  function rotatedCanvas(img, deg, maxDim, target) {
    const w0 = img.naturalWidth || img.width, h0 = img.naturalHeight || img.height;
    const scale = maxDim ? Math.min(1, maxDim / Math.max(w0, h0)) : 1;
    const w = w0 * scale, h = h0 * scale;
    const t = (deg * Math.PI) / 180, c = Math.abs(Math.cos(t)), s = Math.abs(Math.sin(t));
    const canvas = document.createElement("canvas");
    canvas.width = target ? target.w : Math.round(w * c + h * s);
    canvas.height = target ? target.h : Math.round(w * s + h * c);
    const ctx = canvas.getContext("2d");
    ctx.translate(canvas.width / 2, canvas.height / 2);
    ctx.rotate(t);
    ctx.drawImage(img, -w / 2, -h / 2, w, h);
    return canvas;
  }

  // Grille trouvée sur l'image tournée de `deg` degrés (null : aucune).
  // `inner` : seul le plus grand rectangle (mêmes proportions) entièrement dans
  // l'image est analysé, sans coins vides ni bords en escalier. Sans cela, ces
  // artefacts forment une fausse grille, mais l'image entière situe mieux l'angle.
  function turnedGrid(img, deg, maxDim, inner) {
    const turned = rotatedCanvas(img, deg, maxDim || TILT_DIM);
    if (!inner) return detectGrid(turned);
    const w0 = img.naturalWidth || img.width, h0 = img.naturalHeight || img.height;
    const scale = Math.min(1, (maxDim || TILT_DIM) / Math.max(w0, h0));
    const w = w0 * scale, h = h0 * scale;
    const t = (deg * Math.PI) / 180, c = Math.abs(Math.cos(t)), s = Math.abs(Math.sin(t));
    const k = Math.min(w / (w * c + h * s), h / (w * s + h * c)) * 0.98;
    const cw = Math.floor(w * k), ch = Math.floor(h * k);
    if (cw < 40 || ch < 40) return null;
    const box = document.createElement("canvas");
    box.width = cw;
    box.height = ch;
    box.getContext("2d").drawImage(turned, (turned.width - cw) / 2, (turned.height - ch) / 2, cw, ch, 0, 0, cw, ch);
    return detectGrid(box);
  }

  function gridScore(img, deg, maxDim, inner) {
    const r = turnedGrid(img, deg, maxDim, inner);
    return r ? r.confidence : 0;
  }

  // Le rééchantillonnage d'une image tournée de θ crée un motif de période
  // 1 / tan θ : une « grille » de ce pas n'en est pas une.
  function resamplingArtifact(r, deg) {
    const tan = Math.abs(Math.tan((deg * Math.PI) / 180));
    if (tan < 1e-3) return false;
    return [r.cell_w, r.cell_h].some((cell) => Math.abs(cell * tan - 1) < 0.05);
  }

  // Rotation (degrés, sens horaire) qui redresse la grille, ou null. Angles de
  // départ : les pics de l'histogramme (approximatifs, biaisés vers 0°) et les
  // deux meilleurs d'un balayage de 2 en 2° sur une image réduite (grille pâle
  // dans un décor chargé : pas de pic). Autour de chacun, on garde l'angle qui
  // rend la grille la plus nette (pas de 0,5° puis 0,1°), puis on vérifie la
  // grille à l'intérieur de l'image, loin des bords.
  function findTilt(img) {
    const base = gridScore(img, 0, TILT_DIM, true);
    const scan = [];
    for (let d = -44; d <= 44; d += 2) if (d) scan.push({ rotation: d, score: gridScore(img, d, COARSE_DIM, true) });
    const seeds = tiltCandidates(img)
      .slice(0, 2)
      .map((p) => -p.angle)
      .concat(scan.filter((s) => s.score > 0).sort((a, b) => b.score - a.score).slice(0, 2).map((s) => s.rotation));
    let best = null;
    for (const seed of seeds) {
      if (Math.abs(seed) < MIN_TILT) continue;
      let rotation = seed, score = gridScore(img, rotation);
      for (const [step, span] of [[0.5, 6], [0.1, 4]]) {
        let top = rotation;
        for (let k = -span; k <= span; k++) {
          const r = rotation + k * step, s = k ? gridScore(img, r) : score;
          if (s > score) { score = s; top = r; }
        }
        rotation = top;
      }
      if (Math.abs(rotation) < MIN_TILT) continue;
      const check = turnedGrid(img, rotation, TILT_DIM, true);
      if (!check || resamplingArtifact(check, rotation)) continue;
      const sure = check.confidence;
      if (sure >= MIN_TILT_CONFIDENCE && sure > base * 1.25 && (!best || sure > best.confidence))
        best = { rotation: Math.round(rotation * 10) / 10, confidence: sure };
    }
    return best;
  }

  async function straightenImage(img, deg, target) {
    const canvas = rotatedCanvas(img, deg, null, target);
    const blob = await new Promise((resolve) => canvas.toBlob(resolve, "image/png"));
    if (!blob) throw new Error("export PNG impossible");
    return new File([blob], "carte-redressee.png", { type: "image/png" });
  }

  function whenLoaded(img) {
    return new Promise((resolve, reject) => {
      if (img.complete && img.naturalWidth) return resolve(img);
      img.addEventListener("load", () => resolve(img), { once: true });
      img.addEventListener("error", reject, { once: true });
    });
  }

  // ---------------------------------------------------------------------------
  // Textes et numéros : détection (OCR) puis effacement
  // ---------------------------------------------------------------------------

  const absolute = (path) => new URL(path, window.location.origin).href;

  let tesseractLoading = null;
  function loadTesseract() {
    if (window.Tesseract) return Promise.resolve(window.Tesseract);
    tesseractLoading =
      tesseractLoading ||
      new Promise((resolve, reject) => {
        const script = document.createElement("script");
        script.src = "/tesseract/tesseract.min.js";
        script.onload = () => resolve(window.Tesseract);
        script.onerror = () => reject(new Error("tesseract.min.js introuvable"));
        document.head.appendChild(script);
      });
    return tesseractLoading;
  }

  function collectWords(data) {
    const words = [];
    for (const block of data.blocks || [])
      for (const para of block.paragraphs || [])
        for (const line of para.lines || [])
          for (const word of line.words || []) words.push(word);
    return words;
  }

  // Garde les mots plausibles : surtout des lettres/chiffres, taille raisonnable.
  function keepWord(word, scale, imgH) {
    const text = (word.text || "").trim();
    const alnum = (text.match(/[0-9A-Za-zÀ-ÿ]/g) || []).length;
    if (!alnum || alnum / text.length < 0.6) return false;
    const h = (word.bbox.y1 - word.bbox.y0) / scale;
    if (h < 5 || h > imgH * 0.2) return false;
    const numeric = /^[0-9]{1,3}$/.test(text);
    if (numeric) return word.confidence >= 75;
    return alnum >= 2 && word.confidence >= 55;
  }

  function wordZone(word, scale) {
    const b = word.bbox;
    let x = b.x0 / scale, y = b.y0 / scale, w = (b.x1 - b.x0) / scale, h = (b.y1 - b.y0) / scale;
    const text = word.text.trim();
    if (/^[0-9]{1,3}$/.test(text)) {
      // Numéro de salle : souvent dans un disque ; on efface un carré qui l'englobe.
      const side = Math.max(w, h) * 2.3;
      return { x: x + w / 2 - side / 2, y: y + h / 2 - side / 2, w: side, h: side, text };
    }
    const pad = Math.max(2, h * 0.2);
    return { x: x - pad, y: y - pad, w: w + 2 * pad, h: h + 2 * pad, text };
  }

  // Fusionne les zones qui se touchent (lettres d'un même titre…).
  function mergeZones(zones) {
    const out = zones.slice();
    let merged = true;
    while (merged) {
      merged = false;
      outer: for (let i = 0; i < out.length; i++) {
        for (let j = i + 1; j < out.length; j++) {
          const a = out[i], b = out[j];
          const m = Math.min(a.h, b.h) * 0.3;
          if (a.x - m < b.x + b.w && b.x - m < a.x + a.w && a.y - m < b.y + b.h && b.y - m < a.y + a.h) {
            const x = Math.min(a.x, b.x), y = Math.min(a.y, b.y);
            out[i] = {
              x, y,
              w: Math.max(a.x + a.w, b.x + b.w) - x,
              h: Math.max(a.y + a.h, b.y + b.h) - y,
              text: [a.text, b.text].filter(Boolean).join(" "),
            };
            out.splice(j, 1);
            merged = true;
            break outer;
          }
        }
      }
    }
    return out;
  }

  // Pastilles numérotées (disque clair, contour sombre, chiffres à l'intérieur) :
  // trop petites pour l'OCR, on les repère par leur forme. Plusieurs seuils de
  // clarté sont essayés, puis les détections qui se recouvrent sont fusionnées.
  function detectMarkers(img) {
    const W = img.naturalWidth, H = img.naturalHeight;
    const canvas = document.createElement("canvas");
    canvas.width = W;
    canvas.height = H;
    const ctx = canvas.getContext("2d", { willReadFrequently: true });
    ctx.drawImage(img, 0, 0);
    const d = ctx.getImageData(0, 0, W, H).data;
    const gray = new Float32Array(W * H);
    const pale = new Uint8Array(W * H);
    for (let i = 0, j = 0; i < gray.length; i++, j += 4) {
      gray[i] = 0.299 * d[j] + 0.587 * d[j + 1] + 0.114 * d[j + 2];
      pale[i] = Math.max(d[j], d[j + 1], d[j + 2]) - Math.min(d[j], d[j + 1], d[j + 2]) < 60 ? 1 : 0;
    }
    const minD = 8, maxD = Math.max(80, Math.min(W, H) * 0.05);
    const found = [];
    const label = new Int32Array(W * H);
    const stack = new Int32Array(W * H);

    for (const thr of [185, 205, 225]) {
      label.fill(0);
      let current = 0;
      for (let start = 0; start < W * H; start++) {
        if (label[start] || !pale[start] || gray[start] <= thr) continue;
        current++;
        let top = 0, area = 0;
        let x0 = W, x1 = 0, y0 = H, y1 = 0;
        stack[top++] = start;
        label[start] = current;
        while (top) {
          const i = stack[--top];
          const x = i % W, y = (i / W) | 0;
          area++;
          if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y;
          const next = [x > 0 ? i - 1 : -1, x < W - 1 ? i + 1 : -1, y > 0 ? i - W : -1, y < H - 1 ? i + W : -1];
          for (const n of next) {
            if (n >= 0 && !label[n] && pale[n] && gray[n] > thr) { label[n] = current; stack[top++] = n; }
          }
        }
        const w = x1 - x0 + 1, h = y1 - y0 + 1;
        if (w < minD || h < minD || w > maxD || h > maxD) continue;
        const ratio = w / h, fill = area / (w * h);
        if (ratio < 0.8 || ratio > 1.25 || fill < 0.4 || fill > 0.82) continue;

        const cx = (x0 + x1) / 2, cy = (y0 + y1) / 2, r = (w + h) / 4;
        // Clarté du disque (75e centile) et anneau extérieur nettement plus sombre.
        const disc = [];
        for (let y = Math.round(cy - r * 0.8); y <= cy + r * 0.8; y++)
          for (let x = Math.round(cx - r * 0.8); x <= cx + r * 0.8; x++) disc.push(gray[y * W + x]);
        disc.sort((a, b) => a - b);
        const discLevel = disc[Math.floor(disc.length * 0.75)];
        let dark = 0;
        for (let k = 0; k < 48; k++) {
          const a = (2 * Math.PI * k) / 48;
          const x = Math.min(W - 1, Math.max(0, Math.round(cx + (r + 1.5) * Math.cos(a))));
          const y = Math.min(H - 1, Math.max(0, Math.round(cy + (r + 1.5) * Math.sin(a))));
          if (gray[y * W + x] < discLevel - 70) dark++;
        }
        // Encre (chiffres) au centre.
        let ink = 0, total = 0;
        for (let y = Math.round(cy - r * 0.5); y <= cy + r * 0.5; y++)
          for (let x = Math.round(cx - r * 0.5); x <= cx + r * 0.5; x++) { total++; if (gray[y * W + x] < 120) ink++; }
        if (dark / 48 >= 0.6 && ink / total > 0.05) found.push({ x: x0, y: y0, w, h });
      }
    }

    // Fusion des recouvrements, puis carré englobant l'anneau.
    const merged = [];
    for (const f of found.sort((a, b) => b.w * b.h - a.w * a.h)) {
      const m = merged.find((m) => f.x < m.x + m.w && m.x < f.x + f.w && f.y < m.y + m.h && m.y < f.y + f.h);
      if (m) {
        const nx = Math.min(m.x, f.x), ny = Math.min(m.y, f.y);
        m.w = Math.max(m.x + m.w, f.x + f.w) - nx; m.h = Math.max(m.y + m.h, f.y + f.h) - ny; m.x = nx; m.y = ny;
      } else merged.push({ ...f });
    }
    return merged.map((m) => {
      const side = Math.max(m.w, m.h) + 6;
      return { x: m.x + m.w / 2 - side / 2, y: m.y + m.h / 2 - side / 2, w: side, h: side, text: "n°" };
    });
  }

  async function detectText(img) {
    const Tesseract = await loadTesseract();
    const W = img.naturalWidth, H = img.naturalHeight;
    // Agrandir les petites images : les numéros de salles font souvent < 15 px.
    const scale = Math.min(3, Math.max(1, 2400 / Math.max(W, H)));
    const canvas = document.createElement("canvas");
    canvas.width = Math.round(W * scale);
    canvas.height = Math.round(H * scale);
    const ctx = canvas.getContext("2d");
    ctx.imageSmoothingQuality = "high";
    ctx.drawImage(img, 0, 0, canvas.width, canvas.height);

    const worker = await Tesseract.createWorker("eng", 1, {
      workerPath: absolute("/tesseract/worker.min.js"),
      corePath: absolute("/tesseract/core"),
      langPath: absolute("/tesseract/lang"),
      gzip: true,
    });
    try {
      // Mode « texte épars » : adapté aux étiquettes dispersées sur une carte.
      await worker.setParameters({ tessedit_pageseg_mode: "11" });
      const { data } = await worker.recognize(canvas, {}, { blocks: true });
      const markers = detectMarkers(img);
      const overlaps = (a, b) => a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;
      const words = collectWords(data)
        .filter((w) => keepWord(w, scale, H))
        .map((w) => wordZone(w, scale))
        // Un numéro lu par l'OCR dans une pastille : la pastille suffit.
        .filter((z) => !(/^[0-9]{1,3}$/.test(z.text) && markers.some((m) => overlaps(m, z))));
      return mergeZones(words.concat(markers).map((z) => clampZone(z, W, H)));
    } finally {
      await worker.terminate();
    }
  }

  function clampZone(z, W, H) {
    const x = Math.max(0, z.x), y = Math.max(0, z.y);
    return { ...z, x, y, w: Math.min(W, z.x + z.w) - x, h: Math.min(H, z.y + z.h) - y };
  }

  // Remplit les zones masquées. Avec une grille calibrée, chaque pixel reprend
  // les pixels situés à 1 ou 2 cases de distance (gauche, droite, haut,
  // bas) hors des zones : lignes de grille et texture des dalles restent
  // continues. Le reste est complété par diffusion depuis les bords.
  function inpaint(imageData, zones, cellW, cellH) {
    const { width: W, height: H, data } = imageData;
    const mask = new Uint8Array(W * H);
    for (const z of zones) {
      const x0 = Math.max(0, Math.floor(z.x)), y0 = Math.max(0, Math.floor(z.y));
      const x1 = Math.min(W, Math.ceil(z.x + z.w)), y1 = Math.min(H, Math.ceil(z.y + z.h));
      for (let y = y0; y < y1; y++) mask.fill(1, y * W + x0, y * W + x1);
    }
    const known = new Uint8Array(W * H);
    for (let i = 0; i < known.length; i++) known[i] = mask[i] ? 0 : 1;
    // Sources : hors des zones élargies de 3 px (évite les bords anticrénelés du texte).
    const near = new Uint8Array(mask);
    for (let pass = 0; pass < 3; pass++) {
      const prev = near.slice();
      for (let y = 0; y < H; y++)
        for (let x = 0; x < W; x++) {
          const i = y * W + x;
          if (prev[i]) continue;
          if ((x > 0 && prev[i - 1]) || (x < W - 1 && prev[i + 1]) || (y > 0 && prev[i - W]) || (y < H - 1 && prev[i + W])) near[i] = 1;
        }
    }

    // Couleur de fond autour de chaque zone (anneau extérieur), pour arbitrer
    // entre des sources qui ne concordent pas (texte non détecté à proximité…).
    const zoneOf = new Int32Array(W * H).fill(-1);
    const ringColor = zones.map((z, zi) => {
      const x0 = Math.max(0, Math.floor(z.x)), y0 = Math.max(0, Math.floor(z.y));
      const x1 = Math.min(W, Math.ceil(z.x + z.w)), y1 = Math.min(H, Math.ceil(z.y + z.h));
      for (let y = y0; y < y1; y++) for (let x = x0; x < x1; x++) zoneOf[y * W + x] = zi;
      const acc = [0, 0, 0];
      let n = 0;
      const take = (x, y) => {
        if (x < 0 || y < 0 || x >= W || y >= H) return;
        const j = y * W + x;
        if (near[j]) return;
        acc[0] += data[4 * j]; acc[1] += data[4 * j + 1]; acc[2] += data[4 * j + 2]; n++;
      };
      for (let x = x0 - 4; x < x1 + 4; x++) { take(x, y0 - 4); take(x, y1 + 3); }
      for (let y = y0 - 4; y < y1 + 4; y++) { take(x0 - 4, y); take(x1 + 3, y); }
      return n ? acc.map((v) => v / n) : null;
    });
    const lum = (r, g, b) => 0.299 * r + 0.587 * g + 0.114 * b;

    if (cellW > 3 && cellH > 3) {
      const dirs = [[cellW, 0], [-cellW, 0], [0, cellH], [0, -cellH]];
      const cands = [];
      for (let y = 0; y < H; y++) {
        for (let x = 0; x < W; x++) {
          const i = y * W + x;
          if (!mask[i]) continue;
          cands.length = 0;
          for (const [dx, dy] of dirs) {
            for (let k = 1; k <= 2; k++) {
              const sx = Math.round(x + k * dx), sy = Math.round(y + k * dy);
              if (sx < 0 || sy < 0 || sx >= W || sy >= H) break;
              const j = sy * W + sx;
              if (!near[j]) { cands.push(j); break; }
            }
          }
          if (!cands.length) continue;
          let rgb;
          if (cands.length >= 3) {
            rgb = [0, 1, 2].map((c) => median(cands.map((j) => data[4 * j + c])));
          } else {
            const ring = ringColor[zoneOf[i]];
            let best = cands[0];
            if (cands.length === 2) {
              const [a, b] = cands;
              const la = lum(data[4 * a], data[4 * a + 1], data[4 * a + 2]);
              const lb = lum(data[4 * b], data[4 * b + 1], data[4 * b + 2]);
              if (Math.abs(la - lb) > 50 && ring) {
                const lr = lum(ring[0], ring[1], ring[2]);
                best = Math.abs(la - lr) <= Math.abs(lb - lr) ? a : b;
                rgb = [data[4 * best], data[4 * best + 1], data[4 * best + 2]];
              } else {
                rgb = [0, 1, 2].map((c) => (data[4 * a + c] + data[4 * b + c]) / 2);
              }
            } else {
              const l = lum(data[4 * best], data[4 * best + 1], data[4 * best + 2]);
              // Source isolée trop différente du fond : on laisse la diffusion décider.
              if (ring && Math.abs(l - lum(ring[0], ring[1], ring[2])) > 90) continue;
              rgb = [data[4 * best], data[4 * best + 1], data[4 * best + 2]];
            }
          }
          data[4 * i] = rgb[0]; data[4 * i + 1] = rgb[1]; data[4 * i + 2] = rgb[2]; data[4 * i + 3] = 255;
          known[i] = 1;
        }
      }
    }

    // Diffusion « pelure d'oignon » pour les pixels restants.
    let remaining = true;
    while (remaining) {
      remaining = false;
      const fill = [];
      for (let y = 0; y < H; y++) {
        for (let x = 0; x < W; x++) {
          const i = y * W + x;
          if (known[i]) continue;
          let r = 0, g = 0, b = 0, n = 0;
          for (let dy = -1; dy <= 1; dy++) {
            for (let dx = -1; dx <= 1; dx++) {
              const xx = x + dx, yy = y + dy;
              if (xx < 0 || yy < 0 || xx >= W || yy >= H) continue;
              const j = yy * W + xx;
              if (known[j]) { r += data[4 * j]; g += data[4 * j + 1]; b += data[4 * j + 2]; n++; }
            }
          }
          if (n) fill.push(i, r / n, g / n, b / n);
          else remaining = true;
        }
      }
      if (!fill.length) break;
      for (let f = 0; f < fill.length; f += 4) {
        const i = fill[f];
        data[4 * i] = fill[f + 1]; data[4 * i + 1] = fill[f + 2]; data[4 * i + 2] = fill[f + 3]; data[4 * i + 3] = 255;
        known[i] = 1;
      }
    }
    return imageData;
  }

  function median(values) {
    const v = values.slice().sort((a, b) => a - b);
    const m = v.length >> 1;
    return v.length % 2 ? v[m] : (v[m - 1] + v[m]) / 2;
  }

  async function eraseZones(img, payload) {
    const canvas = document.createElement("canvas");
    canvas.width = img.naturalWidth;
    canvas.height = img.naturalHeight;
    const ctx = canvas.getContext("2d", { willReadFrequently: true });
    ctx.drawImage(img, 0, 0);
    const imageData = ctx.getImageData(0, 0, canvas.width, canvas.height);
    inpaint(imageData, payload.zones, payload.cell_w || 0, payload.cell_h || 0);
    ctx.putImageData(imageData, 0, 0);
    const blob = await new Promise((resolve) => canvas.toBlob(resolve, "image/png"));
    if (!blob) throw new Error("export PNG impossible");
    return new File([blob], "carte-sans-textes.png", { type: "image/png" });
  }

  // ---------------------------------------------------------------------------
  // Cartes D&D : mise en page (taille de police, découpage, pagination)
  // ---------------------------------------------------------------------------

  // Tailles de police (pt) par format : de la plus confortable à la plus petite.
  const CARD_FONTS = { mini: [6.5, 5], poker: [7.5, 5.6], tarot: [8.5, 6], a6: [10, 7] };
  const MM = 96 / 25.4; // px CSS par millimètre

  function stagingArea() {
    let area = document.getElementById("card-staging");
    if (!area) {
      area = document.createElement("div");
      area.id = "card-staging";
      area.style.cssText = "position:absolute;left:-10000px;top:0;visibility:hidden;";
      document.body.appendChild(area);
    }
    return area;
  }

  const overflows = (card) => {
    const body = card.querySelector(".dc-body");
    return body.scrollHeight > body.clientHeight + 0.5;
  };

  function fitFont(card, format) {
    const [max, min] = CARD_FONTS[format] || CARD_FONTS.poker;
    for (let size = max; size >= min - 1e-6; size -= 0.25) {
      card.style.fontSize = size + "pt";
      if (!overflows(card)) return true;
    }
    card.style.fontSize = min + "pt";
    return !overflows(card);
  }

  function newCard(source, wMm, hMm, continued) {
    const card = source.cloneNode(true);
    card.removeAttribute("id");
    card.removeAttribute("data-card-source");
    card.classList.add("dc-sized");
    card.style.width = wMm + "mm";
    card.style.height = hMm + "mm";
    if (continued) {
      card.querySelector(".dc-body").replaceChildren();
      const meta = card.querySelector(".dc-meta");
      if (meta) meta.remove();
      card.querySelector(".dc-name").textContent = source.dataset.name + " (suite)";
    }
    return card;
  }

  // Coupe le dernier bloc trop long : les derniers mots passent sur la carte
  // suivante, avec leur mise en forme (gras des dégâts, des DD…).
  function splitBlock(card, block, nextBody) {
    const textNodes = (root) => {
      const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
      const nodes = [];
      while (walker.nextNode()) nodes.push(walker.currentNode);
      return nodes;
    };
    const original = block.cloneNode(true);
    // Coupes possibles : après chaque espace, dans l'ordre du texte.
    const cuts = [];
    let words = false;
    textNodes(original).forEach((node, n) => {
      for (const m of node.textContent.matchAll(/\s+|[^\s]+/g)) {
        if (/\S/.test(m[0])) words = true;
        else if (words) cuts.push([n, m.index + m[0].length]);
      }
    });
    // Garde le texte jusqu'à la coupe ; renvoie la suite.
    const cutAt = (i) => {
      block.replaceChildren(...original.cloneNode(true).childNodes);
      const [n, offset] = cuts[i];
      const range = document.createRange();
      range.setStart(textNodes(block)[n], offset);
      range.setEnd(block, block.childNodes.length);
      const rest = range.extractContents();
      block.append("…");
      return rest;
    };
    let lo = 0, hi = cuts.length - 1, best = -1;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      cutAt(mid);
      if (overflows(card)) hi = mid - 1; else { best = mid; lo = mid + 1; }
    }
    // Une coupe qui ne laisserait que des blancs ne sert à rien.
    while (best >= 0 && !cutAt(best).textContent.trim()) best--;
    if (best < 0) {
      block.replaceChildren(...original.childNodes);
      return false;
    }
    const tail = cutAt(best);
    const rest = document.createElement(block.tagName);
    rest.className = block.className;
    rest.classList.add("dc-continued");
    rest.setAttribute("data-block", "");
    rest.append("… ", tail);
    nextBody.prepend(rest);
    return true;
  }

  /** Construit les cartes finales (une ou plusieurs) pour une carte source. */
  function layoutCard(source, format, wMm, hMm) {
    const area = stagingArea();
    const cards = [];
    let card = newCard(source, wMm, hMm, false);
    area.appendChild(card);

    for (let guard = 0; guard < 20; guard++) {
      if (fitFont(card, format)) { cards.push(card); break; }
      const body = card.querySelector(".dc-body");
      const next = newCard(source, wMm, hMm, true);
      area.appendChild(next);
      const nextBody = next.querySelector(".dc-body");
      // Déplace des blocs entiers tant que la carte déborde.
      while (overflows(card) && body.children.length > 1) nextBody.prepend(body.lastElementChild);
      // Un titre de section ne reste pas seul en bas de carte.
      while (body.children.length > 1 && body.lastElementChild.hasAttribute("data-keep-next"))
        nextBody.prepend(body.lastElementChild);
      if (overflows(card)) splitBlock(card, body.lastElementChild, nextBody);
      fitFont(card, format);
      cards.push(card);
      card = next;
    }
    cards.forEach((c, i) => {
      const page = c.querySelector(".dc-page");
      if (page) page.textContent = cards.length > 1 ? `${i + 1}/${cards.length}` : "";
    });
    return cards;
  }

  function layoutAll(sources, format, wMm, hMm) {
    const result = [];
    for (const source of sources) result.push(...layoutCard(source, format, wMm, hMm));
    return result;
  }

  function formatOf(wMm) {
    return wMm >= 100 ? "a6" : wMm >= 69 ? "tarot" : wMm >= 60 ? "poker" : "mini";
  }

  // Page d'impression : cartes jointives (une coupe sert à deux cartes), centrées.
  function paginateCards(root) {
    const w = parseFloat(root.dataset.width), h = parseFloat(root.dataset.height);
    const pw = parseFloat(root.dataset.pageWidth) * 25.4, ph = parseFloat(root.dataset.pageHeight) * 25.4;
    const margin = 6;
    const cols = Math.max(1, Math.floor((pw - 2 * margin) / w));
    const rows = Math.max(1, Math.floor((ph - 2 * margin) / h));
    const group = root.closest("[data-card-group]") || document;
    const sources = group.querySelectorAll(".card-sources [data-card-source]");
    const cards = layoutAll(sources, formatOf(w), w, h);
    const perPage = cols * rows;
    const withBacks = root.dataset.backs === "true";
    const makeSheet = (side) => {
      const sheet = document.createElement("section");
      sheet.className = `sheet card-sheet card-sheet-${side}`;
      sheet.style.width = pw + "mm";
      sheet.style.height = ph + "mm";
      if (root.dataset.pageName) sheet.style.page = root.dataset.pageName;
      sheet.style.gridTemplateColumns = `repeat(${cols}, ${w}mm)`;
      sheet.style.gridAutoRows = h + "mm";
      // En paysage, les dos sont retournés haut-bas : la grille est centrée
      // verticalement pour qu'un dos tombe juste derrière son recto.
      if (pw > ph) {
        sheet.style.gridTemplateRows = `repeat(${rows}, ${h}mm)`;
        sheet.style.alignContent = "center";
        sheet.style.paddingTop = "0";
      }
      return sheet;
    };
    const backFor = (card) => {
      const template = group.querySelector(`.card-sources [data-card-back="${card.dataset.cardId}"]`);
      if (!template) return null;
      const back = template.cloneNode(true);
      back.removeAttribute("id");
      back.classList.add("dc-sized");
      back.style.width = w + "mm";
      back.style.height = h + "mm";
      return back;
    };
    root.replaceChildren();
    // Export pour un imprimeur : une carte par page, avec fond perdu, puis son dos.
    if (root.dataset.export === "true") {
      const bleed = parseFloat(root.dataset.bleed || "0");
      const single = (el, side) => {
        const sheet = document.createElement("section");
        sheet.className = `sheet export-sheet export-${side}`;
        // Exactement la page demandée (fond perdu compris) : pas de page blanche en trop.
        sheet.style.width = pw + "mm";
        sheet.style.height = ph + "mm";
        sheet.style.padding = bleed + "mm";
        root.appendChild(sheet);
        sheet.appendChild(el);
        // Le fond perdu prend la couleur de fond de la carte.
        const filled = [el, ...el.querySelectorAll("*")].slice(0, 12).find((n) => {
          const c = getComputedStyle(n).backgroundColor;
          return c && c !== "transparent" && !/rgba\(.*,\s*0\)$/.test(c);
        });
        if (filled) sheet.style.background = getComputedStyle(filled).backgroundColor;
        el.style.width = w + "mm";
        el.style.height = h + "mm";
      };
      cards.forEach((card) => {
        single(card, "front");
        const b = withBacks ? backFor(card) : null;
        if (b) single(b, "back");
      });
      root.dataset.pages = String(root.children.length);
      root.dataset.ready = "true";
      return;
    }
    for (let i = 0; i < cards.length; i += perPage) {
      const front = makeSheet("front");
      const back = withBacks ? makeSheet("back") : null;
      cards.slice(i, i + perPage).forEach((card, k) => {
        const row = Math.floor(k / cols) + 1, col = (k % cols) + 1;
        card.style.gridRow = row;
        card.style.gridColumn = col;
        front.appendChild(card);
        const b = back && backFor(card);
        if (b) {
          // Retournement sur le bord long de la feuille : en portrait il est vertical
          // (colonnes inversées), en paysage horizontal (lignes inversées).
          const landscape = pw > ph;
          b.style.gridRow = landscape ? rows - row + 1 : row;
          b.style.gridColumn = landscape ? col : cols - col + 1;
          back.appendChild(b);
        }
      });
      root.appendChild(front);
      if (back) root.appendChild(back);
    }
    const summary = document.getElementById("cards-summary");
    if (summary && !document.querySelector("[data-dungeon-print]"))
      summary.textContent = `${cards.length} carte(s) · ${Math.ceil(cards.length / perPage) * (withBacks ? 2 : 1)} page(s)${withBacks ? " (rectos et dos)" : ""} · ${cols} × ${rows} par page`;
    root.dataset.ready = "true";
  }

  // Photo d'un bloc de statistiques : OCR en français, texte brut renvoyé au serveur.
  async function readStatBlock(file) {
    const Tesseract = await loadTesseract();
    const bitmap = await createImageBitmap(file);
    const scale = Math.min(3, Math.max(1, 1800 / bitmap.width));
    const canvas = document.createElement("canvas");
    canvas.width = Math.round(bitmap.width * scale);
    canvas.height = Math.round(bitmap.height * scale);
    const ctx = canvas.getContext("2d");
    ctx.imageSmoothingQuality = "high";
    ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
    const worker = await Tesseract.createWorker("fra", 1, {
      workerPath: absolute("/tesseract/worker.min.js"),
      corePath: absolute("/tesseract/core"),
      langPath: absolute("/tesseract/lang"),
      gzip: true,
    });
    try {
      // Colonne de texte unique aux tailles variables.
      await worker.setParameters({ tessedit_pageseg_mode: "4", preserve_interword_spaces: "1" });
      const { data } = await worker.recognize(canvas);
      return data.text || "";
    } finally {
      await worker.terminate();
    }
  }

  const CardPreview = {
    mounted() { this.render(); },
    updated() { this.render(); },
    render() {
      const source = this.el.querySelector("[data-card-source]");
      const out = this.el.querySelector("#card-preview");
      if (!source || !out) return;
      const w = parseFloat(this.el.dataset.width), h = parseFloat(this.el.dataset.height);
      const cards = layoutCard(source, this.el.dataset.format, w, h);
      out.replaceChildren(...cards);
      const count = document.getElementById("card-count");
      if (count)
        count.textContent = cards.length > 1
          ? `Texte long : ${cards.length} cartes à ce format.`
          : "Tient sur une carte à ce format.";
    },
  };

  // Recadrage à la main : un clic sur l'image entière choisit le point à garder
  // au centre ; pour un jeton (data-mode="square"), un curseur règle le zoom et
  // un carré montre la partie gardée.
  const FocusPicker = {
    mounted() {
      this.img = this.el.querySelector("img");
      this.mark = this.el.querySelector("[data-mark]");
      this.zoom = this.el.querySelector("input[data-zoom]");
      this.img.addEventListener("click", (e) => {
        const r = this.img.getBoundingClientRect();
        this.push((e.clientX - r.left) / r.width, (e.clientY - r.top) / r.height);
      });
      if (this.zoom) {
        this.zoom.addEventListener("change", () => {
          const c = this.center();
          this.push(c.x, c.y);
        });
      }
      if (this.img.complete) this.draw();
      else this.img.addEventListener("load", () => this.draw());
    },
    updated() { this.draw(); },
    crop() {
      try { return JSON.parse(this.el.dataset.crop || "null"); } catch (_) { return null; }
    },
    center() {
      const c = this.crop();
      if (!c) return { x: 0.5, y: 0.5 };
      if (c.w !== undefined) return { x: c.x + c.w / 2, y: c.y + c.h / 2 };
      return { x: c.x, y: c.y };
    },
    push(x, y) {
      const clamp = (v) => Math.min(1, Math.max(0, v));
      const payload = { id: this.el.dataset.id, x: clamp(x), y: clamp(y) };
      if (this.zoom) {
        payload.zoom = parseFloat(this.zoom.value) / 100;
        payload.iw = this.img.naturalWidth;
        payload.ih = this.img.naturalHeight;
      }
      this.pushEvent(this.el.dataset.event, payload);
    },
    draw() {
      if (!this.mark) return;
      const c = this.crop();
      const pct = (v) => 100 * v + "%";
      if (this.el.dataset.mode === "square") {
        const box = c && c.w !== undefined ? c : null;
        if (!box) { this.mark.hidden = true; return; }
        this.mark.hidden = false;
        Object.assign(this.mark.style, {
          left: pct(box.x), top: pct(box.y), width: pct(box.w), height: pct(box.h),
        });
      } else {
        const p = this.center();
        this.mark.hidden = false;
        Object.assign(this.mark.style, { left: pct(p.x), top: pct(p.y) });
        this.drawWindow(p, (c && c.zoom) || 1);
      }
    },
    // Dos de carte : partie de l'image visible dans le cadre, comme le navigateur
    // la calcule (« cover », object-position sur le point, puis zoom sur ce point).
    drawWindow(p, zoom) {
      const win = this.el.querySelector("[data-window]");
      const ratio = parseFloat(this.el.dataset.ratio || "0");
      const iw = this.img.naturalWidth, ih = this.img.naturalHeight;
      if (!win || !ratio || !iw || !ih) return;
      const axis = (point, visible) => {
        const start = point * (1 - visible);
        return { start: start + point * visible * (1 - 1 / zoom), size: visible / zoom };
      };
      const x = axis(p.x, Math.min(1, (ih * ratio) / iw));
      const y = axis(p.y, Math.min(1, iw / (ih * ratio)));
      const pct = (v) => 100 * v + "%";
      win.hidden = false;
      Object.assign(win.style, {
        left: pct(x.start), top: pct(y.start), width: pct(x.size), height: pct(y.size),
      });
    },
  };

  // ---------------------------------------------------------------------------
  // Hook LiveView : plan du mode interactif. Les jetons se déplacent au glisser
  // (position envoyée en fractions de l'image) ; en mode placement, un clic
  // sur le plan donne la position du point d'intérêt.
  // ---------------------------------------------------------------------------

  const DungeonBoard = {
    // Point du plan (fractions) sous (cx, cy), ou au centre de la vue, et sa
    // place dans la vue : il reste au même endroit après un zoom.
    focusAt(cx, cy) {
      const v = this.view.getBoundingClientRect();
      const b = this.el.getBoundingClientRect();
      const px = cx === undefined ? v.left + v.width / 2 : cx;
      const py = cy === undefined ? v.top + v.height / 2 : cy;
      return { fx: (px - b.left) / b.width, fy: (py - b.top) / b.height, vx: px - v.left, vy: py - v.top };
    },
    beforeUpdate() {
      this.width = this.el.offsetWidth;
      if (!this.anchor) this.anchor = this.focusAt();
    },
    updated() {
      const a = this.anchor;
      this.anchor = null;
      if (!a || this.el.offsetWidth === this.width) return;
      this.view.scrollLeft = a.fx * this.el.offsetWidth - a.vx;
      this.view.scrollTop = a.fy * this.el.offsetHeight - a.vy;
    },
    mounted() {
      this.drag = null;
      this.view = this.el.parentElement;
      const frac = (e) => {
        const r = this.el.querySelector("img").getBoundingClientRect();
        const clamp = (v) => Math.min(1, Math.max(0, v));
        return { x: clamp((e.clientX - r.left) / r.width), y: clamp((e.clientY - r.top) / r.height) };
      };
      // Zoom : Ctrl + molette, centré sur la souris.
      this.view.addEventListener("wheel", (e) => {
        if (!e.ctrlKey) return;
        e.preventDefault();
        this.anchor = this.focusAt(e.clientX, e.clientY);
        this.pushEvent("zoom", { by: e.deltaY < 0 ? "in" : "out" });
      }, { passive: false });
      // Plan zoomé : glisser le fond pour se déplacer.
      this.pan = null;
      this.view.addEventListener("pointerdown", (e) => {
        if (e.target.closest("[data-piece], button") || this.el.dataset.placing === "true") return;
        if (this.view.scrollWidth <= this.view.clientWidth && this.view.scrollHeight <= this.view.clientHeight) return;
        this.pan = { x: e.clientX, y: e.clientY, l: this.view.scrollLeft, t: this.view.scrollTop };
        this.view.classList.add("panning");
      });
      this.view.addEventListener("pointermove", (e) => {
        if (!this.pan) return;
        this.view.scrollLeft = this.pan.l - (e.clientX - this.pan.x);
        this.view.scrollTop = this.pan.t - (e.clientY - this.pan.y);
      });
      const endPan = () => { this.pan = null; this.view.classList.remove("panning"); };
      this.view.addEventListener("pointerup", endPan);
      this.view.addEventListener("pointerleave", endPan);
      this.el.addEventListener("pointerdown", (e) => {
        const piece = e.target.closest("[data-piece]");
        if (!piece || e.target.closest("button")) return;
        e.preventDefault();
        piece.setPointerCapture(e.pointerId);
        piece.classList.add("dragging");
        this.drag = { piece, moved: false };
      });
      this.el.addEventListener("pointermove", (e) => {
        if (!this.drag) return;
        const p = frac(e);
        this.drag.moved = true;
        Object.assign(this.drag.piece.style, { left: 100 * p.x + "%", top: 100 * p.y + "%" });
      });
      const drop = (e) => {
        if (!this.drag) return;
        const { piece, moved } = this.drag;
        this.drag = null;
        piece.classList.remove("dragging");
        if (moved) this.pushEvent("move_piece", { id: piece.dataset.piece, ...frac(e) });
      };
      this.el.addEventListener("pointerup", drop);
      this.el.addEventListener("pointercancel", drop);
      // Plan non calibré : la taille d'une case est cherchée dans l'image.
      if (this.el.dataset.detectGrid === "true") {
        const img = this.el.querySelector("img");
        whenLoaded(img)
          .then((im) => detectGrid(im))
          .then((g) => this.pushEvent("grid_detected", g ? { cell: g.cell_w / img.naturalWidth } : {}))
          .catch(() => this.pushEvent("grid_detected", {}));
      }
      this.el.addEventListener("click", (e) => {
        if (this.el.dataset.placing !== "true") return;
        if (e.target.closest("[data-piece], button")) return;
        this.pushEvent("board_click", frac(e));
      });
    },
  };

  const StatBlockOCR = {
    mounted() {
      const input = this.el.querySelector("input[type=file]");
      input.addEventListener("change", () => {
        const file = input.files && input.files[0];
        if (!file) return;
        this.pushEvent("ocr_started", {});
        readStatBlock(file)
          .then((text) => this.pushEvent("ocr_text", { text }))
          .catch((err) => {
            console.error("[Atelier du MJ] lecture de la photo impossible", err);
            this.pushEvent("ocr_failed", {});
          })
          .finally(() => (input.value = ""));
      });
    },
  };

  // ---------------------------------------------------------------------------
  // Hook LiveView : détection automatique + tracé manuel de la case étalon.
  // ---------------------------------------------------------------------------

  const GridCalibrator = {
    mounted() {
      this.img = this.el.querySelector("#map-image");
      this.layer = this.el.querySelector("#drag-layer");
      this.handleEvent("detect", () => this.runDetect());
      this.handleEvent("ocr", () => this.runOcr());
      this.handleEvent("erase", (payload) => this.runErase(payload));
      this.handleEvent("straighten", ({ rotation, target }) => this.runStraighten(rotation, target));
      const detecting = this.el.dataset.detect === "true" ? this.runDetect() : Promise.resolve();
      if (this.el.dataset.ocr === "true") detecting.then(() => this.runOcr());

      this.el.addEventListener("pointerdown", (e) => this.onDown(e));
      this.el.addEventListener("pointermove", (e) => this.onMove(e));
      this.el.addEventListener("pointerup", (e) => this.onUp(e));
      this.el.addEventListener("pointercancel", () => this.clearDrag());
    },

    updated() {
      if (!this.drawing()) this.clearDrag(true);
    },

    drawing() {
      return this.el.dataset.mode === "manual" || this.el.dataset.mode === "zones";
    },

    runOcr() {
      this.pushEvent("ocr_started", {});
      return whenLoaded(this.img)
        .then((img) => detectText(img))
        .then((zones) => this.pushEvent("ocr_done", { zones }))
        .catch((err) => {
          console.error("[Atelier du MJ] OCR impossible", err);
          this.pushEvent("ocr_failed", { reason: String(err && err.message) });
        });
    },

    runErase(payload) {
      // Image servie avec un paramètre de version : on recharge l'originale exacte.
      return whenLoaded(this.img)
        .then((img) => eraseZones(img, payload))
        .then((file) => this.upload("cleaned", [file]))
        .catch((err) => {
          console.error("[Atelier du MJ] effacement impossible", err);
          this.pushEvent("erase_failed", {});
        });
    },

    runStraighten(rotation, target) {
      this.pushEvent("straightening", { rotation });
      return whenLoaded(this.img)
        .then((img) => straightenImage(img, rotation, target))
        .then((file) => this.upload("straightened", [file]))
        .catch((err) => {
          console.error("[Atelier du MJ] redressement impossible", err);
          this.pushEvent("straighten_failed", {});
        });
    },

    runDetect() {
      return whenLoaded(this.img)
        .then(() => new Promise((r) => setTimeout(r, 30)))
        .then(() => {
          let result = null, tilt = null;
          try {
            result = detectGrid(this.img);
            // Une seule fois par carte : l'image déjà redressée ne tourne plus.
            // Grille déjà nette : droite, inutile de chercher une inclinaison.
            if (this.el.dataset.straightened !== "true" && !(result && result.confidence >= 0.6))
              tilt = findTilt(this.img);
          } catch (err) {
            console.error("[Atelier du MJ] détection impossible", err);
          }
          if (tilt) return this.runStraighten(tilt.rotation);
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
      if (!this.drawing() || e.button !== 0) return;
      // Clic sur une zone existante : on laisse passer (retrait de la zone).
      if (e.target.closest && e.target.closest(".text-zone")) return;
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
      if (this.el.dataset.mode === "zones") {
        this.layer.replaceChildren();
        this.pushEvent("add_zone", rect);
      } else {
        this.pushEvent("manual_rect", rect);
      }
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

  window.AtelierMJ = { detectGrid, findTilt, gridScore, tiltCandidates, rotatedCanvas, detectText, detectMarkers, inpaint, layoutCard, readStatBlock };

  window.addEventListener("DOMContentLoaded", () => {
    const printRoots = document.querySelectorAll("[data-card-print]");
    if (printRoots.length) {
      // Attendre les polices pour mesurer juste.
      (document.fonts ? document.fonts.ready : Promise.resolve()).then(() => {
        printRoots.forEach((root) => paginateCards(root));
        document.body.dataset.cardsReady = "true";
      });
    }
    const meta = document.querySelector("meta[name='csrf-token']");
    if (!meta || !window.LiveView) return;
    const liveSocket = new LiveView.LiveSocket("/live", Phoenix.Socket, {
      params: { _csrf_token: meta.getAttribute("content") },
      hooks: { GridCalibrator, CardPreview, StatBlockOCR, FocusPicker, DungeonBoard },
    });
    // Citation lue dans le livre : le passage surligné au centre de la fenêtre.
    window.addEventListener("book:reveal", (e) => {
      const img = document.querySelector("#book-page img");
      const go = () => e.target.scrollIntoView({ block: "center" });
      if (img && !img.complete) img.addEventListener("load", go, { once: true });
      else go();
    });
    liveSocket.connect();
    window.liveSocket = liveSocket;
  });
})();
