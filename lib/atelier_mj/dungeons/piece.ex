defmodule AtelierMj.Dungeons.Piece do
  @moduledoc "Jeton posé sur le plan d'un étage en mode interactif (position en fractions)."
  use Ecto.Schema
  import Ecto.Changeset

  schema "level_pieces" do
    field :label, :string
    field :x, :float
    field :y, :float

    belongs_to :level, AtelierMj.Dungeons.Level
    belongs_to :card, AtelierMj.Cards.Card
    belongs_to :event, AtelierMj.Dungeons.Event

    timestamps(type: :utc_datetime)
  end

  def changeset(piece, attrs) do
    piece
    |> cast(attrs, [:label, :x, :y, :card_id, :event_id])
    |> validate_required([:label, :x, :y, :card_id])
    |> validate_length(:label, max: 120)
    |> validate_number(:x, greater_than_or_equal_to: 0, less_than_or_equal_to: 1)
    |> validate_number(:y, greater_than_or_equal_to: 0, less_than_or_equal_to: 1)
  end
end
