// @ts-check
const { test, expect } = require("@playwright/test");
const { fixture, login, createUser, shot, waitForLiveView } = require("./helpers");

// 96 px CSS = 1 pouce : sert à vérifier les dimensions réelles d'impression.
const PX_PER_IN = 96;

test.describe("Cartes → tuiles", () => {
  /** @type {{email: string, password: string}} */
  let user;

  test.beforeAll(async ({ browser }) => {
    user = await createUser(browser);
  });

  test.beforeEach(async ({ page }) => {
    await login(page, user.email, user.password);
  });

  async function upload(page, file) {
    await page.locator("#map-upload-form input[type=file]").setInputFiles(fixture(file));
    await page.getByRole("button", { name: "Importer" }).click();
    await expect(page).toHaveURL(/\/maps\/\d+$/);
    await waitForLiveView(page);
  }

  test("grille détectée automatiquement puis impression A4", async ({ page, context }) => {
    await upload(page, "grid-map.png");

    const status = page.locator("#calib-status");
    await expect(status).toContainText("Case étalon détectée");
    // La carte de test a des cases de 70 px.
    const w = parseFloat(await page.locator("#calib_cell_w").inputValue());
    const h = parseFloat(await page.locator("#calib_cell_h").inputValue());
    expect(Math.abs(w - 70)).toBeLessThan(0.5);
    expect(Math.abs(h - 70)).toBeLessThan(0.5);
    // Une ligne de grille passe en x = 23 (modulo 70).
    const ox = parseFloat(await page.locator("#calib_offset_x").inputValue());
    expect(Math.min(Math.abs(ox % 70 - 23), Math.abs(ox % 70 - 23 - 70))).toBeLessThan(2);
    await shot(page, "03-carte-grille-detectee");

    await page.locator("#save-calibration").click();
    await expect(status).toContainText("Grille calibrée (automatique)");
    await expect(page.locator("#plan-summary")).toContainText("page(s)");
    await shot(page, "04-carte-decoupage");

    const [print] = await Promise.all([context.waitForEvent("page"), page.locator("#print-map").click()]);
    await print.waitForLoadState();
    const sheets = print.locator("section.sheet");
    await expect(sheets.first()).toBeVisible();
    expect(await sheets.count()).toBeGreaterThan(1);

    // Page A4 (8,27 in) ; en pleine page (par défaut), la tuile couvre toute la
    // feuille, sans marge, et la suivante reprend où elle s'arrête.
    const sheetBox = await sheets.first().boundingBox();
    expect(Math.abs((sheetBox?.width ?? 0) - 8.268 * PX_PER_IN)).toBeLessThan(2);
    const tileBox = await print.locator(".tile").first().boundingBox();
    expect(Math.abs((tileBox?.width ?? 0) - 8.268 * PX_PER_IN)).toBeLessThan(2);
    expect(Math.abs(tileBox?.x - (sheetBox?.x ?? 0))).toBeLessThan(1);
    await shot(print, "05-impression-tuiles");
  });

  test("carte illustrée : grille pâle limitée aux sols", async ({ page }) => {
    await upload(page, "painted-map.png");
    await expect(page.locator("#calib-status")).toContainText("Case étalon détectée");
    const w = parseFloat(await page.locator("#calib_cell_w").inputValue());
    expect(Math.abs(w - 24)).toBeLessThan(0.3);
    const ox = parseFloat(await page.locator("#calib_offset_x").inputValue());
    expect(Math.min(Math.abs((ox % 24) - 9), Math.abs((ox % 24) - 9 - 24))).toBeLessThan(1.5);

    await page.locator("#save-calibration").click();
    // 24 px par case imprimée sur 1 pouce : résolution faible signalée.
    await expect(page.locator("#print-resolution")).toContainText("24 ppp");
    await expect(page.locator("#print-resolution")).toContainText("faible");
  });

  test("sans grille : la case étalon est placée à la main", async ({ page }) => {
    await upload(page, "no-grid-map.png");

    await expect(page.locator("#calib-status")).toContainText("Aucune case étalon détectée");
    await expect(page.locator("#map-stage")).toHaveClass(/stage-manual/);

    // Tracé d'un rectangle sur la carte (cliquer-glisser).
    const img = page.locator("#map-image");
    const box = await img.boundingBox();
    if (!box) throw new Error("image absente");
    const scale = box.width / 900; // largeur naturelle de l'image de test
    await page.mouse.move(box.x + 100 * scale, box.y + 100 * scale);
    await page.mouse.down();
    await page.mouse.move(box.x + 160 * scale, box.y + 160 * scale, { steps: 5 });
    await page.mouse.move(box.x + 200 * scale, box.y + 200 * scale, { steps: 5 });
    await page.mouse.up();

    await expect(page.locator("#save-calibration")).toBeVisible();
    const w = parseFloat(await page.locator("#calib_cell_w").inputValue());
    expect(Math.abs(w - 100)).toBeLessThan(3);
    await shot(page, "06-calibrage-manuel");

    await page.locator("#save-calibration").click();
    await expect(page.locator("#calib-status")).toContainText("Grille calibrée (manuelle)");
    await expect(page.locator("#print-map")).toBeVisible();

    // Passage en A3 paysage : moins de pages.
    await page.locator("#dungeon_map_paper").selectOption("a3");
    await page.locator("#dungeon_map_orientation").selectOption("landscape");
    await expect(page.locator("#plan-summary")).toContainText("1 page(s)");
  });
});
