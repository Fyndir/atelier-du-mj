defmodule AtelierMj.AnalyzerEventsTest do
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

  # Introduction (« LE TEMPLE ») puis « POINTS D'INTÉRÊT » : un seul donjon ;
  # chaque lieu numéroté devient une carte de point d'intérêt.
  @temple [
    {1, 25, "LE TEMPLE DE VORN"},
    {1, 10, "Depuis deux semaines, Versi (cf. appendices) est piégée."},
    {1, 10, "Il a ordonné à la guenaude Héléka de venir."},
    {2, 25, "POINTS D'INTÉRÊT"},
    {2, 13, "A1. Geysers bouillonnants"},
    {2, 10, "Le temple est situé dans un gouffre."},
    {2, 10, "Les jets de vapeur brûlante s'échappent des fissures."},
    {2, 12, "SBIRES D'HÉLÉKA"},
    {2, 10, "Quatre méphites de vapeur sont tapis dans le gouffre."},
    {2, 13, "A2. Le portique"},
    {2, 10, "Au milieu se tient un mimique fidèle à Héléka."},
    {2, 10, "Deux méphites de vapeur gardent la porte, deux méphites de vapeur aussi."},
    {2, 10, "TEMPLE DE"},
    {2, 10, "VORN"},
    {2, 10, "1 carré = 1,5 m"},
    {2, 10, "Gouffre"},
    {2, 10, "(Zone A)"},
    {2, 10, "Vous avez tué le sanglier corrompu."},
    {2, 10, "Trésor. Une perle qui vaut 100 po."},
    {2, 13, "A3. Grotte"},
    {2, 10, "Une grotte humide où Héléka fait souffrir Versi."},
    {2, 10, "Une guenaude aquatique dénommée Héléka garde Versi."},
    {3, 25, "APPENDICE D : DRAMATIS PERSONAE"},
    {3, 18, "VERSI L'ORACLE"},
    {3, 10, "Fée de taille M, neutre bonne"},
    {3, 10, "Classe d'armure 15"},
    {3, 10, "Points de vie 99 (18d8 + 18)"},
    {3, 10, "Vitesse 9 m"}
  ]

  @names ["Méphite vaporeux", "Mimique", "Sanglier", "Guenaude marine"]

  setup do
    images = [%{key: "img-2", page: 2, width: 1100, height: 1500, role: "map", zone: "A"}]
    analysis = Analyzer.analyze(lines(@temple), images, creature_names: @names)
    [dungeon] = analysis["dungeons"]
    %{analysis: analysis, dungeon: dungeon}
  end

  test "une carte de point d'intérêt par lieu, avec son texte en paragraphes", %{dungeon: d} do
    events = Enum.flat_map(d["levels"], & &1["events"])

    assert Enum.map(events, &{&1["marker"], &1["code"], &1["name"]}) == [
             {"1", "A1", "Geysers bouillonnants"},
             {"2", "A2", "Le portique"},
             {"3", "A3", "Grotte"}
           ]

    [a1, a2, _] = events

    assert a1["text"] ==
             "Le temple est situé dans un gouffre. Les jets de vapeur brûlante s'échappent des fissures.\n" <>
               "Sbires d'héléka\n" <>
               "Quatre méphites de vapeur sont tapis dans le gouffre."

    # La légende du plan lue au milieu du texte est écartée.
    refute a2["text"] =~ "carré"
    refute a2["text"] =~ "Zone A"
    assert a2["text"] =~ "\nTrésor. Une perle qui vaut 100 po."
  end

  test "créatures citées sans renvoi et PNJ de l'introduction", %{dungeon: d, analysis: a} do
    creatures = Enum.flat_map(d["levels"], & &1["creatures"])
    by_name = Map.new(creatures, &{&1["name"], &1})

    # « Quatre méphites de vapeur » : nom 2014 → monstre AideDD 2024.
    # Comptés lieu par lieu puis additionnés : 4 en A1, 2 en A2 (le plus grand
    # nombre cité dans un même lieu, pas 2 + 2).
    assert by_name["Méphite vaporeux"]["count"] == 6

    assert by_name["Méphite vaporeux"]["locations"] == [
             %{"location" => "A1. Geysers bouillonnants", "count" => 4},
             %{"location" => "A2. Le portique", "count" => 2}
           ]

    assert by_name["Mimique"]["count"] == 1
    # « le sanglier corrompu » : simple rappel, pas une créature présente.
    refute Map.has_key?(by_name, "Sanglier")

    # Versi, citée dans l'introduction, a sa fiche dans le Dramatis personae.
    versi = Enum.find(a["statblocks"], &(&1["name"] =~ ~r/versi/i))
    assert versi["kind"] == "npc" and versi["book"]
    # Citée dans l'introduction, elle est placée dans le lieu qui parle le plus
    # d'elle : la grotte.
    assert %{"location" => "A3. Grotte", "count" => 1} =
             Enum.find(creatures, &(&1["statblock"] == versi["id"]))

    # « une guenaude aquatique dénommée Héléka » : la guenaude porte son nom,
    # et se trouve en A3 (citée aussi en A2, mais moins).
    assert %{"named" => "Héléka", "location" => "A3. Grotte", "count" => 1} =
             by_name["Guenaude marine"]
  end

  test "créatures nommées « Nom (profil AL) » : une entrée chacune, les autres anonymes" do
    book = [
      {1, 30, "LE FORT DE VORN"},
      {1, 10, "Un temple envahi par la mousse."},
      {2, 25, "A1. LE CERCLE"},
      {2, 10, "Le gnome Herkus (druide CB) est tapi derrière une pierre."},
      {2, 25, "A2. LA CHAMBRE"},
      {2, 10, "Démétria (dryade CM) est ici en compagnie de quatre dryades (dryade CN)."},
      {2, 25, "A3. LA SOURCE"},
      {2, 10, "Le gygan fidèle. Le gygan garde la source."}
    ]

    [d] =
      Analyzer.analyze(lines(book), [], creature_names: ["Dryade", "Druide", "Gygan"])["dungeons"]

    creatures = Enum.flat_map(d["levels"], & &1["creatures"])

    assert %{"name" => "druide", "count" => 1, "location" => "A1. Le cercle"} =
             Enum.find(creatures, &(&1["named"] == "Herkus"))

    assert %{"name" => "dryade", "count" => 1, "location" => "A2. La chambre"} =
             Enum.find(creatures, &(&1["named"] == "Démétria"))

    assert %{"count" => 4} = Enum.find(creatures, &(&1["name"] == "dryade" and !&1["named"]))

    # Intertitre « Le gygan fidèle. » : il est là, même sans nombre.
    assert %{"count" => 1, "location" => "A3. La source"} =
             Enum.find(creatures, &(&1["name"] == "Gygan"))
  end

  test "personnage nommé ou titré, restes et doublons du même profil" do
    book = [
      {1, 30, "LE FORT DE VORN"},
      {1, 10, "Une mine envahie par les troglodytes."},
      {2, 25, "A1. LE CERCLE"},
      {2, 10,
       "Le gnome Herkus (druide CB) est tapi ici. Herkus a les caractéristiques d'un druide."},
      {2, 25, "A2. LE HALL"},
      {2, 10,
       "Partout, des squelettes de nains. Parmi les 25 squelettes de nains, l'un porte un anneau."},
      {2, 10, "Trois squelettes se relèvent."},
      {2, 25, "A3. LE TRÔNE"},
      {2, 10, "Les héros rencontrent le roi troglodyte, entouré de quatre troglodytes."}
    ]

    [d] =
      Analyzer.analyze(lines(book), [], creature_names: ["Druide", "Squelette", "Troglodyte"])[
        "dungeons"
      ]

    creatures = Enum.flat_map(d["levels"], & &1["creatures"])

    # « un druide » au même lieu qu'Herkus (druide) : c'est lui.
    assert [%{"named" => "Herkus"}] = Enum.filter(creatures, &(&1["name"] =~ ~r/druide/i))

    # Les squelettes de nains sont des restes ; les trois qui se relèvent restent.
    assert %{"count" => 3} = Enum.find(creatures, &(&1["name"] == "Squelette"))

    # Le roi troglodyte : un PNJ au profil de troglodyte, à part des quatre autres.
    assert %{"count" => 1, "location" => "A3. Le trône"} =
             Enum.find(creatures, &(&1["named"] == "Roi troglodyte"))

    assert %{"count" => 4} =
             Enum.find(creatures, &(&1["name"] == "Troglodyte" and !&1["named"]))
  end

  test "un empyréen cité seul prend la fiche du livre (la plus puissante), pas AideDD" do
    book =
      List.insert_at(
        @temple,
        8,
        {2, 10,
         "Talieus (empyréen LN), un titan aveugle, garde le gouffre avec Chalcia (jeune empyréenne NM)."}
      ) ++
        [
          {4, 25, "APPENDICE E : MONSTRES"},
          {4, 18, "JEUNE EMPYRÉEN"},
          {4, 10, "Céleste (titan) de Très Grande taille, n'importe quel alignement"},
          {4, 10, "Classe d'armure 18 (armure naturelle)"},
          {4, 10, "Points de vie 270 (20d12 + 140)"},
          {4, 10, "Vitesse 15 m, vol 15 m"},
          {4, 10, "Dangerosité 16 (15000 PX)"},
          {5, 18, "ANCIEN EMPYRÉEN"},
          {5, 10, "Céleste (titan) de Très Grande taille, n'importe quel alignement"},
          {5, 10, "Classe d'armure 20 (armure naturelle)"},
          {5, 10, "Points de vie 290 (20d12 + 160)"},
          {5, 10, "Vitesse 15 m, vol 15 m"},
          {5, 10, "Dangerosité 21 (33000 PX)"}
        ]

    images = [%{key: "img-2", page: 2, width: 1100, height: 1500, role: "map", zone: "A"}]
    a = Analyzer.analyze(lines(book), images, creature_names: ["Empyréen" | @names])
    [d] = a["dungeons"]
    creatures = Enum.flat_map(d["levels"], & &1["creatures"])
    ancien = Enum.find(a["statblocks"], &(&1["name"] =~ ~r/ancien/i))

    jeune = Enum.find(a["statblocks"], &(&1["name"] =~ ~r/jeune/i))
    by_sb = creatures |> Enum.map(& &1["statblock"]) |> MapSet.new()
    assert ancien["id"] in by_sb
    assert jeune["id"] in by_sb
    refute Enum.any?(creatures, &(&1["name"] =~ ~r/empyr/i and &1["statblock"] == nil))
    # Sans variante d'âge dans le livre : AideDD.
    assert Enum.find(creatures, &(&1["name"] =~ ~r/mimique/i))["statblock"] == nil
  end

  test "mentions sans fiche exacte : race retirée, mots dans un autre ordre, apposition" do
    book =
      List.insert_at(
        @temple,
        8,
        {2, 10, "Atréus (capitaine tieffelin CN) et Borée (satyre ménestrel NM) veillent."}
      )
      |> List.insert_at(
        9,
        {2, 10, "Il y a aussi Versi, la prisonnière du temple (cf. appendice)."}
      )
      |> List.insert_at(10, {2, 10, "Un garde (vétéran demi-elfe LN) surveille."})
      |> List.insert_at(11, {2, 10, "Une sirène (sirène noble CN) chante."})
      |> Kernel.++([
        {4, 25, "APPENDICE E : MONSTRES"},
        {4, 18, "SOLDAT, CAPITAINE"},
        {4, 10, "Humanoïde (n'importe quelle race) de taille Moyenne, n'importe quel alignement"},
        {4, 10, "Classe d'armure 17"},
        {4, 10, "Points de vie 65 (10d8 + 20)"},
        {4, 10, "Vitesse 9 m"},
        {5, 18, "MÉNESTREL SATYRE"},
        {5, 10, "Fée de taille Moyenne, Chaotique Neutre"},
        {5, 10, "Classe d'armure 15"},
        {5, 10, "Points de vie 38 (7d8 + 7)"},
        {5, 10, "Vitesse 12 m"}
      ])

    images = [%{key: "img-2", page: 2, width: 1100, height: 1500, role: "map", zone: "A"}]
    a = Analyzer.analyze(lines(book), images, creature_names: ["Noble" | @names])
    [d] = a["dungeons"]
    creatures = Enum.flat_map(d["levels"], & &1["creatures"])
    sb = fn re -> Enum.find(a["statblocks"], &(&1["name"] =~ re))["id"] end
    linked = creatures |> Enum.map(& &1["statblock"]) |> MapSet.new()

    assert sb.(~r/capitaine/i) in linked
    assert sb.(~r/satyre/i) in linked
    assert sb.(~r/versi/i) in linked
    refute Enum.any?(creatures, &(&1["name"] =~ ~r/prisonni|tieffelin|demi-elfe/i))
    assert Enum.any?(creatures, &(&1["name"] =~ ~r/^vétéran$/i))
    assert Enum.any?(creatures, &(&1["name"] == "Noble"))
    refute Enum.any?(creatures, &(&1["name"] =~ ~r/sirène noble/i))
  end

  test "profils sans fiche de ce nom : alias, créature métamorphosée, renvoi à l'appendice" do
    book =
      @temple
      |> List.insert_at(8, {2, 10, "Aketa (marchand tieffeline NB) tient boutique."})
      |> List.insert_at(9, {2, 10, "Karpathos (vampire combattant NM) dort ici."})
      |> List.insert_at(10, {2, 10, "Hélios (dragon d’or adulte métamorphosé NM) attend."})
      |> List.insert_at(
        11,
        {2, 10, "Si vous n'avez pas croisé la route de Pholon (cf. appendice), tant pis."}
      )
      |> Kernel.++([{4, 18, "PHOLON LE CENTAURE"}, {4, 10, "Pholon est un centaure (LB)."}])

    images = [%{key: "img-2", page: 2, width: 1100, height: 1500, role: "map", zone: "A"}]

    names = ["Roturier", "Vampire", "Dragon d'or adulte", "Centaure" | @names]
    a = Analyzer.analyze(lines(book), images, creature_names: names)
    [d] = a["dungeons"]
    creatures = Enum.flat_map(d["levels"], & &1["creatures"])
    named = Map.new(creatures, &{&1["named"], &1["name"]})

    assert named["Aketa"] == "Roturier"
    assert named["Karpathos"] == "Vampire"
    assert named["Hélios"] =~ ~r/^dragon d.or adulte$/iu
    assert named["Pholon"] == "Centaure"
    refute Enum.any?(creatures, &(&1["name"] =~ ~r/croisé|métamorphos|combattant|marchand/i))
  end

  test "présentation sous le grand titre : ni le texte d'une illustration ni « ÉVÉNEMENT » ne la coupent" do
    book = [
      {1, 40, "ÎLE DU DRAGON"},
      {1, 10, "Vous approchez d'une île tropicale."},
      {1, 10, "Hexia, un dragon vert adulte, vit ici."},
      # Texte lu en gros dans l'illustration du dragon.
      {1, 45, "dragon vert"},
      {1, 10, "Les elfes de l'île vivent dans la peur."},
      {2, 16, "ÉVÉNEMENT:"},
      {2, 10, "Le dragon chasse les héros."},
      {2, 13, "1. L'ANTRE"},
      {2, 10, "Hexia occupe un bosquet au centre de l'île."},
      {2, 13, "2. LA PLAGE"},
      {2, 10, "Du sable rose."},
      {2, 13, "3. LA GROTTE"},
      {2, 10, "Une grotte humide."}
    ]

    images = []

    a =
      Analyzer.analyze(lines(book), images,
        creature_names: ["Dragon vert, adulte" | @names],
        outline: [%{title: "Chapitre 6 : la mer des Secrets", page: 1}]
      )

    creatures =
      Enum.flat_map(a["dungeons"], &Enum.flat_map(&1["levels"], fn l -> l["creatures"] end))

    assert Enum.any?(creatures, &(&1["named"] == "Hexia" and &1["name"] =~ ~r/dragon vert/i))

    refute Enum.any?(
             a["dungeons"],
             &Enum.any?(&1["levels"], fn l -> l["name"] =~ ~r/^Événement/iu end)
           )
  end

  defp ev(code),
    do: %{
      "code" => code,
      "name" => "Lieu",
      "marker" => String.replace(code, ~r/^\D+/, ""),
      "text" => ""
    }

  test "code mal lu au milieu d'une suite : A10, A1, A12 → A11" do
    codes =
      Analyzer.repair_codes(Enum.map(~w(A9 A10 A1 A12 A3 A14), &ev/1)) |> Enum.map(& &1["code"])

    assert codes == ~w(A9 A10 A11 A12 A13 A14)
    assert Analyzer.repair_codes([ev("A1"), ev("A2")]) |> Enum.map(& &1["code"]) == ~w(A1 A2)
  end

  test "points d'intérêt rangés et posés d'après les numéros des plans" do
    m = fn ns ->
      for {n, i} <- Enum.with_index(ns), do: %{"n" => n, "x" => 0.1 * (i + 1), "y" => 0.5}
    end

    images = [
      %{"key" => "a", "markers" => m.([1, 2])},
      %{"key" => "b", "markers" => m.([2, 3, 4, 6])},
      %{"key" => "c", "markers" => m.([6, 7, 8])}
    ]

    levels = [
      %{"map" => "a", "events" => Enum.map(~w(O1 O2 O3 O4), &ev/1)},
      %{"map" => "b", "events" => Enum.map(~w(O5 O6 O7), &ev/1)},
      %{"map" => "c", "events" => [ev("O8")]}
    ]

    [d] = Analyzer.place_by_markers([%{"levels" => levels}], images)
    codes = for l <- d["levels"], do: Enum.map(l["events"], & &1["code"])
    assert codes == [~w(O1 O2), ~w(O3 O4 O5 O6), ~w(O7 O8)]

    [l1 | _] = d["levels"]
    assert %{"x" => 0.2, "y" => 0.5} = Enum.at(l1["events"], 1)
    # O5 n'est lu sur aucun plan : rangé entre 4 et 6, sans position.
    refute Map.has_key?(Enum.at(Enum.at(d["levels"], 1)["events"], 2), "x")

    # Chaque niveau repart à 1 : on ne mélange pas.
    same = [
      %{"map" => "a", "events" => [ev("1"), ev("2")]},
      %{"map" => "b", "events" => [ev("1"), ev("2")]}
    ]

    [d2] = Analyzer.place_by_markers([%{"levels" => same}], images)
    assert Enum.map(d2["levels"], &length(&1["events"])) == [2, 2]
  end

  test "faux numéros lus sur un plan : les lieux restent, les créatures suivent" do
    m = fn ns ->
      for {n, i} <- Enum.with_index(ns), do: %{"n" => n, "x" => 0.05 * (i + 1), "y" => 0.5}
    end

    # Gouffre lu avec de faux 5, 7, 8 ; la grotte porte 6, 7, 8.
    images = [
      %{"key" => "a", "markers" => m.([1, 2, 3, 4, 5, 7, 8, 11, 15])},
      %{"key" => "b", "markers" => m.([2, 3, 4, 5, 6])},
      %{"key" => "c", "markers" => m.([6, 7, 8])}
    ]

    tapis = %{
      "name" => "Tapis étrangleur",
      "count" => 1,
      "location" => "O7. Lieu",
      "locations" => [%{"location" => "O7. Lieu", "count" => 1}]
    }

    mimique = %{tapis | "name" => "Mimique", "location" => "O6. Lieu", "locations" => []}

    levels = [
      %{"map" => "a", "events" => Enum.map(~w(O1 O2 O3 O4), &ev/1), "creatures" => []},
      %{"map" => "b", "events" => Enum.map(~w(O5 O6 O7), &ev/1), "creatures" => [mimique, tapis]},
      %{"map" => "c", "events" => [ev("O8")], "creatures" => []}
    ]

    [d] = Analyzer.place_by_markers([%{"levels" => levels}], images)
    codes = for l <- d["levels"], do: Enum.map(l["events"], & &1["code"])
    assert codes == [~w(O1 O2 O3 O4), ~w(O5 O6), ~w(O7 O8)]

    names = for l <- d["levels"], do: Enum.map(l["creatures"], & &1["name"])
    assert names == [[], ["Mimique"], ["Tapis étrangleur"]]
  end

  test "lieu dont le point est lu comme une virgule : « Y9, HALL »" do
    book =
      Enum.map(@temple, fn
        {2, 13, "A2. Le portique"} -> {2, 13, "A2, LE PORTIQUE"}
        line -> line
      end)

    [d] = Analyzer.analyze(lines(book), [])["dungeons"]
    codes = for l <- d["levels"], ev <- l["events"], do: ev["code"]
    assert "A2" in codes
  end

  test "créature nommée : dans le lieu qui porte son nom" do
    graxis = %{
      "name" => "Héros minotaure",
      "named" => "Graxis",
      "count" => 1,
      "location" => "X15. La tombe",
      "locations" => []
    }

    d = %{
      "levels" => [
        %{"creatures" => [graxis], "events" => [ev("X15")]},
        %{"creatures" => [], "events" => [%{ev("X21") | "name" => "Tanière de Graxis"}]}
      ]
    }

    [l1, l2] = Analyzer.named_to_lair(d)["levels"]
    assert l1["creatures"] == []

    assert [%{"name" => "Héros minotaure", "location" => "X21. Tanière de Graxis"}] =
             l2["creatures"]
  end

  test "titre gravé sur une carte, lu en morceaux, complété par le livre" do
    book = [
      {1, 25, "LES TERRES"},
      {1, 10, "Thyléa est un continent. Les terres centrales de Thyléa."},
      {1, 10, "Le jour de l'apocalypse viendra sur Thyléa."}
    ]

    w = fn text, x, y, h -> %{"text" => text, "x" => x, "y" => y, "h" => h} end

    images = [
      %{
        key: "img-001-001",
        page: 1,
        width: 1200,
        height: 1500,
        role: "map",
        overview: true,
        title_words: [
          w.("L’Apoc", 440, 1223, 99),
          w.("LYPSE", 690, 1238, 113),
          w.("LES", 100, 200, 30)
        ]
      },
      %{
        key: "img-001-002",
        page: 1,
        width: 1200,
        height: 1500,
        role: "map",
        overview: true,
        title_words: [w.("HYLE", 475, 1223, 137)]
      }
    ]

    names = Analyzer.analyze(lines(book), images)["overviews"] |> Enum.map(& &1["name"])
    assert names == ["L'apocalypse", "Thyléa"]
  end

  test "quantités collectives : couple, deux douzaines, un seul" do
    book =
      Enum.map(@temple, fn
        {2, 10, "Le temple est situé dans un gouffre."} ->
          {2, 10, "Un couple de sangliers et deux douzaines de mimiques gardent le gouffre."}

        {2, 10, "Une grotte humide où Héléka fait souffrir Versi."} ->
          {2, 10, "La grotte est gardée par une seule armure, posée là, et un seul sanglier."}

        line ->
          line
      end)

    [d] =
      Analyzer.analyze(lines(book), [], creature_names: ["Armure animée" | @names])["dungeons"]

    by = Map.new(Enum.flat_map(d["levels"], & &1["creatures"]), &{&1["name"], &1})

    assert %{"count" => 3} = by["Sanglier"]
    assert by["Mimique"]["count"] >= 24
    # « une seule armure » : un objet, pas une armure animée.
    refute by["Armure animée"]
  end

  test "deux titres de lieu lus avec le même code : deux lieux (« AI. » pour A1)" do
    book = [
      {1, 30, "LA CITÉ DE VORN"},
      {1, 10, "Une cité au bord du fleuve, gardée par ses soldats."},
      {1, 10, "A1. Jardins"},
      {1, 10, "A2. Palais"},
      {2, 25, "AI. JARDINS SUSPENDUS"},
      {2, 10, "Des oliviers centenaires poussent sur les terrasses."},
      {2, 25, "A2. LE PALAIS DE LA REINE"},
      {2, 10, "La reine reçoit ses invités dans la grande salle."},
      {2, 25, "A10. L'AUTEL DES VENTS"},
      {2, 10, "Les carillons sonnent sans arrêt sur l'autel."},
      {3, 25, "A1. TEMPLE DE L'ÉPÉE"},
      {3, 10, "Les moines s'entraînent dans la cour du temple."},
      {3, 25, "A12. LE MARCHÉ"},
      {3, 10, "Les marchands vantent leurs olives à grands cris."}
    ]

    [d] = Analyzer.analyze(lines(book), [], creature_names: @names)["dungeons"]
    events = Enum.flat_map(d["levels"], & &1["events"])

    assert Enum.map(events, &{&1["code"], &1["name"]}) == [
             {"A1", "Jardins suspendus"},
             {"A2", "Le palais de la reine"},
             {"A10", "L'autel des vents"},
             {"A11", "Temple de l'épée"},
             {"A12", "Le marché"}
           ]
  end

  test "titres de lieu mal lus : « Bi. », guillemet parasite, sans point, « Eli. »" do
    book = [
      {1, 30, "LA PRISON DE VORN"},
      {1, 10, "Une prison taillée dans un bloc de basalte noir."},
      {2, 25, "Bi. ENTRÉE"},
      {2, 10, "Un couloir étroit mène à la première salle."},
      {2, 25, "B2. HALL D'ENTRÉE"},
      {2, 10, "Des colonnes de basalte soutiennent la voûte."},
      {2, 25, "\"B3. CHAMBRE DES VERS"},
      {2, 10, "Le sol grouille de vers blancs et luisants."},
      {2, 22, "B4 LE TERRIER DES LOUPS"},
      {2, 10, "Des ossements jonchent le sol de la tanière."},
      {3, 25, "B10. LA GRANDE SALLE"},
      {3, 10, "Une salle immense, ouverte sur le ciel nocturne."},
      {3, 25, "Bli. LE ROCHER"},
      {3, 10, "Un rocher se dresse au milieu de la salle."},
      {3, 25, "B12. LA SORTIE"},
      {3, 10, "Une porte de bronze donne sur la mer."}
    ]

    [d] = Analyzer.analyze(lines(book), [], creature_names: @names)["dungeons"]
    codes = for l <- d["levels"], e <- l["events"], do: e["code"]

    assert codes == ~w(B1 B2 B3 B4 B10 B11 B12)
  end

  test "créatures représentées, comparées, avec un adjectif ; noms AideDD 2014" do
    book = [
      {1, 30, "LE FORT DE VORN"},
      {1, 10, "Un fort de bois perché sur un volcan."},
      {2, 25, "A1. LA COUR"},
      {2, 10,
       "Une statue de molosse garde le portail, et quatre hommes-lézards montent la garde."},
      {2, 10, "La bannière montre une pieuvre géante au-dessus des tridents."},
      {2, 25, "A2. LE SANCTUAIRE"},
      {2, 10, "Deux chamans hommes-lézards prient. Une reine lézard les observe."},
      {2, 10, "La statue est un molosse pétrifié qui reprend vie la nuit."},
      {2, 25, "A3. LA CAVERNE"},
      {2, 10, "Une vieille chimère y dort. Les marches sont trop hautes pour un cyclope."},
      {2, 10, "L'automate ressemble à un cyclope de bronze."},
      {2, 10, "Le gardien est plus grand qu'un ogre. Il explique qu'une harpie niche ici."}
    ]

    names =
      ["Molosse", "Pieuvre géante", "Chimère", "Cyclope", "Homme-lézard"] ++
        ["Homme-lézard, chaman", "Roi/reine lézard", "Roc", "Ogre", "Harpie"]

    [d] = Analyzer.analyze(lines(book), [], creature_names: names)["dungeons"]
    by = Map.new(Enum.flat_map(d["levels"], & &1["creatures"]), &{&1["name"], &1})

    assert %{"count" => 4, "location" => "A1. La cour"} = by["Homme-lézard"]
    assert %{"count" => 2, "location" => "A2. Le sanctuaire"} = by["Homme-lézard, chaman"]
    assert %{"count" => 1} = by["Roi/reine lézard"]
    # La statue de A1 est une statue ; celle de A2 est un molosse pétrifié.
    assert %{"count" => 1, "location" => "A2. Le sanctuaire"} = by["Molosse"]
    refute by["Pieuvre géante"]
    assert %{"count" => 1, "location" => "A3. La caverne"} = by["Chimère"]
    refute by["Cyclope"]
    # « plus grand qu'un ogre » compare ; « explique qu'une harpie » la cite.
    refute by["Ogre"]
    assert %{"count" => 1, "location" => "A3. La caverne"} = by["Harpie"]
  end

  test "personnage désigné par son titre : le profil que le texte lui donne, partout" do
    book =
      Enum.flat_map(@temple, fn
        {2, 13, "A1. Geysers bouillonnants"} = l ->
          [l, {2, 10, "Les vaincus sont amenés devant le roi troglodyte."}]

        {2, 13, "A2. Le portique"} = l ->
          [
            l,
            {2, 10, "Le roi troglodyte siège sur un trône primitif."},
            {2, 10, "Quant à lui, c'est un troglodyte brutal qui possède un bandeau."}
          ]

        l ->
          [l]
      end)

    images = [%{key: "img-2", page: 2, width: 1100, height: 1500, role: "map", zone: "A"}]

    a =
      Analyzer.analyze(lines(book), images,
        creature_names: @names ++ ["Troglodyte", "Troglodyte brutal"]
      )

    king =
      for d <- a["dungeons"],
          l <- d["levels"],
          c <- l["creatures"],
          c["named"] == "Roi troglodyte",
          do: c["name"]

    assert king != []
    assert Enum.uniq(king) == ["Troglodyte brutal"]
  end

  test "avancement de l'analyse : étapes croissantes, avec leur message" do
    parent = self()
    images = [%{key: "img-2", page: 2, width: 1100, height: 1500, role: "map", zone: "A"}]

    Analyzer.analyze(lines(@temple), images,
      creature_names: @names,
      on_step: fn f, message -> send(parent, {:step, f, message}) end
    )

    steps = collect_steps([])
    fractions = Enum.map(steps, &elem(&1, 0))

    assert length(steps) >= 5
    assert fractions == Enum.sort(fractions)
    assert Enum.all?(fractions, &(&1 >= 0 and &1 <= 1))
    assert Enum.any?(steps, fn {_, m} -> m =~ "chapitre" end)
  end

  defp collect_steps(acc) do
    receive do
      {:step, f, m} -> collect_steps([{f, m} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  test "personnage présenté avec son profil : il reste là, même cité plus souvent ailleurs" do
    # « Il retient en otage Protéus (acolyte LB) » (A2), puis la suite du
    # chapitre (dans le texte de A3) ne parle que de lui.
    {before, appendix} =
      @temple
      |> List.insert_at(11, {2, 10, "Un soldat retient en otage Protéus (acolyte LB)."})
      |> Enum.split(23)

    book =
      before ++
        [
          {2, 10, "Protéus remercie les héros."},
          {2, 10, "Protéus leur remet une pièce ternie."},
          {2, 10, "Avant le départ, Protéus les bénit."}
        ] ++ appendix

    [d] = Analyzer.analyze(lines(book), [], creature_names: ["Acolyte", "Soldat"])["dungeons"]
    creatures = Enum.flat_map(d["levels"], & &1["creatures"])

    assert %{"location" => "A2. Le portique"} =
             Enum.find(creatures, &(&1["named"] == "Protéus"))
  end

  test "portrait légendé d'un personnage nommé sans fiche (« Héléka »)" do
    book = @temple ++ [{4, 10, "Galerie de portraits."}, {4, 30, "Héléka"}]

    portrait = %{
      key: "img-4",
      page: 4,
      width: 600,
      height: 600,
      role: "art",
      box: %{"x" => 0, "y" => 0, "x1" => 2000, "y1" => 5000}
    }

    a = Analyzer.analyze(lines(book), [portrait], creature_names: @names)
    assert a["portraits"] == %{"Héléka" => "img-4"}
  end

  test "portrait dont seule la seconde lecture voit la légende, déformée" do
    portrait = fn key, page, readings ->
      %{key: key, page: page, width: 600, height: 600, role: "art", readings: readings}
    end

    images = [
      portrait.("img-4", 4, ["Ps", "Hèlèka lz", "Fr —"]),
      # Le nom au milieu d'un bout de texte du livre : pas une légende.
      portrait.("img-5", 5, ["salle où Héléka attend", "de Héléka"])
    ]

    book = @temple ++ [{4, 10, "Galerie de portraits."}, {5, 10, "La suite."}]
    a = Analyzer.analyze(lines(book), images, creature_names: @names)
    assert a["portraits"] == %{"Héléka" => "img-4"}
    refute Enum.any?(a["images"], &Map.has_key?(&1, "readings"))

    # Trop loin du nom, et le texte voisin ne parle pas de lui.
    loin = [portrait.("img-40", 40, ["Melka"])]
    assert Analyzer.analyze(lines(book), loin, creature_names: @names)["portraits"] == %{}
  end
end
