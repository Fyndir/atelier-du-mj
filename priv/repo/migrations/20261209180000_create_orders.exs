defmodule AtelierMj.Repo.Migrations.CreateOrders do
  use Ecto.Migration

  def change do
    alter table(:campaigns) do
      add :cover_path, :string
    end

    create table(:print_orders) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :subject, :string, null: false
      add :subject_id, :integer, null: false
      add :name, :string, null: false
      add :status, :string, null: false, default: "pending"
      add :progress, :integer, null: false, default: 0
      add :message, :string
      add :options, :map, null: false, default: %{}
      add :warnings, {:array, :text}, null: false, default: []
      add :game_id, :string
      add :cart_url, :string

      timestamps(type: :utc_datetime)
    end

    create index(:print_orders, [:user_id])
  end
end
