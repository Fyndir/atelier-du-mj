defmodule AtelierMj.Repo.Migrations.AddCardArt do
  use Ecto.Migration

  def change do
    alter table(:cards) do
      # Illustration du dos de la carte (facultative).
      add :image_path, :string
      add :image_content_type, :string
      # "cover" : remplit la carte ; "contain" : image entière sur fond.
      add :image_fit, :string, null: false, default: "cover"
    end
  end
end
