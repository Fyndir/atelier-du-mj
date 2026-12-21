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

    test "trop grand pour une seule pièce : découpé sur le plateau qui en demande le moins" do
      boards = [
        {"LargeSquareBoard", 10, 10},
        {"LargeQuadFoldBoard", 20, 20},
        {"SixFoldBoard", 27, 18}
      ]

      # Mines de mithral : 46,5 × 58,2 po. En 10 × 10 : 30 ; en 20 × 20 : 9 ;
      # en 27 × 18 posé en largeur : 2 × 4 = 8.
      assert Orders.board_for({46.5, 58.2}, boards) ==
               {:tiles, "SixFoldBoard", 2, 4, {27.0, 18.0}, false}

      # 46,5 × 40 : 6 pièces en 20 × 20 comme en 27 × 18 ; la plus petite surface gagne.
      assert Orders.board_for({46.5, 40.0}, boards) ==
               {:tiles, "LargeQuadFoldBoard", 3, 2, {20.0, 20.0}, false}

      # 30 × 52 : 27 × 18 tourné (18 × 27) : 2 × 2.
      assert Orders.board_for({30.0, 52.0}, boards) ==
               {:tiles, "SixFoldBoard", 2, 2, {18.0, 27.0}, true}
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
    assert s.tokens == 4
    # L'ogre (2 po) part sur une planche prédécoupée sur mesure.
    assert s.punch_tokens == 1 and s.punch_sheets == 1
    assert s.big_tokens == []
    # PNJ, son tableau de référence, point d'intérêt.
    assert s.cards == 3
    assert s.gm_cards == 1
  end

  test "joueurs : leur pion toujours, leur carte seulement si demandée" do
    user = user_fixture()
    {d, _} = dungeon_with_everything(user)

    {:ok, aria} =
      Cards.create_card(user, %{
        kind: "player",
        name: "Aria",
        data: %{"meta" => "Elfe, magicienne 3"}
      })

    {:ok, brann} = Cards.create_card(user, %{kind: "player", name: "Brann", data: %{}})
    # Une autre fiche ne passe pas pour un joueur.
    {:ok, ogre} = Cards.create_card(user, %{kind: "monster", name: "Ogre", data: %{}})

    players =
      Orders.players_param(%{
        "#{aria.id}" => %{"pawn" => "true", "card" => "true"},
        "#{brann.id}" => %{"pawn" => "true"},
        "#{ogre.id}" => %{"pawn" => "true"},
        "999999" => %{"card" => "true"}
      })

    assert length(players) == 3

    {:ok, base} = Orders.contents(user, "dungeon", d.id)
    {:ok, c} = Orders.contents(user, "dungeon", d.id, %{"players" => players})

    pawns = for %{token: t, quantity: 1} <- c.tokens, t.card_id in [aria.id, brann.id], do: t
    assert length(pawns) == 2
    assert length(c.tokens) == length(base.tokens) + 2
    assert [aria.id] == Enum.map(c.cards -- base.cards, & &1.id)

    assert c.players == [{"Aria", true}, {"Brann", false}] or
             c.players == [{"Brann", false}, {"Aria", true}]

    # Sans joueurs choisis : la boîte d'avant.
    assert {:ok, ^base} =
             Orders.contents(user, "dungeon", d.id, %{})
             |> then(fn {:ok, x} -> {:ok, Map.delete(x, :players)} end)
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
    assert Enum.any?(order.warnings, &(&1 =~ "planche(s) prédécoupée(s) sur mesure"))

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
    # Jetons : le gobelin en 4 exemplaires (1 po) ; l'ogre (2 po) sur une planche sur mesure.
    assert [{_, sheet}] =
             Enum.filter(creates, fn {p, _} -> p == "/api/customcuttwosidedslugged" end)

    assert sheet.identity == "CustomLargePunchout" and sheet.quantity == 1
    assert sheet.cut_id && sheet.face_id && sheet.back_id
    assert Enum.any?(calls, &match?({:upload, _, "punchout-1.svg", _}, &1))
    assert {:upload_fields, "punchout-1.svg", %{size: "2475x3150"}} in calls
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

  describe "jetons" do
    alias AtelierMj.Orders.Punchout

    defp tok(id, w, h, shape \\ "square"),
      do: %{id: id, width_in: w, height_in: h, shape: shape, name: "T#{id}"}

    test "jeton standard selon la forme et la taille" do
      assert Orders.chit_for(tok(1, 1.0, 1.0)) == "LargeSquareChit"
      assert Orders.chit_for(tok(1, 0.5, 0.5, "circle")) == "SmallCircleChit"
      assert Orders.chit_for(tok(1, 0.75, 0.75)) == "MediumSquareChit"
      assert Orders.chit_for(tok(1, 2.0, 2.0)) == nil
      # Absent du catalogue de l'imprimeur : planche sur mesure.
      assert Orders.chit_for(tok(1, 1.0, 1.0, "circle"), ["LargeSquareChit"]) == nil
    end

    test "plus de 99 exemplaires : plusieurs pièces" do
      assert Orders.chunks(4) == [4]
      assert Orders.chunks(150) == [99, 51]
      assert Orders.chunks(198) == [99, 99]
    end

    test "planches : sans chevauchement, à distance des bords et entre elles" do
      {sw, sh} = Punchout.sheet()
      sheets = Punchout.layout([{tok(1, 3.0, 3.0), 9}, {tok(2, 2.0, 2.0, "circle"), 5}])
      pieces = List.flatten(sheets)
      assert length(pieces) == 14

      for sheet <- sheets, a <- sheet do
        assert a.x >= 0.125 and a.y >= 0.125
        assert a.x + a.w <= sw - 0.125 and a.y + a.h <= sh - 0.125

        for b <- sheet, b != a do
          apart =
            a.x + a.w + 0.125 <= b.x or b.x + b.w + 0.125 <= a.x or
              a.y + a.h + 0.125 <= b.y or b.y + b.h + 0.125 <= a.y

          assert apart, "#{inspect(a)} trop près de #{inspect(b)}"
        end
      end

      # 6 jetons de 3 po par planche (2 × 3), puis le reste avec les 2 po.
      assert length(hd(sheets)) == 6
    end

    test "trop grand pour une planche : écarté ; long : tourné" do
      refute Punchout.fits?(tok(1, 10.0, 10.0))
      assert [[%{rotated: true, w: 3.0, h: 9.0}]] = Punchout.layout([{tok(1, 9.0, 3.0), 1}])
      assert [] = Punchout.layout([{tok(1, 10.0, 10.0), 2}])
    end

    test "verso miroir et tracé de découpe avec attaches" do
      [[p]] = Punchout.layout([{tok(1, 2.0, 2.0, "circle"), 1}])
      {sw, _} = Punchout.sheet()
      assert_in_delta Punchout.mirrored(p).x, sw - p.x - p.w, 1.0e-9

      svg = Punchout.cut_svg([p])
      assert svg =~ ~s(width="2475" height="3150")
      assert svg =~ ~s{transform="scale(300)"}
      # Un tracé par jeton, en 4 arcs séparés par les attaches.
      assert length(Regex.scan(~r/<path /, svg)) == 1
      assert length(Regex.scan(~r/ A /, svg)) == 4
      refute svg =~ "<image"
    end
  end
end
