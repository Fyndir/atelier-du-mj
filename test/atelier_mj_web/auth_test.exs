defmodule AtelierMjWeb.AuthTest do
  use AtelierMjWeb.ConnCase, async: true

  describe "accès anonyme" do
    test "toutes les pages redirigent vers la connexion", %{conn: conn} do
      for path <- ["/", "/tokens", "/sheets", "/admin/users", "/print/maps/1", "/files/maps/1"] do
        conn = get(conn, path)
        assert redirected_to(conn) == ~p"/login", "#{path} devrait être protégée"
      end
    end

    test "il n'existe pas de page d'inscription", %{conn: conn} do
      for path <- ["/register", "/users/register", "/signup"] do
        assert get(conn, path).status == 404
      end
    end

    test "la sonde de santé répond", %{conn: conn} do
      assert %{"status" => "ok"} = conn |> get(~p"/health") |> json_response(200)
    end
  end

  describe "connexion" do
    test "page de connexion", %{conn: conn} do
      html = conn |> get(~p"/login") |> html_response(200)
      assert html =~ "Connexion"
      refute html =~ "inscription"
    end

    test "identifiants valides", %{conn: conn} do
      user = user_fixture()

      conn =
        post(conn, ~p"/login", %{
          "user" => %{"email" => user.email, "password" => valid_password()}
        })

      assert redirected_to(conn) == ~p"/"
      assert get_session(conn, :user_id) == user.id

      html = conn |> recycle() |> get(~p"/") |> html_response(200)
      assert html =~ user.email
    end

    test "identifiants invalides", %{conn: conn} do
      user = user_fixture()

      conn =
        post(conn, ~p"/login", %{"user" => %{"email" => user.email, "password" => "mauvais"}})

      assert html_response(conn, 401) =~ "Adresse ou mot de passe incorrect"
      refute get_session(conn, :user_id)
    end

    test "déconnexion", %{conn: conn} do
      conn = conn |> log_in_user(user_fixture()) |> delete(~p"/logout")
      assert redirected_to(conn) == ~p"/login"
      refute get_session(conn, :user_id)
    end

    test "changer de mot de passe invalide les sessions existantes", %{conn: conn} do
      user = user_fixture()
      conn = log_in_user(conn, user)
      {:ok, _} = AtelierMj.Accounts.reset_password(user, "un-tout-nouveau-mdp")
      assert conn |> get(~p"/") |> redirected_to() == ~p"/login"
    end
  end

  describe "administration" do
    test "refusée aux utilisateurs simples", %{conn: conn} do
      conn = conn |> log_in_user(user_fixture()) |> get(~p"/admin/users")
      assert redirected_to(conn) == ~p"/"
    end

    test "un administrateur crée un compte", %{conn: conn} do
      admin = user_fixture(%{admin: true})
      {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/users")

      html =
        view
        |> form("#new-user-form",
          user: %{email: "nouveau@example.com", password: "un-mot-de-passe-long"}
        )
        |> render_submit()

      assert html =~ "Compte créé pour nouveau@example.com"

      assert AtelierMj.Accounts.get_user_by_email_and_password(
               "nouveau@example.com",
               "un-mot-de-passe-long"
             )
    end
  end
end
