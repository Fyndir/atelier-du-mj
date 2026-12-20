defmodule AtelierMj.DungeonsTest do
  use AtelierMj.DataCase, async: true

  alias AtelierMj.{Cards, Dungeons, Tokens}

  setup do
    %{user: user_fixture(), other: user_fixture()}
  end

  test "libellé donjon — étage sans répéter le nom du donjon" do
    assert Dungeons.label("Île de Yonder", "Île de Yonder — niveau 1") ==
             "Île de Yonder — niveau 1"

    assert Dungeons.label("Île de Yonder", "île de yonder") == "île de yonder"
    assert Dungeons.label("Crypte", "Étage 2") == "Crypte — Étage 2"
    assert Dungeons.label("Crypte", nil) == "Crypte"
  end

  test "création avec N étages, chacun avec sa planche", %{user: user, other: other} do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Crypte", "levels" => "3"})
    assert Enum.map(d.levels, & &1.name) == ["Étage 1", "Étage 2", "Étage 3"]
    assert Enum.all?(d.levels, &is_integer(&1.sheet_id))
    assert Tokens.get_sheet(user, hd(d.levels).sheet_id).name == "Crypte — Étage 1"

    refute Dungeons.get_dungeon(other, d.id)
    assert {:error, _} = Dungeons.create_dungeon(user, %{"name" => "", "levels" => "2"})
  end

  test "étages : ajout, déplacement, suppression avec renumérotation", %{user: user} do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Tour", "levels" => "2"})
    {:ok, _} = Dungeons.add_level(user, d)
    d = Dungeons.get_dungeon(user, d.id)
    [l1, l2, l3] = d.levels

    {:ok, _} = Dungeons.rename_level(l3, "Toit")
    {:ok, _} = Dungeons.move_level(Dungeons.get_level(user, d.id, l3.id), -1)

    assert Enum.map(Dungeons.get_dungeon(user, d.id).levels, & &1.name) == [
             "Étage 1",
             "Toit",
             "Étage 2"
           ]

    {:ok, _} = Dungeons.delete_level(user, Dungeons.get_level(user, d.id, l1.id))
    levels = Dungeons.get_dungeon(user, d.id).levels
    assert Enum.map(levels, & &1.position) == [1, 2]
    refute Tokens.get_sheet(user, l1.sheet_id)
    assert l2.id in Enum.map(levels, & &1.id)
  end

  test "contenu d'un étage : carte, PNJ, objets, jeton depuis une fiche", %{
    user: user,
    other: other
  } do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Mine", "levels" => "1"})
    [level] = d.levels
    map = map_fixture(user)
    foreign_map = map_fixture(other)

    {:ok, level} = Dungeons.set_map(user, level, map.id)
    assert level.map_id == map.id
    assert {:error, :not_found} = Dungeons.set_map(user, level, foreign_map.id)

    {:ok, ogre} =
      Cards.create_card(user, %{
        kind: "monster",
        name: "Ogre des mines",
        data: %{"meta" => "Géant de taille G, Chaotique mauvais"}
      })

    {:ok, ring} = Cards.create_card(user, %{kind: "item", name: "Anneau de lumière", data: %{}})
    {:ok, theirs} = Cards.create_card(other, %{kind: "npc", name: "Espion", data: %{}})

    {:ok, level} = Dungeons.add_card(user, level, ogre.id, :npc)
    # Une seule carte par fiche.
    {:ok, level} = Dungeons.add_card(user, level, ogre.id, :npc)
    {:ok, level} = Dungeons.add_card(user, level, ring.id, :item)
    assert {:error, :not_found} = Dungeons.add_card(user, level, theirs.id, :npc)
    assert Enum.map(Dungeons.level_cards(user, level, :npc), & &1.name) == ["Ogre des mines"]
    assert Enum.map(Dungeons.level_cards(user, level, :item), & &1.name) == ["Anneau de lumière"]

    # Jeton généré : initiales, taille G = 2 po ; un 2e ajout augmente la quantité.
    {:ok, _} = Dungeons.add_token_from_card(user, level, ogre.id)
    {:ok, sheet} = Dungeons.add_token_from_card(user, level, ogre.id)
    assert [%{quantity: 2, token_id: token_id}] = sheet.items
    token = Tokens.get_token(user, token_id)
    assert token.width_in == 2.0
    assert token.shape == "circle"
    assert token.content_type == "image/svg+xml"
    assert {:ok, path} = AtelierMj.Storage.absolute_path(token.image_path)
    assert File.read!(path) =~ ">OM</text>"

    {:ok, level} = Dungeons.remove_card(user, level, ogre.id, :npc)
    assert level.card_ids == []
  end

  test "taille du jeton d'après la fiche" do
    assert Tokens.size_from_meta("Dragon de taille Gig, Chaotique mauvais") == 4.0
    assert Tokens.size_from_meta("Bête de taille TG, Sans alignement") == 3.0
    assert Tokens.size_from_meta("Humanoïde de taille M ou P, Neutre") == 1.0
    assert Tokens.size_from_meta("Féé céleste de taille GI, neutre") == 4.0
    # Le nom du monstre de base n'est pas sa taille.
    assert Tokens.size_from_meta("Crabe gigantesque — Bête de taille G, non aligné") == 2.0
    assert Tokens.size_from_meta(nil) == 1.0
  end

  test "un PNJ qui reçoit un profil a un jeton à la taille de sa créature", %{user: user} do
    monster = fn name, meta ->
      {:ok, c} = Cards.create_card(user, %{kind: "monster", name: name, data: %{"meta" => meta}})
      c
    end

    width = fn card ->
      {:ok, token} = Tokens.create_token_from_card(user, card)
      {token.width_in, token.height_in}
    end

    dragon =
      monster.("Dragon d'airain, adulte", "Dragon (Métallique) de taille TG, Chaotique Bon")

    centaure = monster.("Centaure", "Monstruosité de taille G, neutre bon")

    {:ok, pnj} = Cards.create_card(user, %{kind: "minor_npc", name: "Hezzébal", data: %{}})
    assert width.(pnj) == {1.0, 1.0}
    {:ok, pnj} = Cards.set_base(pnj, dragon)
    assert width.(pnj) == {3.0, 3.0}
    {:ok, pnj} = Cards.set_base(pnj, centaure)
    assert width.(pnj) == {2.0, 2.0}

    # Redimensionné à la main : le jeton garde sa taille.
    {:ok, token} = Tokens.create_token_from_card(user, pnj)
    {:ok, _} = Tokens.update_token(token, %{width_in: 1.5, height_in: 1.5})
    {:ok, pnj} = Cards.set_base(pnj, dragon)
    assert width.(pnj) == {1.5, 1.5}
  end

  test "jeton depuis une fiche illustrée : l'illustration est reprise", %{user: user} do
    {:ok, card} = Cards.create_card(user, %{kind: "npc", name: "Garde", data: %{}})
    {:ok, card} = Cards.set_image(card, tmp_png(AtelierMj.TestPNG.solid(30, 30)))
    {:ok, token} = Tokens.create_token_from_card(user, card)
    assert token.content_type == "image/png"
    refute token.image_path == card.image_path
  end

  test "nouvelle illustration : le jeton qui montrait l'ancienne la suit", %{user: user} do
    {:ok, card} = Cards.create_card(user, %{kind: "npc", name: "Graxis", data: %{}})
    {:ok, card} = Cards.set_image(card, tmp_png(AtelierMj.TestPNG.solid(30, 30)))
    {:ok, token} = Tokens.create_token_from_card(user, card)

    {:ok, card} = Cards.set_image(card, tmp_png(AtelierMj.TestPNG.solid(40, 40)))
    suivi = Tokens.token_for_card(card)
    refute suivi.image_path == token.image_path
    {:ok, abs} = AtelierMj.Storage.absolute_path(suivi.image_path)
    assert {:ok, %{width: 40}} = AtelierMj.ImageInfo.read(abs)

    # Image du jeton choisie à la main : elle reste.
    {:ok, autre, _} =
      AtelierMj.Storage.store_image(
        tmp_png(AtelierMj.TestPNG.solid(50, 50)),
        user.id,
        :tokens
      )

    suivi |> Ecto.Changeset.change(image_path: autre) |> AtelierMj.Repo.update!()
    {:ok, card} = Cards.set_image(card, tmp_png(AtelierMj.TestPNG.solid(60, 60)))
    assert Tokens.token_for_card(card).image_path == autre
  end

  test "points d'intérêt numérotés, renumérotés à la suppression", %{user: user} do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Crypte", "levels" => "2"})
    {:ok, e1} = Dungeons.add_event(d, %{"title" => "Éboulement"})
    {:ok, e2} = Dungeons.add_event(d)

    {:ok, e3} =
      Dungeons.add_event(d, %{
        "title" => "Le gardien s'éveille",
        "trigger" => "Quand on ouvre le sarcophage"
      })

    assert {e1.number, e2.number, e3.number} == {1, 2, 3}
    assert e2.title == "Point d'intérêt 2"

    {:ok, e3} = Dungeons.update_event(e3, %{"number" => "99", "level_id" => hd(d.levels).id})
    assert e3.number == 3
    {:ok, _} = Dungeons.delete_event(e2)

    assert Enum.map(Dungeons.list_events(d), &{&1.number, &1.title}) ==
             [{1, "Éboulement"}, {2, "Le gardien s'éveille"}]
  end

  test "points d'intérêt numérotés dans l'ordre de leurs codes", %{user: user} do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Temple", "levels" => "2"})

    for t <- ["O1. Gouffre", "O2. Portique", "O8. Chambre", "O6. Porte", "O7. Grotte"],
        do: Dungeons.add_event(d, %{"title" => t})

    :ok = Dungeons.renumber_events_by_code(d)

    assert Enum.map(Dungeons.list_events(d), &{&1.number, &1.title}) ==
             [
               {1, "O1. Gouffre"},
               {2, "O2. Portique"},
               {3, "O6. Porte"},
               {4, "O7. Grotte"},
               {5, "O8. Chambre"}
             ]
  end

  test "créatures d'un point d'intérêt : sur son étage, modifiables", %{user: user} do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Temple", "levels" => "2"})
    [haut, bas] = d.levels

    {:ok, tapis} =
      Cards.create_card(user, %{kind: "monster", name: "Tapis étrangleur", data: %{}})

    {:ok, o7} = Dungeons.add_event(d, %{"title" => "O7. Grotte", "level_id" => haut.id})
    {:ok, o8} = Dungeons.add_event(d, %{"title" => "O8. Chambre", "level_id" => haut.id})

    quantity = fn level ->
      level = Dungeons.get_level(user, d.id, level.id)
      sheet = Dungeons.level_sheet(user, level)
      token = Tokens.list_tokens(user) |> Enum.find(&(&1.card_id == tapis.id))
      item = token && Enum.find(sheet.items, &(&1.token_id == token.id))
      cards = Enum.map(Dungeons.level_cards(user, level, :npc), & &1.name)
      {(item && item.quantity) || 0, "Tapis étrangleur" in cards}
    end

    {:ok, [_]} = Dungeons.set_event_creature(user, o7, tapis.id, 2)
    {:ok, _} = Dungeons.set_event_creature(user, o8, tapis.id, 1)
    assert quantity.(haut) == {3, true}

    # O7 descend : ses deux tapis avec lui ; celui d'O8 reste.
    {:ok, o7} = Dungeons.update_event(o7, %{"level_id" => bas.id})
    assert quantity.(haut) == {1, true}
    assert quantity.(bas) == {2, true}

    # Plus de tapis en O8 : la carte quitte l'étage.
    {:ok, []} = Dungeons.set_event_creature(user, o8, tapis.id, 0)
    assert quantity.(haut) == {0, false}

    {:ok, [%{count: 3}]} = Dungeons.set_event_creature(user, o7, tapis.id, 3)
    assert quantity.(bas) == {3, true}

    {:ok, _} = Dungeons.delete_event(o7)
    assert quantity.(bas) == {0, false}
  end

  test "objets d'un point d'intérêt : sur son étage, le suivent", %{user: user} do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Temple", "levels" => "2"})
    [haut, bas] = d.levels
    {:ok, corne} = Cards.create_card(user, %{kind: "item", name: "Corne", data: %{}})
    {:ok, o7} = Dungeons.add_event(d, %{"title" => "O7. Grotte", "level_id" => haut.id})
    {:ok, o8} = Dungeons.add_event(d, %{"title" => "O8. Chambre", "level_id" => haut.id})

    on? = fn level ->
      level = Dungeons.get_level(user, d.id, level.id)
      "Corne" in Enum.map(Dungeons.level_cards(user, level, :item), & &1.name)
    end

    {:ok, [_]} = Dungeons.set_event_item(user, o7, corne.id, true)
    {:ok, [_]} = Dungeons.set_event_item(user, o8, corne.id, true)
    assert on?.(haut)
    assert [%{card: %{name: "Corne"}}] = Dungeons.items_by_event(d)[o7.id]

    # O7 descend avec sa corne ; O8 garde la sienne en haut.
    {:ok, o7} = Dungeons.update_event(o7, %{"level_id" => bas.id})
    assert on?.(haut) and on?.(bas)

    {:ok, []} = Dungeons.set_event_item(user, o8, corne.id, false)
    refute on?.(haut)

    {:ok, _} = Dungeons.delete_event(o7)
    refute on?.(bas)
  end
end
