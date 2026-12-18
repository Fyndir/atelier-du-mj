defmodule AtelierMj.Dungeons.Event do
  use Ecto.Schema
  import Ecto.Changeset

  schema "dungeon_events" do
    field :number, :integer
    field :title, :string
    field :trigger, :string
    field :text, :string
    field :x, :float
    field :y, :float

    belongs_to :dungeon, AtelierMj.Dungeons.Dungeon
    belongs_to :level, AtelierMj.Dungeons.Level
    has_many :creatures, AtelierMj.Dungeons.EventCreature
    has_many :items, AtelierMj.Dungeons.EventItem
    has_many :placements, AtelierMj.Dungeons.EventPlacement
    # Affiché sur le plan d'un autre étage que le sien (position de cet étage).
    field :shown_on, :integer, virtual: true

    timestamps(type: :utc_datetime)
  end

  @doc "Position du point d'intérêt sur le plan de son étage (nil : pas encore placé)."
  def position_changeset(event, x, y), do: change(event, x: x, y: y)

  def changeset(event, attrs) do
    event
    |> cast(attrs, [:number, :title, :trigger, :text, :level_id])
    |> validate_required([:number, :title], message: "obligatoire")
    |> validate_length(:title, max: 120)
    |> validate_length(:trigger, max: 200)
    |> validate_length(:text, max: 4000)
  end
end
