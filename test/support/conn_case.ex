defmodule AtelierMjWeb.ConnCase do
  @moduledoc "Cas de test HTTP / LiveView."
  use ExUnit.CaseTemplate

  using do
    quote do
      @endpoint AtelierMjWeb.Endpoint

      use AtelierMjWeb, :verified_routes

      import Plug.Conn
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import AtelierMjWeb.ConnCase
      import AtelierMj.Fixtures
    end
  end

  setup tags do
    AtelierMj.DataCase.setup_sandbox(tags)
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end

  @doc "Connecte un utilisateur dans la session de test."
  def log_in_user(conn, user) do
    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> Plug.Conn.put_session(:user_id, user.id)
    |> Plug.Conn.put_session(
      :password_fp,
      :crypto.hash(:sha256, user.hashed_password) |> binary_part(0, 16) |> Base.encode64()
    )
  end

  def register_and_log_in_user(%{conn: conn}) do
    user = AtelierMj.Fixtures.user_fixture()
    %{conn: log_in_user(conn, user), user: user}
  end

  def register_and_log_in_admin(%{conn: conn}) do
    user = AtelierMj.Fixtures.user_fixture(%{admin: true})
    %{conn: log_in_user(conn, user), user: user}
  end
end
