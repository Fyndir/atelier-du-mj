defmodule AtelierMj.Repo do
  use Ecto.Repo,
    otp_app: :atelier_mj,
    adapter: Ecto.Adapters.Postgres
end
