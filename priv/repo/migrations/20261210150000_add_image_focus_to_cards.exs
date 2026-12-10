defmodule AtelierMj.Repo.Migrations.AddImageFocusToCards do
  use Ecto.Migration

  def change do
    alter table(:cards) do
      # Point de l'illustration à garder au centre quand elle est recadrée
      # (%{"x", "y"}, fractions de l'image) ; nil : le centre de l'image.
      add :image_focus, :map
    end
  end
end
