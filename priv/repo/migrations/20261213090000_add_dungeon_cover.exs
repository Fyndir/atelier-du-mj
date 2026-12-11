defmodule AtelierMj.Repo.Migrations.AddDungeonCover do
  use Ecto.Migration

  # Image choisie pour le donjon : dessus de la boîte commandée pour lui.
  def change do
    alter table(:dungeons) do
      add :cover_path, :string
    end
  end
end
