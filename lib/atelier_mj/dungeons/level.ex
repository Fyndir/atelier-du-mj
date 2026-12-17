defmodule AtelierMj.Dungeons.Level do
  use Ecto.Schema
  import Ecto.Changeset

  schema "dungeon_levels" do
    field :position, :integer
    field :name, :string
    # Cartes de PNJ / monstres et d'objets magiques (une carte par fiche).
    field :card_ids, {:array, :integer}, default: []
    field :item_ids, {:array, :integer}, default: []
    field :table_ids, {:array, :integer}, default: []
    field :play_cell, :float

    belongs_to :dungeon, AtelierMj.Dungeons.Dungeon
    belongs_to :map, AtelierMj.Maps.DungeonMap
    belongs_to :sheet, AtelierMj.Tokens.Sheet

    timestamps(type: :utc_datetime)
  end

  def changeset(level, attrs) do
    level
    |> cast(attrs, [:name, :position, :map_id, :sheet_id, :card_ids, :item_ids, :table_ids])
    |> validate_required([:name, :position], message: "obligatoire")
    |> validate_length(:name, max: 120)
  end
end
