import Config

config :atelier_mj, AtelierMj.Repo,
  username: System.get_env("DB_USER", "postgres"),
  password: System.get_env("DB_PASSWORD", "postgres"),
  hostname: System.get_env("DB_HOST", "localhost"),
  database: "atelier_mj_dev",
  stacktrace: true,
  show_sensitive_data_on_connection_error: true,
  pool_size: 10

config :atelier_mj, AtelierMjWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: String.to_integer(System.get_env("PORT", "4000"))],
  check_origin: false,
  code_reloader: true,
  debug_errors: true,
  # Clé de développement uniquement : en production elle vient de SECRET_KEY_BASE.
  secret_key_base: "dev-only-secret-key-base-change-me-dev-only-secret-key-base-change-me",
  watchers: []

config :atelier_mj, dev_routes: true

config :logger, level: :debug
config :logger, :default_formatter, format: "[$level] $metadata$message\n"

config :phoenix, :stacktrace_depth, 20
config :phoenix, :plug_init_mode, :runtime

config :phoenix_live_view,
  debug_heex_annotations: true,
  enable_expensive_runtime_checks: true
