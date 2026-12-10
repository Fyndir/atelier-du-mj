defmodule AtelierMj.Repo.Migrations.AddDungeonPlayMode do
  use Ecto.Migration

  # Mode interactif : position des points d'intérêt sur le plan de l'étage et
  # jetons posés sur ce plan pendant la partie (fractions de l'image, 0 à 1).
  def change do
    alter table(:dungeon_events) do
      add :x, :float
      add :y, :float
    end

    create table(:level_pieces) do
      add :level_id, references(:dungeon_levels, on_delete: :delete_all), null: false
      add :card_id, references(:cards, on_delete: :delete_all), null: false
      add :event_id, references(:dungeon_events, on_delete: :nilify_all)
      add :label, :string, null: false
      add :x, :float, null: false
      add :y, :float, null: false

      timestamps(type: :utc_datetime)
    end

    create index(:level_pieces, [:level_id])
  end
end
