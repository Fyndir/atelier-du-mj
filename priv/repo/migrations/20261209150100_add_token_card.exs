defmodule AtelierMj.Repo.Migrations.AddTokenCard do
  use Ecto.Migration

  def change do
    # Jeton généré depuis une fiche (PNJ / monstre) : un seul jeton par fiche.
    alter table(:tokens) do
      add :card_id, references(:cards, on_delete: :nilify_all)
    end

    create index(:tokens, [:card_id])
  end
end
