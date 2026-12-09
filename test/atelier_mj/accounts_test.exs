defmodule AtelierMj.AccountsTest do
  use AtelierMj.DataCase, async: true

  alias AtelierMj.Accounts

  test "création et authentification" do
    user = user_fixture(%{email: "Gandalf@Example.com"})
    assert user.email == "gandalf@example.com"
    refute user.admin

    assert Accounts.get_user_by_email_and_password("gandalf@example.com", valid_password()).id ==
             user.id

    refute Accounts.get_user_by_email_and_password("gandalf@example.com", "mauvais-mot-de-passe")
    refute Accounts.get_user_by_email_and_password("inconnu@example.com", valid_password())
  end

  test "validation des comptes" do
    assert {:error, cs} = Accounts.create_user(%{email: "pas-un-email", password: "court"})
    assert %{email: ["adresse invalide"], password: [_]} = errors_on(cs)

    user_fixture(%{email: "doublon@example.com"})

    assert {:error, cs} =
             Accounts.create_user(%{email: "doublon@example.com", password: valid_password()})

    assert %{email: ["déjà utilisé"]} = errors_on(cs)
  end

  test "ensure_initial_admin crée un administrateur une seule fois" do
    assert :missing_credentials = Accounts.ensure_initial_admin(nil, nil)

    assert {:created, admin} =
             Accounts.ensure_initial_admin("admin@example.com", valid_password())

    assert admin.admin
    assert :exists = Accounts.ensure_initial_admin("autre@example.com", valid_password())
  end

  test "le dernier administrateur ne peut être ni supprimé ni rétrogradé" do
    admin = user_fixture(%{admin: true})
    assert {:error, :last_admin} = Accounts.delete_user(admin)
    assert {:error, :last_admin} = Accounts.set_admin(admin, false)

    user_fixture(%{admin: true})
    assert {:ok, _} = Accounts.set_admin(admin, false)
  end

  test "changement de mot de passe" do
    user = user_fixture()

    assert {:error, cs} =
             Accounts.update_password(user, "faux", %{"password" => "nouveau-mot-de-passe"})

    assert %{current_password: ["incorrect"]} = errors_on(cs)

    assert {:ok, _} =
             Accounts.update_password(user, valid_password(), %{
               "password" => "nouveau-mot-de-passe",
               "password_confirmation" => "nouveau-mot-de-passe"
             })

    assert Accounts.get_user_by_email_and_password(user.email, "nouveau-mot-de-passe")
  end
end
