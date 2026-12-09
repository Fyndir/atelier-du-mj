defmodule AtelierMj.Campaigns.PdfImport do
  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(pending analyzing ready generating generated failed)

  schema "pdf_imports" do
    field :filename, :string
    field :dir, :string
    field :status, :string, default: "pending"
    field :progress, :integer, default: 0
    field :message, :string
    field :analysis, :map
    field :warnings, {:array, :string}, default: []

    belongs_to :user, AtelierMj.Accounts.User
    belongs_to :campaign, AtelierMj.Campaigns.Campaign

    timestamps(type: :utc_datetime)
  end

  def statuses, do: @statuses

  def changeset(import, attrs) do
    import
    |> cast(attrs, [
      :filename,
      :dir,
      :status,
      :progress,
      :message,
      :analysis,
      :warnings,
      :campaign_id
    ])
    |> validate_required([:filename, :dir, :status])
    |> validate_inclusion(:status, @statuses)
  end
end
