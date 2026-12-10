defmodule AtelierMj.Tokens.Token do
  use Ecto.Schema
  import Ecto.Changeset

  @shapes ~w(square circle)

  # Tailles de créatures usuelles (pouces). « Moyenne » = 1 case = 1 pouce.
  @presets [
    {"Très petite (½ po)", 0.5},
    {"Petite / Moyenne (1 po)", 1.0},
    {"Grande (2 po)", 2.0},
    {"Très grande (3 po)", 3.0},
    {"Gigantesque (4 po)", 4.0}
  ]

  schema "tokens" do
    field :name, :string
    field :image_path, :string
    field :content_type, :string
    field :width_in, :float, default: 1.0
    field :height_in, :float, default: 1.0
    field :shape, :string, default: "square"
    field :back_image_path, :string
    field :back_content_type, :string
    field :crop, :map

    belongs_to :user, AtelierMj.Accounts.User
    belongs_to :card, AtelierMj.Cards.Card

    timestamps(type: :utc_datetime)
  end

  def shapes, do: @shapes
  def presets, do: @presets

  def create_changeset(token, attrs) do
    token
    |> cast(attrs, [
      :name,
      :image_path,
      :content_type,
      :width_in,
      :height_in,
      :shape,
      :card_id,
      :crop
    ])
    |> validate_required([:name, :image_path, :content_type])
    |> validate_common()
  end

  def back_changeset(token, attrs), do: cast(token, attrs, [:back_image_path, :back_content_type])

  def changeset(token, attrs) do
    token
    |> cast(attrs, [:name, :width_in, :height_in, :shape])
    |> validate_required([:name, :width_in, :height_in, :shape], message: "obligatoire")
    |> validate_common()
  end

  defp validate_common(changeset) do
    changeset
    |> validate_length(:name, max: 120)
    |> validate_number(:width_in,
      greater_than_or_equal_to: 0.25,
      less_than_or_equal_to: 10,
      message: "entre 0,25 et 10 pouces"
    )
    |> validate_number(:height_in,
      greater_than_or_equal_to: 0.25,
      less_than_or_equal_to: 10,
      message: "entre 0,25 et 10 pouces"
    )
    |> validate_inclusion(:shape, @shapes)
  end
end
