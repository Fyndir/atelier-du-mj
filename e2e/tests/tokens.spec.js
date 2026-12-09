// @ts-check
const { test, expect } = require("@playwright/test");
const { fixture, login, createUser, shot, waitForLiveView } = require("./helpers");

const PX_PER_IN = 96;

test("jetons : import, taille en pouces, planche et impression", async ({ page, browser, context }) => {
  const user = await createUser(browser);
  await login(page, user.email, user.password);

  await page.getByRole("link", { name: "Jetons", exact: true }).click();
  await waitForLiveView(page);
  await page
    .locator("#token-upload-form input[type=file]")
    .setInputFiles([fixture("token-goblin.png"), fixture("token-dragon.png")]);
  await page.getByRole("button", { name: "Importer" }).click();
  await expect(page.getByText("2 jeton(s) importé(s).")).toBeVisible();
  await expect(page.locator("#tokens article")).toHaveCount(2);

  // Le dragon passe à 2 × 2 pouces via le bouton de taille rapide.
  const dragon = page.locator("article:has(input[value='token-dragon'])");
  await dragon.getByRole("button", { name: "2″" }).click();
  await expect(dragon).toContainText("2 × 2 po");

  // Le gobelin en 1,25 × 1 pouce, saisi à la main.
  const goblin = page.locator("article:has(input[value='token-goblin'])");
  await goblin.getByLabel("Largeur (po)").fill("1.25");
  await goblin.getByLabel("Largeur (po)").blur();
  await expect(goblin).toContainText("1,25 × 1 po");
  await shot(page, "07-jetons");

  // Planche
  await page.getByRole("link", { name: "Planches", exact: true }).click();
  await waitForLiveView(page);
  await page.getByLabel("Nom de la planche").fill("Embuscade");
  await page.getByRole("button", { name: "Créer" }).click();
  await expect(page).toHaveURL(/\/sheets\/\d+$/);
  await waitForLiveView(page);

  const goblinRow = page.locator("#qty-list li", { hasText: "token-goblin" });
  await goblinRow.getByRole("spinbutton").fill("8");
  await goblinRow.getByRole("spinbutton").press("Tab");
  const dragonRow = page.locator("#qty-list li", { hasText: "token-dragon" });
  await dragonRow.getByRole("button", { name: "+" }).click();
  await expect(page.locator(".page-header")).toContainText("9 jeton(s)");
  await expect(page.locator("#sheet-preview img")).toHaveCount(9);
  await shot(page, "08-planche");

  const [print] = await Promise.all([context.waitForEvent("page"), page.locator("#print-sheet").click()]);
  await print.waitForLoadState();
  await expect(print.locator(".token")).toHaveCount(9);
  const big = await print.locator('.token[data-token="token-dragon"]').boundingBox();
  expect(Math.abs((big?.width ?? 0) - 2 * PX_PER_IN)).toBeLessThan(2);
  const small = await print.locator('.token[data-token="token-goblin"]').first().boundingBox();
  expect(Math.abs((small?.width ?? 0) - 1.25 * PX_PER_IN)).toBeLessThan(2);
  await shot(print, "09-impression-planche");
});
