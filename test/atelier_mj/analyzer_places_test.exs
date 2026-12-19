defmodule AtelierMj.AnalyzerPlacesTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Campaigns.Analyzer
  alias AtelierMj.Campaigns.PdfExtractor.Line

  defp lines(book) do
    book
    |> Enum.with_index()
    |> Enum.map(fn {{page, h, text}, i} ->
      %Line{page: page, x: 100, y: i * 40, h: h * 1.0, text: text}
    end)
  end

  # La carte du périple numérote les îles ; chacune est décrite plus loin sous
  # son grand titre, sans lieux numérotés.
  @book [
    {1, 40, "LE PÉRIPLE"},
    {1, 10, "Le navire parcourt le golfe pendant des semaines."},
    {1, 43, "POINTS D'INTÉRÊT"},
    {1, 13, "1. ÎLE INDIGO"},
    {1, 10, "Une île couverte de forêts."},
    {1, 13, "2. AIRE DU ROC"},
    {1, 10, "Un rocher battu par les vents."},
    {3, 43, "L'ÎLE INDIGO"},
    {3, 10, "L'île abrite plusieurs tribus de barbares."},
    {3, 20, "TRIBU DU REQUIN"},
    {3, 10, "La tribu du requin vit sur la côte nord."},
    {3, 20, "TRIBU DU DAUPHIN"},
    {3, 10, "La tribu du dauphin pêche dans le lagon."},
    {3, 20, "PEUVENT EN TÉMOIGNER:"},
    {4, 10, "Les tribus se retrouvent chaque printemps."},
    {6, 38, "L’AIRE DU ROC"},
    {6, 10, "L'île rocheuse est le nid d'un couple de rocs."},
    {6, 20, "LE NID DES ROCS"},
    {6, 10, "Le nid est fait de mâts de navires."}
  ]

  test "lieux de la carte décrits sous leur titre : un donjon chacun, avec la carte de l'île" do
    images = [
      %{key: "img-perip", page: 1, width: 1100, height: 1500, role: "map"},
      # Carte d'île (légende gravée) rangée parmi les illustrations.
      %{key: "img-indigo", page: 4, width: 1080, height: 720, role: "art"},
      %{key: "img-roc", page: 6, width: 1170, height: 780, role: "art"}
    ]

    a = Analyzer.analyze(lines(@book), images)
    by_name = Map.new(a["dungeons"], &{&1["name"], &1})

    assert %{"levels" => [indigo]} = by_name["L'île indigo"]
    assert indigo["map"] == "img-indigo"

    assert Enum.map(indigo["events"], &"#{&1["code"]}. #{&1["name"]}") ==
             ["1. Tribu du requin", "2. Tribu du dauphin"]

    assert %{"levels" => [roc]} = by_name["L'aire du roc"]
    assert roc["map"] == "img-roc"
    assert Enum.map(roc["events"], & &1["name"]) == ["Le nid des rocs"]

    # Les cartes des îles parmi les cartes d'ensemble, à leur nom.
    overviews = Map.new(a["overviews"], &{&1["image"], &1["name"]})
    assert overviews["img-indigo"] == "L'île indigo"
    assert overviews["img-roc"] == "L'aire du roc"
  end

  # L'île de Feu a ses lieux codés (V1…) ; l'île Indigo la précède dans le même
  # chapitre, sous un titre plus grand que le sien (comme dans le livre).
  @neighbours [
    {1, 40, "LE PÉRIPLE"},
    {1, 20, "Le navire parcourt le golfe pendant des semaines."},
    {1, 43, "POINTS D'INTÉRÊT"},
    {1, 26, "1. ÎLE INDIGO"},
    {1, 20, "Une île couverte de forêts."},
    {1, 26, "2. ÎLE DE FEU"},
    {1, 20, "Un volcan fumant."},
    {3, 43, "L'ÎLE INDIGO"},
    {3, 20, "L'île abrite plusieurs tribus de barbares."},
    {3, 26, "TRIBU DU REQUIN"},
    {3, 20, "Les héros sont attaqués par huit gobelins sur la plage."},
    {5, 38, "ÎLE DE FEU"},
    {5, 20, "Le volcan domine l'île, gardé par deux ogres."},
    {6, 26, "V1. ENTRÉE PRINCIPALE"},
    {6, 20, "Deux ogres montent la garde devant la porte."},
    {6, 26, "V2. LES ÉCURIES"},
    {6, 20, "Les stalles sont vides."},
    {7, 26, "V3. SALLE DU TRÔNE"},
    {7, 20, "Le trône est taillé dans l'obsidienne."}
  ]

  test "un donjon commence à son grand titre : pas les créatures de l'île d'avant" do
    images = [
      %{key: "img-perip", page: 1, width: 1100, height: 1500, role: "map"},
      %{key: "img-indigo", page: 3, width: 1080, height: 720, role: "art"},
      %{key: "img-feu", page: 6, width: 1140, height: 1500, role: "map", title: "ÎLE DE FEU"}
    ]

    a =
      Analyzer.analyze(lines(@neighbours), images,
        creature_names: ["Gobelin", "Ogre"],
        outline: [%{title: "Le périple", page: 1}, %{title: "Les îles", page: 3}]
      )

    creatures = fn d -> for l <- d["levels"], c <- l["creatures"], do: c["name"] end

    feu = Enum.find(a["dungeons"], &(&1["name"] =~ ~r/feu/i))
    assert feu["pages"] == [5, 7]
    assert Enum.map(creatures.(feu), &String.downcase/1) == ["ogre"]

    indigo = Enum.find(a["dungeons"], &(&1["name"] =~ ~r/indigo/i))
    assert Enum.map(creatures.(indigo), &String.downcase/1) |> Enum.any?(&(&1 =~ "gobelin"))
  end
end
