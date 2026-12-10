// @ts-check
const path = require("path");
const { test, expect } = require("@playwright/test");
const { login, createUser, shot, waitForLiveView } = require("./helpers");

const PDF = path.join(__dirname, "..", "..", "test", "fixtures", "campagne-test.pdf");

test("import d'un livre PDF → sélection → campagne → événements → impression", async ({ page, browser, context }) => {
  test.setTimeout(180_000);
  const user = await createUser(browser);
  await login(page, user.email, user.password);

  await page.getByRole("link", { name: "Campagnes" }).click();
  await waitForLiveView(page);
  await page.locator("#pdf-form input[type=file]").setInputFiles(PDF);
  await page.getByRole("button", { name: "Analyser le PDF" }).click();
  await expect(page).toHaveURL(/\/imports\/\d+$/);
  await waitForLiveView(page);

  // Fenêtre de sélection des donjons identifiés.
  const win = page.locator("#selection-window");
  await expect(win).toBeVisible({ timeout: 60_000 });
  await expect(win.locator("h2#selection-title")).toContainText("2 donjon(s) identifié(s)");
  await expect(page.locator("#candidate-d1")).toContainText("La Crypte des Tisserands");
  await expect(page.locator("#candidate-d1")).toContainText("4 × squelette");
  await expect(page.locator("#candidate-d2")).toContainText("Rez-de-chaussée");
  await expect(page.locator("#candidate-d1 img.candidate-map")).toBeVisible();
  await shot(page, "20-import-selection");

  await page.locator("#gen_name").fill("Les Brumes de Brumeval");
  await page.locator("#generate-campaign").click();
  await expect(page.locator("#import-done")).toContainText("Campagne créée : 2 donjon(s).", { timeout: 90_000 });
  // Le krakoulibou n'existe pas : il est signalé (introuvable, ou AideDD injoignable).
  await expect(page.locator("#import-warnings")).toContainText("krakoulibou");
  await shot(page, "21-import-termine");

  await page.locator("#open-campaign").click();
  await waitForLiveView(page);
  await expect(page.locator("h1")).toContainText("Les Brumes de Brumeval");
  await expect(page.locator("#campaign-cards")).toContainText("Odile Varenne");
  await page.getByRole("link", { name: "La Crypte des Tisserands" }).click();
  await waitForLiveView(page);

  // Le niveau généré : plan, fiche de la Tisserande (illustration du livre), son jeton.
  await expect(page.locator("#level-map img")).toBeVisible();
  await expect(page.locator("#level-npcs")).toContainText("Tisserande spectrale");
  await expect(page.locator("#level-tokens")).toContainText("Tisserande spectrale");
  await expect(page.locator("#level-items")).toContainText("Fuseau d'argent");

  // Les lieux numérotés du plan (C1, C2, C3) sont déjà des cartes d'événement ;
  // on en ajoute deux.
  const rows = page.locator(".event-row");
  await expect(rows).toHaveCount(3);
  await expect(rows.nth(0).locator("input[name='event[title]']")).toHaveValue("C1. Entrée");
  await expect(rows.nth(2).locator("input[name='event[title]']")).toHaveValue("C3. Salle des métiers");
  await page.locator("#add-event").click();
  await expect(rows).toHaveCount(4);
  await page.locator("#add-event").click();
  await expect(rows).toHaveCount(5);
  await rows.nth(3).locator("input[name='event[title]']").fill("Les métiers s'animent");
  await rows.nth(3).locator("input[name='event[trigger]']").fill("Quand un PJ touche un fil en C3");
  await rows.nth(3).locator("textarea").fill("Les fils se tendent et s'enroulent autour de vos chevilles.");
  await rows.nth(3).locator("textarea").blur();
  await rows.nth(4).locator("input[name='event[title]']").fill("Chant des tisserandes");
  await rows.nth(4).locator("input[name='event[title]']").blur();
  await expect(rows.nth(4).locator("input[name='event[title]']")).toHaveValue("Chant des tisserandes");
  await page.waitForTimeout(800);
  await shot(page, "22-donjon-importe");

  const [print] = await Promise.all([context.waitForEvent("page"), page.locator("#print-dungeon").click()]);
  await print.waitForLoadState();
  await expect(print.locator("body[data-cards-ready=true]")).toBeAttached({ timeout: 30_000 });
  // Carte MJ (mini 44 × 63 mm) avec la map du niveau : les événements par leur
  // titre, puis 5 cartes événement avec leur numéro au dos.
  const gm = print.locator(".card-sheet-front .dnd-card-gm").first();
  await expect(gm.locator(".dc-gm-map")).toBeAttached();
  await expect(gm).toContainText("C3. Salle des métiers");
  await expect(gm).toContainText("Les métiers s'animent");
  const box = await gm.boundingBox();
  expect(Math.abs((box?.width ?? 0) - 44 * 96 / 25.4)).toBeLessThan(2);
  // Un texte long peut tenir sur plusieurs cartes : elles gardent le numéro de l'événement.
  const events = print.locator(".card-sheet-front .dnd-card-event");
  await expect(events.first()).toContainText("1. C1. Entrée");
  await expect(events.last()).toContainText("5. Chant des tisserandes");
  const numbers = await print
    .locator('.card-sheet-back [data-back-kind="event"] .dc-back-number')
    .evaluateAll((els) => [...new Set(els.map((e) => e.textContent.trim()))]);
  expect(numbers).toEqual(["1", "2", "3", "4", "5"]);
  await print.locator("[data-events-cover]").scrollIntoViewIfNeeded();
  await shot(print, "23-impression-evenements");
});
