defmodule AtelierMj.BookFormatsTest do
  @moduledoc "Livres au format 2014, lus par OCR, et recherche des versions 2024."
  use ExUnit.Case, async: true

  alias AtelierMj.Campaigns.{Analyzer, Ocr}
  alias AtelierMj.Campaigns.PdfExtractor.Line
  alias AtelierMj.Cards.{AideDD, Parser}

  describe "versions 2024 sur AideDD" do
    @index [
      {"Bandit, capitaine", "bandit-capitaine"},
      {"Combattant, vétéran", "combattant-veteran"},
      {"Garde", "garde"},
      {"Noble", "noble"},
      {"Nuée de rats", "nuee-de-rats"},
      {"Prêtre", "pretre"}
    ]

    test "noms à la mode 2014 retrouvés dans l'index 2024" do
      assert AideDD.find_2024("capitaine bandit", @index) == "bandit-capitaine"
      assert AideDD.find_2024("vétéran", @index) == "combattant-veteran"
      assert AideDD.find_2024("gardes", @index) == "garde"
      assert AideDD.find_2024("noble halfelin", @index) == "noble"
      assert AideDD.find_2024("ecclésiastique", @index) == "pretre"
      assert AideDD.find_2024("nuées de rats", @index) == "nuee-de-rats"
      assert AideDD.find_2024("roi Pythor", @index) == nil
    end

    test "la fiche 2024 est ouverte d'après l'index" do
      assert {:ok, %{name: "Bandit, capitaine", source_url: url}} =
               AideDD.lookup_monster("capitaine bandit")

      assert url == "https://www.aidedd.org/monster/fr/bandit-capitaine"
      assert {:error, :not_found} = AideDD.lookup_monster("krakoulibou")
    end
  end

  describe "blocs de stats 2014" do
    test "libellés et tableau de caractéristiques ramenés au format 2024" do
      text = """
      GOLEM DE GRÈS
      Créature artificielle de taille Moyenne, sans alignement
      Classe d'armure 16 (armure naturelle)
      Points de vie 75 (10d8 + 30)
      Vitesse 9 m
      FOR DEX CON INT SAG CHA
      18 (+4) 12 (+1) 16 (+3) 5 (-3) 10 (+0) 1 (-5)
      Immunité contre les dégâts poison, psychique
      Immunité contre les états charmé, empoisonné
      Sens vision dans le noir 18 m, Perception passive 10
      Langues comprend les langues de son créateur
      Dangerosité 4 (1 100 PX)
      ACTIONS
      Coup. Attaque d'arme au corps à corps : +6 au toucher, allonge 1,50 m, une cible. Touché : 13 (2d8 + 4) dégâts contondants.
      """

      parsed = Parser.parse(text, "monster")
      assert parsed.kind == "monster"
      assert parsed.data["ac"] =~ "16"
      assert parsed.data["hp"] =~ "75"
      assert parsed.data["cr"] =~ "4"
      assert parsed.data["abilities"]["for"]["score"] == "18"
      assert parsed.data["abilities"]["cha"]["mod"] =~ "5"
      assert parsed.data["immunities"] =~ "poison"
      assert parsed.data["immunities"] =~ "charmé"

      assert %{"text" => "Coup." <> _} =
               Enum.find(parsed.data["sections"], &(&1["title"] == "Actions"))
    end
  end

  describe "livre lu par OCR" do
    defp line(page, y, h, text), do: %Line{page: page, x: 100, y: y, h: h, text: text}

    test "titres courants, numéros de page et filigrane retirés" do
      lines =
        for p <- 1..4 do
          [
            line(p, 500, 20.0, "Texte de la page #{p}."),
            line(p, 2064, 14.0, "CHAPITRE 2 | LES TROIS TRAVAUX"),
            line(p, 2091, 20.0, "#{40 + p}")
          ]
        end
        |> List.flatten()
        |> Kernel.++([line(4, 2180, 13.0, "Jean Dupont (Order #12345678)")])

      # Pages 1 à 4 du PDF numérotées 41 à 44 dans le livre.
      assert Ocr.page_offset(lines) == -40

      kept = Ocr.drop_running_heads(lines)
      assert Enum.map(kept, & &1.text) |> Enum.all?(&String.starts_with?(&1, ["Texte", "Jean"]))

      # Le filigrane d'achat n'arrive jamais dans l'analyse.
      a = Analyzer.analyze(lines, [])
      refute inspect(a) =~ "Order"
      refute inspect(a) =~ "Dupont"
    end

    test "zones d'un chapitre (E1…, F1…) : un donjon chacune, avec son plan" do
      body = for i <- 1..30, do: {"Le texte courant du chapitre continue ici, ligne #{i}.", 20.0}

      page = fn p, extra ->
        Enum.with_index(extra ++ body, fn {t, h}, i -> line(p, 100 + i * 40, h, t) end)
      end

      lines =
        page.(10, [{"LA CITÉ D'ESTORIA", 30.0}, {"E1. AMPHITHÉÂTRE PUBLIC", 26.0}]) ++
          page.(11, [{"E2. PORTE NORD", 26.0}, {"Deux gardes (gardes LN) veillent.", 20.0}]) ++
          page.(12, [{"E3. PORTE SUD", 26.0}]) ++
          page.(13, [
            {"LES MINES DE MITHRAL", 30.0},
            {"F1. PASSAGE SECRET", 26.0},
            {"F2. EMBRANCHEMENT", 26.0}
          ]) ++
          page.(14, [{"FS. LA TANIÈRE", 26.0}, {"Un vétéran (vétéran NB) attend.", 20.0}])

      images = [
        %{key: "img-012-001", page: 12, width: 1100, height: 1500, role: "map", zone: "E"},
        %{key: "img-015-001", page: 15, width: 1100, height: 1500, role: "map", zone: "F"}
      ]

      a =
        Analyzer.analyze(lines, images,
          outline: [%{title: "Chapitre 2 : Les trois travaux", page: 10}]
        )

      assert [estoria, mines] = a["dungeons"]
      assert estoria["name"] == "La cité d'estoria"
      assert mines["name"] == "Les mines de mithral"

      assert [%{"map" => "img-012-001", "creatures" => [%{"name" => "garde", "count" => 2}]}] =
               estoria["levels"]

      assert [
               %{
                 "map" => "img-015-001",
                 "locations" => locs,
                 "creatures" => [%{"name" => "vétéran"}]
               }
             ] = mines["levels"]

      # « FS. » est lu « F5. » (5 pris pour un S par l'OCR).
      assert "F5. La tanière" in locs
    end
  end

  test "fiche de PNJ 2014 : équipement spécial, sorts innés, phrase coupée avant « DD »" do
    text = """
    VERSI L'ORACLE
    Fée (nymphe) de taille M, chaotique neutre
    Classe d'armure 12
    Points de vie 60 (8d8 + 24)
    Vitesse 9 m, nage9m
    FOR DEX CON INT SAG CHA
    8(-1) 14(+2) 16(+3) 12(+1) 14(+2) 24(+7)
    Compétences Perception +5, Persuasion +13
    Sens vision dans le noir 18 m, Perception passive 15
    Langues commun, elfe, sylvain
    Dangerosité 6 (2 300 PX)
    Équipement spécial. Versi porte une robe aux étoiles qui
    lui confère +1 à tous ses jets de sauvegarde.
    Beauté féerique. Versi peut forcer une créature à effectuer un jet de sauvegarde de Sagesse
    DD 15. Si le jet échoue, la créature est aveuglée.
    Incantation innée. Elle peut lancer les sorts suivants :
    À volonté : druidisme, pas brumeux
    1/jour chacun : prémonition
    Résistance à la magie. Versi est avantagée lors des jets de \\
    sauvegarde contre les sorts.
    ACTIONS
    Dague. Attaque d'arme au corps à corps : +5 pour toucher.
    """

    %{data: data} = Parser.parse(text, "monster")
    assert data["gear"] == ""
    assert data["speed"] == "9 m, nage 9 m"
    assert data["senses"] =~ "Perception passive 15"
    assert data["languages"] == "commun, elfe, sylvain"

    [traits, actions] = data["sections"]
    assert actions["text"] =~ "Dague."

    assert String.split(traits["text"], "\n") == [
             "Équipement spécial. Versi porte une robe aux étoiles qui lui confère +1 à tous ses jets de sauvegarde.",
             "Beauté féerique. Versi peut forcer une créature à effectuer un jet de sauvegarde de Sagesse DD 15. Si le jet échoue, la créature est aveuglée.",
             "Incantation innée. Elle peut lancer les sorts suivants :",
             "À volonté : druidisme, pas brumeux",
             "1/jour chacun : prémonition",
             "Résistance à la magie. Versi est avantagée lors des jets de sauvegarde contre les sorts."
           ]
  end

  test "page anti-robot ou sans statistiques : pas une fiche" do
    assert {:error, :unavailable} =
             AideDD.import("https://www.aidedd.org/monster/fr/verification")

    assert {:error, _} = AideDD.import("https://www.aidedd.org/monster/fr/vide")

    assert {:ok, %{name: name}} =
             AideDD.import("https://www.aidedd.org/monster/fr/rodeur-des-tourbieres")

    assert name != ""
  end
end
