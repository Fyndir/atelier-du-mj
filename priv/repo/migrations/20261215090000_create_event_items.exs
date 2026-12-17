defmodule AtelierMj.Repo.Migrations.CreateEventItems do
  use Ecto.Migration

  def change do
    create table(:event_items) do
      add :event_id, references(:dungeon_events, on_delete: :delete_all), null: false
      add :card_id, references(:cards, on_delete: :delete_all), null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:event_items, [:event_id, :card_id])
  end
end
