defmodule AtelierMjWeb.EventCardsTest do
  use ExUnit.Case, async: true

  alias AtelierMjWeb.CardComponents

  test "dos d'un point d'intérêt : numéro, donjon et niveau sans répétition" do
    dungeon = %{
      name: "Praxys, la tour de Sydon",
      levels: [
        %{id: 1, name: "Praxys, la tour de Sydon — niveau 2"},
        %{id: 2, name: "Praxys, la tour de Sydon"}
      ]
    }

    events = [
      %{id: 10, number: 3, title: "Le titan", trigger: nil, text: "", level_id: 1},
      %{id: 11, number: 4, title: "La porte", trigger: nil, text: "", level_id: 2}
    ]

    [a, b] = CardComponents.event_cards(dungeon, events)
    assert a.data["dungeon"] == "Praxys, la tour de Sydon"
    assert a.data["map"] == "niveau 2"
    assert b.data["map"] == nil
  end
end
