defmodule AtelierMj.Repo.Migrations.AddDungeonBookPage do
  use Ecto.Migration

  # Page du livre où commence le donjon : la campagne les range dans cet ordre.
  def change do
    alter table(:dungeons) do
      add :book_page, :integer
    end
  end
end
