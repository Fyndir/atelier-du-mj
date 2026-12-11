defmodule AtelierMj.Repo.Migrations.AddCardBase do
  use Ecto.Migration

  # Profil d'un PNJ mineur : la fiche de monstre dont il reprend les statistiques.
  def up do
    alter table(:cards) do
      add :base_card_id, references(:cards, on_delete: :nilify_all)
    end

    create index(:cards, [:base_card_id])

    # PNJ mineurs existants : le monstre nommé en tête de leur ligne de
    # description (« Soldat — Humanoïde de taille M… »).
    execute("""
    UPDATE cards c SET base_card_id = (
      SELECT m.id FROM cards m
      WHERE m.user_id = c.user_id AND m.kind = 'monster'
        AND (c.data->>'meta' = m.name OR c.data->>'meta' LIKE m.name || ' — %')
      ORDER BY length(m.name) DESC, m.id
      LIMIT 1
    )
    WHERE c.kind = 'minor_npc'
    """)

    # Fiches de variante déjà importées : l'encadré, imprimé en trait
    # « Variante. … », devient la règle de variante (non imprimée).
    flush()

    %{rows: rows} =
      repo().query!(
        "SELECT id, name, data FROM cards WHERE data::text LIKE '%Variante. %'"
      )

    for [id, name, data] <- rows do
      {rule, sections} = move_variant(data["sections"] || [], name)

      if rule do
        data = data |> Map.put("sections", sections) |> Map.put("variant_rule", rule)
        repo().query!("UPDATE cards SET data = $1 WHERE id = $2", [data, id])
      end
    end
  end

  defp move_variant(sections, name) do
    Enum.map_reduce(sections, nil, fn s, rule ->
      {variant, rest} =
        (s["text"] || "")
        |> String.split("\n")
        |> Enum.split_with(&String.starts_with?(&1, "Variante. "))

      case variant do
        [line | _] ->
          {Map.put(s, "text", Enum.join(rest, "\n")),
           "#{name}. " <> String.replace_prefix(line, "Variante. ", "")}

        [] ->
          {s, rule}
      end
    end)
    |> then(fn {sections, rule} -> {rule, sections} end)
  end

  def down do
    alter table(:cards) do
      remove :base_card_id
    end
  end
end
