// Copie les fichiers de Tesseract.js (OCR) dans priv/static/tesseract.
//   npm ci && npm run vendor
// Le dossier généré n'est pas versionné (voir .gitignore).
import { cpSync, mkdirSync, rmSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const nm = join(here, "node_modules");
const out = join(here, "..", "priv", "static", "tesseract");

rmSync(out, { recursive: true, force: true });
mkdirSync(join(out, "core"), { recursive: true });
mkdirSync(join(out, "lang"), { recursive: true });

const copy = (from, to) => cpSync(join(nm, from), join(out, to));

copy("tesseract.js/dist/tesseract.min.js", "tesseract.min.js");
copy("tesseract.js/dist/worker.min.js", "worker.min.js");
for (const variant of ["lstm", "simd-lstm", "relaxedsimd-lstm"]) {
  copy(`tesseract.js-core/tesseract-core-${variant}.wasm.js`, `core/tesseract-core-${variant}.wasm.js`);
}
copy("@tesseract.js-data/eng/4.0.0_best_int/eng.traineddata.gz", "lang/eng.traineddata.gz");
// Français : lecture des photos de blocs de statistiques.
copy("@tesseract.js-data/fra/4.0.0_best_int/fra.traineddata.gz", "lang/fra.traineddata.gz");
for (const lic of ["tesseract.js/LICENSE.md", "tesseract.js-core/LICENSE"]) {
  try { copy(lic, `LICENSE-${lic.split("/")[0]}`); } catch { /* facultatif */ }
}
console.log(`Tesseract.js copié dans ${out}`);
