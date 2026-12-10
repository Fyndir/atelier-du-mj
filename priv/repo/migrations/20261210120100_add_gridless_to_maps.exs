defmodule AtelierMj.Repo.Migrations.AddGridlessToMaps do
  use Ecto.Migration

  def change do
    alter table(:dungeon_maps) do
      # Map sans grille (plan d'ensemble, illustration) : imprimée en entier sur une feuille.
      add :gridless, :boolean, default: false, null: false
    end
  end
end
