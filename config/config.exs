import Config

config :atelier_mj,
  ecto_repos: [AtelierMj.Repo],
  generators: [timestamp_type: :utc_datetime],
  # Dossier où sont stockées les images envoyées (cartes et jetons).
  upload_dir: Path.expand("../priv/uploads", __DIR__),
  # Taille maximale d'un fichier envoyé (octets).
  max_upload_bytes: 40_000_000,
  # Taille maximale d'un PDF de campagne (octets).
  max_pdf_bytes: 500_000_000

config :atelier_mj, AtelierMjWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: AtelierMjWeb.ErrorHTML, json: AtelierMjWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: AtelierMj.PubSub,
  live_view: [signing_salt: "tf-live-salt"]

# Journalisation applicative : horodatage, niveau, métadonnées utiles au suivi.
config :logger, :default_formatter,
  format: "$date $time [$level] $metadata$message\n",
  metadata: [:request_id, :user_id, :event, :map_id, :sheet_id, :token_id]

config :phoenix, :json_library, Jason

import_config "#{config_env()}.exs"
