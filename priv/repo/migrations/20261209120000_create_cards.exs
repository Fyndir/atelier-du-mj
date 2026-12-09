defmodule AtelierMj.Repo.Migrations.CreateCards do
  use Ecto.Migration

  def change do
    create table(:cards) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      # "monster", "spell" ou "item"
      add :kind, :string, null: false
      add :name, :string, null: false
      # Contenu structuré de la carte (dépend du type).
      add :data, :map, null: false, default: %{}
      # Adresse de la fiche importée (AideDD), pour référence.
      add :source_url, :string
      timestamps(type: :utc_datetime)
    end

    create index(:cards, [:user_id, :kind])
  end
end
