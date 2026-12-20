defmodule AtelierMj.CardsEntryTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Cards.Entry

  defp joined(text), do: text |> Entry.segments() |> Enum.map_join(&elem(&1, 1))

  test "attaque 2014 : en-tête raccourci, dégâts de la première phrase" do
    assert Entry.parse(
             "Attaque d'arme au corps à corps : +7 pour toucher, allonge 1,5 m, une cible. " <>
               "Touché : 13 (2d8 + 4) dégâts contondants plus 7 (2d6) dégâts de feu. La cible tombe."
           ) == %{
             type: :attack,
             chips: ["+7", "corps à corps", "allonge 1,5 m"],
             text: "13 (2d8 + 4) contondants plus 7 (2d6) feu. La cible tombe."
           }
  end

  test "attaque 2024, au toucher, à distance, sort, cible particulière" do
    assert %{chips: ["+5", "corps à corps", "allonge 1,50 m"]} =
             Entry.parse(
               "Corps à corps : +5, allonge 1,50 m. Touché : 6 (1d6 + 3) dégâts perforants."
             )

    assert %{chips: ["+5", "corps à corps ou à distance", "allonge 1,50 m ou portée 6/18 m"]} =
             Entry.parse(
               "Attaque au corps à corps ou à distance avec une arme : +5 au toucher, " <>
                 "allonge 1,50 m ou portée 6/18 m, une cible. Touché : 6 (1d6 + 3) dégâts perforants."
             )

    assert %{chips: ["+15", "à distance (sort)", "portée 180 m", "une créature"]} =
             Entry.parse(
               "Attaque de sort à distance : +15 pour toucher, portée 180 m, une créature. Touché : mort."
             )
  end

  test "jet de sauvegarde 2024" do
    assert Entry.parse(
             "JdS Dextérité : DD 15, chaque créature dans un cône. Échec : 28 (8d6) dégâts de feu."
           ) ==
             %{
               type: :save,
               chips: ["Dextérité DD 15"],
               text: "Chaque créature dans un cône. Échec : 28 (8d6) dégâts de feu."
             }
  end

  test "tournure inconnue : le texte reste entier" do
    for text <- [
          "Attaque d'arme au corps à corps : +4 pour toucher (+6 avec gourdin), allonge 1,5 m, une cible.",
          "Corps à corps : +5 (avec Avantage si la cible est agrippée), allonge 1,50 m. Touché : 7 (1d8 + 3) dégâts perforants.",
          "Le gardien effectue deux attaques."
        ] do
      assert Entry.parse(text) == %{type: :text, chips: [], text: text}
      assert joined(text) == text
    end
  end

  test "dégâts sans type reconnu : « dégâts » reste écrit" do
    assert %{text: "24 (7d6) dégâts de l'un des types suivants."} =
             Entry.parse(
               "Attaque de sort à distance : +15 pour toucher, portée 180 m, une cible. " <>
                 "Touché : 24 (7d6) dégâts de l'un des types suivants."
             )
  end

  test "dégâts, DD et « Échec : » ressortent sans rien changer au texte" do
    text = "Jet de sauvegarde de Constitution DD 15. Échec : 10 (3d6) dégâts (évasion DD 9)."

    assert Entry.segments(text) == [
             text: "Jet de sauvegarde de ",
             dc: "Constitution DD 15",
             text: ". ",
             label: "Échec :",
             text: " ",
             dmg: "10 (3d6)",
             text: " dégâts (évasion ",
             dc: "DD 9",
             text: ")."
           ]
  end

  test "limite d'usage tirée du nom" do
    assert Entry.split_name("Souffle (recharge 5–6)") == {"Souffle", "recharge 5–6"}

    assert Entry.split_name("Résistance légendaire (3/jour)") ==
             {"Résistance légendaire", "3/jour"}

    assert Entry.split_name("Frappe (coûte 2 actions)") == {"Frappe", "coûte 2 actions"}
    assert Entry.split_name("Sabots (forme taurine)") == {"Sabots (forme taurine)", nil}
    assert Entry.split_name(nil) == {nil, nil}
  end

  test "valeurs en gros et précisions" do
    assert Entry.split_value("152 (16d12 + 48)") == {"152", "16d12 + 48"}
    assert Entry.split_value("9 m, vol 18 m (stationnaire)") == {"9 m", "vol 18 m (stationnaire)"}
    assert Entry.split_value("1,50 m") == {"1,50 m", ""}
    assert Entry.split_value("−2 (13)") == {"−2", "13"}
    assert Entry.split_value("selon l'armure") == {nil, "selon l'armure"}
    assert Entry.split_cr("1/2 (PX 100 ; BM +2)") == {"1/2", "PX 100 ; BM +2"}
    assert Entry.split_cr("inconnu") == {nil, "inconnu"}
    assert Entry.split_cr(nil) == {nil, nil}
  end
end
