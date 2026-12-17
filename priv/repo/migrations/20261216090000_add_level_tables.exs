defmodule AtelierMj.Repo.Migrations.AddLevelTables do
  use Ecto.Migration

  # Tableaux de référence d'un étage : une liste à part, comme les objets
  # (ils étaient rangés parmi les PNJ et monstres ou les objets).
  def up do
    alter table(:dungeon_levels) do
      add :table_ids, {:array, :integer}, null: false, default: []
    end

    flush()

    execute """
    UPDATE dungeon_levels l SET
      table_ids = ARRAY(
        SELECT DISTINCT ON (c.id) c.id
        FROM unnest(l.card_ids || l.item_ids) WITH ORDINALITY AS u(id, n)
        JOIN cards c ON c.id = u.id AND c.kind = 'table'
        ORDER BY c.id
      ),
      card_ids = ARRAY(
        SELECT u.id FROM unnest(l.card_ids) WITH ORDINALITY AS u(id, n)
        WHERE NOT EXISTS (SELECT 1 FROM cards c WHERE c.id = u.id AND c.kind = 'table')
        ORDER BY u.n
      ),
      item_ids = ARRAY(
        SELECT u.id FROM unnest(l.item_ids) WITH ORDINALITY AS u(id, n)
        WHERE NOT EXISTS (SELECT 1 FROM cards c WHERE c.id = u.id AND c.kind = 'table')
        ORDER BY u.n
      )
    """
  end

  def down do
    execute "UPDATE dungeon_levels SET item_ids = item_ids || table_ids"

    alter table(:dungeon_levels) do
      remove :table_ids
    end
  end
end
