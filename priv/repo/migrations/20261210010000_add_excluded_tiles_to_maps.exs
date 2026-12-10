defmodule AtelierMj.Repo.Migrations.AddExcludedTilesToMaps do
  use Ecto.Migration

  # Tuiles décochées au calibrage (« A1 », « B3 ») : pas imprimées par défaut.
  def change do
    alter table(:dungeon_maps) do
      add :excluded_tiles, {:array, :string}, null: false, default: []
    end
  end
end
