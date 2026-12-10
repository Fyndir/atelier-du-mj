defmodule AtelierMj.Cards.RefTableTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Cards.RefTable

  test "rangée courte alignée sur les dernières colonnes" do
    text =
      "D20 | Constellation | Effets\nVos valeurs augmentent de 4.\n2 | le Gygan | Un héros gygan vous traque."

    assert {[
              ["D20", "Constellation", "Effets"],
              ["", "", "Vos valeurs augmentent de 4."],
              ["2", "le Gygan", "Un héros gygan vous traque."]
            ], 3} = RefTable.rows(text)
  end

  test "texte sans tableau, largeurs des colonnes" do
    assert {[["Une phrase."]], 0} = RefTable.rows("Une phrase.")

    {rows, n} = RefTable.rows("D20 | Effets\n1 | " <> String.duplicate("long effet ", 40))
    [key, effect] = RefTable.widths(rows, n)
    assert key >= 8.0 and effect > key
  end
end
