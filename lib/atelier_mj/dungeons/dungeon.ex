defmodule AtelierMj.Dungeons.Dungeon do
  use Ecto.Schema
  import Ecto.Changeset

  schema "dungeons" do
    field :name, :string
    field :notes, :string

    belongs_to :user, AtelierMj.Accounts.User
    has_many :levels, AtelierMj.Dungeons.Level, preload_order: [asc: :position]

    timestamps(type: :utc_datetime)
  end

  def changeset(dungeon, attrs) do
    dungeon
    |> cast(attrs, [:name, :notes])
    |> validate_required([:name], message: "obligatoire")
    |> validate_length(:name, max: 120)
    |> validate_length(:notes, max: 5000)
  end
end
