import Config

# Hachage rapide en test.
config :pbkdf2_elixir, :rounds, 1

config :atelier_mj, AtelierMj.Repo,
  username: System.get_env("DB_USER", "postgres"),
  password: System.get_env("DB_PASSWORD", "postgres"),
  hostname: System.get_env("DB_HOST", "localhost"),
  database: "atelier_mj_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

config :atelier_mj, AtelierMjWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "test-only-secret-key-base-test-only-secret-key-base-test-only-key",
  server: false

# Pas d'accès réseau à AideDD pendant les tests.
config :atelier_mj,
  aidedd_fetcher: AtelierMj.FakeAideDD,
  image_search_client: AtelierMj.FakeImageSearch,
  # Imprimeur et rendu simulés (aucun appel à The Game Crafter ni à Chromium).
  printer: AtelierMj.FakePrinter,
  renderer: AtelierMj.FakeRenderer,
  upscaler: AtelierMj.FakeUpscaler,
  face_detector: AtelierMj.FakeFaces,
  marker_detector: AtelierMj.FakeMarkers,
  grid_detector: AtelierMj.FakeGrid,
  caption_reader: AtelierMj.FakeCaptions,
  map_title_reader: AtelierMj.FakeMapTitle,
  tgc_api_key_id: "cle-de-test",
  # Tâches de fond exécutées immédiatement (tests déterministes).
  sync_jobs: true

config :atelier_mj, upload_dir: Path.expand("../tmp/test_uploads", __DIR__)

config :logger, level: :warning

config :phoenix, :plug_init_mode, :runtime

config :phoenix_live_view, enable_expensive_runtime_checks: true
