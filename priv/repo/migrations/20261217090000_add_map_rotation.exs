defmodule AtelierMj.Repo.Migrations.AddMapRotation do
  use Ecto.Migration

  # Image redressée (grille inclinée) : l'angle appliqué et la taille de
  # l'image d'origine, pour y revenir.
  def change do
    alter table(:dungeon_maps) do
      add :rotation_deg, :float, default: 0.0, null: false
      add :original_width_px, :integer
      add :original_height_px, :integer
    end
  end
end
