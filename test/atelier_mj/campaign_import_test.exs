defmodule AtelierMj.CampaignImportTest do
  use AtelierMj.DataCase, async: true

  alias AtelierMj.{Campaigns, Cards, Dungeons, Tokens}
  alias AtelierMj.Campaigns.{Analyzer, PdfExtractor}

  @pdf Path.expand("../fixtures/campagne-test.pdf", __DIR__)

  @moduletag :poppler

  test "analyse du livre de test : donjons, niveaux, plans, créatures, fiches, objets" do
    {:ok, lines} = PdfExtractor.lines(@pdf)
    dir = Path.join(System.tmp_dir!(), "pdfimg-#{System.unique_integer([:positive])}")
    {:ok, images} = PdfExtractor.images(@pdf, dir)
    a = Analyzer.analyze(lines, images)

    assert a["title"] == "La Lanterne des Brumes"
    assert [crypt, tower] = a["dungeons"]
    assert crypt["name"] == "La Crypte des Tisserands"

    assert [
             %{
               "map" => "img-003-000",
               "locations" => ["C1. Entrée", "C2. Ossuaire", "C3. Salle des métiers"]
             }
           ] =
             crypt["levels"]

    creatures = Map.new(hd(crypt["levels"])["creatures"], &{&1["name"], &1})
    assert creatures["squelette"]["count"] == 4
    assert creatures["nuée de rats"]["count"] == 2
    assert creatures["Tisserande spectrale"]["statblock"]

    assert Enum.map(tower["levels"], & &1["name"]) == ["Rez-de-chaussée", "Étage"]
    assert Enum.map(tower["levels"], & &1["map"]) == ["img-005-002", nil]
    [ground, upper] = tower["levels"]
    gobelours = Enum.find(ground["creatures"], &(&1["name"] == "gobelours des brumes"))
    assert gobelours["count"] == 2
    # Bloc de stats de l'annexe rattaché à la créature citée.
    assert gobelours["statblock"]
    assert [%{"name" => "krakoulibou", "statblock" => nil}] = upper["creatures"]

    names = Enum.map(a["statblocks"], &{&1["name"], &1["kind"]})

    assert names == [
             {"Odile Varenne", "npc"},
             {"Tisserande spectrale", "monster"},
             {"Gobelours des brumes", "monster"}
           ]

    tisserande = Enum.at(a["statblocks"], 1)
    assert tisserande["image"] == "img-004-001"

    assert Enum.map(a["items"], & &1["name"]) == [
             "Lanterne des brumes",
             "Fuseau d'argent",
             "Anneau des corbeaux"
           ]

    assert a["loose"] == %{"statblocks" => ["sb1"], "items" => ["it1"]}

    # Ce que le livre dit d'Odile, avec sa page (sa fiche n'en fait pas partie).
    odile = Enum.find(a["statblocks"], &(&1["name"] == "Odile Varenne"))
    refute Map.has_key?(odile, "line_indexes")
    assert [%{"page" => page, "text" => text}] = a["notes"][odile["id"]]
    assert is_integer(page)
    assert text =~ "La maire du village, Odile Varenne, cherche des aventuriers"
    refute text =~ "Humanoïde"
  end

  test "import complet : analyse puis génération de la campagne" do
    user = user_fixture()
    {:ok, import} = Campaigns.create_import(user, @pdf, "campagne-test.pdf")
    import = Campaigns.get_import(user, import.id)
    assert import.status == "ready"
    assert length(import.analysis["dungeons"]) == 2

    {:ok, _} =
      Campaigns.generate(user, import, %{
        "name" => "Brumes",
        "dungeons" => ["d1", "d2"],
        "loose" => true
      })

    import = Campaigns.get_import(user, import.id)
    assert import.status == "generated"

    campaign = Campaigns.get_campaign(user, import.campaign_id)
    assert campaign.name == "Brumes"
    # Couverture du livre gardée pour la boîte (bande du filigrane retirée).
    assert {:ok, cover} = AtelierMj.Storage.absolute_path(campaign.cover_path)
    assert {:ok, %{height: h}} = AtelierMj.ImageInfo.read(cover)
    assert h < 1169

    assert Enum.map(campaign.dungeons, & &1.name) == [
             "La Crypte des Tisserands",
             "La Tour Effondrée"
           ]

    # Fiches hors donjon : Odile (PNJ) et la Lanterne (objet).
    assert campaign |> then(&Campaigns.campaign_cards(user, &1)) |> Enum.map(&{&1.name, &1.kind}) ==
             [{"Odile Varenne", "npc"}, {"Lanterne des brumes", "item"}]

    odile = Enum.find(Campaigns.campaign_cards(user, campaign), &(&1.name == "Odile Varenne"))
    assert [%{"page" => page, "text" => text}] = odile.data["notes"]
    assert page != ""
    assert text =~ "Odile Varenne, cherche des aventuriers"
    # Où la lire dans le livre : import, page du PDF, cadre du paragraphe.
    assert [%{"source" => source}] = odile.data["notes"]
    assert [_id, _page, _dpi, _x, _y, _x1, _y1] = String.split(source, ":")

    [crypt, tower] = Enum.map(campaign.dungeons, &Dungeons.get_dungeon(user, &1.id))
    [crypt_level] = crypt.levels
    assert crypt_level.name == "Lieux de la crypte"
    assert crypt_level.map.width_px == 1200

    npcs = Dungeons.level_cards(user, crypt_level, :npc)

    assert Enum.map(npcs, & &1.name) |> Enum.sort() == [
             "Nuée de rats",
             "Squelette",
             "Tisserande spectrale"
           ]

    tisserande = Enum.find(npcs, &(&1.name == "Tisserande spectrale"))
    assert tisserande.data["ac"] == "13"
    assert tisserande.image_path

    assert Enum.find(npcs, &(&1.name == "Squelette")).source_url =~
             "aidedd.org/monster/fr/squelette"

    # Jetons : 4 squelettes, 2 nuées, 1 tisserande.
    sheet = Tokens.get_sheet(user, crypt_level.sheet_id)
    quantities = for i <- sheet.items, do: {Tokens.get_token(user, i.token_id).name, i.quantity}

    assert Enum.sort(quantities) == [
             {"Nuée de rats", 2},
             {"Squelette", 4},
             {"Tisserande spectrale", 1}
           ]

    assert Enum.map(Dungeons.level_cards(user, crypt_level, :item), & &1.name) == [
             "Fuseau d'argent"
           ]

    [ground, upper] = tower.levels
    assert ground.map
    refute upper.map

    assert Enum.map(Dungeons.level_cards(user, ground, :npc), & &1.name) |> Enum.sort() ==
             ["Gobelours des brumes", "Ogre"]

    assert Dungeons.level_cards(user, upper, :npc) == []

    # Créature introuvable : avertissement (la fiche du livre prime, sans alerte).
    assert [warning] = import.warnings
    assert warning =~ "krakoulibou"
    assert warning =~ "La Tour Effondrée — T3. Nid"
    assert warning =~ ~r/, p\. \d+\)/

    # La fiche du gobelours (annexe) n'est créée qu'une fois.
    assert user |> Cards.list_cards() |> Enum.count(&(&1.name == "Gobelours des brumes")) == 1
  end

  test "créature nommée : un PNJ à son nom, avec les statistiques de la créature" do
    user = user_fixture()
    {:ok, import} = Campaigns.create_import(user, @pdf, "campagne-test.pdf")
    import = Campaigns.get_import(user, import.id)

    # « Osric (squelette NM) » : un des squelettes de la crypte porte un nom.
    analysis =
      update_in(import.analysis, ["dungeons", Access.at(0), "levels", Access.at(0)], fn l ->
        osric = %{"name" => "Squelette", "count" => 1, "named" => "Osric", "location" => nil}
        Map.update!(l, "creatures", &(&1 ++ [osric]))
      end)

    import = import |> Ecto.Changeset.change(analysis: analysis) |> AtelierMj.Repo.update!()
    {:ok, _} = Campaigns.generate(user, import, %{"name" => "Brumes", "dungeons" => ["d1"]})

    import = Campaigns.get_import(user, import.id)
    campaign = Campaigns.get_campaign(user, import.campaign_id)
    [level] = Dungeons.get_dungeon(user, hd(campaign.dungeons).id).levels
    npcs = Dungeons.level_cards(user, level, :npc)

    osric = Enum.find(npcs, &(&1.name == "Osric"))
    squelette = Enum.find(npcs, &(&1.name == "Squelette"))
    # PNJ nommé qui reprend un profil de monstre : « PNJ mineur ».
    assert osric.kind == "minor_npc"
    assert osric.data["meta"] =~ ~r/^Squelette — /
    assert osric.data["ac"] == squelette.data["ac"]
    assert osric.base_card_id == squelette.id
    # Même image que le monstre : dos uniforme pour ne pas les confondre.
    assert osric.plain_back
    refute squelette.plain_back

    sheet = Tokens.get_sheet(user, level.sheet_id)
    quantities = for i <- sheet.items, do: {Tokens.get_token(user, i.token_id).name, i.quantity}
    assert {"Osric", 1} in quantities
    assert {"Squelette", 4} in quantities
  end

  test "un fichier qui n'est pas un PDF est refusé" do
    user = user_fixture()
    path = Path.join(System.tmp_dir!(), "faux-#{System.unique_integer([:positive])}.pdf")
    File.write!(path, "pas un pdf")
    assert {:error, :not_a_pdf} = Campaigns.create_import(user, path, "faux.pdf")
  end

  test "nom AideDD : slug" do
    assert Cards.AideDD.slugify("Nuée de rats") == "nuee-de-rats"
    assert Cards.AideDD.slugify("Bec de hache géant") == "bec-de-hache-geant"
  end

  test "créatures rattachées à leurs lieux : sur l'étage du lieu, qu'elles suivent" do
    user = user_fixture()
    {:ok, import} = Campaigns.create_import(user, @pdf, "campagne-test.pdf")
    import = Campaigns.get_import(user, import.id)

    # Les gobelours du rez-de-chaussée sont au grenier (« T9. Grenier »), un
    # lieu de l'étage.
    analysis =
      import.analysis
      |> update_in(["dungeons", Access.at(1), "levels", Access.at(0), "creatures"], fn cs ->
        Enum.map(cs, fn
          %{"name" => "gobelours des brumes"} = c ->
            Map.merge(c, %{
              "location" => "T9. Grenier",
              "locations" => [%{"location" => "T9. Grenier", "count" => 2}]
            })

          c ->
            c
        end)
      end)
      |> update_in(["dungeons", Access.at(1), "levels", Access.at(1)], fn l ->
        Map.put(l, "events", [
          %{"code" => "T9", "name" => "Grenier", "marker" => "9", "text" => "Deux gobelours."}
        ])
      end)

    import = import |> Ecto.Changeset.change(analysis: analysis) |> AtelierMj.Repo.update!()
    {:ok, _} = Campaigns.generate(user, import, %{"name" => "Brumes", "dungeons" => ["d2"]})

    import = Campaigns.get_import(user, import.id)
    campaign = Campaigns.get_campaign(user, import.campaign_id)
    tower = Dungeons.get_dungeon(user, hd(campaign.dungeons).id)
    [ground, upper] = tower.levels
    grenier = Enum.find(Dungeons.list_events(tower), &(&1.title == "T9. Grenier"))
    assert grenier.level_id == upper.id

    assert [%{count: 2, card: %{name: "Gobelours des brumes"}}] =
             Dungeons.list_event_creatures(grenier)

    names = fn level -> Enum.map(Dungeons.level_cards(user, level, :npc), & &1.name) end

    tokens = fn level ->
      sheet = Dungeons.level_sheet(user, level)

      for i <- sheet.items,
          i.quantity > 0,
          do: {Tokens.get_token(user, i.token_id).name, i.quantity}
    end

    assert "Gobelours des brumes" in names.(upper)
    refute "Gobelours des brumes" in names.(ground)
    assert {"Gobelours des brumes", 2} in tokens.(upper)

    # Le lieu redescend : ses gobelours avec lui.
    {:ok, _} = Dungeons.update_event(grenier, %{"level_id" => ground.id})
    [ground, upper] = Dungeons.get_dungeon(user, tower.id).levels
    assert "Gobelours des brumes" in names.(ground)
    refute "Gobelours des brumes" in names.(upper)
    assert {"Gobelours des brumes", 2} in tokens.(ground)
    refute Enum.any?(tokens.(upper), &(elem(&1, 0) == "Gobelours des brumes"))
  end

  test "carte d'ensemble au nom d'un donjon : son premier niveau, pas un second donjon" do
    user = user_fixture()
    {:ok, import} = Campaigns.create_import(user, @pdf, "campagne-test.pdf")
    import = Campaigns.get_import(user, import.id)
    [d1 | _] = import.analysis["dungeons"]
    level_maps = for l <- d1["levels"], l["map"], do: l["map"]

    # Une autre grande image du livre, carte de l'île du donjon (même nom).
    image =
      Enum.find_value(import.analysis["images"], fn img ->
        img["key"] not in level_maps && img["key"]
      end)

    analysis =
      Map.put(import.analysis, "overviews", [
        %{"image" => image, "name" => d1["name"], "page" => 1}
      ])

    import = import |> Ecto.Changeset.change(analysis: analysis) |> AtelierMj.Repo.update!()
    {:ok, _} = Campaigns.generate(user, import, %{"name" => "Brumes", "dungeons" => ["d1"]})

    campaign = Campaigns.get_campaign(user, Campaigns.get_import(user, import.id).campaign_id)
    assert [dungeon] = campaign.dungeons
    dungeon = Dungeons.get_dungeon(user, dungeon.id)
    assert [%{name: "Vue d'ensemble", map: %{}} | rest] = dungeon.levels
    assert rest != []
  end

  test "personnage nommé avec son portrait légendé : l'image du livre, pas celle du monstre" do
    user = user_fixture()
    {:ok, import} = Campaigns.create_import(user, @pdf, "campagne-test.pdf")
    import = Campaigns.get_import(user, import.id)
    [image | _] = import.analysis["images"]

    analysis =
      import.analysis
      |> update_in(["dungeons", Access.at(0), "levels", Access.at(0)], fn l ->
        osric = %{"name" => "Squelette", "count" => 1, "named" => "Osric", "location" => nil}
        Map.update!(l, "creatures", &(&1 ++ [osric]))
      end)
      |> Map.put("portraits", %{"Osric" => image["key"]})

    import = import |> Ecto.Changeset.change(analysis: analysis) |> AtelierMj.Repo.update!()
    {:ok, _} = Campaigns.generate(user, import, %{"name" => "Brumes", "dungeons" => ["d1"]})

    campaign = Campaigns.get_campaign(user, Campaigns.get_import(user, import.id).campaign_id)
    [level] = Dungeons.get_dungeon(user, hd(campaign.dungeons).id).levels
    osric = user |> Dungeons.level_cards(level, :npc) |> Enum.find(&(&1.name == "Osric"))

    assert osric.image_path
    refute osric.plain_back
  end
end
