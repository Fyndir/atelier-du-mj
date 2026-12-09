import Config

# Fichiers statiques avec empreinte (générés par `mix phx.digest`).
config :atelier_mj, AtelierMjWeb.Endpoint,
  cache_static_manifest: "priv/static/cache_manifest.json"

config :logger, level: :info

# La configuration réelle (base, secrets, URL…) est lue au démarrage dans runtime.exs.
