defmodule AtelierMj.Repo.Migrations.CreateInitialTables do
  use Ecto.Migration

  def change do
    execute "CREATE EXTENSION IF NOT EXISTS citext", ""

    create table(:users) do
      add :email, :citext, null: false
      add :hashed_password, :string, null: false
      add :admin, :boolean, null: false, default: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:users, [:email])

    create table(:dungeon_maps) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :image_path, :string, null: false
      add :content_type, :string, null: false
      add :width_px, :integer, null: false
      add :height_px, :integer, null: false
      # Calibrage : taille d'une case en pixels et position d'une ligne de grille.
      add :cell_w_px, :float
      add :cell_h_px, :float
      add :offset_x, :float, null: false, default: 0.0
      add :offset_y, :float, null: false, default: 0.0
      add :calibration_source, :string
      # Paramètres d'impression.
      add :cell_size_in, :float, null: false, default: 1.0
      add :paper, :string, null: false, default: "a4"
      add :orientation, :string, null: false, default: "portrait"
      add :margin_in, :float, null: false, default: 0.25
      timestamps(type: :utc_datetime)
    end

    create index(:dungeon_maps, [:user_id])

    create table(:tokens) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :image_path, :string, null: false
      add :content_type, :string, null: false
      add :width_in, :float, null: false, default: 1.0
      add :height_in, :float, null: false, default: 1.0
      add :shape, :string, null: false, default: "square"
      timestamps(type: :utc_datetime)
    end

    create index(:tokens, [:user_id])

    create table(:token_sheets) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :paper, :string, null: false, default: "a4"
      add :orientation, :string, null: false, default: "portrait"
      add :margin_in, :float, null: false, default: 0.25
      add :gap_in, :float, null: false, default: 0.1
      add :items, :map, null: false, default: fragment("'[]'::jsonb")
      timestamps(type: :utc_datetime)
    end

    create index(:token_sheets, [:user_id])
  end
end
