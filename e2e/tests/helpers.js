// @ts-check
const path = require("path");
const fs = require("fs");
const { expect } = require("@playwright/test");

const ADMIN = {
  email: process.env.E2E_ADMIN_EMAIL || "admin@example.com",
  password: process.env.E2E_ADMIN_PASSWORD || "change-me-please",
};

const fixture = (name) => path.join(__dirname, "..", "fixtures", name);

/** Identifiant unique pour isoler les données d'un test. */
const uid = () => `${Date.now().toString(36)}${Math.floor(Math.random() * 1e4)}`;

async function login(page, email, password) {
  await page.goto("/login");
  await page.getByLabel("Adresse e-mail").fill(email);
  await page.getByLabel("Mot de passe").fill(password);
  await page.getByRole("button", { name: "Se connecter" }).click();
  await expect(page.locator("#logout")).toBeVisible();
  await waitForLiveView(page);
}

async function waitForLiveView(page) {
  await page.waitForFunction(() => window.liveSocket && window.liveSocket.isConnected());
  await expect(page.locator(".phx-connected").first()).toBeVisible();
}

/** Crée un utilisateur via l'administration et retourne ses identifiants. */
async function createUser(browser) {
  const ctx = await browser.newContext();
  const page = await ctx.newPage();
  await login(page, ADMIN.email, ADMIN.password);
  await page.goto("/admin/users");
  await waitForLiveView(page);
  const user = { email: `joueur-${uid()}@example.com`, password: "mot-de-passe-e2e" };
  await page.locator("#new-user-form").getByLabel("Adresse e-mail").fill(user.email);
  await page.locator("#new-user-form").getByLabel(/Mot de passe/).fill(user.password);
  await page.getByRole("button", { name: "Créer le compte" }).click();
  await expect(page.getByText(`Compte créé pour ${user.email}`)).toBeVisible();
  await ctx.close();
  return user;
}

/** Capture pour la description des PR (dossier e2e/screenshots, publié par la CI). */
async function shot(page, name) {
  const dir = path.join(__dirname, "..", "screenshots");
  fs.mkdirSync(dir, { recursive: true });
  await page.screenshot({ path: path.join(dir, `${name}.png`), fullPage: true });
}

module.exports = { ADMIN, fixture, uid, login, waitForLiveView, createUser, shot };
