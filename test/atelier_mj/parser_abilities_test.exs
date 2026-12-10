defmodule AtelierMj.ParserAbilitiesTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Cards.Parser

  defp scores(text) do
    abilities = Parser.parse(text, "monster").data["abilities"]
    for k <- ~w(for dex con int sag cha), do: {k, abilities[k]["score"], abilities[k]["save"]}
  end

  test "AideDD : « For », « Dex »… seuls sur leur ligne, valeurs en dessous" do
    text = """
    Basilic
    Monstruosité de taille M, non aligné
    CA 15
    Pv 52 (8d8 + 16)
    Vitesse 6 m
    MOD
    JdS
    For
    16
    +3
    +3
    Dex
    8
    -1
    -1
    Con
    15
    +2
    +2
    Int
    2
    -4
    -4
    Sag
    8
    -1
    -1
    Cha
    7
    -2
    -2
    FP 3 (PX 700 ; BM +2)
    """

    assert scores(text) == [
             {"for", "16", "+3"},
             {"dex", "8", "−1"},
             {"con", "15", "+2"},
             {"int", "2", "−4"},
             {"sag", "8", "−1"},
             {"cha", "7", "−2"}
           ]
  end

  test "livre : tableau coupé en deux lignes, sauvegardes maîtrisées" do
    text = """
    SYDON
    Céleste (empyréen) de taille TG, loyal mauvais
    Classe d'armure 22 (armure naturelle)
    Points de vie 313 (19d12 + 190)
    Vitesse 15 m
    FOR DEX CON INT
    30(+10) 21(+5) 30(+10) 21(+5)
    SAG CHA
    22(+6) 27(+8)
    Sauvegardes For +17, Int +12, Sag +13, Cha +15
    Dangerosité 23 (50 000 PX)
    """

    assert scores(text) == [
             {"for", "30", "+17"},
             {"dex", "21", "+5"},
             {"con", "30", "+10"},
             {"int", "21", "+12"},
             {"sag", "22", "+13"},
             {"cha", "27", "+15"}
           ]
  end

  test "tableau éclaté par l'OCR en plusieurs lignes, chiffre mal lu" do
    text = """
    NAÏADE
    Fée de taille M, chaotique bonne
    Classe d'armure 15
    Points de vie 60 (11d8 + 11)
    Vitesse 9 m
    FOR DEX
    CON INT SAG
    8(-1) 14(+2)
    S(-3) 12(+1) 14(+2)
    Dangerosité 4 (1 100 PX)
    """

    assert scores(text) |> Enum.take(5) == [
             {"for", "8", "−1"},
             {"dex", "14", "+2"},
             {"con", "5", "−3"},
             {"int", "12", "+1"},
             {"sag", "14", "+2"}
           ]
  end
end
