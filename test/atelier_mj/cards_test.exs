defmodule AtelierMj.CardsTest do
  use AtelierMj.DataCase, async: true

  alias AtelierMj.Cards
  alias AtelierMj.Cards.{AideDD, Parser}
  alias AtelierMj.Fixtures.StatBlocks

  describe "Parser — monstre" do
    test "fiche convertie en texte (tableau aplati)" do
      %{kind: "monster", name: name, data: d} = Parser.parse(StatBlocks.monster_text())

      assert name == "Rôdeur des tourbières"
      assert d["meta"] == "Monstruosité de taille M, Neutre mauvais"
      assert d["ac"] == "14"
      assert d["initiative"] == "+3 (13)"
      assert d["hp"] == "45 (7d8 + 14)"
      assert d["speed"] == "9 m, nage 6 m"
      assert d["abilities"]["for"] == %{"score" => "16", "mod" => "+3", "save" => "+3"}
      assert d["abilities"]["dex"]["save"] == "+5"
      assert d["abilities"]["int"] == %{"score" => "7", "mod" => "−2", "save" => "−2"}
      assert d["skills"] == "Discrétion +5, Perception +3"
      assert d["resistances"] == "poison"
      assert d["senses"] =~ "Perception passive 13"
      assert d["languages"] == "comprend le commun mais ne parle pas"
      assert d["cr"] == "3 (PX 700 ; BM +2)"
      assert d["source"] == "Bestiaire maison (test)"

      assert [traits, actions, reactions] = d["sections"]
      assert traits["title"] == "Traits"
      # La ligne coupée est recollée à son entrée.
      assert traits["text"] =~ "(Discrétion) effectués pour se cacher dans un marécage."
      assert length(String.split(traits["text"], "\n")) == 2
      assert actions["title"] == "Actions"
      assert actions["text"] =~ "Griffes. Jet d'attaque"
      assert reactions["title"] == "Réactions"
    end

    test "texte d'OCR (valeurs sur une ligne, signes « - »)" do
      %{kind: "monster", name: name, data: d} = Parser.parse(StatBlocks.monster_ocr_text())

      assert name == "Golem de lanternes"
      assert d["ac"] == "17"
      assert d["initiative"] == "−1 (9)"
      assert d["hp"] == "93 (11d10 + 33)"
      assert d["abilities"]["dex"] == %{"score" => "8", "mod" => "−1", "save" => "−1"}
      assert d["abilities"]["cha"]["score"] == "1"
      assert d["immunities"] == "feu, poison ; Charmé, Empoisonné"
      assert d["cr"] =~ "6 (PX 2 300"
      assert [%{"title" => "Actions", "text" => text}] = d["sections"]
      assert text =~ "Coup de poing. Jet d'attaque au corps à corps : +8, allonge 1,50 m. Touché"
    end

    test "modificateur calculé quand il manque" do
      %{data: d} =
        Parser.parse("Rat\nBête de taille TP\nCA 10\nPV 2 (1d4)\nFOR 2 DEX 11 CON 9", "monster")

      assert d["abilities"]["for"] == %{"score" => "2", "mod" => "−4", "save" => "−4"}
      assert d["abilities"]["dex"]["mod"] == "+0"
    end
  end

  test "Parser — sort" do
    %{kind: "spell", name: name, data: d} = Parser.parse(StatBlocks.spell_text())
    assert name == "Pluie d'étincelles"
    assert d["meta"] == "Niveau 2 - Évocation (Ensorceleur, Magicien)"
    assert d["casting_time"] == "action"
    assert d["range"] == "18 mètres"
    assert d["components"] == "V, S, M (une pincée de limaille de fer)"
    assert d["duration"] == "instantanée"
    # Lignes coupées recollées en paragraphe.
    assert d["text"] =~ "centré sur un point à portée. Chaque créature"
    assert d["higher_levels"] =~ "Emplacement de sort de niveau supérieur."
  end

  test "Parser — ligne « Source : … »" do
    %{data: d} =
      Parser.parse("Lame d'écume\nArme (épée), rare\nUne lame légère.\nSource : ma campagne")

    assert d["source"] == "Source : ma campagne"
    refute d["text"] =~ "ma campagne"
  end

  test "Parser — objet magique" do
    %{kind: "item", name: name, data: d} = Parser.parse(StatBlocks.item_text())
    assert name == "Boussole du voyageur égaré"
    assert d["meta"] =~ "peu commun"
    assert d["text"] =~ "direction du dernier lieu où vous avez dormi."
  end

  describe "AideDD" do
    test "seules les adresses AideDD sont acceptées" do
      assert AideDD.valid_url?("https://www.aidedd.org/monster/fr/druide")
      refute AideDD.valid_url?("https://exemple.com/monster/fr/druide")
      refute AideDD.valid_url?("file:///etc/passwd")
      assert {:error, :invalid_url} = AideDD.import("https://exemple.com/x")
    end

    test "type déduit de l'adresse" do
      assert AideDD.kind_from_url("https://www.aidedd.org/monster/fr/x") == "monster"
      assert AideDD.kind_from_url("https://www.aidedd.org/spell/fr/x") == "spell"
      assert AideDD.kind_from_url("https://www.aidedd.org/magic-item/fr/x") == "item"
    end

    test "la présentation du monstre ne suit pas sa dernière attaque" do
      html =
        "<body><h1>Centaure</h1><div><p>Arc long. 6 dégâts perforants.</p></div>" <>
          "<div class='description'>Un centaure a le corps d'un cheval.</div></body>"

      refute AideDD.html_to_text(html, "monster") =~ "corps d'un cheval"
      # Pour un sort, c'est le texte même de la fiche.
      assert AideDD.html_to_text(html, "spell") =~ "corps d'un cheval"
    end

    test "page HTML convertie en texte à partir du titre, menus et scripts ignorés" do
      text = AideDD.html_to_text(StatBlocks.monster_html())
      assert String.starts_with?(text, "Rôdeur des tourbières\n")
      refute text =~ "Accueil"
      refute text =~ "var x"
    end

    test "import complet" do
      assert {:ok, %{kind: "monster", name: "Rôdeur des tourbières", data: d, source_url: url}} =
               AideDD.import("https://www.aidedd.org/monster/fr/rodeur-des-tourbieres")

      assert url =~ "rodeur-des-tourbieres"
      assert d["ac"] == "14"
      assert d["abilities"]["dex"] == %{"score" => "16", "mod" => "+3", "save" => "+5"}
      assert d["cr"] == "3 (PX 700 ; BM +2)"
      assert [%{"title" => "Actions", "text" => "Griffes. " <> _}] = d["sections"]
      assert d["source"] == "Bestiaire maison (test)"
    end

    test "erreurs" do
      assert {:error, :not_found} = AideDD.import("https://www.aidedd.org/monster/fr/inconnu")
    end
  end

  test "AtelierMj.HTTP refuse les adresses locales ou non web" do
    for url <- [
          "file:///etc/passwd",
          "http://localhost:4000/x",
          "http://127.0.0.1/x",
          "http://10.0.0.1/x",
          "http://intranet/x",
          "http://nas.local/x"
        ] do
      assert {:error, :invalid_url} = AtelierMj.HTTP.check_url(url), url
    end

    assert :ok = AtelierMj.HTTP.check_url("https://upload.wikimedia.org/x.png")
  end

  test "cartes isolées par utilisateur, duplication" do
    user = user_fixture()
    other = user_fixture()
    %{kind: kind, name: name, data: data} = Parser.parse(StatBlocks.monster_text())
    {:ok, card} = Cards.create_card(user, %{kind: kind, name: name, data: data})

    assert Cards.get_card(user, card.id)
    refute Cards.get_card(other, card.id)
    assert [_] = Cards.get_cards(user, [card.id])
    assert [] = Cards.get_cards(other, [card.id])

    {:ok, copy} = Cards.duplicate_card(user, card)
    assert copy.name == "Rôdeur des tourbières (copie)"
    assert copy.data == card.data
  end
end
