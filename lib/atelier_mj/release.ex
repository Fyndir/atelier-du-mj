defmodule AtelierMj.Release do
  @moduledoc """
  Tâches exécutées dans la release (Docker), sans Mix.

      bin/atelier_mj eval "AtelierMj.Release.setup()"

  `setup/0` applique les migrations puis crée le premier administrateur à partir
  de `ADMIN_EMAIL` / `ADMIN_PASSWORD` si aucun administrateur n'existe encore.
  """
  require Logger

  @app :atelier_mj

  def setup do
    migrate()
    ensure_admin()
  end

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  def ensure_admin do
    load_app()

    for repo <- repos() do
      {:ok, _, _} =
        Ecto.Migrator.with_repo(repo, fn _repo ->
          AtelierMj.Accounts.ensure_initial_admin(
            System.get_env("ADMIN_EMAIL"),
            System.get_env("ADMIN_PASSWORD")
          )
        end)
    end

    :ok
  end

  defp repos, do: Application.fetch_env!(@app, :ecto_repos)

  defp load_app do
    Application.ensure_all_started(:ssl)
    Application.load(@app)
  end
end
