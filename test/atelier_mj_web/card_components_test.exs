defmodule AtelierMjWeb.CardComponentsTest do
  use AtelierMj.DataCase, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias AtelierMj.{Cards, Dungeons}
  alias AtelierMjWeb.CardComponents

  defp text(html),
    do: html |> Floki.parse_document!() |> Floki.text() |> String.replace(~r/\s+/u, " ")

  test "fiche : bandeau, valeurs en gros, jets de sauvegarde, attaque" do
    user = user_fixture()

    {:ok, card} =
      Cards.create_card(user, %{
        kind: "monster",
        name: "Gardien",
        data: %{
          "meta" => "Élémentaire de taille G, neutre",
          "ac" => "16 (armure naturelle)",
          "hp" => "114 (12d10 + 48)",
          "cr" => "7 (PX 2900 ; BM +3)",
          "abilities" => %{
            "for" => %{"score" => "19", "mod" => "+4", "save" => "+4"},
            "con" => %{"score" => "18", "mod" => "+4", "save" => "+7"}
          },
          "sections" => [
            %{
              "title" => "Actions",
              "text" =>
                "Poing. Corps à corps : +7, allonge 3 m. Touché : 13 (2d8 + 4) dégâts contondants (évasion DD 9)."
            }
          ]
        }
      })

    html = render_component(&CardComponents.card_source/1, card: card)
    doc = Floki.parse_document!(html)
    assert doc |> Floki.find(".dc-cr") |> Floki.text() == "FP 7"
    assert doc |> Floki.find(".dc-tile strong") |> Enum.map(&Floki.text/1) == ["16", "114"]
    assert doc |> Floki.find(".dc-saves span") |> Enum.map(&Floki.text/1) == ["JdS +7"]
    assert text(html) =~ "PX 2900 ; BM +3"
    assert doc |> Floki.find(".dc-hit") |> Floki.text() == "+7"
    # Pas d'espace ajoutée avant la ponctuation.
    assert text(html) =~ "13 (2d8 + 4) contondants (évasion DD 9)."
    refute html =~ "dc-place"
  end

  test "point d'intérêt en pied de carte" do
    user = user_fixture()
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Mines", "levels" => "1"})
    [level] = d.levels
    {:ok, forge} = Dungeons.add_event(d, %{"title" => "F21. Le haut-fourneau"})
    {:ok, salle} = Dungeons.add_event(d, %{"title" => "Éboulement"})
    {:ok, forge} = Dungeons.update_event(forge, %{"level_id" => level.id})
    {:ok, seul} = Cards.create_card(user, %{kind: "monster", name: "Cerbère", data: %{}})
    {:ok, deux} = Cards.create_card(user, %{kind: "monster", name: "Gobelin", data: %{}})
    {:ok, objet} = Cards.create_card(user, %{kind: "item", name: "Marteau", data: %{}})
    {:ok, hors} = Cards.create_card(user, %{kind: "monster", name: "Rat", data: %{}})
    {:ok, _} = Dungeons.set_event_creature(user, forge, seul.id, 1)
    {:ok, _} = Dungeons.set_event_creature(user, forge, deux.id, 2)
    {:ok, _} = Dungeons.set_event_creature(user, salle, deux.id, 1)
    {:ok, _} = Dungeons.set_event_item(user, forge, objet.id, true)

    cards = [seul, deux, objet, hors]

    assert cards |> Dungeons.put_places([d.id]) |> Enum.map(& &1.data["place"]) ==
             ["F21. Le haut-fourneau", "F21, 2", "F21. Le haut-fourneau", nil]

    assert cards |> Dungeons.put_places([]) |> Enum.all?(&is_nil(&1.data["place"]))

    [card | _] = Dungeons.put_places(cards, [d.id])
    html = render_component(&CardComponents.card_source/1, card: card)

    assert html |> Floki.parse_document!() |> Floki.find(".dc-place") |> Floki.text() =~
             "F21. Le haut-fourneau"
  end
end
