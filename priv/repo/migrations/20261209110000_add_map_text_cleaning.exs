defmodule AtelierMj.Repo.Migrations.AddMapTextCleaning do
  use Ecto.Migration

  def change do
    alter table(:dungeon_maps) do
      # Demande d'effacement des textes cochée à l'import.
      add :clean_requested, :boolean, null: false, default: false
      # Image d'origine conservée quand l'image courante a été nettoyée.
      add :original_image_path, :string
      add :original_content_type, :string
    end
  end
end
