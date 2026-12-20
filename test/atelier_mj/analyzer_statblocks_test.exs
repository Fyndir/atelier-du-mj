defmodule AtelierMj.AnalyzerStatblocksTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Campaigns.Analyzer
  alias AtelierMj.Campaigns.PdfExtractor.Line
  alias AtelierMj.Cards.Parser

  # Page lue par OCR : un bloc de stats en encadré sur deux colonnes. Sa suite
  # (colonne de droite) est sous un encart d'histoire qui n'en fait pas partie.
  # Les valeurs « 7 (-2) » et certaines phrases sortent un peu plus hautes que
  # le texte : elles ne doivent pas couper le bloc.
  @left [
    {25, "ANNEXE B"},
    {10, "Les personnages de l'annexe sont décrits ci-dessous."},
    {14, "ESTOR ARKELANDER"},
    {10, "Mort-vivant de taille M, neutre mauvais"},
    {10, "Classe d'armure 14"},
    {10, "Points de vie 64 (10d8 + 20)"},
    {10, "Vitesse O m, vol 12 m (peut planer)"},
    {10, "FOR"},
    {12, "7 (-2)"},
    {10, "DEX"},
    {12, "18 (+4)"},
    {10, "CON"},
    {12, "14 (+2)"},
    {10, "INT"},
    {12, "13 (+1)"},
    {10, "SAG"},
    {12, "15 (+2)"},
    {10, "CHA"},
    {12, "18 (+4)"},
    {10, "Résistances (dégâts) acide, feu, foudre; contondants,"},
    {10, "perforants et tranchants venant d'armes non magiques"},
    {10, "Langues commun, draconique"},
    {10, "Dangerosité 5 (1 800 PX)"},
    {12, "Déplacement intangible. Estor peut se déplacer à travers"},
    {10, "d'autres créatures et d'autres objets."},
    {12, "ACTIONS"},
    {10, "Lance fantomatique. Attaque d'arme au corps à corps :"},
    {10, "+8 pour toucher, allonge 1,5 m, une cible."}
  ]

  @right [
    {14, "JOUER TAURUS"},
    {10, "Taurus tient toujours sa parole."},
    {14, "ESTOR ARKELANDER"},
    {10, "Estor est le capitaine du vaisseau fantôme."},
    {:block, "Possession (recharge 6). Un humanoïde qu'Estor voit doit"},
    {10, "réussir un jet de sauvegarde de Charisme DD 15."},
    {10, "Visage terrifiant. Les créatures qui le voient sont terrorisées."}
  ]

  defp page_lines do
    left =
      @left
      |> Enum.with_index()
      |> Enum.map(fn {{h, text}, i} ->
        %Line{page: 1, x: 50, y: 40 + i * 30, h: h * 1.0, text: text}
      end)

    block_y = Enum.find(left, &(&1.text == "ESTOR ARKELANDER")).y

    right =
      @right
      |> Enum.with_index()
      |> Enum.map(fn
        {{:block, text}, _i} -> %Line{page: 1, x: 500, y: block_y, h: 10.0, text: text}
        {{h, text}, i} -> %Line{page: 1, x: 500, y: i * 20, h: h * 1.0, text: text}
      end)

    # Ordre de lecture : colonne de gauche, puis de droite (suite du bloc en dernier).
    {before, block} = Enum.split_with(right, &(&1.y < block_y))
    block = Enum.with_index(block, fn l, i -> %{l | y: block_y + i * 30} end)
    left ++ before ++ block
  end

  test "bloc complet malgré les lignes hautes et la suite dans la colonne voisine" do
    a = Analyzer.analyze(page_lines(), [])
    [sb] = a["statblocks"]
    assert sb["name"] == "Estor arkelander"
    refute sb["text"] =~ "Taurus"
    refute sb["text"] =~ "capitaine du vaisseau"

    data = Parser.parse(sb["text"], "monster").data
    assert data["abilities"]["for"]["score"] == "7"
    assert data["abilities"]["cha"]["score"] == "18"
    assert data["speed"] =~ "0 m, vol 12 m"
    assert data["resistances"] =~ "perforants et tranchants"
    assert data["languages"] == "commun, draconique"
    assert data["cr"] =~ "5"

    sections = Map.new(data["sections"], &{&1["title"], &1["text"]})
    assert sections["Traits"] =~ "à travers d'autres créatures"
    assert sections["Actions"] =~ "Lance fantomatique"
    assert sections["Actions"] =~ "Possession (recharge 6)"
    assert sections["Actions"] =~ "Visage terrifiant"
  end

  test "portrait d'une fiche : celui de sa page légendée, pas celui de la page d'avant" do
    # Page 1 : une illustration sans fiche. Page 2 : Estor et son portrait.
    # Page 3 : la fiche d'Hector et son portrait, légendé (mal lu) par l'OCR.
    estor = Enum.map(page_lines(), &%{&1 | page: 2})

    hector =
      Enum.map(page_lines(), fn l ->
        %{l | page: 3, text: String.replace(l.text, ~r/ESTOR ARKELANDER|Estor/, "HECTOR LE SAGE")}
      end) ++ [%Line{page: 3, x: 900, y: 1500, h: 10.0, text: "Hecfor le [age"}]

    images =
      for p <- 1..3, do: %{key: "img-00#{p}-001", page: p, width: 400, height: 500}

    a = Analyzer.analyze(estor ++ hector, images)
    portraits = Map.new(a["statblocks"], &{&1["name"], &1["image"]})

    assert portraits["Estor arkelander"] == "img-002-001"
    assert portraits["Hector le sage"] == "img-003-001"
  end

  test "illustration d'un objet reconnue à sa légende, même mal lue" do
    texts = [
      {25, "TRÉSORS"},
      {10, "Les trésors du livre."},
      {10, "TORCHE INEXTINGUIBLE"},
      {10, "Objet merveilleux, peu commun"},
      {10, "Cette torche de bronze ne s'éteint jamais."},
      {10, "XIPHOS DE MASSACRE"},
      {10, "Arme (dague), très rare (harmonisation requise)"},
      {10, "Cette dague de bronze est tachée de rouge."},
      {10, "Aphos de massacre"}
    ]

    lines =
      texts
      |> Enum.with_index()
      |> Enum.map(fn {{h, t}, i} -> %Line{page: 2, x: 50, y: i * 30, h: h * 1.0, text: t} end)

    image = %{key: "img-002-001", page: 2, width: 750, height: 450}
    a = Analyzer.analyze(lines, [image])
    images = Map.new(a["items"], &{&1["name"], &1["image"]})

    assert images["XIPHOS DE MASSACRE"] == "img-002-001"
    assert images["TORCHE INEXTINGUIBLE"] == nil
  end

  # Bestiaire traduit : libellés au singulier (« Compétence », « Langue »), et
  # un encadré « VARIANTE : JEUNE CERBÈRE » qui décrit un second monstre.
  @cerbere [
    {25, "LES SERVITEURS DE LA MORT"},
    {10, "Certains monstres gardent les enfers."},
    {14, "CERBÈRE"},
    {10, "Créature monstrueuse de Très Grande taille, Neutre Mauvais"},
    {10, "Classe d'armure 16 (armure naturelle)"},
    {10, "Points de vie 210 (20d10 + 100)"},
    {10, "Vitesse 15 m"},
    {10, "FOR DEX CON INT SAG CHA"},
    {10, "26(+8) 14(+2) 20(+5) 8(-1) 18(+4) 10(+0)"},
    {10, "Compétence Perception +10"},
    {10, "Sens vision parfaite 18 m, Perception passive 20"},
    {12, "Langue comprend l'abyssal mais ne peut le parler"},
    {10, "Dangerosité 12 (8 400 PX)"},
    {10, "Tricéphale. Le cerbère est avantagé lors des tests."},
    {12, "ACTIONS"},
    {10, "Morsure. Attaque d'arme au corps à corps : +12 pour toucher."},
    {12, "ACTIONS LÉGENDAIRES"},
    {10, "Attaque. Le cerbère effectue une attaque."},
    {10, "Aboiement. Le cerbère aboie. Chaque autre créature située"},
    {10, "à 18 m ou moins de lui est assourdie."},
    {10, "+ Du feu jaillit en une sphère de 4,5 m de rayon."},
    {14, "VARIANTE : JEUNE CERBÈRE"},
    {10, "Les cerbères qui n'ont pas atteint l'âge adulte sont désignés"},
    {10, "sous le terme de jeunes cerbères. Leur ID est de 5 (1 800"},
    {10, "PX) et ils ne peuvent utiliser ni l'action d'aboiement ni les"},
    {10, "actions d'antre. De Grande taille, ils disposent de"},
    {10, "126 (12d10 + 60) points de vie."},
    {14, "VARIANTE : CERBÈRE HURLEUSE"},
    {10, "Les cerbères hurleuses ont les mêmes statistiques, avec les"},
    {10, "ajouts suivants :"},
    {10, "Hurlement. Au prix d'une action bonus, la cerbère hurle."},
    {10, "Flair. La cerbère sent les invisibles."}
  ]

  test "fiche aux libellés singuliers complète, et sa variante en fiche à part" do
    lines =
      @cerbere
      |> Enum.with_index()
      |> Enum.map(fn {{h, t}, i} ->
        %Line{page: 4, x: 50, y: 40 + i * 30, h: h * 1.0, text: t}
      end)

    a = Analyzer.analyze(lines, [])
    sbs = Map.new(a["statblocks"], &{&1["name"], &1})
    assert Map.keys(sbs) |> Enum.sort() == ["Cerbère", "Cerbère hurleuse", "Jeune cerbère"]

    data = Parser.parse(sbs["Cerbère"]["text"], "monster").data
    assert data["cr"] =~ "12"
    assert data["skills"] == "Perception +10"
    assert data["languages"] =~ "abyssal"
    sections = Map.new(data["sections"], &{&1["title"], &1["text"]})
    assert sections["Traits"] =~ "Tricéphale"
    assert sections["Actions"] =~ "Morsure"
    refute sections["Actions"] =~ "jeunes cerbères"

    young = Parser.parse(sbs["Jeune cerbère"]["text"], "monster").data
    assert young["cr"] == "5 (1 800 PX)"
    assert young["hp"] == "126 (12d10 + 60)"
    assert young["meta"] =~ "de Grande taille"
    assert young["ac"] =~ "16"
    young_sections = Map.new(young["sections"], &{&1["title"], &1["text"]})
    # Le texte de l'encadré reste à part : règle de variante, non imprimée.
    refute young_sections["Traits"] =~ "Variante."
    assert sbs["Jeune cerbère"]["variant_rule"] =~ ~r/^Jeune cerbère\. Les cerbères/
    assert young_sections["Actions"] =~ "Morsure"
    assert young_sections["Actions légendaires"] =~ "Attaque."
    refute young_sections["Actions légendaires"] =~ "Aboiement"
    refute young_sections["Actions légendaires"] =~ "Du feu"
    refute sbs["Cerbère"]["text"] =~ "VARIANTE"

    howler = Parser.parse(sbs["Cerbère hurleuse"]["text"], "monster").data
    howler_sections = Map.new(howler["sections"], &{&1["title"], &1["text"]})
    assert howler_sections["Traits"] =~ "Flair."
    assert howler_sections["Actions bonus"] =~ "Hurlement."
    assert howler_sections["Actions légendaires"] =~ "Aboiement"
  end

  test "pluriel en -aux ramené au singulier" do
    assert Analyzer.normalize_name("troglodytes brutaux") ==
             Analyzer.normalize_name("Troglodyte brutal")
  end

  test "fiche sous une citation : le nom est le titre de la section, pas un vers" do
    lines =
      [
        {50, 20, 26, "NÉRÉIDE"},
        {50, 60, 10, "Les néréides sont de splendides fées des océans."},
        {50, 90, 10, "Elles défendent farouchement les récifs."},
        {500, 20, 30, "Mais un chant nouveau retentit;"},
        {500, 60, 30, "- Tiré de la Ballade de la Reine des Néréides"},
        {500, 120, 10, "Fée (nymphe) de taille Moyenne, Chaotique Neutre"},
        {500, 150, 10, "Classe d'armure 13"},
        {500, 180, 10, "Points de vie 78 (12d8 + 24)"},
        {500, 210, 10, "Vitesse 9 m, nage 9 m"},
        {500, 240, 10, "Dangerosité 6 (2300 PX)"}
      ]
      |> Enum.map(fn {x, y, h, text} -> %Line{page: 1, x: x, y: y, h: h * 1.0, text: text} end)

    [sb] = Analyzer.analyze(lines, [])["statblocks"]
    assert sb["name"] == "Néréide"
    assert Parser.parse(sb["text"], "monster").name =~ ~r/^néréide$/iu
  end

  test "deux fiches côte à côte, lignes entrelacées par l'OCR : une colonne chacune" do
    rows = [
      {800, 150, "=: _ SEIGNEUR CENTAURE"},
      {810, 200, "? 4 Créature monstrueuse de Grande taille, Chaotique Neutre"},
      {850, 270, "| Classe d'armure 15"},
      {870, 300, "Points de vie 152 (16d10 + 64)"},
      {150, 440, "HÉROS CENTAURE"},
      {150, 490, "Créature monstrueuse de Grande taille, Chaotique Neutre"},
      {870, 520, "Dangerosité 9 (5000 PX)"},
      {150, 560, "Classe d'armure 14"},
      {150, 590, "Points de vie 57 (6d10 + 24)"},
      {870, 650, "Charge. Si le seigneur centaure se déplace d'au moins 9 m."},
      {150, 860, "Dangerosité 3 (700 PX)"},
      {150, 930, "Charge. Si le centaure se déplace d'au moins 9 m."}
    ]

    lines = Enum.map(rows, fn {x, y, t} -> %Line{page: 1, x: x, y: y, h: 18.0, text: t} end)
    sbs = Analyzer.analyze(lines, [])["statblocks"]
    lord = Enum.find(sbs, &(&1["name"] == "Seigneur centaure"))
    hero = Enum.find(sbs, &(&1["name"] == "Héros centaure"))

    assert lord["text"] =~ "152"
    assert lord["text"] =~ "seigneur centaure se déplace"
    refute lord["text"] =~ "57 (6d10"
    assert hero["text"] =~ "Dangerosité 3"
    refute hero["text"] =~ "seigneur"
  end

  # Deux encadrés l'un sous l'autre, chacun sur deux colonnes : la suite de
  # chaque fiche est en face d'elle, et le texte sous le cadre n'est pas à elle.
  test "encadrés sur deux colonnes, l'un sous l'autre" do
    box = fn name, y ->
      left = [
        {14, name},
        {10, "Céleste de Grande taille, non aligné"},
        {10, "Classe d'armure 15"},
        {10, "Points de vie 50 (5d10 + 23)"},
        {10, "Vitesse 12 m"},
        {10, "FOR DEX CON INT SAG CHA"},
        {10, "20(+5) 14(+2) 18(+4) 10(+0) 14(+2) 14(+2)"},
        {10, "Dangerosité 3 (700 PX)"},
        {10, "Charge. La créature #{name} se déplace d'au moins 6 m vers une cible contre"}
      ]

      right = [
        {10, "laquelle elle réussit une attaque de #{name}, puis la renverse."},
        {10, "ACTIONS"},
        {10, "Coup de #{name}. Attaque d'arme au corps à corps : +8 pour toucher,"},
        {10, "une cible. Touché : 9 (2d4 + 4) dégâts"},
        # Mot isolé, grossi par l'OCR : pas un titre.
        {20, "contondants."}
      ]

      for {x, part} <- [{50, left}, {700, right}], {{h, t}, i} <- Enum.with_index(part) do
        %Line{page: 1, x: x, y: y + i * 30, h: h * 1.0, text: t}
      end
    end

    prose =
      for {t, i} <-
            Enum.with_index(["Les bêtes d'or vivent loin des hommes.", "Nul ne les voit."]) do
        %Line{page: 1, x: 50, y: 1200 + i * 30, h: 10.0, text: t}
      end

    lines = Enum.sort_by(box.("LION", 100) ++ box.("BÉLIER", 700) ++ prose, &{&1.x, &1.y})
    texts = Map.new(Analyzer.analyze(lines, [])["statblocks"], &{&1["name"], &1["text"]})

    for {name, other} <- [{"Lion", "BÉLIER"}, {"Bélier", "LION"}] do
      assert texts[name] =~ "puis la renverse"
      assert texts[name] =~ "2d4 + 4) dégâts\ncontondants."
      refute texts[name] =~ other
      refute texts[name] =~ "loin des hommes"
    end
  end
end
