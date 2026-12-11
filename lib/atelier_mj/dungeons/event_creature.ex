defmodule AtelierMj.Dungeons.EventCreature do
  @moduledoc """
  Créature présente à un point d'intérêt (« O7 : un tapis étrangleur ») :
  elle est sur l'étage du point et le suit quand il change d'étage.
  """
  use Ecto.Schema

  schema "event_creatures" do
    field :count, :integer, default: 1

    belongs_to :event, AtelierMj.Dungeons.Event
    belongs_to :card, AtelierMj.Cards.Card

    timestamps(type: :utc_datetime)
  end
end
