// @ts-check
const { test, expect } = require("@playwright/test");
const { login, createUser, shot, waitForLiveView } = require("./helpers");

const MM = 96 / 25.4;

// Bloc de statistiques inventé, « photographié » : dessiné dans un canvas.
const STAT_BLOCK = [
  ["Golem de lanternes", "bold 34px serif"],
  ["Créature artificielle de taille G, Sans alignement", "italic 22px serif"],
  ["CA 17     Initiative -1 (9)", "22px serif"],
  ["PV 93 (11d10 + 33)", "22px serif"],
  ["Vitesse 6 m", "22px serif"],
  ["FOR 20 +5 +5    DEX 8 -1 -1    CON 17 +3 +3", "22px serif"],
  ["INT 3 -4 -4    SAG 10 +0 +0    CHA 1 -5 -5", "22px serif"],
  ["Immunités feu, poison", "22px serif"],
  ["Sens vision dans le noir 36 m ; Perception passive 10", "22px serif"],
  ["FP 6 (PX 2 300 ; BM +3)", "22px serif"],
  ["Actions", "bold 26px serif"],
  ["Coup de poing. Jet d'attaque au corps à corps : +8,", "22px serif"],
  ["allonge 1,50 m. Touché : 16 (2d10 + 5) dégâts contondants.", "22px serif"],
  ["Lumière vacillante. Le golem projette une lumière vive", "22px serif"],
  ["dans un rayon de 6 mètres et une lumière faible sur 6 mètres de plus.", "22px serif"],
];

async function photoOfStatBlock(page) {
  const dataUrl = await page.evaluate((lines) => {
    const c = document.createElement("canvas");
    c.width = 900;
    c.height = 60 + lines.length * 40;
    const g = c.getContext("2d");
    g.fillStyle = "#f4ecd8";
    g.fillRect(0, 0, c.width, c.height);
    g.fillStyle = "#1b1410";
    g.textBaseline = "top";
    lines.forEach(([text, font], i) => { g.font = font; g.fillText(text, 30, 25 + i * 40); });
    return c.toDataURL("image/png");
  }, STAT_BLOCK);
  return Buffer.from(dataUrl.split(",")[1], "base64");
}

test("carte de monstre depuis une photo, aperçu et impression", async ({ page, browser, context }) => {
  test.setTimeout(120_000);
  const user = await createUser(browser);
  await login(page, user.email, user.password);

  await page.getByRole("link", { name: "Cartes D&D" }).click();
  await waitForLiveView(page);
  await page.locator("#statblock-photo").setInputFiles({
    name: "golem.png", mimeType: "image/png", buffer: await photoOfStatBlock(page),
  });

  // Lecture OCR puis ouverture de l'éditeur.
  await expect(page).toHaveURL(/\/cards\/\d+$/, { timeout: 90_000 });
  await waitForLiveView(page);
  await expect(page.locator("#card_name")).toHaveValue(/Golem de lanternes/);
  await expect(page.locator("#card_data_ac")).toHaveValue("17");
  await expect(page.locator("#card_data_hp")).toHaveValue(/93 \(11d10 \+ 33\)/);
  await expect(page.locator("#card_ab_for_score")).toHaveValue("20");
  await expect(page.locator("#card_section_0_title")).toHaveValue("Actions");

  // Aperçu au format par défaut, A6 : 105 × 148 mm.
  const preview = page.locator("#card-preview .dnd-card").first();
  await expect(preview).toBeVisible();
  const box = await preview.boundingBox();
  expect(Math.abs((box?.width ?? 0) - 105 * MM)).toBeLessThan(2);
  expect(Math.abs((box?.height ?? 0) - 148 * MM)).toBeLessThan(2);
  await shot(page, "13-carte-monstre");

  // Correction à la main, visible dans l'aperçu.
  await page.locator("#card_data_cr").fill("6 (PX 2 300 ; BM +3)");
  await page.locator("#card_data_languages").fill("—");
  await page.locator("#card_data_languages").blur();
  await expect(page.locator("#card-preview")).toContainText("Langues");

  // Impression au format tarot.
  await page.locator("#format-select").selectOption("tarot");
  const [print] = await Promise.all([context.waitForEvent("page"), page.locator("#print-card").click()]);
  await print.waitForLoadState();
  await expect(print.locator("[data-card-print][data-ready=true]")).toBeAttached();
  const printed = print.locator("[data-card-print] .dnd-card").first();
  const pbox = await printed.boundingBox();
  expect(Math.abs((pbox?.width ?? 0) - 70 * MM)).toBeLessThan(2);
  expect(Math.abs((pbox?.height ?? 0) - 120 * MM)).toBeLessThan(2);
  await expect(printed).toContainText("Golem de lanternes");
  await shot(print, "14-impression-cartes");
});

test("texte trop long : réparti sur plusieurs cartes", async ({ page, browser, context }) => {
  const user = await createUser(browser);
  await login(page, user.email, user.password);
  await page.goto("/cards");
  await waitForLiveView(page);
  await page.locator("button[phx-value-kind=item]").click();
  await expect(page).toHaveURL(/\/cards\/\d+$/);
  await waitForLiveView(page);

  // Petit format (poker) pour que le texte déborde ; A6 est le format par défaut.
  await page.locator("#format-select").selectOption("poker");
  await page.locator("#card_name").fill("Grand grimoire de test");
  const long = Array.from({ length: 14 }, (_, i) =>
    `Paragraphe ${i + 1}. Le rituel exige une concentration constante et des composantes rares, `
    + "décrites ici longuement afin de remplir plusieurs cartes au petit format."
  ).join("\n");
  await page.locator("#card_data_text").fill(long);
  await page.locator("#card_data_text").blur();

  await expect(page.locator("#card-count")).toContainText("cartes à ce format");
  const n = await page.locator("#card-preview .dnd-card").count();
  expect(n).toBeGreaterThan(1);
  await expect(page.locator("#card-preview .dnd-card").first().locator(".dc-page")).toHaveText(`1/${n}`);
  await expect(page.locator("#card-preview .dnd-card").nth(1)).toContainText("(suite)");

  // Au format A6, moins de cartes.
  await page.locator("#format-select").selectOption("a6");
  await expect.poll(() => page.locator("#card-preview .dnd-card").count()).toBeLessThan(n);
});

test("dos des cartes : illustration ou motif du type, en miroir", async ({ page, browser, context }) => {
  test.setTimeout(90_000);
  const user = await createUser(browser);
  await login(page, user.email, user.password);

  // Une carte de monstre avec illustration, un objet sans.
  for (const [kind, name] of [["monster", "Vouivre des brumes"], ["item", "Voile d'ombre"]]) {
    await page.goto("/cards");
    await waitForLiveView(page);
    await page.locator(`button[phx-value-kind=${kind}]`).click();
    await expect(page).toHaveURL(/\/cards\/\d+$/);
    await waitForLiveView(page);
    await page.locator("#card_name").fill(name);
    await page.locator("#card_name").blur();
    await expect(page.locator("h1")).toContainText(name);
    await expect(page.locator("#card-back-preview")).toHaveAttribute("data-back-kind", kind);

    if (kind === "monster") {
      // Illustration originale dessinée pour le test.
      const art = await page.evaluate(() => {
        const c = document.createElement("canvas");
        c.width = 300; c.height = 420;
        const g = c.getContext("2d");
        const grad = g.createLinearGradient(0, 0, 0, 420);
        grad.addColorStop(0, "#2a4d69"); grad.addColorStop(1, "#4b86b4");
        g.fillStyle = grad; g.fillRect(0, 0, 300, 420);
        g.fillStyle = "#e7eff6";
        g.beginPath(); g.ellipse(150, 230, 90, 130, 0, 0, 2 * Math.PI); g.fill();
        g.fillStyle = "#2a4d69";
        g.beginPath(); g.arc(120, 190, 12, 0, 2 * Math.PI); g.arc(180, 190, 12, 0, 2 * Math.PI); g.fill();
        return c.toDataURL("image/png");
      });
      await page.locator("#art-form input[type=file]").setInputFiles({
        name: "vouivre.png", mimeType: "image/png", buffer: Buffer.from(art.split(",")[1], "base64"),
      });
      await expect(page.getByText("Illustration enregistrée.")).toBeVisible();
      await expect(page.locator("#card-back-preview")).toHaveAttribute("data-back-kind", "art");
      await shot(page, "15-carte-illustration");
    }
  }

  await page.goto("/cards");
  await waitForLiveView(page);
  await page.locator("#select-all").click();
  const [print] = await Promise.all([context.waitForEvent("page"), page.locator("#print-cards").click()]);
  await print.waitForLoadState();
  await expect(print.locator("[data-card-print][data-ready=true]")).toBeAttached();

  // Une page de rectos puis une page de dos.
  await expect(print.locator(".card-sheet-front")).toHaveCount(1);
  await expect(print.locator(".card-sheet-back")).toHaveCount(1);
  const backs = print.locator(".card-sheet-back .dc-back");
  await expect(backs).toHaveCount(2);
  await expect(print.locator('.card-sheet-back [data-back-kind="art"]')).toHaveCount(1);
  await expect(print.locator('.card-sheet-back [data-back-kind="item"]')).toContainText("Objet magique");

  // Chaque dos est le symétrique de son recto, retourné sur le bord long de la
  // feuille : axe vertical en portrait, horizontal en paysage (deux A6 sur une A4).
  const frontSheet = await print.locator(".card-sheet-front").boundingBox();
  const backSheet = await print.locator(".card-sheet-back").boundingBox();
  if (!frontSheet || !backSheet) throw new Error("pages absentes");
  const landscape = frontSheet.width > frontSheet.height;
  expect(landscape).toBeTruthy();
  const fronts = print.locator(".card-sheet-front .dnd-card");
  for (let i = 0; i < 2; i++) {
    const f = await fronts.nth(i).boundingBox();
    const id = await fronts.nth(i).getAttribute("data-card-id");
    const b = await print.locator(`.card-sheet-back [data-card-back="${id}"]`).boundingBox();
    if (!f || !b) throw new Error("éléments absents");
    const fx = f.x - frontSheet.x, bx = b.x - backSheet.x;
    const fy = f.y - frontSheet.y, by = b.y - backSheet.y;
    const mirroredX = backSheet.width - bx - b.width, mirroredY = backSheet.height - by - b.height;
    expect(Math.abs(fx - (landscape ? bx : mirroredX))).toBeLessThan(1.5);
    expect(Math.abs(fy - (landscape ? mirroredY : by))).toBeLessThan(1.5);
  }
  await print.locator(".card-sheet-back").scrollIntoViewIfNeeded();
  await shot(print, "16-impression-dos");
});
