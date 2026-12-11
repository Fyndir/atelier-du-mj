defmodule AtelierMj.Repo.Migrations.AddPlayCellToLevels do
  use Ecto.Migration

  # Mode interactif : taille d'une case (1,5 m) en fraction de la largeur du
  # plan, pour mettre les jetons à l'échelle.
  def change do
    alter table(:dungeon_levels) do
      add :play_cell, :float
    end
  end
end
