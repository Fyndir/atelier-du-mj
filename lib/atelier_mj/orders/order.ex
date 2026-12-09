defmodule AtelierMj.Orders.Order do
  @moduledoc "Commande d'une boîte imprimée (campagne ou donjon) chez The Game Crafter."
  use Ecto.Schema
  import Ecto.Changeset

  schema "print_orders" do
    field :subject, :string
    field :subject_id, :integer
    field :name, :string
    field :status, :string, default: "pending"
    field :progress, :integer, default: 0
    field :message, :string
    field :options, :map, default: %{}
    field :warnings, {:array, :string}, default: []
    field :game_id, :string
    field :cart_url, :string

    belongs_to :user, AtelierMj.Accounts.User

    timestamps(type: :utc_datetime)
  end

  def changeset(order, attrs) do
    order
    |> cast(attrs, [
      :subject,
      :subject_id,
      :name,
      :status,
      :progress,
      :message,
      :options,
      :warnings,
      :game_id,
      :cart_url
    ])
    |> validate_required([:subject, :subject_id, :name])
    |> validate_inclusion(:subject, ~w(campaign dungeon))
    |> validate_inclusion(:status, ~w(pending running done failed))
  end
end
