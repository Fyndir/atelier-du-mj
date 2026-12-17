defmodule AtelierMj.Dungeons.EventItem do
  @moduledoc """
  Objet trouvé à un point d'intérêt (« O8 : la corne de Balmytria ») : il est
  sur l'étage du point et le suit quand il change d'étage.
  """
  use Ecto.Schema

  schema "event_items" do
    belongs_to :event, AtelierMj.Dungeons.Event
    belongs_to :card, AtelierMj.Cards.Card

    timestamps(type: :utc_datetime)
  end
end
