defmodule AtelierMj.Repo.Migrations.AddCardPlainBack do
  use Ecto.Migration

  # Dos générique même si la carte a une illustration (PNJ tiré d'un monstre :
  # même image que la carte du monstre).
  def change do
    alter table(:cards) do
      add :plain_back, :boolean, default: false, null: false
    end
  end
end
