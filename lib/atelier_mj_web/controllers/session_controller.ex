defmodule AtelierMjWeb.SessionController do
  use AtelierMjWeb, :controller
  require Logger

  alias AtelierMj.Accounts
  alias AtelierMjWeb.UserAuth

  def new(conn, _params) do
    render(conn, :new, form: Phoenix.Component.to_form(%{"email" => ""}, as: "user"), error: nil)
  end

  def create(conn, %{"user" => %{"email" => email, "password" => password}}) do
    if user = Accounts.get_user_by_email_and_password(email, password) do
      Logger.info("Connexion de #{user.email}", event: :login_success, user_id: user.id)
      UserAuth.log_in_user(conn, user)
    else
      Logger.warning("Échec de connexion pour #{inspect(email)} depuis #{remote_ip(conn)}",
        event: :login_failure
      )

      conn
      |> put_status(:unauthorized)
      |> render(:new,
        form: Phoenix.Component.to_form(%{"email" => email}, as: "user"),
        error: "Adresse ou mot de passe incorrect."
      )
    end
  end

  def create(conn, _params), do: redirect(conn, to: ~p"/login")

  def delete(conn, _params) do
    Logger.info("Déconnexion", event: :logout)

    conn
    |> put_flash(:info, "Vous êtes déconnecté.")
    |> UserAuth.log_out_user()
  end

  defp remote_ip(conn), do: conn.remote_ip |> :inet.ntoa() |> to_string()
end
