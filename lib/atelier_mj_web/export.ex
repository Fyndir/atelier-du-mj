defmodule AtelierMjWeb.Export do
  @moduledoc """
  Accès des pages d'export (`/export/…`) par le navigateur sans interface qui
  rend les pièces d'une commande : un jeton signé (`t`, valable une heure)
  ouvre une session pour l'utilisateur, ce qui donne aussi accès aux images
  (`/files/…`) de la page.
  """
  @behaviour Plug
  import Plug.Conn

  @salt "export-render"
  @max_age 3600

  @doc "Adresse locale d'une page d'export, avec son jeton."
  def url(user, path) do
    token = Phoenix.Token.sign(AtelierMjWeb.Endpoint, @salt, user.id)
    sep = if String.contains?(path, "?"), do: "&", else: "?"
    base() <> path <> sep <> "t=" <> token
  end

  defp base do
    port = get_in(Application.get_env(:atelier_mj, AtelierMjWeb.Endpoint), [:http, :port]) || 4000
    "http://127.0.0.1:#{port}"
  end

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    conn = fetch_query_params(conn)

    with t when is_binary(t) <- conn.query_params["t"],
         {:ok, user_id} <-
           Phoenix.Token.verify(AtelierMjWeb.Endpoint, @salt, t, max_age: @max_age),
         %{} = user <- AtelierMj.Accounts.get_user(user_id) do
      AtelierMjWeb.UserAuth.put_user_session(conn, user)
    else
      _ -> conn |> send_resp(403, "Lien d'export invalide ou expiré") |> halt()
    end
  end
end
