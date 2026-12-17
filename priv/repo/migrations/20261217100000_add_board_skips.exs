defmodule AtelierMj.Repo.Migrations.AddBoardSkips do
  use Ecto.Migration

  # Plateau commandé chez l'imprimeur : colonnes et lignes de cases écartées
  # (numéros dans le découpage de la grille calibrée).
  def change do
    alter table(:dungeon_maps) do
      add :board_skip_cols, {:array, :integer}, default: [], null: false
      add :board_skip_rows, {:array, :integer}, default: [], null: false
    end
  end
end
