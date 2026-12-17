defmodule AtelierMjWeb.DungeonsLiveTest do
  use AtelierMjWeb.ConnCase, async: true

  alias AtelierMj.{Cards, Dungeons, Tokens}

  setup :register_and_log_in_user

  test "création d'un donjon de 2 étages", %{conn: conn, user: user} do
    {:ok, view, _} = live(conn, ~p"/dungeons")

    {:error, {:live_redirect, %{to: to}}} =
      view
      |> form("#new-dungeon-form", dungeon: %{name: "Crypte du roi", levels: "2"})
      |> render_submit()

    [d] = Dungeons.list_dungeons(user)
    assert to == ~p"/dungeons/#{d.id}"
    assert length(d.levels) == 2
  end

  test "image du donjon : envoi, affichage, retrait", %{conn: conn, user: user} do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Mine", "levels" => "1"})
    {:ok, view, html} = live(conn, ~p"/dungeons/#{d.id}")
    assert html =~ "Choisir une image"

    cover =
      file_input(view, "#dungeon-cover-upload", :dungeon_cover, [
        %{name: "mine.png", content: AtelierMj.TestPNG.solid(50, 40, 90), type: "image/png"}
      ])

    assert render_upload(cover, "mine.png") =~ "Image du donjon enregistrée"
    d = Dungeons.get_dungeon(user, d.id)
    assert d.cover_path
    assert has_element?(view, "#dungeon-cover-img")
    assert conn |> get(~p"/files/dungeons/#{d.id}/cover") |> response(200)

    view |> element("#remove-dungeon-cover") |> render_click()
    refute Dungeons.get_dungeon(user, d.id).cover_path
    refute has_element?(view, "#dungeon-cover-img")
    assert conn |> get(~p"/files/dungeons/#{d.id}/cover") |> response(404)
  end

  test "remplir un étage puis imprimer", %{conn: conn, user: user} do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Mine", "levels" => "2"})
    [l1, l2] = d.levels
    map = map_fixture(user, calibrated: true)
    goblin = token_fixture(user)

    {:ok, npc} =
      Cards.create_card(user, %{
        kind: "npc",
        name: "Contremaître",
        data: %{"meta" => "Humanoïde de taille M"}
      })

    {:ok, item} =
      Cards.create_card(user, %{
        kind: "item",
        name: "Lanterne éternelle",
        data: %{"text" => "Brille."}
      })

    {:ok, view, html} = live(conn, ~p"/dungeons/#{d.id}")
    assert html =~ "Étage 1"

    view |> form("#level-map-select", %{map_id: map.id}) |> render_change()
    view |> form("#add-token-form", %{token_id: goblin.id, qty: "4"}) |> render_submit()
    view |> form("#level-npcs-add", %{card_id: npc.id}) |> render_submit()
    view |> form("#level-items-add", %{card_id: item.id}) |> render_submit()
    html = view |> element("#level-npcs-card-#{npc.id} button", "Jeton") |> render_click()
    assert html =~ "Jeton ajouté à la planche"

    level = Dungeons.get_level(user, d.id, l1.id)
    assert level.map_id == map.id
    assert level.card_ids == [npc.id]
    assert level.item_ids == [item.id]
    sheet = Tokens.get_sheet(user, level.sheet_id)
    assert Enum.map(sheet.items, & &1.quantity) |> Enum.sort() == [1, 4]

    # Import AideDD vers l'étage (fiche simulée).
    view
    |> form("#level-npcs-import", %{
      url: "https://www.aidedd.org/monster/fr/rodeur-des-tourbieres"
    })
    |> render_submit()

    assert render_async(view, 5_000) =~ "Rôdeur des tourbières"
    assert length(Dungeons.get_level(user, d.id, l1.id).card_ids) == 2

    # Changement d'étage, renommage.
    view |> element("#level-tab-#{l2.id}") |> render_click()
    assert_patch(view, ~p"/dungeons/#{d.id}?#{[level: l2.id]}")

    # Retour arrière : l'adresse rouvre le même étage.
    {:ok, back, _html} = live(conn, ~p"/dungeons/#{d.id}?#{[level: l2.id]}")
    assert has_element?(back, "#level-tab-#{l2.id}.active")

    view |> form("#rename-level", level: %{name: "Galeries"}) |> render_change()
    assert render(view) =~ "Galeries"

    # Impression : garde, tuiles, jetons, cartes.
    html = conn |> get(~p"/print/dungeons/#{d.id}") |> html_response(200)
    assert html =~ "level-cover"
    assert html =~ ~s(data-tile="A1")
    assert html =~ ~s(data-token="#{goblin.name}")
    assert html =~ "Contremaître"
    assert html =~ "Lanterne éternelle"
    assert html =~ "data-card-print"
    assert html =~ "Galeries"

    # Seulement l'étage 2 et les cartes.
    html =
      conn
      |> get(~p"/print/dungeons/#{d.id}?#{[levels: [l2.id], parts: ["npcs", "items"]]}")
      |> html_response(200)

    refute html =~ ~s(data-tile=)
    refute html =~ "Contremaître"
    assert html =~ "Galeries"
  end

  test "impression d'un donjon : choix des tuiles par étage", %{conn: conn, user: user} do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Mine", "levels" => "1"})
    [level] = d.levels
    map = map_fixture(user, calibrated: true)
    # Grandes cases : la map tient sur plusieurs pages.
    {:ok, map} =
      AtelierMj.Maps.update_print_settings(map, %{cell_size_in: "3", margin_in: "0.25"})

    {:ok, _} = Dungeons.set_map(user, level, map.id)
    {:ok, plan} = AtelierMj.Maps.tile_plan(map)
    [first | _] = labels = Enum.map(plan.tiles, & &1.label)
    total = length(labels)
    assert total >= 2

    # Par défaut : toutes les tuiles, cochées.
    html = conn |> get(~p"/print/dungeons/#{d.id}") |> html_response(200)
    assert count(html, ~r/data-tile="/) == total
    assert count(html, ~r/name="tiles\[#{level.id}\]\[\]" value="[A-Z]\d+" checked/) == total

    # Une seule tuile cochée pour cet étage.
    html =
      conn
      |> get(~p"/print/dungeons/#{d.id}?#{[tiles: %{to_string(level.id) => ["", first]}]}")
      |> html_response(200)

    assert count(html, ~r/data-tile="/) == 1
    assert html =~ ~s(data-tile="#{first}")
    assert html =~ "1 / #{total} tuile(s)"
  end

  defp count(html, regex), do: length(Regex.scan(regex, html))

  test "le donjon d'un autre utilisateur est inaccessible", %{conn: conn} do
    {:ok, d} = Dungeons.create_dungeon(user_fixture(), %{"name" => "Secret", "levels" => "1"})
    assert {:error, {:live_redirect, %{to: "/dungeons"}}} = live(conn, ~p"/dungeons/#{d.id}")
    assert conn |> get(~p"/print/dungeons/#{d.id}") |> response(404)
  end

  test "points d'intérêt : édition et impression (carte MJ + cartes numérotées)", %{
    conn: conn,
    user: user
  } do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Crypte", "levels" => "1"})
    {:ok, view, _} = live(conn, ~p"/dungeons/#{d.id}")

    view |> element("#add-event") |> render_click()
    view |> element("#add-event") |> render_click()
    [e1, e2] = Dungeons.list_events(d)

    view
    |> form("#event-#{e1.id}",
      event: %{title: "Éboulement", trigger: "En entrant en C2", text: "Le plafond craque."}
    )
    |> render_change(%{"event_id" => e1.id})

    assert Dungeons.get_event(d, e1.id).trigger == "En entrant en C2"

    view |> element(~s(#event-#{e2.id} button[phx-click=delete_event])) |> render_click()
    assert [_] = Dungeons.list_events(d)

    html = conn |> get(~p"/print/dungeons/#{d.id}") |> html_response(200)
    assert html =~ "data-events-cover"
    # Aide du MJ sur sa propre feuille, cartes point d'intérêt au format A6 par défaut.
    assert html =~ "data-gm-sheet"
    assert html =~ ~s(data-width="105")
    assert html =~ "1. Éboulement — En entrant en C2"
    assert html =~ "Le plafond craque."
    assert html =~ ~s(data-back-kind="event")

    html = conn |> get(~p"/print/dungeons/#{d.id}?#{[parts: ["maps"]]}") |> html_response(200)
    refute html =~ "data-events-cover"
  end

  test "carte MJ : points d'intérêt sans déclencheur, étage avec ou sans map", %{
    conn: conn,
    user: user
  } do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Crypte", "levels" => "1"})
    [level] = d.levels
    map = map_fixture(user, calibrated: true)
    {:ok, _} = Dungeons.set_map(user, level, map.id)

    {:ok, _} = Dungeons.add_event(d, %{"title" => "C1. Entrée", "level_id" => level.id})
    {:ok, _} = Dungeons.add_event(d, %{"title" => "Chant"})
    {:ok, _} = Dungeons.add_event(d, %{"title" => "Éboulement", "trigger" => "Au 3e tour"})

    html = conn |> get(~p"/print/dungeons/#{d.id}") |> html_response(200)
    assert html =~ "C1. Entrée"
    assert html =~ "2. Chant"
    assert html =~ "3. Éboulement — Au 3e tour"
    # Une feuille d'aide du MJ par niveau avec map, plus une pour les autres.
    assert length(Regex.scan(~r/data-gm-sheet=/, html)) == 2
    assert html =~ ~s(class="gm-map")
    # Au dos de la carte d'un point d'intérêt du niveau : le nom de sa map.
    assert html =~ ~r/class="dc-back-map">\s*#{level.name}\s*</
  end

  test "créatures d'un point d'intérêt : ajout, nombre, changement d'étage", %{
    conn: conn,
    user: user
  } do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Temple", "levels" => "2"})
    [haut, bas] = d.levels

    {:ok, tapis} =
      Cards.create_card(user, %{kind: "monster", name: "Tapis étrangleur", data: %{}})

    {:ok, o7} = Dungeons.add_event(d, %{"title" => "O7. Grotte", "level_id" => haut.id})

    {:ok, view, _html} = live(conn, ~p"/dungeons/#{d.id}")

    view
    |> form("#event-creature-add-#{o7.id}", %{card_id: tapis.id})
    |> render_change()

    assert [%{count: 1} = c] = Dungeons.list_event_creatures(o7)
    assert view |> element("#event-creatures-#{o7.id}") |> render() =~ "Tapis étrangleur"

    view |> form("#event-creature-#{c.id}", %{count: "2"}) |> render_change()
    assert [%{count: 2}] = Dungeons.list_event_creatures(o7)

    names = fn level ->
      Enum.map(
        Dungeons.level_cards(user, Dungeons.get_level(user, d.id, level.id), :npc),
        & &1.name
      )
    end

    assert names.(haut) == ["Tapis étrangleur"]

    # Le point change d'étage : le tapis le suit.
    view |> form("#event-#{o7.id}", event: %{level_id: bas.id}) |> render_change()
    assert names.(haut) == []
    assert names.(bas) == ["Tapis étrangleur"]

    view
    |> element(~s(#event-creatures-#{o7.id} button[aria-label="Retirer Tapis étrangleur"]))
    |> render_click()

    assert Dungeons.list_event_creatures(o7) == []
    assert names.(bas) == []

    # Objets du point : ajout puis retrait.
    {:ok, corne} = Cards.create_card(user, %{kind: "item", name: "Corne", data: %{}})
    {:ok, view, _html} = live(conn, ~p"/dungeons/#{d.id}")
    view |> form("#event-item-add-#{o7.id}", %{card_id: corne.id}) |> render_change()
    assert [%{card: %{name: "Corne"}}] = Dungeons.list_event_items(o7)
    assert view |> element("#event-items-#{o7.id}") |> render() =~ "Corne"

    view
    |> element(~s(#event-items-#{o7.id} button[aria-label="Retirer Corne"]))
    |> render_click()

    assert Dungeons.list_event_items(o7) == []
  end

  test "tableaux de référence : section à part, sans jeton", %{conn: conn, user: user} do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Temple", "levels" => "1"})
    [level] = d.levels
    {:ok, table} = Cards.create_card(user, %{kind: "table", name: "Domaine de la vie", data: %{}})
    {:ok, ogre} = Cards.create_card(user, %{kind: "monster", name: "Ogre", data: %{}})

    # Même ajouté comme PNJ (import), un tableau va parmi les tableaux.
    {:ok, level} = Dungeons.add_card(user, level, table.id, :npc)
    {:ok, _} = Dungeons.add_card(user, level, ogre.id, :npc)

    {:ok, view, _html} = live(conn, ~p"/dungeons/#{d.id}")
    npcs = view |> element("#level-npcs") |> render()
    tables = view |> element("#level-tables") |> render()

    assert npcs =~ "Ogre"
    refute npcs =~ "Domaine de la vie"
    assert tables =~ "Domaine de la vie"
    refute tables =~ "Jeton"

    view
    |> element(~s(#level-tables button[aria-label="Retirer Domaine de la vie"]))
    |> render_click()

    assert Dungeons.level_cards(user, Dungeons.get_level(user, d.id, level.id), :table) == []
  end
end
