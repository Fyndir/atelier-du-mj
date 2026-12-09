// @ts-check
const { test, expect } = require("@playwright/test");
const { fixture, login, createUser, shot, waitForLiveView } = require("./helpers");

test("commande de la boîte imprimée : contenu prévu et formulaire", async ({ page, browser }) => {
  test.setTimeout(120_000);
  const user = await createUser(browser);
  await login(page, user.email, user.password);

  // Une carte calibrée…
  await page.locator("#map-upload-form input[type=file]").setInputFiles(fixture("grid-map.png"));
  await page.getByRole("button", { name: "Importer" }).click();
  await expect(page).toHaveURL(/\/maps\/\d+$/);
  await waitForLiveView(page);
  await expect(page.locator("#calib-status")).toContainText("Case étalon détectée");
  await page.locator("#save-calibration").click();
  await expect(page.locator("#calib-status")).toContainText("Grille calibrée");

  // … sur l'étage d'un donjon.
  await page.getByRole("link", { name: "Donjons" }).click();
  // Navigation LiveView : attendre la nouvelle page avant de remplir le formulaire.
  await expect(page).toHaveURL(/\/dungeons$/);
  await expect(page.getByLabel("Nombre d'étages")).toBeVisible();
  await waitForLiveView(page);
  await page.getByLabel("Nom", { exact: true }).fill("Boîte de test");
  await page.getByLabel("Nombre d'étages").fill("1");
  await page.getByRole("button", { name: "Créer" }).click();
  await expect(page).toHaveURL(/\/dungeons\/\d+$/);
  await waitForLiveView(page);
  await page.locator("#map_id").selectOption({ label: "grid-map" });

  // Bouton de commande : contenu de la boîte, plan sur une seule pièce à l'échelle.
  await page.locator("#order-box-toggle").click();
  const panel = page.locator("#order-box-panel");
  await expect(panel).toContainText("Contenu de la boîte");
  await expect(panel).toContainText(/(tapis|plateau) [\d.]+×[\d.]+ po/);
  await expect(panel).toContainText("UV coating");

  // Formulaire si l'instance a une clé d'API TGC, sinon explication.
  const configured = await page.locator("#order-box-form").count();
  if (configured) {
    await expect(page.getByLabel("Mot de passe The Game Crafter")).toBeVisible();
    await expect(panel).toContainText("jamais enregistré");
  } else {
    await expect(panel).toContainText("TGC_API_KEY_ID");
  }
  await shot(page, "22-commande-boite");
});
