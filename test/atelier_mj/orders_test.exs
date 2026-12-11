defmodule AtelierMj.OrdersTest do
  # L'imprimeur simulé garde ses appels dans un processus nommé : pas d'async.
  use AtelierMj.DataCase, async: false

  alias AtelierMj.{Cards, Dungeons, FakePrinter, Orders, Tokens}

  setup do
    FakePrinter.reset()
    :ok
  end

  describe "support des plans" do
    test "le plus petit plateau où le plan tient entier, à l'échelle" do
      assert Orders.board_for({8.0, 6.0}) == {:single, "BiFoldMat", false}
      assert Orders.board_for({10.0, 9.5}) == {:single, "LargeSquareBoard", false}
      # 16 × 8 po : plateau 9 × 18 tourné.
      assert Orders.board_for({16.0, 8.0}) == {:single, "BiFoldBoard", true}
      assert Orders.board_for({20.0, 14.0}) == {:single, "LargeQuadFoldBoard", false}
    end

    test "trop grand pour une seule pièce : plateaux de 10 po" do
      assert Orders.board_for({30.0, 12.0}) == {:tiles, "LargeSquareBoard", 3, 2}
    end

    test "seulement parmi les supports proposés par l'imprimeur" do
      assert Orders.board_for({7.0, 7.0}, [{"LargeSquareBoard", 10, 10}]) ==
               {:single, "LargeSquareBoard", false}

      # Plateau 18 × 27 au catalogue : le plan 18 × 23 y tient entier.
      assert Orders.board_for({18.0, 23.2}, [
               {"LargeQuadFoldBoard", 20, 20},
               {"SixFoldBoard", 18, 27}
             ]) ==
               {:single, "SixFoldBoard", false}
    end

    test "catalogue : plateaux et tapis rectangulaires seulement" do
      {:ok, products} = AtelierMj.FakePrinter.products()
      ids = products |> Orders.boards_from() |> Enum.map(&elem(&1, 0))
      assert "BiFoldMat" in ids and "LargeQuadFoldBoard" in ids
      refute "HexMat" in ids
    end
  end

  defp dungeon_with_everything(user) do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Mine", "levels" => "1"})
    [level] = d.levels
    map = map_fixture(user, calibrated: true)
    {:ok, level} = Dungeons.set_map(user, level, map.id)
    goblin = token_fixture(user)
    ogre = token_fixture(user, %{"width_in" => 2.0, "height_in" => 2.0, "name" => "Ogre"})
    sheet = Dungeons.level_sheet(user, level)
    {:ok, sheet} = Tokens.set_item(sheet, goblin.id, %{quantity: 4})
    {:ok, _} = Tokens.set_item(sheet, ogre.id, %{quantity: 1})

    {:ok, npc} =
      Cards.create_card(user, %{kind: "npc", name: "Contremaître", data: %{"meta" => "Humanoïde"}})

    # Tableau de référence rattaché au PNJ : commandé avec lui.
    {:ok, table} = Cards.create_card(user, %{kind: "table", name: "Rumeurs", data: %{}})
    {:ok, npc} = Cards.link_tables(npc, [table.id])
    {:ok, _} = Dungeons.add_card(user, Dungeons.get_level(user, d.id, level.id), npc.id, :npc)

    {:ok, _} =
      Dungeons.add_event(Dungeons.get_dungeon(user, d.id), %{
        title: "Éboulement",
        trigger: "Salle 3"
      })

    {Dungeons.get_dungeon(user, d.id), goblin}
  end

  test "contenu et résumé d'un donjon" do
    user = user_fixture()
    {d, _} = dungeon_with_everything(user)
    {:ok, c} = Orders.contents(user, "dungeon", d.id)
    s = Orders.summary(c, "poker")

    assert [board] = s.boards
    assert board =~ "tapis 8×8 po"
    assert s.tokens == 5
    assert s.big_tokens == ["Ogre"]
    # PNJ, son tableau de référence, point d'intérêt.
    assert s.cards == 3
    assert s.gm_cards == 1
  end

  test "boîte d'un donjon : l'image choisie pour lui, sinon dessus générique" do
    user = user_fixture()
    {d, _} = dungeon_with_everything(user)
    {:ok, c} = Orders.contents(user, "dungeon", d.id)
    assert Orders.summary(c, "poker").cover_label == "dessus générique (titre)"

    png = Path.join(System.tmp_dir!(), "cover-#{System.unique_integer([:positive])}.png")
    File.write!(png, AtelierMj.TestPNG.solid(60, 90, 30))
    {:ok, d} = AtelierMj.Dungeons.set_cover(d, png)

    {:ok, c} = Orders.contents(user, "dungeon", d.id)
    assert c.cover == d.cover_path
    assert c.cover_source == {:dungeon, d.id}
    assert Orders.summary(c, "poker").cover_label == "image choisie pour le donjon"

    {:ok, d} = AtelierMj.Dungeons.remove_cover(d)
    assert d.cover_path == nil
    {:ok, c} = Orders.contents(user, "dungeon", d.id)
    assert c.cover == nil
  end

  test "commande complète : jeu, boîte, plan d'une pièce, cartes, jetons, feutres, lien du jeu" do
    user = user_fixture()
    {d, goblin} = dungeon_with_everything(user)

    {:ok, order} =
      Orders.start_order(user, "dungeon", d.id, %{
        "username" => "mj",
        "password" => "secret-tgc",
        "format" => "poker",
        "markers" => "true"
      })

    order = Orders.get_order(user, order.id)
    assert order.status == "done", order.message
    assert order.cart_url =~ ~r{^https://www.thegamecrafter.com/make/games/game-}
    assert Enum.any?(order.warnings, &(&1 =~ "UV coating"))
    assert Enum.any?(order.warnings, &(&1 =~ "Ogre"))

    # Le mot de passe n'est conservé nulle part.
    refute inspect(Repo.reload(order)) =~ "secret-tgc"

    calls = FakePrinter.calls()
    assert {:login, "mj", "cle-de-test"} in calls
    creates = for {:create, path, params} <- calls, do: {path, params}

    assert Enum.any?(creates, fn {p, x} -> p == "/game" and x.designer_id == "D1" end)

    assert Enum.any?(creates, fn {p, x} ->
             p == "/api/boxtop" and x.identity == "LargeStoutBoxTop"
           end)

    # Plan 8 × 6 po : un seul tapis 8 × 8.
    assert [{_, mat}] =
             Enum.filter(creates, fn {p, x} ->
               p == "/api/twosidedset" and x.identity == "BiFoldMat"
             end)

    assert [_one_face] =
             Enum.filter(creates, fn {p, x} ->
               p == "/api/twosided" and x.set_id == mat.name |> then(fn _ -> x.set_id end)
             end)

    # Cartes : deck poker (PNJ + point d'intérêt), deck mini (aide du MJ).
    assert Enum.any?(creates, fn {p, x} -> p == "/deck" and x.identity == "PokerDeck" end)
    assert Enum.any?(creates, fn {p, x} -> p == "/deck" and x.identity == "MiniDeck" end)
    # Jetons : le gobelin en 4 exemplaires, pas l'ogre (2 po).
    assert [{_, chit}] = Enum.filter(creates, fn {p, _} -> p == "/api/twosidedslugged" end)
    assert chit.name == goblin.name and chit.quantity == 4
    # Dos des decks et du lot de jetons validés (sinon « not proofed » chez TGC).
    updates = for {:update, path, %{has_proofed_back: 1}} <- calls, do: path
    assert Enum.count(updates, &String.starts_with?(&1, "/deck/")) == 2
    assert Enum.any?(updates, &String.starts_with?(&1, "/api/twosidedsluggedset/"))
    assert Enum.any?(updates, &String.starts_with?(&1, "/api/twosidedset/"))
    # Chaque carte et chaque jeton gardent leur propre dos.
    for {"/card", x} <- creates, x[:back_id], do: assert(x.back_from == "Card")
    assert Enum.any?(creates, fn {_, x} -> x[:back_from] == "Component" end)
    assert Enum.any?(creates, fn {p, x} -> p == "/gamepart" and x.part_id == "PART-MARKER" end)
  end

  test "adresses de création du catalogue : préfixe de l'API pas doublé" do
    alias AtelierMj.Orders.GameCrafter
    assert GameCrafter.url("/api/boxtop") == "https://www.thegamecrafter.com/api/boxtop"
    assert GameCrafter.url("/deck") == "https://www.thegamecrafter.com/api/deck"
  end

  test "identifiants refusés : la commande échoue avec un message clair" do
    user = user_fixture()
    {d, _} = dungeon_with_everything(user)

    {:ok, order} =
      Orders.start_order(user, "dungeon", d.id, %{"username" => "refus", "password" => "x"})

    order = Orders.get_order(user, order.id)
    assert order.status == "failed"
    assert order.message =~ "Connexion refusée"
  end
end
