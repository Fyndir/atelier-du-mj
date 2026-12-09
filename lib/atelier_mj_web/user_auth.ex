defmodule AtelierMjWeb.UserAuth do
  @moduledoc """
  Authentification par session.

  La session contient l'identifiant de l'utilisateur et une empreinte de son
  mot de passe haché : changer le mot de passe invalide toutes les sessions
  ouvertes ailleurs.
  """
  use AtelierMjWeb, :verified_routes

  import Plug.Conn
  import Phoenix.Controller
  require Logger

  alias AtelierMj.Accounts
  alias AtelierMj.Accounts.User

  def log_in_user(conn, %User{} = user) do
    return_to = get_session(conn, :user_return_to)

    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> put_session(:user_id, user.id)
    |> put_session(:password_fp, password_fingerprint(user))
    |> put_session(:live_socket_id, live_socket_id(user))
    |> redirect(to: return_to || ~p"/")
  end

  @doc """
  Session sans redirection, pour le navigateur de rendu des commandes (lien
  signé à durée courte, voir `AtelierMjWeb.Export`).
  """
  def put_user_session(conn, %User{} = user) do
    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> put_session(:user_id, user.id)
    |> put_session(:password_fp, password_fingerprint(user))
    |> assign(:current_user, user)
  end

  def log_out_user(conn) do
    if live_socket_id = get_session(conn, :live_socket_id) do
      AtelierMjWeb.Endpoint.broadcast(live_socket_id, "disconnect", %{})
    end

    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> redirect(to: ~p"/login")
  end

  @doc "Déconnecte toutes les sessions LiveView d'un utilisateur (ex. compte supprimé)."
  def disconnect_user(%User{} = user) do
    AtelierMjWeb.Endpoint.broadcast(live_socket_id(user), "disconnect", %{})
  end

  def fetch_current_user(conn, _opts) do
    user = user_from_session(get_session(conn))
    if user, do: Logger.metadata(user_id: user.id)
    assign(conn, :current_user, user)
  end

  def redirect_if_user_is_authenticated(conn, _opts) do
    if conn.assigns[:current_user] do
      conn |> redirect(to: ~p"/") |> halt()
    else
      conn
    end
  end

  def require_authenticated_user(conn, _opts) do
    if conn.assigns[:current_user] do
      conn
    else
      conn
      |> put_flash(:error, "Veuillez vous connecter.")
      |> maybe_store_return_to()
      |> redirect(to: ~p"/login")
      |> halt()
    end
  end

  def require_admin(conn, _opts) do
    if match?(%User{admin: true}, conn.assigns[:current_user]) do
      conn
    else
      Logger.warning("Accès administrateur refusé à #{conn.request_path}", event: :forbidden)

      conn
      |> put_flash(:error, "Accès réservé aux administrateurs.")
      |> redirect(to: ~p"/")
      |> halt()
    end
  end

  # --- LiveView ---------------------------------------------------------------

  def on_mount(:ensure_authenticated, _params, session, socket) do
    case user_from_session(session) do
      nil ->
        {:halt,
         socket
         |> Phoenix.LiveView.put_flash(:error, "Veuillez vous connecter.")
         |> Phoenix.LiveView.redirect(to: ~p"/login")}

      user ->
        Logger.metadata(user_id: user.id)
        {:cont, Phoenix.Component.assign(socket, :current_user, user)}
    end
  end

  def on_mount(:ensure_admin, params, session, socket) do
    case on_mount(:ensure_authenticated, params, session, socket) do
      {:cont, %{assigns: %{current_user: %User{admin: true}}} = socket} ->
        {:cont, socket}

      {:cont, socket} ->
        {:halt,
         socket
         |> Phoenix.LiveView.put_flash(:error, "Accès réservé aux administrateurs.")
         |> Phoenix.LiveView.redirect(to: ~p"/")}

      halt ->
        halt
    end
  end

  # --- Interne ----------------------------------------------------------------

  defp user_from_session(%{"user_id" => id, "password_fp" => fp}) when is_integer(id) do
    case Accounts.get_user(id) do
      %User{} = user ->
        if Plug.Crypto.secure_compare(password_fingerprint(user), fp), do: user

      nil ->
        nil
    end
  end

  defp user_from_session(_), do: nil

  defp password_fingerprint(%User{hashed_password: hashed}) do
    :crypto.hash(:sha256, hashed) |> binary_part(0, 16) |> Base.encode64()
  end

  defp live_socket_id(%User{id: id}), do: "users_sessions:#{id}"

  defp maybe_store_return_to(%{method: "GET"} = conn) do
    put_session(conn, :user_return_to, current_path(conn))
  end

  defp maybe_store_return_to(conn), do: conn
end
