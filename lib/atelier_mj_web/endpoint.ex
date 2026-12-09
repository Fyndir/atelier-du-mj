defmodule AtelierMjWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :atelier_mj

  @session_options [
    store: :cookie,
    key: "_atelier_mj_key",
    signing_salt: "tf-signing",
    same_site: "Lax",
    # Session valable 14 jours.
    max_age: 14 * 24 * 60 * 60
  ]

  socket "/live", Phoenix.LiveView.Socket,
    websocket: [connect_info: [session: @session_options]],
    longpoll: [connect_info: [session: @session_options]]

  plug Plug.Static,
    at: "/",
    from: :atelier_mj,
    gzip: false,
    only: AtelierMjWeb.static_paths()

  # Clients JS de Phoenix et LiveView servis directement depuis les dépendances :
  # pas de chaîne de build front-end.
  plug Plug.Static,
    at: "/vendor/phoenix",
    from: {:phoenix, "priv/static"},
    only: ~w(phoenix.min.js)

  plug Plug.Static,
    at: "/vendor/live_view",
    from: {:phoenix_live_view, "priv/static"},
    only: ~w(phoenix_live_view.min.js)

  if code_reloading? do
    plug Phoenix.CodeReloader
    plug Phoenix.Ecto.CheckRepoStatus, otp_app: :atelier_mj
  end

  plug Plug.RequestId
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint]

  plug Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    json_decoder: Phoenix.json_library()

  plug Plug.MethodOverride
  plug Plug.Head
  plug Plug.Session, @session_options
  plug AtelierMjWeb.Router

  def session_options, do: @session_options
end
