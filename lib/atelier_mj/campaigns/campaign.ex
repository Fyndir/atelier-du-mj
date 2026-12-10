defmodule AtelierMj.Campaigns.Campaign do
  use Ecto.Schema
  import Ecto.Changeset

  schema "campaigns" do
    field :name, :string
    field :notes, :string
    field :card_ids, {:array, :integer}, default: []
    # Cartes d'ensemble du livre (continent, îles…) : maps sans grille.
    field :overview_map_ids, {:array, :integer}, default: []
    # Couverture du livre importé (image de la boîte à la commande).
    field :cover_path, :string

    belongs_to :user, AtelierMj.Accounts.User
    has_many :dungeons, AtelierMj.Dungeons.Dungeon, preload_order: [asc: :id]

    timestamps(type: :utc_datetime)
  end

  def changeset(campaign, attrs) do
    campaign
    |> cast(attrs, [:name, :notes, :card_ids, :overview_map_ids, :cover_path])
    |> validate_required([:name], message: "obligatoire")
    |> validate_length(:name, max: 160)
  end
end
