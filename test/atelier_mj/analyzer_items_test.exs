defmodule AtelierMj.AnalyzerItemsTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Campaigns.Analyzer

  @names [
    "Armure de mithral",
    "Armure en adamantium",
    "Arme en adamantium",
    "Arme +1, +2 ou +3",
    "Bandeau d'intelligence",
    "Sac sans fond"
  ]

  defp found(text, book \\ []) do
    patterns = Analyzer.item_patterns_for_test(book, @names)
    text |> Analyzer.items_in(patterns) |> Enum.map(& &1["name"])
  end

  test "armes et armures de mithral ou d'adamantium, objets AideDD cités par leur nom" do
    assert found(
             "sont enfouies une cuirasse en mithral, une broigne en mithral, une épée courte " <>
               "en adamantium et une lance en adamantium."
           ) == ["Armure de mithral", "Arme en adamantium"]

    assert found("détenteur d’un bandeau d'intelligence depuis un siècle") ==
             ["Bandeau d'intelligence"]

    assert found("Un xiphos en mithral +1 couvert d'oxydation") == ["Arme +1, +2 ou +3"]
    assert found("six javelines en adamantium") == ["Arme en adamantium"]
    assert found("un sac de pièces et une épée rouillée") == []
  end

  test "un objet du livre passe avant AideDD" do
    book = [%{"id" => "it1", "name" => "ÉPÉE DE GLOIRE EN MITHRAL +1"}]

    assert [%{"item" => "it1"}] =
             Analyzer.items_in(
               "Elle tient l'épée de gloire en mithral +1.",
               Analyzer.item_patterns_for_test(book, @names)
             )
  end
end
