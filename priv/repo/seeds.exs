# Crée l'administrateur initial en développement.
#
#     mix run priv/repo/seeds.exs
#
# Identifiants lus dans ADMIN_EMAIL / ADMIN_PASSWORD, avec des valeurs par défaut
# réservées au développement local.
AtelierMj.Accounts.ensure_initial_admin(
  System.get_env("ADMIN_EMAIL", "admin@example.com"),
  System.get_env("ADMIN_PASSWORD", "change-me-please")
)
