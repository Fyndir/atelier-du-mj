defmodule AtelierMj.Repo.Migrations.CreateCampaignsAndImports do
  use Ecto.Migration

  def change do
    create table(:campaigns) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :notes, :text
      # Fiches hors donjon (PNJ du village, objets…).
      add :card_ids, {:array, :integer}, null: false, default: []
      timestamps(type: :utc_datetime)
    end

    create index(:campaigns, [:user_id])

    alter table(:dungeons) do
      add :campaign_id, references(:campaigns, on_delete: :nilify_all)
    end

    create index(:dungeons, [:campaign_id])

    # Import d'un livre PDF : analyse puis génération de la campagne.
    create table(:pdf_imports) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :campaign_id, references(:campaigns, on_delete: :nilify_all)
      add :filename, :string, null: false
      # Dossier de stockage (PDF source et images extraites).
      add :dir, :string, null: false
      add :status, :string, null: false, default: "pending"
      add :progress, :integer, null: false, default: 0
      add :message, :string
      add :analysis, :map
      add :warnings, {:array, :string}, null: false, default: []
      timestamps(type: :utc_datetime)
    end

    create index(:pdf_imports, [:user_id])
  end
end
