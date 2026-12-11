defmodule AtelierMj.Repo.Migrations.AddMapUpscale do
  use Ecto.Migration

  def change do
    alter table(:dungeon_maps) do
      # Image d'avant l'agrandissement par IA (pour revenir en arrière).
      add :upscaled_from_path, :string
      add :upscaled_from_content_type, :string
      # nil, "running" ou "failed".
      add :upscale_status, :string
    end
  end
end
