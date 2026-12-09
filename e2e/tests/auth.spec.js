// @ts-check
const { test, expect } = require("@playwright/test");
const { ADMIN, login, createUser, shot, waitForLiveView } = require("./helpers");

test.describe("Authentification", () => {
  test("l'application est verrouillée et sans inscription publique", async ({ page }) => {
    await page.goto("/");
    await expect(page).toHaveURL(/\/login$/);
    await expect(page.getByRole("heading", { name: "Connexion" })).toBeVisible();
    await expect(page.getByText(/inscri/i)).toHaveCount(0);
    await shot(page, "01-connexion");

    const res = await page.goto("/register");
    expect(res?.status()).toBe(404);
  });

  test("mauvais mot de passe refusé", async ({ page }) => {
    await page.goto("/login");
    await page.getByLabel("Adresse e-mail").fill(ADMIN.email);
    await page.getByLabel("Mot de passe").fill("pas-le-bon");
    await page.getByRole("button", { name: "Se connecter" }).click();
    await expect(page.getByText("Adresse ou mot de passe incorrect.")).toBeVisible();
  });

  test("un admin crée un compte, l'utilisateur se connecte sans accès admin", async ({ page, browser }) => {
    const user = await createUser(browser);

    await login(page, user.email, user.password);
    await expect(page.getByRole("link", { name: "Utilisateurs" })).toHaveCount(0);
    await page.goto("/admin/users");
    await expect(page).toHaveURL(/\/$/);
    await expect(page.getByText("Accès réservé aux administrateurs.")).toBeVisible();

    await page.locator("#logout").click();
    await expect(page).toHaveURL(/\/login$/);
  });

  test("écran d'administration", async ({ page }) => {
    await login(page, ADMIN.email, ADMIN.password);
    await page.getByRole("link", { name: "Utilisateurs" }).click();
    await waitForLiveView(page);
    await expect(page.getByRole("heading", { name: "Utilisateurs" })).toBeVisible();
    await expect(page.locator("#users")).toContainText(ADMIN.email);
    await shot(page, "02-admin-utilisateurs");
  });
});
