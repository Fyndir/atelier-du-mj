defmodule AtelierMj.Dungeons.Dungeon do
  use Ecto.Schema
  import Ecto.Changeset

  schema "dungeons" do
    field :name, :string
    field :notes, :string
    # Page du livre (PDF) où il commence : ordre de la campagne.
    field :book_page, :integer
    # Image choisie à la main : dessus de la boîte commandée pour ce donjon.
    field :cover_path, :string

    belongs_to :user, AtelierMj.Accounts.User
    belongs_to :campaign, AtelierMj.Campaigns.Campaign
    has_many :levels, AtelierMj.Dungeons.Level, preload_order: [asc: :position]

    timestamps(type: :utc_datetime)
  end

  def cover_changeset(dungeon, path), do: change(dungeon, cover_path: path)

  def changeset(dungeon, attrs) do
    dungeon
    |> cast(attrs, [:name, :notes, :campaign_id, :book_page])
    |> validate_required([:name], message: "obligatoire")
    |> validate_length(:name, max: 120)
    |> validate_length(:notes, max: 5000)
  end
end
