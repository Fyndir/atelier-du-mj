defmodule AtelierMj.AnalyzerMapsTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Campaigns.Analyzer
  alias AtelierMj.Campaigns.PdfExtractor.Line

  defp lines(book) do
    book
    |> Enum.with_index()
    |> Enum.map(fn
      # Ligne posée à la hauteur de la précédente (titre sur deux colonnes).
      {{page, h, x, text, :same_row}, i} ->
        %Line{page: page, x: x, y: (i - 1) * 40, h: h * 1.0, text: text}

      {{page, h, x, text}, i} ->
        %Line{page: page, x: x, y: i * 40, h: h * 1.0, text: text}
    end)
  end

  defp map(page, attrs) do
    Map.merge(
      %{key: "img-#{page}", page: page, width: 1100, height: 1500, role: "map", zone: nil},
      attrs
    )
  end

  # Un donjon coupé par de grands titres (« POINTS D'INTÉRÊT », « LES CAVES »)
  # que l'analyse prenait pour des chapitres ; son titre de section est sur
  # deux colonnes (« LE TEMPLE » | « DE VORN »).
  @temple [
    {1, 25, 100, "LE GRAND LIVRE"},
    {1, 10, 100, "Le temple de Vorn est ancien. Le culte de Vorn y prie."},
    {1, 10, 100, "Les fidèles honorent Vorn chaque jour."},
    {1, 13, 100, "LE TEMPLE"},
    {1, 13, 400, "DE VORN", :same_row},
    {1, 10, 100, "Le temple domine la vallée."},
    {2, 25, 100, "POINTS D'INTÉRÊT"},
    {2, 13, 100, "A1. Entrée"},
    {2, 10, 100, "Une grande porte."},
    {2, 13, 100, "A2. Hall"},
    {2, 10, 100, "Un hall vide."},
    {3, 25, 100, "LES CAVES"},
    {3, 13, 100, "A3. Cave"},
    {3, 10, 100, "Une cave humide."},
    {3, 13, 100, "A4. Crypte"},
    {3, 10, 100, "Une crypte froide."},
    {3, 10, 100, "Fin du donjon."}
  ]

  test "un donjon par zone, nommé d'après le titre de son plan" do
    images = [
      # Titre mal lu par l'OCR : complété par le titre de section du livre.
      map(2, %{zone: "A", title: "LE TEMPLE) DE VO", subtitle: "Rez-de-chaussée"}),
      map(3, %{})
    ]

    assert [dungeon] = Analyzer.analyze(lines(@temple), images)["dungeons"]
    assert dungeon["name"] == "Le temple de Vorn"

    assert [
             %{
               "name" => "Rez-de-chaussée",
               "map" => "img-2",
               "locations" => ["A1. Entrée", "A2. Hall"]
             },
             %{
               "name" => "Le temple de Vorn — niveau 2",
               "map" => "img-3",
               "locations" => ["A3. Cave", "A4. Crypte"]
             }
           ] = dungeon["levels"]
  end

  test "sans titre de section, la tournure du texte autour du nom propre" do
    book = [
      {1, 25, 100, "ARRIVÉE"},
      {1, 10, 100, "Les héros entrent dans la cité d'Orlan au matin."},
      {1, 10, 100, "La cité d'Orlan est bâtie sur un rocher, près d'Orlan."},
      {1, 10, 100, "Toute la ville vit de la pêche. Les gens d'Orlan pêchent."},
      {1, 10, 100, "On marche vers Orlan, le roi aime Orlan et protège Orlan."},
      {1, 13, 100, "B1. Porte"},
      {1, 10, 100, "Une porte."},
      {1, 13, 100, "B2. Marché"},
      {1, 10, 100, "Un marché."},
      {1, 13, 100, "B3. Port"},
      {1, 10, 100, "Un port."}
    ]

    images = [map(1, %{zone: "B", title: "RER D'ORLAN"})]

    assert [%{"name" => "Cité d'Orlan"}] = Analyzer.analyze(lines(book), images)["dungeons"]
  end
end
