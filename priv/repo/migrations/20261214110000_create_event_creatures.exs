defmodule AtelierMj.Repo.Migrations.CreateEventCreatures do
  use Ecto.Migration

  def change do
    create table(:event_creatures) do
      add :event_id, references(:dungeon_events, on_delete: :delete_all), null: false
      add :card_id, references(:cards, on_delete: :delete_all), null: false
      add :count, :integer, null: false, default: 1

      timestamps(type: :utc_datetime)
    end

    create unique_index(:event_creatures, [:event_id, :card_id])
  end
end
