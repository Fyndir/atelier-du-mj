defmodule AtelierMj.Dungeons.EventPlacement do
  @moduledoc """
  Point d'intérêt présent aussi sur le plan d'un autre étage que le sien (un
  puits, un ascenseur, un escalier) et sa position sur ce plan. Ses monstres et
  ses objets restent comptés sur son étage.
  """
  use Ecto.Schema

  schema "event_placements" do
    field :x, :float
    field :y, :float

    belongs_to :event, AtelierMj.Dungeons.Event
    belongs_to :level, AtelierMj.Dungeons.Level

    timestamps(type: :utc_datetime)
  end
end
