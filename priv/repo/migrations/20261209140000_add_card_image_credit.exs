defmodule AtelierMj.Repo.Migrations.AddCardImageCredit do
  use Ecto.Migration

  def change do
    alter table(:cards) do
      # Crédit (auteur, licence) d'une illustration trouvée sous licence libre.
      add :image_credit, :string, size: 500
      add :image_source_url, :string, size: 1000
    end
  end
end
