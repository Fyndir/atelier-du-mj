defmodule AtelierMj.AnalyzerPortraitsTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Campaigns.Analyzer
  alias AtelierMj.Campaigns.PdfExtractor.{Image, Line}

  defp block(page, title, before \\ []) do
    (before ++
       [
         title,
         "Humaine de taille M, loyale bonne",
         "Classe d'armure 11",
         "Points de vie 81 (18d8)",
         "Vitesse 9 m",
         "Dangerosité 12 (8 400 PX)",
         "ACTIONS",
         "Bâton. Attaque d'arme au corps à corps : +6 pour toucher."
       ])
    |> Enum.with_index()
    |> Enum.map(fn {t, i} -> %Line{page: page, x: 50, y: 40 + i * 30, h: 10.0, text: t} end)
  end

  defp painting(page),
    do: %Image{key: "img-#{page}", page: page, width: 1260, height: 1650, role: "art"}

  test "divinité : son nom vient de la ligne au-dessus ou de la section « Jouer X »" do
    lines =
      block(10, "DEESSE DE LA MUSIQUE", ["Elle est encore pétrie de honte", "KYRAH,"]) ++
        block(12, "DEESSE DE LA SAGESSE", ["JOUER VALLUS", "Vaniteuse. Vallus aime son reflet."])

    names = Analyzer.analyze(lines, []) |> Map.fetch!("statblocks") |> Enum.map(& &1["name"])

    assert names == ["Kyrah, déesse de la musique", "Vallus, déesse de la sagesse"]
  end

  test "peinture en vis-à-vis : celle qui fait face à la fiche, pas celle de la voisine" do
    # Pages imprimées = page du PDF - 1. Le serpent de mer (p. 15) fait face à
    # sa peinture (p. 16) ; le cerbère (p. 17) à la sienne (p. 18).
    lines = block(15, "SERPENT DE MER") ++ block(17, "CERBÈRE")
    images = [painting(16), painting(18)]

    portraits =
      Analyzer.analyze(lines, images, page_offset: 1)
      |> Map.fetch!("statblocks")
      |> Map.new(&{&1["name"], &1["image"]})

    assert portraits == %{"Serpent de mer" => "img-16", "Cerbère" => "img-18"}
  end
end
