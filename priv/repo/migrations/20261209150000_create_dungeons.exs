defmodule AtelierMj.Repo.Migrations.CreateDungeons do
  use Ecto.Migration

  def change do
    create table(:dungeons) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :notes, :text
      timestamps(type: :utc_datetime)
    end

    create index(:dungeons, [:user_id])

    # Un étage réunit une carte, une planche de jetons, des cartes de PNJ /
    # monstres (une par fiche) et des cartes d'objets magiques.
    create table(:dungeon_levels) do
      add :dungeon_id, references(:dungeons, on_delete: :delete_all), null: false
      add :position, :integer, null: false
      add :name, :string, null: false
      add :map_id, references(:dungeon_maps, on_delete: :nilify_all)
      add :sheet_id, references(:token_sheets, on_delete: :nilify_all)
      add :card_ids, {:array, :integer}, null: false, default: []
      add :item_ids, {:array, :integer}, null: false, default: []
      timestamps(type: :utc_datetime)
    end

    create index(:dungeon_levels, [:dungeon_id, :position])
  end
end
