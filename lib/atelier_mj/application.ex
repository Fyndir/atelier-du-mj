defmodule AtelierMj.Application do
  @moduledoc false
  use Application

  require Logger

  @impl true
  def start(_type, _args) do
    AtelierMj.LogSetup.attach_file_handler()

    children = [
      AtelierMj.Repo,
      {Phoenix.PubSub, name: AtelierMj.PubSub},
      # Tâches de fond (analyse et génération des imports PDF).
      {Task.Supervisor, name: AtelierMj.TaskSupervisor},
      AtelierMjWeb.Endpoint
    ]

    opts = [strategy: :one_for_one, name: AtelierMj.Supervisor]

    with {:ok, pid} <- Supervisor.start_link(children, opts) do
      # Ne bloque jamais le démarrage (base pas encore migrée, par exemple).
      try do
        AtelierMj.Maps.reset_interrupted_upscales()
      rescue
        _ -> :ok
      end

      Logger.info("L'Atelier du MJ démarré (version #{Application.spec(:atelier_mj, :vsn)})",
        event: :app_started
      )

      {:ok, pid}
    end
  end

  @impl true
  def config_change(changed, _new, removed) do
    AtelierMjWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
