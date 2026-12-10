defmodule AtelierMj.Repo.Migrations.AddTableIdsToCards do
  use Ecto.Migration

  # Tableaux de référence cités par une carte (roue de la fortune, sorts de domaine).
  def change do
    alter table(:cards) do
      add :table_ids, {:array, :integer}, default: [], null: false
    end
  end
end
