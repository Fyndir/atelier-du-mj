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

  # Légende manuscrite posée sur l'illustration (lettres plus grandes que le texte).
  defp caption(page, text),
    do: %Line{page: page, x: 100, y: 700, h: 30.0, text: text, x1: 400}

  defp vignette(page),
    do: %Image{
      key: "img-#{page}",
      page: page,
      width: 600,
      height: 600,
      role: "art",
      box: %{"x" => 0, "y" => 0, "x1" => 800, "y1" => 800}
    }

  defp item_page(page, name, kind) do
    [
      {25, "TRÉSORS"},
      {10, name},
      {10, kind},
      {10, "Un objet du livre, transmis de héros en héros."}
    ]
    |> Enum.with_index()
    |> Enum.map(fn {{h, t}, i} ->
      %Line{page: page, x: 50, y: 1000 + i * 30, h: h * 1.0, text: t}
    end)
  end

  test "objet : l'illustration légendée à son nom, même loin de sa fiche" do
    # La corne est dessinée p. 2 (légende mal lue), sa fiche est p. 9.
    lines =
      [%Line{page: 2, x: 50, y: 1000, h: 10.0, text: "Les héros trouvent une corne."}] ++
        [caption(2, "Corne de Babmylria")] ++
        item_page(9, "CORNE DE BALMYTRIA", "Objet merveilleux, légendaire")

    a = Analyzer.analyze(lines, [vignette(2)])
    images = Map.new(a["items"], &{&1["name"], &1["image"]})

    assert images["CORNE DE BALMYTRIA"] == "img-2"
  end

  test "portrait légendé au nom d'une autre fiche : jamais pris pour celle de la page" do
    # Page 3 : la fiche de Versi et un portrait légendé « Le roi Acasle » (Acaste).
    lines =
      block(3, "VERSI L'ORACLE") ++
        [caption(3, "Le roi Acasle")] ++ block(7, "ACASTE, ROI DE MYTROS")

    portraits =
      Analyzer.analyze(lines, [vignette(3)])
      |> Map.fetch!("statblocks")
      |> Map.new(&{&1["name"], &1["image"]})

    assert portraits["Acaste, roi de mytros"] == "img-3"
    assert portraits["Versi l'oracle"] == nil
  end

  test "légende qui ne nomme pas la fiche (« Seigneur Loup ») : pas d'appariement" do
    lines = block(3, "SEIGNEUR DES FANTÔMES") ++ [caption(5, "Seigneur Loup")]

    portraits =
      Analyzer.analyze(lines, [vignette(5)])
      |> Map.fetch!("statblocks")
      |> Map.new(&{&1["name"], &1["image"]})

    assert portraits["Seigneur des fantômes"] == nil
  end
end
