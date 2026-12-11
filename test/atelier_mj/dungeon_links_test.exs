defmodule AtelierMj.Dungeons.LinksTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Dungeons.Links

  defp card(id, name), do: %{id: id, name: name}
  defp event(id, title), do: %{id: id, title: title}

  test "numéro d'un point d'intérêt" do
    assert Links.code("S6. L'ascenseur") == "S6"
    assert Links.code(%{title: "12. Salle du trône"}) == "12"
    assert Links.code("Point d'intérêt") == nil
  end

  test "monstres cités avec leur nombre (chiffres, lettres, pluriels, accents)" do
    harpie = card(1, "Harpie")
    gygan = card(2, "Gygan")
    epee = card(3, "Épée volante animée")
    liche = card(4, "Liche")

    text =
      "L'ascenseur est tracté par douze harpies. Le gygan qui surveille l'entrée attaque. " <>
        "Deux epees volantes animees gardent la porte."

    assert Links.monsters(text, [harpie, gygan, epee, liche]) ==
             [{harpie, 12}, {gygan, 1}, {epee, 2}]

    assert Links.monsters("3 harpies et 1 harpie", [harpie]) == [{harpie, 3}]
  end

  test "objets cités et renvois vers les autres points" do
    assert Links.items("Il porte la Lanterne éternelle.", [
             card(5, "Lanterne éternelle"),
             card(6, "Arc")
           ]) ==
             [card(5, "Lanterne éternelle")]

    s6 = event(1, "S6. L'ascenseur")
    s17 = event(2, "S17. L'ascenseur")
    s5 = event(3, "S5. Les roues à aubes")
    text = "Il permet d'accéder au Paradis (S17), voir aussi S5 et S6."

    assert Links.refs(text, [s6, s17, s5], s6) == [s17, s5]

    assert [{:text, "Paradis ("}, {:ref, "S17", ^s17}, {:text, ")"}] =
             Links.segments("Paradis (S17)", [s17])
  end
end
