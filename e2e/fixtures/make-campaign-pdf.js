// Génère test/fixtures/campagne-test.pdf : une campagne FICTIVE (contenu
// original) mise en page comme un livre d'aventure, pour tester l'import.
//   cd e2e && node fixtures/make-campaign-pdf.js
const path = require("path");
const { chromium } = require("@playwright/test");

const statBlock = (name, meta, rest) => `
  <div class="stat">
    <h4>${name}</h4>
    <p class="meta">${meta}</p>
    ${rest}
  </div>`;

const html = `<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8"><style>
  @page { size: A4; margin: 18mm; }
  body { font-family: Georgia, serif; font-size: 10pt; line-height: 1.35; color: #111; }
  h1 { font-size: 26pt; margin: 0 0 8mm; page-break-before: always; }
  h1.first { page-break-before: auto; }
  h2 { font-size: 17pt; margin: 6mm 0 3mm; }
  h3 { font-size: 12.5pt; margin: 4mm 0 2mm; }
  .stat { border-top: 2px solid #7a200d; border-bottom: 2px solid #7a200d; background: #f6efe0; padding: 3mm; margin: 4mm 0; break-inside: avoid; }
  .stat h4 { font-size: 13pt; margin: 0; }
  .stat .meta { font-style: italic; margin: 0 0 2mm; }
  .item h4 { font-size: 12pt; margin: 3mm 0 0; }
  .item .meta { font-style: italic; margin: 0 0 1mm; }
  img.map { width: 170mm; display: block; margin: 4mm auto; }
  img.art { width: 55mm; float: right; margin: 0 0 3mm 4mm; }
</style></head><body>
<h1 class="first">La Lanterne des Brumes</h1>
<p>Une aventure fictive pour quatre personnages de niveau 3, créée pour tester l'import de campagnes.</p>

<h1>Chapitre 1 : Le village de Brumeval</h1>
<p>Brumeval est un hameau de pêcheurs posé au bord d'un lac toujours voilé de brume. La maire du village, Odile Varenne, cherche des aventuriers pour enquêter sur les disparitions.</p>
${statBlock("Odile Varenne", "Humanoïde de taille M, Loyal bon", `
  <p><b>CA</b> 12 <b>Initiative</b> +1 (11)<br><b>PV</b> 27 (6d8)<br><b>Vitesse</b> 9 m</p>
  <p>FOR 10 +0 +0 DEX 12 +1 +1 CON 11 +0 +0<br>INT 14 +2 +2 SAG 13 +1 +3 CHA 16 +3 +3</p>
  <p><b>Compétences</b> Perspicacité +3, Persuasion +5<br><b>Langues</b> commun<br><b>FP</b> 1/2 (PX 100 ; BM +2)</p>
  <h5>Actions</h5>
  <p><b><i>Canne ferrée.</i></b> Jet d'attaque au corps à corps : +2, allonge 1,50 m. Touché : 3 (1d6) dégâts contondants.</p>`)}
<div class="item">
  <h4>Lanterne des brumes</h4>
  <p class="meta">Objet merveilleux, rare (nécessite un lien)</p>
  <p>Tant que cette lanterne est allumée, la brume dans un rayon de 9 mètres ne gêne pas votre vision. Une fois par jour, vous pouvez dissiper toute brume magique dans ce rayon.</p>
</div>

<h1>Chapitre 2 : La Crypte des Tisserands</h1>
<p>Sous la chapelle abandonnée s'étend une crypte où reposaient les anciens tisserands du village.</p>
<img class="map" src="MAP1">
<h2>Lieux de la crypte</h2>
<h3>C1. Entrée</h3>
<p>Un escalier couvert de toiles mène à une salle voûtée. Quatre squelettes (voir le Manuel des monstres) montent la garde près de l'autel brisé.</p>
<h3>C2. Ossuaire</h3>
<p>Des milliers d'os sont rangés dans des niches. Deux nuées de rats (voir le Manuel des monstres) grouillent au fond.</p>
<h3>C3. Salle des métiers</h3>
<p>Un métier à tisser spectral tisse seul. La Tisserande spectrale y attend les intrus.</p>
<img class="art" src="ART1">
${statBlock("Tisserande spectrale", "Mort-vivant de taille M, Neutre mauvais", `
  <p><b>CA</b> 13 <b>Initiative</b> +3 (13)<br><b>PV</b> 45 (10d8)<br><b>Vitesse</b> 0 m, vol 12 m (vol stationnaire)</p>
  <p>FOR 6 −2 −2 DEX 16 +3 +3 CON 10 +0 +0<br>INT 12 +1 +1 SAG 14 +2 +2 CHA 15 +2 +4</p>
  <p><b>Immunités</b> nécrotique, poison ; Empoigné, Épuisé<br><b>Sens</b> vision dans le noir 18 m ; Perception passive 12<br><b>Langues</b> commun<br><b>FP</b> 3 (PX 700 ; BM +2)</p>
  <h5>Traits</h5>
  <p><b><i>Mouvement incorporel.</i></b> La tisserande peut traverser créatures et objets comme un terrain difficile.</p>
  <h5>Actions</h5>
  <p><b><i>Fil glacé.</i></b> Jet d'attaque au corps à corps : +5, allonge 3 m. Touché : 12 (2d8 + 3) dégâts nécrotiques.</p>`)}
<div class="item">
  <h4>Fuseau d'argent</h4>
  <p class="meta">Objet merveilleux, peu commun</p>
  <p>Ce fuseau file un fil d'argent de 15 mètres par jour, assez solide pour supporter 250 kilogrammes.</p>
</div>

<h1>Chapitre 3 : La Tour Effondrée</h1>
<p>Au nord du lac se dresse une tour à demi écroulée, repaire de brigands et de créatures plus sombres.</p>
<h2>Rez-de-chaussée</h2>
<img class="map" src="MAP2">
<h3>T1. Porte brisée</h3>
<p>Un ogre (voir le Manuel des monstres) dort contre les gonds arrachés.</p>
<h3>T2. Salle des gardes</h3>
<p>Deux gobelours des brumes (voir l'annexe A) jouent aux dés sur un tonneau.</p>
<h2>Étage</h2>
<h3>T3. Nid</h3>
<p>Un krakoulibou (voir le Manuel des monstres) a fait son nid dans la charpente effondrée.</p>
<div class="item">
  <h4>Anneau des corbeaux</h4>
  <p class="meta">Anneau, peu commun</p>
  <p>Vous pouvez parler avec les corbeaux et les comprendre.</p>
</div>

<h1>Annexe A : Créatures</h1>
${statBlock("Gobelours des brumes", "Monstruosité de taille G, Chaotique mauvais", `
  <p><b>CA</b> 15 <b>Initiative</b> +2 (12)<br><b>PV</b> 52 (7d10 + 14)<br><b>Vitesse</b> 9 m</p>
  <p>FOR 17 +3 +3 DEX 14 +2 +2 CON 14 +2 +2<br>INT 8 −1 −1 SAG 11 +0 +0 CHA 9 −1 −1</p>
  <p><b>Compétences</b> Discrétion +6<br><b>Sens</b> vision dans le noir 18 m ; Perception passive 10<br><b>Langues</b> gobelin<br><b>FP</b> 2 (PX 450 ; BM +2)</p>
  <h5>Actions</h5>
  <p><b><i>Morgenstern.</i></b> Jet d'attaque au corps à corps : +5, allonge 1,50 m. Touché : 12 (2d8 + 3) dégâts perforants.</p>`)}
</body></html>`;

(async () => {
  const browser = await chromium.launch(process.env.E2E_CHROME_CHANNEL ? { channel: process.env.E2E_CHROME_CHANNEL } : {});
  const page = await browser.newPage();
  await page.setContent("<body></body>");
  const images = await page.evaluate(() => {
    const draw = (w, h, cell, rooms) => {
      const c = document.createElement("canvas"); c.width = w; c.height = h;
      const g = c.getContext("2d");
      g.fillStyle = "#3b3b3b"; g.fillRect(0, 0, w, h);
      g.fillStyle = "#d9d2c3";
      rooms.forEach(([x, y, rw, rh]) => g.fillRect(x * cell, y * cell, rw * cell, rh * cell));
      g.strokeStyle = "rgba(0,0,0,0.45)"; g.lineWidth = 1;
      for (let x = 0.5; x < w; x += cell) { g.beginPath(); g.moveTo(x, 0); g.lineTo(x, h); g.stroke(); }
      for (let y = 0.5; y < h; y += cell) { g.beginPath(); g.moveTo(0, y); g.lineTo(w, y); g.stroke(); }
      return c.toDataURL("image/png");
    };
    const art = () => {
      const c = document.createElement("canvas"); c.width = 400; c.height = 520;
      const g = c.getContext("2d");
      const grad = g.createLinearGradient(0, 0, 0, 520); grad.addColorStop(0, "#1e2a3a"); grad.addColorStop(1, "#5d7896");
      g.fillStyle = grad; g.fillRect(0, 0, 400, 520);
      g.fillStyle = "rgba(230,240,255,0.85)";
      g.beginPath(); g.moveTo(200, 80); g.bezierCurveTo(320, 160, 300, 420, 200, 480); g.bezierCurveTo(100, 420, 80, 160, 200, 80); g.fill();
      return c.toDataURL("image/png");
    };
    return {
      MAP1: draw(1200, 840, 40, [[2, 2, 8, 6], [12, 3, 10, 8], [5, 12, 18, 6]]),
      MAP2: draw(1000, 1000, 40, [[3, 3, 10, 10], [14, 6, 8, 12]]),
      ART1: art(),
    };
  });
  let content = html;
  for (const [k, v] of Object.entries(images)) content = content.replace(k, v);
  await page.setContent(content, { waitUntil: "load" });
  const out = path.join(__dirname, "..", "..", "test", "fixtures", "campagne-test.pdf");
  await page.pdf({ path: out, format: "A4", printBackground: true });
  await browser.close();
  console.log("PDF généré :", out);
})();
