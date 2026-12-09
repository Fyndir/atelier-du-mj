defmodule AtelierMj.Tokens.Sheet do
  @moduledoc "Planche de jetons : une liste de jetons avec quantités et une mise en page."
  use Ecto.Schema
  import Ecto.Changeset

  alias AtelierMj.Printing.Paper

  schema "token_sheets" do
    field :name, :string
    field :paper, :string, default: "a4"
    field :orientation, :string, default: "portrait"
    field :margin_in, :float, default: 0.25
    field :gap_in, :float, default: 0.1
    field :double_sided_mode, :string, default: "duplex"

    embeds_many :items, Item, on_replace: :delete, primary_key: false do
      field :token_id, :integer
      field :quantity, :integer, default: 1
      field :double_sided, :boolean, default: false
    end

    belongs_to :user, AtelierMj.Accounts.User

    timestamps(type: :utc_datetime)
  end

  def changeset(sheet, attrs) do
    sheet
    |> cast(attrs, [:name, :paper, :orientation, :margin_in, :gap_in, :double_sided_mode])
    |> validate_required([:name, :paper, :orientation, :margin_in, :gap_in],
      message: "obligatoire"
    )
    |> validate_length(:name, max: 120)
    |> validate_inclusion(:paper, Paper.keys())
    |> validate_inclusion(:orientation, Paper.orientations())
    |> validate_inclusion(:double_sided_mode, ~w(duplex fold))
    |> validate_number(:margin_in, greater_than_or_equal_to: 0, less_than_or_equal_to: 1.5)
    |> validate_number(:gap_in, greater_than_or_equal_to: 0, less_than_or_equal_to: 1)
  end

  def double_sided_modes,
    do: [{"Recto verso par l'imprimante", "duplex"}, {"Jeton à plier (recto + verso)", "fold"}]

  @doc """
  Remplace la liste de jetons. `items` : liste de maps
  `%{token_id, quantity, double_sided}` ; les quantités nulles sont retirées.
  """
  def items_changeset(sheet, items) do
    items =
      items
      |> Enum.filter(&(&1.quantity > 0))
      |> Enum.map(fn i ->
        %__MODULE__.Item{
          token_id: i.token_id,
          quantity: min(i.quantity, 500),
          double_sided: i.double_sided == true
        }
      end)

    sheet
    |> change()
    |> put_embed(:items, items)
  end
end
