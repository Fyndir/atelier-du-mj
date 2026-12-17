import Config

# Lu au démarrage de l'application (y compris dans la release Docker).

if System.get_env("PHX_SERVER") do
  config :atelier_mj, AtelierMjWeb.Endpoint, server: true
end

if level = System.get_env("LOG_LEVEL") do
  config :logger, level: String.to_existing_atom(level)
end

# Journal applicatif sur fichier (avec rotation), dans tous les environnements.
if log_file = System.get_env("LOG_FILE") do
  config :atelier_mj, log_file: log_file
end

# Commande des boîtes imprimées chez The Game Crafter : clé d'API de l'instance
# (compte développeur TGC). Sans elle, le bouton de commande est désactivé.
if key = System.get_env("TGC_API_KEY_ID") do
  config :atelier_mj, tgc_api_key_id: key
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      La variable d'environnement DATABASE_URL est absente.
      Exemple : ecto://USER:PASS@HOST/DATABASE
      """

  config :atelier_mj, AtelierMj.Repo,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    socket_options: if(System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: [])

  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      La variable d'environnement SECRET_KEY_BASE est absente.
      Générez-en une avec : openssl rand -base64 48
      """

  if byte_size(secret_key_base) < 64 do
    raise """
    SECRET_KEY_BASE est trop courte (#{byte_size(secret_key_base)} caractères, 64 minimum).
    Générez-en une avec : openssl rand -base64 48
    Dans .env, évitez les « $ » (docker compose les lit comme des variables)
    ou mettez la valeur entre apostrophes.
    """
  end

  host = System.get_env("PHX_HOST") || "localhost"
  port = String.to_integer(System.get_env("PORT") || "4000")

  config :atelier_mj, AtelierMjWeb.Endpoint,
    url: [
      host: host,
      port: String.to_integer(System.get_env("PHX_URL_PORT") || "443"),
      scheme: System.get_env("PHX_URL_SCHEME") || "https"
    ],
    # IPv4 par défaut ; PHX_IPV6=true pour écouter aussi en IPv6.
    http: [
      ip:
        if(System.get_env("PHX_IPV6") in ~w(true 1),
          do: {0, 0, 0, 0, 0, 0, 0, 0},
          else: {0, 0, 0, 0}
        ),
      port: port
    ],
    check_origin: System.get_env("PHX_CHECK_ORIGIN", "true") == "true",
    secret_key_base: secret_key_base

  config :atelier_mj,
    upload_dir: System.get_env("UPLOAD_DIR") || "/app/data/uploads",
    log_file: System.get_env("LOG_FILE") || "/app/data/logs/atelier_mj.log"

  if max = System.get_env("MAX_PDF_MB") do
    config :atelier_mj, max_pdf_bytes: String.to_integer(max) * 1_000_000
  end

  if max = System.get_env("MAX_UPLOAD_MB") do
    config :atelier_mj, max_upload_bytes: String.to_integer(max) * 1_000_000
  end
end
