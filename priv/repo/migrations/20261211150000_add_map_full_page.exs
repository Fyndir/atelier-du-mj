defmodule AtelierMj.Repo.Migrations.AddMapFullPage do
  use Ecto.Migration

  def change do
    alter table(:dungeon_maps) do
      # Tuiles de la taille de la feuille, sans marge : à poser bord à bord.
      add :full_page, :boolean, default: true, null: false
    end
  end
end
