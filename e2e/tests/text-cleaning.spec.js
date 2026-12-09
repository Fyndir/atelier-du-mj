// @ts-check
const { test, expect } = require("@playwright/test");
const { login, createUser, shot, waitForLiveView } = require("./helpers");

// Carte de test dessinée dans le navigateur : sol à grille de 30 px, pastilles
// numérotées (disque blanc cerclé de noir) et un titre.
const CELL = 30;
const MARKERS = [
  { x: 150, y: 105, n: "1" }, // posée sur une ligne verticale de la grille
  { x: 345, y: 195, n: "2" },
  { x: 555, y: 105, n: "3" },
  { x: 225, y: 375, n: "12" },
  { x: 465, y: 345, n: "14" },
];

async function drawTestMap(page) {
  const dataUrl = await page.evaluate(({ CELL, MARKERS }) => {
    const c = document.createElement("canvas");
    c.width = 720;
    c.height = 540;
    const g = c.getContext("2d");
    g.fillStyle = "rgb(150,146,140)";
    g.fillRect(0, 0, c.width, c.height);
    g.strokeStyle = "rgb(110,106,100)";
    g.lineWidth = 1;
    for (let x = 0.5; x < c.width; x += CELL) { g.beginPath(); g.moveTo(x, 0); g.lineTo(x, c.height); g.stroke(); }
    for (let y = 0.5; y < c.height; y += CELL) { g.beginPath(); g.moveTo(0, y); g.lineTo(c.width, y); g.stroke(); }
    for (const m of MARKERS) {
      g.beginPath(); g.arc(m.x, m.y, 11, 0, 2 * Math.PI);
      g.fillStyle = "rgb(245,240,228)"; g.fill();
      g.lineWidth = 2; g.strokeStyle = "rgb(20,20,20)"; g.stroke();
      g.fillStyle = "rgb(20,20,20)"; g.font = "bold 12px sans-serif";
      g.textAlign = "center"; g.textBaseline = "middle"; g.fillText(m.n, m.x, m.y + 1);
    }
    g.font = "bold 44px sans-serif"; g.textAlign = "left"; g.textBaseline = "alphabetic";
    g.lineWidth = 4; g.strokeStyle = "rgb(30,30,30)"; g.strokeText("CRYPTE", 420, 500);
    g.fillStyle = "rgb(250,250,240)"; g.fillText("CRYPTE", 420, 500);
    return c.toDataURL("image/png");
  }, { CELL, MARKERS });
  return Buffer.from(dataUrl.split(",")[1], "base64");
}

/** Luminance moyenne d'un carré de l'image affichée (#map-image). */
async function lumAt(page, x, y, r = 3) {
  return page.evaluate(async ({ x, y, r }) => {
    const img = /** @type {HTMLImageElement} */ (document.querySelector("#map-image"));
    await (img.complete ? Promise.resolve() : new Promise((ok) => (img.onload = ok)));
    const c = document.createElement("canvas");
    c.width = img.naturalWidth; c.height = img.naturalHeight;
    const g = c.getContext("2d");
    g.drawImage(img, 0, 0);
    const d = g.getImageData(x - r, y - r, 2 * r + 1, 2 * r + 1).data;
    let s = 0;
    for (let i = 0; i < d.length; i += 4) s += 0.299 * d[i] + 0.587 * d[i + 1] + 0.114 * d[i + 2];
    return s / (d.length / 4);
  }, { x, y, r });
}

test("effacement des textes et numéros à l'import", async ({ page, browser }) => {
  test.setTimeout(120_000);
  const user = await createUser(browser);
  await login(page, user.email, user.password);

  const png = await drawTestMap(page);
  await page.locator("#map-upload-form input[type=file]").setInputFiles({
    name: "crypte.png", mimeType: "image/png", buffer: png,
  });
  await page.locator("#clean-option").check();
  await page.getByRole("button", { name: "Importer" }).click();
  await expect(page).toHaveURL(/\/maps\/\d+$/);
  await waitForLiveView(page);

  // Grille détectée puis textes détectés.
  await expect(page.locator("#calib-status")).toContainText("Case étalon détectée");
  await expect(page.locator("#ocr-status")).toContainText("zone(s) à effacer", { timeout: 90_000 });
  // Juste au-dessus des chiffres : blanc de la pastille.
  for (const m of MARKERS) expect(await lumAt(page, m.x + 1, m.y - 8, 1)).toBeGreaterThan(200);
  const zones = page.locator(".text-zone");
  expect(await zones.count()).toBeGreaterThanOrEqual(MARKERS.length);
  await shot(page, "11-textes-detectes");

  // Validation du calibrage, puis effacement.
  await page.locator("#save-calibration").click();
  await expect(page.locator("#calib-status")).toContainText("Grille calibrée");
  await page.locator("#erase-button").click();
  await expect(page.getByText("Textes effacés.")).toBeVisible({ timeout: 60_000 });
  await expect(page.locator("#restore-original")).toBeVisible();

  // Les pastilles ont disparu : on retrouve le sol (≈ 146) et la grille (≈ 106).
  for (const m of MARKERS.slice(1)) {
    expect(await lumAt(page, m.x, m.y, 4)).toBeLessThan(165);
    expect(await lumAt(page, m.x + 1, m.y - 8, 1)).toBeLessThan(165);
  }
  // La ligne de grille cachée par la pastille 1 est reconstituée.
  expect(await lumAt(page, 150, MARKERS[0].y, 0)).toBeLessThan(130);
  expect(await lumAt(page, 158, MARKERS[0].y, 1)).toBeGreaterThan(135);
  await shot(page, "12-textes-effaces");

  // Retour à l'original.
  await page.locator("#restore-original").click();
  await expect(page.getByText("Image d'origine restaurée.")).toBeVisible();
  await expect.poll(() => lumAt(page, MARKERS[1].x + 1, MARKERS[1].y - 8, 1)).toBeGreaterThan(200);
});
