defmodule AtelierMj.AnalyzerPresenceTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Campaigns.Analyzer
  alias AtelierMj.Campaigns.PdfExtractor.Line

  @names [
    "Androsphinx",
    "Babélien",
    "Centaure",
    "Cerbère",
    "Cerf blanc",
    "Gobelin",
    "Lion",
    "Minotaure",
    "Ogre",
    "Requin géant",
    "Sylvanien"
  ]

  # {page, x, hauteur, texte} ; une ligne tous les 40 points.
  defp analyze(book, images, title) do
    lines =
      book
      |> Enum.with_index()
      |> Enum.map(fn
        {{page, x, h, text}, i} -> %Line{page: page, x: x, y: i * 40, h: h * 1.0, text: text}
        {{page, x, y, h, text}, _} -> %Line{page: page, x: x, y: y, h: h * 1.0, text: text}
      end)

    Analyzer.analyze(lines, images,
      creature_names: @names,
      outline: [%{title: title, page: 1}]
    )
  end

  defp creatures(level),
    do: Map.new(level["creatures"], &{String.downcase(&1["name"]), {&1["count"], &1["location"]}})

  defp map(key, page), do: %{key: key, page: page, width: 1140, height: 1500, role: "map"}

  # Une tour : des étages décrits sous leur titre, avec leur plan mais sans lieu
  # numéroté, puis les étages numérotés.
  @tower [
    {1, 500, 40, "LA TOUR D'AIRAIN"},
    {1, 150, 20, "Elle abrite un cerbère, un requin géant et six babéliens."},
    {1, 150, 20, "Ses troupes en marche comptent douze minotaures."},
    {2, 500, 40, "LE SOUS-SOL"},
    {2, 150, 20, "Les conduits laissent passer une créature de la taille d'un centaure."},
    {2, 150, 20, "Une demi-douzaine de babéliens nichent dans les conduits."},
    {3, 500, 40, "REZ-DE-CHAUSSÉE"},
    {3, 150, 20, "Le bassin est la demeure d'un requin géant."},
    {4, 500, 40, "FORGE"},
    {4, 150, 26, "S1. L'ATELIER"},
    {4, 150, 20, "Deux ogres martèlent le bronze."},
    {4, 150, 26, "S2. LA RÉSERVE"},
    {4, 150, 20, "Un homme de la taille d'un ogre surveille les lingots."},
    {6, 500, 40, "SOMMET"},
    {6, 150, 26, "S3. LE TRÉSOR"},
    {6, 150, 20, "Un cerbère garde la porte, avec un minotaure."},
    {6, 150, 26, "S4. LE TOIT"},
    {6, 150, 20, "Le vent souffle."}
  ]

  describe "étages sans lieu numéroté" do
    setup do
      images = [
        Map.put(map("p2", 2), :title, "LA TOUR D'AIRAIN"),
        map("p3", 3),
        map("p4", 4),
        map("p6", 6)
      ]

      a = analyze(@tower, images, "La tour d'airain")
      [tower] = a["dungeons"]
      %{levels: tower["levels"]}
    end

    test "leurs créatures sont sur leur plan", %{levels: [cellar, ground, forge, top]} do
      assert creatures(cellar) == %{"babélien" => {6, nil}}
      assert creatures(ground) == %{"requin géant" => {1, nil}}
      assert %{"ogre" => {3, _}} = creatures(forge)
      assert %{"cerbère" => {1, "S3. Le trésor"}} = creatures(top)
    end

    test "l'introduction ne les répète pas, sauf une troupe plus nombreuse", ctx do
      forge = ctx.levels |> Enum.at(2) |> creatures()
      refute Map.has_key?(forge, "cerbère")
      refute Map.has_key?(forge, "requin géant")
      refute Map.has_key?(forge, "babélien")
      assert forge["minotaure"] == {12, nil}
    end
  end

  # Une introduction raconte le passé et des effets ; un titre annonce un combat.
  @island [
    {1, 500, 40, "LA CITÉ DU SPHINX"},
    {1, 150, 20, "Il proposa un concours dont le but était de tuer un cerf blanc."},
    {1, 150, 20, "Les seigneurs capturèrent un lion et le tuèrent."},
    {1, 150, 20, "Il possède les caractéristiques d'un sylvanien."},
    {1, 150, 20, "Un gobelin demande son chemin."},
    {2, 150, 26, "A10. LA PORTE"},
    {2, 150, 20, "La porte est fermée."},
    {2, 150, 26, "A1. LE TEMPLE"},
    {2, 150, 20, "Deux ogres prient en silence."},
    {3, 150, 26, "A12. LE GOUFFRE"},
    {3, 150, 20, "Le gouffre est sans fond."},
    {3, 150, 20, "AFFRONTER L'ANDROSPHINX"},
    {3, 150, 20, "Quand il rugit pour la troisième fois, il surgit devant le groupe."},
    {4, 150, 26, "A13. LA SORTIE"},
    {4, 150, 20, "Un escalier remonte."}
  ]

  describe "créatures vraiment là" do
    setup do
      a =
        analyze(
          @island,
          [Map.put(map("p2", 2), :title, "LA CITÉ DU SPHINX")],
          "La cité du sphinx"
        )

      [%{"levels" => [level]}] = a["dungeons"]
      %{level: level, creatures: creatures(level)}
    end

    test "ni récits du passé, ni profils empruntés par un effet", %{creatures: c} do
      assert Map.has_key?(c, "gobelin")
      refute Map.has_key?(c, "cerf blanc")
      refute Map.has_key?(c, "lion")
      refute Map.has_key?(c, "sylvanien")
    end

    test "l'adversaire annoncé par un titre", %{creatures: c} do
      assert c["androsphinx"] == {1, "A12. Le gouffre"}
    end

    test "un code mal lu est réparé pour le lieu et ses créatures", %{level: l, creatures: c} do
      assert Enum.map(l["events"], & &1["code"]) == ["A10", "A11", "A12", "A13"]
      assert c["ogre"] == {2, "A11. Le temple"}
      assert "A11. Le temple" in l["locations"]
    end
  end

  test "la colonne de droite, à côté d'un titre de gauche, garde ses lieux" do
    book = [
      {1, 180, 1184, 44, "LA CITÉ DES RENCONTRES"},
      {1, 180, 1300, 20, "Les rues sont animées."},
      {1, 900, 223, 26, "E1. AMPHITHÉÂTRE PUBLIC"},
      {1, 900, 300, 20, "Un gobelin court à toute allure."},
      {2, 180, 100, 26, "E2. PORTE NORD"},
      {2, 180, 200, 20, "Deux ogres gardent la porte."},
      {2, 180, 300, 26, "E3. PORTE SUD"},
      {2, 180, 400, 20, "La porte est ouverte."}
    ]

    a = analyze(book, [map("p1", 1)], "La cité des rencontres")
    [level] = hd(a["dungeons"])["levels"]
    assert creatures(level)["gobelin"] == {1, "E1. Amphithéâtre public"}
  end
end
