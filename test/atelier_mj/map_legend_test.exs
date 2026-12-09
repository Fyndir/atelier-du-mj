defmodule AtelierMj.MapLegendTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Campaigns.Ocr

  # Mots Tesseract d'une ligne : même clé, posés de gauche à droite.
  defp line(key, x, y, h, text, conf \\ 90) do
    text
    |> String.split(" ")
    |> Enum.with_index()
    |> Enum.map(fn {t, i} ->
      %{key: {key, 1, 1}, x: x + i * 80, y: y, w: 70, h: h, conf: conf, text: t}
    end)
  end

  test "échelle : titre au-dessus, sous-titre et zone au-dessous" do
    words =
      line(1, 1500, 100, 25, "Texte courant d'une autre colonne") ++
        line(2, 100, 100, 60, "TEMPLE DE") ++
        line(3, 100, 170, 60, "L'ORACLE") ++
        line(4, 100, 250, 25, "1 case = 1,5 m") ++
        line(5, 100, 285, 25, "Gouffre (Zone O)")

    assert %{title: "TEMPLE DE L'ORACLE", subtitle: "Gouffre", zone: "O"} = Ocr.map_legend(words)
  end

  test "sans échelle, la zone sert d'ancre ; la parenthèse du titre est le niveau" do
    words =
      line(1, 300, 100, 50, "LES MINES DE") ++
        line(2, 300, 160, 90, "MITHRAL") ++
        line(3, 300, 260, 40, "(NIVEAU SUPÉRIEUR)") ++
        line(4, 300, 320, 40, "(ZONE F)")

    assert %{title: "LES MINES DE MITHRAL", subtitle: "NIVEAU SUPÉRIEUR", zone: "F"} =
             Ocr.map_legend(words)
  end

  test "le bruit mal reconnu n'entre pas dans le titre" do
    words =
      line(1, 100, 40, 60, "Ëè] À", 20) ++
        line(2, 100, 120, 60, "LA NÉCROPOLE") ++
        line(3, 100, 220, 25, "1 carré = 1,5 m")

    assert %{title: "LA NÉCROPOLE", subtitle: nil, zone: nil} = Ocr.map_legend(words)
  end

  test "pas de légende" do
    assert %{anchor: nil, title: nil} = Ocr.map_legend(line(1, 100, 100, 25, "Une page de texte"))
  end
end
