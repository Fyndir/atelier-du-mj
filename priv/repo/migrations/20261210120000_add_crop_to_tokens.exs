defmodule AtelierMj.Repo.Migrations.AddCropToTokens do
  use Ecto.Migration

  def change do
    alter table(:tokens) do
      # Cadrage de l'image sur le sujet (fractions x, y, w, h), nil = image entière.
      add :crop, :map
    end
  end
end
