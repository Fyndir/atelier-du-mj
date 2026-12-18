defmodule AtelierMj.Repo.Migrations.CreateEventPlacements do
  use Ecto.Migration

  # Un point d'intérêt visible sur d'autres plans que celui de son étage
  # (puits, ascenseur, escalier) : sa position sur chacun.
  def change do
    create table(:event_placements) do
      add :event_id, references(:dungeon_events, on_delete: :delete_all), null: false
      add :level_id, references(:dungeon_levels, on_delete: :delete_all), null: false
      add :x, :float
      add :y, :float

      timestamps(type: :utc_datetime)
    end

    create unique_index(:event_placements, [:event_id, :level_id])
    create index(:event_placements, [:level_id])
  end
end
