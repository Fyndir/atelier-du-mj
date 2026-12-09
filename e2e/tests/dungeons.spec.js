// @ts-check
const { test, expect } = require("@playwright/test");
const { fixture, login, createUser, shot, waitForLiveView } = require("./helpers");

test("donjon : étages, carte, jetons, PNJ, objets, impression complète", async ({ page, browser, context }) => {
  test.setTimeout(120_000);
  const user = await createUser(browser);
  await login(page, user.email, user.password);

  // Bibliothèque : une carte calibrée et un jeton.
  await page.locator("#map-upload-form input[type=file]").setInputFiles(fixture("grid-map.png"));
  await page.getByRole("button", { name: "Importer" }).click();
  await expect(page).toHaveURL(/\/maps\/\d+$/);
  await waitForLiveView(page);
  await expect(page.locator("#calib-status")).toContainText("Case étalon détectée");
  await page.locator("#save-calibration").click();
  await expect(page.locator("#calib-status")).toContainText("Grille calibrée");

  // Nouveau donjon de 2 étages.
  await page.getByRole("link", { name: "Donjons" }).click();
  // Navigation LiveView : attendre la nouvelle page avant de remplir le formulaire.
  await expect(page).toHaveURL(/\/dungeons$/);
  await expect(page.getByLabel("Nombre d'étages")).toBeVisible();
  await waitForLiveView(page);
  await page.getByLabel("Nom", { exact: true }).fill("Crypte du roi-sorcier");
  await page.getByLabel("Nombre d'étages").fill("2");
  await page.getByRole("button", { name: "Créer" }).click();
  await expect(page).toHaveURL(/\/dungeons\/\d+$/);
  await waitForLiveView(page);
  await expect(page.locator(".level-tab")).toHaveCount(3); // 2 étages + « + Étage »

  // Étage 1 : carte de la bibliothèque.
  await page.locator("#map_id").selectOption({ label: "grid-map" });
  await expect(page.locator("#level-map .badge-ok")).toBeVisible();

  // Jetons importés directement dans l'étage.
  await page.locator("#level-token-upload input[type=file]").setInputFiles([fixture("token-goblin.png")]);
  await expect(page.locator("#level-tokens .qty-list li")).toHaveCount(1);
  await page.locator("#level-tokens").getByRole("button", { name: "Ajouter un token-goblin" }).click();
  await page.locator("#level-tokens").getByRole("button", { name: "Ajouter un token-goblin" }).click();
  await expect(page.locator("#level-tokens .qty-value")).toHaveText("× 3");

  // PNJ vierge → éditeur, retour, jeton généré depuis la fiche.
  await page.locator("#level-npcs").getByRole("button", { name: "PNJ vierge" }).click();
  await expect(page).toHaveURL(/\/cards\/\d+$/);
  await waitForLiveView(page);
  await page.locator("#card_name").fill("Sire Aldric");
  await page.locator("#card_data_meta").fill("Humanoïde de taille M, Loyal neutre");
  await page.locator("#card_data_meta").blur();
  await expect(page.locator("h1")).toContainText("Sire Aldric");
  await page.goBack();
  await waitForLiveView(page);
  await expect(page.locator("#level-npcs")).toContainText("Sire Aldric");
  await page.locator("#level-npcs").getByRole("button", { name: "Jeton" }).click();
  await expect(page.locator("#level-tokens .qty-list li")).toHaveCount(2);

  // Objet magique vierge.
  await page.locator("#level-items").getByRole("button", { name: "Objet vierge" }).click();
  await expect(page).toHaveURL(/\/cards\/\d+$/);
  await waitForLiveView(page);
  await page.locator("#card_name").fill("Couronne brisée");
  await page.locator("#card_data_text").fill("Une couronne fendue qui murmure.");
  await page.locator("#card_data_text").blur();
  await expect(page.locator("h1")).toContainText("Couronne brisée");
  await page.goBack();
  await waitForLiveView(page);
  await expect(page.locator("#level-items")).toContainText("Couronne brisée");

  // Étage 2 renommé.
  await page.locator(".level-tab", { hasText: "Étage 2" }).click();
  await page.locator("#rename-level input").fill("Catacombes");
  await page.locator("#rename-level input").blur();
  await expect(page.locator(".level-tab.active")).toHaveText("Catacombes");
  await page.locator(".level-tab", { hasText: "Étage 1" }).click();
  await shot(page, "18-donjon");

  // Impression du donjon.
  const [print] = await Promise.all([context.waitForEvent("page"), page.locator("#print-dungeon").click()]);
  await print.waitForLoadState();
  await expect(print.locator("body[data-cards-ready=true]")).toBeAttached();
  await expect(print.locator(".level-cover")).toHaveCount(2);
  await expect(print.locator(".level-cover").first()).toContainText("Sire Aldric");
  expect(await print.locator("section[data-tile]").count()).toBeGreaterThan(1);
  await expect(print.locator(".token")).toHaveCount(4);
  // Cartes : Sire Aldric + Couronne brisée, avec leurs dos.
  await expect(print.locator(".card-sheet-front .dnd-card")).toHaveCount(2);
  await expect(print.locator(".card-sheet-back .dc-back")).toHaveCount(2);
  await expect(print.locator(".level-cover").nth(1)).toContainText("Catacombes");
  // Chaque partie garde sa taille de page (pages nommées CSS).
  const pages = await print.locator("section.sheet").evaluateAll((els) => [...new Set(els.map((e) => getComputedStyle(e).page))]);
  expect(pages.every((p) => /^p\d+x\d+$/.test(p))).toBeTruthy();
  // Recto verso : le document alterne rectos et versos (pages paires = versos).
  const sheets = await print.locator("body > section.sheet, [data-card-print] > section.sheet").evaluateAll((els) =>
    els.map((e) => (e.classList.contains("blank-page") || e.classList.contains("card-sheet-back") || e.classList.contains("sheet-back") ? "verso" : "recto")));
  expect(sheets.length % 2).toBe(0);
  sheets.forEach((side, i) => expect(side).toBe(i % 2 === 0 ? "recto" : "verso"));
  await shot(print, "19-impression-donjon");

  // Impression partielle : cartes seulement.
  await print.locator("#dungeon-print-options input[value=maps]").uncheck();
  await print.locator("#dungeon-print-options input[value=tokens]").uncheck();
  await print.getByRole("button", { name: "Mettre à jour" }).click();
  await expect(print.locator("body[data-cards-ready=true]")).toBeAttached();
  await expect(print.locator("section[data-tile]")).toHaveCount(0);
  await expect(print.locator(".token")).toHaveCount(0);
  await expect(print.locator(".card-sheet-front .dnd-card")).toHaveCount(2);
});
