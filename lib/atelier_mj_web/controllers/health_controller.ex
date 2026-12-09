defmodule AtelierMjWeb.HealthController do
  use AtelierMjWeb, :controller

  def show(conn, _params) do
    db =
      case Ecto.Adapters.SQL.query(AtelierMj.Repo, "SELECT 1", []) do
        {:ok, _} -> "ok"
        _ -> "error"
      end

    conn
    |> put_status(if db == "ok", do: 200, else: 503)
    |> json(%{status: db, version: to_string(Application.spec(:atelier_mj, :vsn))})
  end
end
