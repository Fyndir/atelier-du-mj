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

  // Aperçu au format poker : 63 × 88 mm.
  const preview = page.locator("#card-preview .dnd-card").first();
  await expect(preview).toBeVisible();
  const box = await preview.boundingBox();
  expect(Math.abs((box?.width ?? 0) - 63 * MM)).toBeLessThan(2);
  expect(Math.abs((box?.height ?? 0) - 88 * MM)).toBeLessThan(2);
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
  await expect(print.locator("#card-print[data-ready=true]")).toBeAttached();
  const printed = print.locator("#card-print .dnd-card").first();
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
  await page.locator("button[phx-value-kind=spell]").click();
  await expect(page).toHaveURL(/\/cards\/\d+$/);
  await waitForLiveView(page);

  await page.locator("#card_name").fill("Grand rituel de test");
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
