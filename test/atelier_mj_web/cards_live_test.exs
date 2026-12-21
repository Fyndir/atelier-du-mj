defmodule AtelierMjWeb.CardsLiveTest do
  use AtelierMjWeb.ConnCase, async: true

  alias AtelierMj.Cards
  alias AtelierMj.Fixtures.StatBlocks

  setup :register_and_log_in_user

  test "filtre « Sans illustration » : monstres, PNJ et joueurs à illustrer", %{
    conn: conn,
    user: user
  } do
    png = Path.join(System.tmp_dir!(), "ill-#{System.unique_integer([:positive])}.png")
    File.write!(png, AtelierMj.TestPNG.solid(30, 30))
    {:ok, ogre} = Cards.create_card(user, %{kind: "monster", name: "Ogre", data: %{}})
    {:ok, dragon} = Cards.create_card(user, %{kind: "monster", name: "Dragon", data: %{}})
    {:ok, dragon} = Cards.set_image(dragon, png)
    # Image du profil, cachée par le dos uniforme : à illustrer.
    {:ok, hexia} =
      Cards.create_card(user, %{kind: "minor_npc", name: "Hexia", plain_back: true, data: %{}})

    {:ok, _} = Cards.set_base(hexia, dragon)
    {:ok, aria} = Cards.create_card(user, %{kind: "player", name: "Aria", data: %{}})
    {:ok, item} = Cards.create_card(user, %{kind: "item", name: "Bâton", data: %{}})

    {:ok, view, _} = live(conn, ~p"/cards")
    view |> form("#card-filter", %{kind: "", missing: "1"}) |> render_change()
    assert_patch(view, ~p"/cards?sans_image=1")
    html = render(view)

    for c <- [ogre, hexia, aria], do: assert(html =~ ~s(id="card-#{c.id}"))
    for c <- [dragon, item], do: refute(html =~ ~s(id="card-#{c.id}"))
    assert html =~ "Sans illustration"

    # Avec le type : seuls les monstres sans image.
    view |> form("#card-filter", %{kind: "monster", missing: "1"}) |> render_change()
    html = render(view)
    assert html =~ ~s(id="card-#{ogre.id}")
    refute html =~ ~s(id="card-#{aria.id}")
  end

  test "import d'une fiche AideDD", %{conn: conn, user: user} do
    {:ok, view, _html} = live(conn, ~p"/cards")

    view
    |> form("#aidedd-form",
      aidedd: %{url: "https://www.aidedd.org/monster/fr/rodeur-des-tourbieres"}
    )
    |> render_submit()

    {path, flash} = assert_redirect(view)
    assert flash["info"] =~ "Fiche importée"
    [card] = Cards.list_cards(user)
    assert path == ~p"/cards/#{card.id}"
    assert card.source_url =~ "aidedd.org"
  end

  test "import refusé hors AideDD, erreur réseau signalée", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/cards")

    html = view |> form("#aidedd-form", aidedd: %{url: "https://exemple.com"}) |> render_submit()
    assert html =~ "Collez l&#39;adresse d&#39;une fiche AideDD"

    view
    |> form("#aidedd-form", aidedd: %{url: "https://www.aidedd.org/monster/fr/inconnu"})
    |> render_submit()

    assert render_async(view, 5_000) =~ "Fiche introuvable sur AideDD."
  end

  test "photo lue (texte OCR envoyé par le navigateur)", %{conn: conn, user: user} do
    {:ok, view, _html} = live(conn, ~p"/cards")
    render_hook(view, "ocr_text", %{"text" => StatBlocks.spell_text()})
    {path, _flash} = assert_redirect(view)

    [card] = Cards.list_cards(user)
    assert path == ~p"/cards/#{card.id}"
    assert card.kind == "spell"
    assert card.data["range"] == "18 mètres"
  end

  test "édition, aperçu et impression", %{conn: conn, user: user} do
    %{kind: kind, name: name, data: data} =
      AtelierMj.Cards.Parser.parse(StatBlocks.monster_text())

    {:ok, card} = Cards.create_card(user, %{kind: kind, name: name, data: data})

    {:ok, view, html} = live(conn, ~p"/cards/#{card.id}")
    assert html =~ "data-card-source"
    assert html =~ "Rôdeur des tourbières"

    view
    |> form("#card-form", card: %{name: "Rôdeur ancien", data: %{"ac" => "16"}})
    |> render_change()

    card = Cards.get_card(user, card.id)
    assert card.name == "Rôdeur ancien"
    assert card.data["ac"] == "16"
    # Les autres champs sont conservés.
    assert card.data["hp"] == "45 (7d8 + 14)"
    assert length(card.data["sections"]) == 3

    view |> element("#add-section") |> render_click()
    assert length(Cards.get_card(user, card.id).data["sections"]) == 4

    html = view |> form("#preview-format", %{format: "tarot"}) |> render_change()
    assert html =~ ~s(data-format="tarot")

    html = conn |> get(~p"/print/cards?ids=#{card.id}&format=a6") |> html_response(200)
    assert html =~ ~s(data-width="105")
    assert html =~ ~s(data-height="148")
    assert html =~ "Rôdeur ancien"

    # Les cartes d'un autre utilisateur ne sont jamais imprimées.
    other = user_fixture()

    html =
      conn |> log_in_user(other) |> get(~p"/print/cards?ids=#{card.id}") |> html_response(200)

    refute html =~ "Rôdeur ancien"
  end

  test "tableaux de référence affichés sur la carte qui les cite", %{conn: conn, user: user} do
    {:ok, table} =
      Cards.create_card(user, %{
        kind: "table",
        name: "Effets de la roue de la fortune",
        data: %{"text" => "D20 | Effets\n1 | le Gygan | Un héros gygan vous traque."}
      })

    {:ok, roue} = Cards.create_card(user, %{kind: "item", name: "Roue de la fortune", data: %{}})
    {:ok, roue} = Cards.link_tables(roue, [table.id])

    {:ok, _view, html} = live(conn, ~p"/cards/#{roue.id}")
    assert html =~ "Tableaux de référence"
    assert html =~ "Effets de la roue de la fortune"
    assert html =~ "ref-table"
    assert html =~ "le Gygan"
    assert html =~ "Un héros gygan vous traque."
  end

  test "nouvelle carte vierge de chaque type", %{conn: conn, user: user} do
    for kind <- ~w(monster npc item table) do
      {:ok, view, _html} = live(conn, ~p"/cards")
      view |> element("button[phx-value-kind=#{kind}]") |> render_click()
      assert {_path, _flash} = assert_redirect(view)
    end

    assert user |> Cards.list_cards() |> Enum.map(& &1.kind) |> Enum.sort() ==
             Enum.sort(~w(monster npc item table))
  end

  test "nouvelle carte vierge et sélection à imprimer", %{conn: conn, user: user} do
    {:ok, view, _html} = live(conn, ~p"/cards")
    view |> element("button[phx-value-kind=item]") |> render_click()
    {_path, _} = assert_redirect(view)
    [card] = Cards.list_cards(user)
    assert card.kind == "item"

    {:ok, view, _html} = live(conn, ~p"/cards")
    view |> element("#select-all") |> render_click()
    view |> form("#card-format", %{format: "tarot"}) |> render_change()
    assert view |> element("#print-cards") |> render() =~ "format=tarot"
    assert view |> element("#print-cards") |> render() =~ "ids=#{card.id}"
  end

  test "dos : motif générique selon le type, puis illustration", %{conn: conn, user: user} do
    {:ok, card} =
      Cards.create_card(user, %{kind: "monster", name: "Vouivre", data: %{"ac" => "15"}})

    {:ok, view, html} = live(conn, ~p"/cards/#{card.id}")
    assert html =~ ~s(data-back-kind="monster")
    assert view |> element("#card-back-preview") |> render() =~ "Monstre"

    # Passage en PNJ : le dos générique change.
    view |> form("#card-form", card: %{kind: "npc"}) |> render_change()
    assert view |> element("#card-back-preview") |> render() =~ ~s(data-back-kind="npc")
    assert Cards.get_card(user, card.id).kind == "npc"

    view |> form("#card-form", card: %{kind: "minor_npc"}) |> render_change()
    assert view |> element("#card-back-preview") |> render() =~ "PNJ mineur"
    assert Cards.get_card(user, card.id).kind == "minor_npc"
    view |> form("#card-form", card: %{kind: "npc"}) |> render_change()

    # Illustration envoyée : elle remplace le motif.
    art =
      file_input(view, "#art-form", :art, [
        %{name: "vouivre.png", content: AtelierMj.TestPNG.solid(40, 60, 90), type: "image/png"}
      ])

    assert render_upload(art, "vouivre.png") =~ "Illustration enregistrée"
    card = Cards.get_card(user, card.id)
    assert card.image_path
    assert view |> element("#card-back-preview") |> render() =~ ~s(data-back-kind="art")
    assert conn |> get(~p"/files/cards/#{card.id}") |> response(200)

    view |> form("#card-form", card: %{image_fit: "contain"}) |> render_change()
    assert view |> element("#card-back-preview img") |> render() =~ "fit-contain"

    # Dos uniforme : l'illustration n'est plus au dos.
    view |> form("#card-form", card: %{plain_back: "true"}) |> render_change()
    assert Cards.get_card(user, card.id).plain_back
    assert view |> element("#card-back-preview") |> render() =~ ~s(data-back-kind="npc")
    view |> form("#card-form", card: %{plain_back: "false"}) |> render_change()
    assert view |> element("#card-back-preview") |> render() =~ ~s(data-back-kind="art")

    # Impression avec ou sans les dos.
    html = conn |> get(~p"/print/cards?ids=#{card.id}") |> html_response(200)
    assert html =~ ~s(data-backs="true")
    assert html =~ ~s(data-card-back="#{card.id}")
    html = conn |> get(~p"/print/cards?ids=#{card.id}&backs=0") |> html_response(200)
    assert html =~ ~s(data-backs="false")
    refute html =~ ~s(data-card-back=)

    # Retrait de l'illustration : retour au motif.
    view |> element("#remove-image") |> render_click()
    refute Cards.get_card(user, card.id).image_path
  end

  test "l'illustration d'une autre personne n'est pas servie", %{conn: conn} do
    other = user_fixture()
    {:ok, card} = Cards.create_card(other, %{kind: "item", name: "Anneau", data: %{}})
    {:ok, _} = Cards.set_image(card, tmp_png(AtelierMj.TestPNG.solid(10, 10)))
    assert conn |> get(~p"/files/cards/#{card.id}") |> response(404)
  end

  test "illustration libre trouvée en ligne, avec crédit", %{conn: conn, user: user} do
    {:ok, card} = Cards.create_card(user, %{kind: "monster", name: "Vouivre", data: %{}})
    {:ok, view, _html} = live(conn, ~p"/cards/#{card.id}")

    view |> form("#image-search-form", search: %{q: "wyvern"}) |> render_submit()
    html = render_async(view, 5_000)
    assert html =~ "Wyvern sketch"
    assert html =~ "CC BY 4.0"
    assert html =~ "Domaine public"

    view |> element(~s(#image-results button[phx-value-id="aaa-111"])) |> render_click()
    html = render_async(view, 5_000)
    assert html =~ "Illustration ajoutée"

    card = Cards.get_card(user, card.id)
    assert card.image_path
    assert card.image_credit =~ "Wyvern sketch · par Ada · CC BY 4.0 · wikimedia"
    assert card.image_source_url == "https://commons.example.org/File:Wyvern.png"
    assert view |> element("#card-back-preview") |> render() =~ "par Ada"

    # Une image qui ne se télécharge pas : message d'erreur, carte inchangée.
    view |> form("#image-search-form", search: %{q: "dragon"}) |> render_submit()
    render_async(view, 5_000)
    view |> element(~s(#image-results button[phx-value-id="bbb-222"])) |> render_click()
    assert render_async(view, 5_000) =~ "Téléchargement de l&#39;image impossible"

    # Retrait : le crédit disparaît aussi.
    view |> element("#remove-image") |> render_click()
    card = Cards.get_card(user, card.id)
    refute card.image_path
    refute card.image_credit
  end

  test "recherche sans résultat", %{conn: conn, user: user} do
    {:ok, card} = Cards.create_card(user, %{kind: "item", name: "Anneau", data: %{}})
    {:ok, view, _html} = live(conn, ~p"/cards/#{card.id}")
    view |> form("#image-search-form", search: %{q: "introuvable"}) |> render_submit()
    assert render_async(view, 5_000) =~ "Aucune image trouvée"
  end

  test "point focal de l'illustration recadrée", %{conn: conn, user: user} do
    {:ok, card} = Cards.create_card(user, %{kind: "monster", name: "Vouivre", data: %{}})
    {:ok, card} = Cards.set_image(card, tmp_png(AtelierMj.TestPNG.solid(40, 20)))
    {:ok, view, _html} = live(conn, ~p"/cards/#{card.id}")

    view |> element("#frame-card") |> render_click()

    html = view |> element("#card-focus") |> render_hook("focus_image", %{"x" => 0.25, "y" => 1})
    assert html =~ "data-zoom"

    assert %{"x" => 0.25, "y" => 1.0} = Cards.get_card(user, card.id).image_focus
    assert html =~ "object-position: 25.0% 100.0%"

    # Zoom sur ce point (le curseur envoie 2 pour 200 %) ; un clic garde le zoom.
    view
    |> element("#card-focus")
    |> render_hook("focus_image", %{"x" => 0.25, "y" => 1, "zoom" => 2.0})

    assert %{"zoom" => 2.0} = Cards.get_card(user, card.id).image_focus
    assert render(view) =~ "transform: scale(2.0); transform-origin: 25.0% 100.0%"

    view |> element("#card-focus") |> render_hook("focus_image", %{"x" => 0.5, "y" => 0.5})
    assert %{"x" => 0.5, "zoom" => 2.0} = Cards.get_card(user, card.id).image_focus

    # Nouvelle illustration : de nouveau centrée.
    {:ok, card} =
      Cards.set_image(Cards.get_card(user, card.id), tmp_png(AtelierMj.TestPNG.solid(10, 10)))

    assert card.image_focus == nil
  end

  test "filtre et format gardés dans l'adresse (retour arrière)", %{conn: conn, user: user} do
    {:ok, _} = Cards.create_card(user, %{kind: "item", name: "Boule de feu", data: %{}})
    {:ok, _} = Cards.create_card(user, %{kind: "monster", name: "Anneau de saut", data: %{}})
    {:ok, view, _html} = live(conn, ~p"/cards")

    view |> form("#card-filter", kind: "item") |> render_change()
    assert_patch(view, ~p"/cards?#{[kind: "item"]}")

    view |> form("#card-format", format: "tarot") |> render_change()
    assert_patch(view, ~p"/cards?#{[kind: "item", format: "tarot"]}")

    {:ok, back, html} = live(conn, ~p"/cards?#{[kind: "item", format: "tarot"]}")
    assert html =~ "Boule de feu"
    refute html =~ "Anneau de saut"
    assert has_element?(back, ~s(#card-filter option[value="item"][selected]))
    assert has_element?(back, ~s(#card-format option[value="tarot"][selected]))
  end

  test "PNJ mineur : choix du profil hérité, règle de variante non imprimée", %{
    conn: conn,
    user: user
  } do
    {:ok, soldat} =
      Cards.create_card(user, %{
        kind: "monster",
        name: "Soldat",
        data: %{"meta" => "Humanoïde de taille M", "ac" => "16", "hp" => "22"}
      })

    {:ok, cerbere} =
      Cards.create_card(user, %{
        kind: "monster",
        name: "Jeune cerbère",
        data: %{
          "meta" => "Créature monstrueuse",
          "ac" => "18",
          "hp" => "126",
          "variant_rule" => "Jeune cerbère. Une seule tête."
        }
      })

    {:ok, braeca} =
      Cards.create_card(user, %{kind: "minor_npc", name: "Braeca", plain_back: true, data: %{}})

    {:ok, braeca} = Cards.set_base(braeca, soldat)
    assert braeca.base_card_id == soldat.id
    assert braeca.data["meta"] == "Soldat — Humanoïde de taille M"
    assert braeca.data["ac"] == "16"

    {:ok, view, html} = live(conn, ~p"/cards/#{braeca.id}")
    assert html =~ "Profil hérité"
    assert has_element?(view, ~s(#card_base option[value="#{soldat.id}"][selected]))
    refute has_element?(view, "#card-variant-rule")

    # Erreur de profil rectifiée à la main.
    view |> form("#card-base-form", base_id: cerbere.id) |> render_change()
    braeca = Cards.get_card(user, braeca.id)
    assert braeca.base_card_id == cerbere.id
    assert braeca.name == "Braeca"
    assert braeca.data["ac"] == "18"
    assert braeca.data["meta"] =~ ~r/^Jeune cerbère — /

    # Variante : la règle est montrée à l'édition, pas sur la carte.
    assert view |> element("#card-variant-rule") |> render() =~ "Une seule tête."
    refute view |> element("#card-preview-wrap") |> render() =~ "Une seule tête."
    html = conn |> get(~p"/print/cards?ids=#{braeca.id}") |> html_response(200)
    refute html =~ "Une seule tête."

    # Elle survit à l'édition des autres champs.
    view |> form("#card-form", card: %{name: "Braeca la brave"}) |> render_change()

    assert Cards.get_card(user, braeca.id).data["variant_rule"] ==
             "Jeune cerbère. Une seule tête."

    # Pas de choix de profil pour un monstre.
    {:ok, view, _html} = live(conn, ~p"/cards/#{soldat.id}")
    refute has_element?(view, "#card-base")
  end

  test "PNJ : ce que le livre dit de lui, modifiable, jamais imprimé", %{conn: conn, user: user} do
    {:ok, card} =
      Cards.create_card(user, %{
        kind: "npc",
        name: "Braeca",
        data: %{
          "ac" => "16",
          "notes" => [
            %{"page" => 36, "text" => "Braeca a posté quatre soldats à l'entrée."},
            %{"page" => 36, "text" => "Braeca et ses hommes possèdent 25 po."}
          ]
        }
      })

    assert [%{"page" => "36"}, _] = card.data["notes"]

    {:ok, view, html} = live(conn, ~p"/cards/#{card.id}")
    assert html =~ "Dans le livre"
    assert view |> element("#card-notes") |> render() =~ "quatre soldats"
    refute view |> element("#card-preview-wrap") |> render() =~ "quatre soldats"
    refute conn |> get(~p"/print/cards?ids=#{card.id}") |> html_response(200) =~ "quatre soldats"

    # Modifiée, supprimée, ajoutée.
    view
    |> form("#card-form",
      card: %{data: %{notes: %{"0" => %{page: "37", text: "Braeca attend."}}}}
    )
    |> render_change()

    assert [%{"page" => "37", "text" => "Braeca attend."} | _] =
             Cards.get_card(user, card.id).data["notes"]

    view |> element(~s(#card-notes button[aria-label="Supprimer la note 2"])) |> render_click()
    assert [%{"page" => "37"}] = Cards.get_card(user, card.id).data["notes"]

    view |> element("#add-note") |> render_click()
    assert [_, %{"page" => "", "text" => ""}] = Cards.get_card(user, card.id).data["notes"]
    assert has_element?(view, "#card-note-1")

    # Un PNJ mineur garde ses notes quand son profil change.
    {:ok, soldat} = Cards.create_card(user, %{kind: "monster", name: "Soldat", data: %{}})
    {:ok, mineur} = Cards.update_card(Cards.get_card(user, card.id), %{kind: "minor_npc"})
    {:ok, mineur} = Cards.set_base(mineur, soldat)
    assert [%{"text" => "Braeca attend."}, _] = mineur.data["notes"]

    # Pas d'encart pour un monstre.
    {:ok, view, _html} = live(conn, ~p"/cards/#{soldat.id}")
    refute has_element?(view, "#card-notes")
  end

  test "jeton par défaut des PNJ et monstres, lié à la carte dans les deux sens", %{
    conn: conn,
    user: user
  } do
    {:ok, ogre} = Cards.create_card(user, %{kind: "monster", name: "Ogre", data: %{}})
    {:ok, objet} = Cards.create_card(user, %{kind: "item", name: "Corde", data: %{}})

    # Jeton à ses initiales tant que la carte n'a pas d'illustration.
    token = AtelierMj.Tokens.token_for_card(ogre)
    assert token.content_type == "image/svg+xml"
    refute AtelierMj.Tokens.token_for_card(objet)

    {:ok, view, _html} = live(conn, ~p"/cards/#{ogre.id}")
    assert view |> element("#card-token-link") |> render() =~ "/tokens#token-#{token.id}"

    # L'illustration de la carte passe sur le jeton.
    art =
      file_input(view, "#art-form", :art, [
        %{name: "ogre.png", content: AtelierMj.TestPNG.solid(40, 60, 90), type: "image/png"}
      ])

    render_upload(art, "ogre.png")
    token = AtelierMj.Tokens.token_for_card(ogre)
    assert token.content_type == "image/png"

    {:ok, view, _html} = live(conn, ~p"/tokens")

    assert {:error, {:live_redirect, %{to: to}}} =
             view |> element("#token-card-#{token.id}") |> render_click()

    assert to == ~p"/cards/#{ogre.id}"

    # Carte passée en PNJ : son jeton ; et ceux qui manquent sont créés.
    {:ok, objet} = Cards.update_card(objet, %{kind: "npc"})
    assert AtelierMj.Tokens.token_for_card(objet)
    assert Cards.ensure_tokens(user) == 0
  end

  test "citation du livre : la page du PDF dans une fenêtre, passage surligné", %{
    conn: conn,
    user: user
  } do
    pdf = Path.expand("../fixtures/campagne-test.pdf", __DIR__)
    {:ok, dir} = AtelierMj.Storage.store_pdf(pdf, user.id)

    import =
      AtelierMj.Repo.insert!(%AtelierMj.Campaigns.PdfImport{
        user_id: user.id,
        filename: "campagne-test.pdf",
        dir: dir,
        status: "ready"
      })

    {:ok, card} =
      Cards.create_card(user, %{
        kind: "npc",
        name: "Odile",
        data: %{
          "notes" => [
            %{
              "page" => "3",
              "text" => "Odile attend.",
              "source" => "#{import.id}:1:200:100:200::400"
            },
            %{
              "page" => "4",
              "text" => "Odile part.",
              "source" => "#{import.id}:1:200:900:600:1500:700"
            }
          ]
        }
      })

    {:ok, view, _html} = live(conn, ~p"/cards/#{card.id}")
    refute has_element?(view, "#book-modal")

    html = view |> element("#show-note-0") |> render_click()
    assert html =~ ~s(src="/files/imports/#{import.id}/pages/1")
    assert view |> element("#book-highlight") |> render() =~ "left:"

    # Même fenêtre pour la citation suivante.
    view |> element("#show-note-1") |> render_click()
    assert view |> element("#book-title") |> render() =~ "Page 4"
    view |> element("#book-modal button[aria-label=Fermer]") |> render_click()
    refute has_element?(view, "#book-modal")

    # La source survit à l'enregistrement de la fiche.
    view |> form("#card-form", card: %{name: "Odile V"}) |> render_change()
    assert [%{"source" => _}, %{"source" => _}] = Cards.get_card(user, card.id).data["notes"]

    page = get(conn, ~p"/files/imports/#{import.id}/pages/1")
    assert page.status == 200
    assert hd(get_resp_header(page, "content-type")) =~ "image/png"
  end
end
