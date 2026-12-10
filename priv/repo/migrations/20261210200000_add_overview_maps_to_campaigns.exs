defmodule AtelierMj.Repo.Migrations.AddOverviewMapsToCampaigns do
  use Ecto.Migration

  def change do
    alter table(:campaigns) do
      # Cartes d'ensemble (continent, îles, cité) : sans grille, hors donjon.
      add :overview_map_ids, {:array, :integer}, default: [], null: false
    end
  end
end
