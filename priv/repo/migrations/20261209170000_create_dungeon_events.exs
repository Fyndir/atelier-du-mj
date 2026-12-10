defmodule AtelierMj.Repo.Migrations.CreateDungeonEvents do
  use Ecto.Migration

  def change do
    # Points d'intérêt numérotés d'un donjon (cartes point d'intérêt + carte MJ récapitulative).
    create table(:dungeon_events) do
      add :dungeon_id, references(:dungeons, on_delete: :delete_all), null: false
      add :level_id, references(:dungeon_levels, on_delete: :nilify_all)
      add :number, :integer, null: false
      add :title, :string, null: false
      # Quand / où le point d'intérêt se déclenche (pour le MJ).
      add :trigger, :string
      add :text, :text
      timestamps(type: :utc_datetime)
    end

    create index(:dungeon_events, [:dungeon_id, :number])
  end
end
