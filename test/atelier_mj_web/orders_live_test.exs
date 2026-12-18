defmodule AtelierMjWeb.OrdersLiveTest do
  use AtelierMjWeb.ConnCase, async: false

  alias AtelierMj.{Campaigns, Dungeons, FakePrinter, Maps}

  setup :register_and_log_in_user

  setup do
    FakePrinter.reset()
    :ok
  end

  test "commander la boîte d'une campagne depuis sa page", %{conn: conn, user: user} do
    {:ok, c} = Campaigns.create_campaign(user, %{name: "Brumes du Nord"})
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Temple", "levels" => "1"})
    {:ok, _} = Dungeons.update_dungeon(d, %{campaign_id: c.id})
    map = map_fixture(user, calibrated: true)
    {:ok, _} = Dungeons.set_map(user, hd(d.levels), map.id)

    {:ok, view, _} = live(conn, ~p"/campaigns/#{c.id}")
    html = view |> element("#order-box-toggle") |> render_click()
    assert html =~ "Contenu de la boîte"
    assert html =~ "tapis 8×8 po"
    assert html =~ "UV coating"

    view
    |> form("#order-box-form", order: %{username: "mj", password: "pw", format: "poker"})
    |> render_submit()

    assert render(view) =~ "Ouvrir le jeu chez The Game Crafter"

    # Régénérer : mêmes options, nouveau jeu, l'ancien supprimé chez l'imprimeur.
    html = view |> element("#order-box-regenerate") |> render_click()
    assert html =~ "Supprimer l&#39;ancien jeu"

    view
    |> form("#order-box-form", order: %{username: "mj", password: "pw"})
    |> render_submit()

    assert [{:delete_game, "game-" <> _}] =
             Enum.filter(FakePrinter.calls(), &match?({:delete_game, _}, &1))

    assert render(view) =~ "Ancien jeu supprimé"
  end

  describe "pages d'export" do
    test "lien signé : page de cartes en mode export ; sinon refus", %{conn: conn, user: user} do
      url = AtelierMjWeb.Export.url(user, "/export/cards?ids=&pw=825&ph=1125")
      path = URI.parse(url) |> then(&"#{&1.path}?#{&1.query}")

      html = build_conn() |> get(path) |> html_response(200)
      assert html =~ ~s(data-export="true")
      assert html =~ "size: 2.7500in 3.7500in"

      assert build_conn() |> get("/export/cards?t=faux") |> response(403)
      _ = conn
    end

    test "plan à l'échelle sur une seule page", %{user: user} do
      map = map_fixture(user, calibrated: true)
      url = AtelierMjWeb.Export.url(user, "/export/maps/#{map.id}?pw=2475&ph=2475")
      %{path: p, query: q} = URI.parse(url)
      html = build_conn() |> get("#{p}?#{q}") |> html_response(200)
      # 400 × 300 px à 50 px la case : 8 × 6 po.
      assert html =~ "width: 8.0000in; height: 6.0000in"
      assert length(Regex.scan(~r/class="export-page"/, html)) == 1
    end

    test "plan en plusieurs plateaux posés de travers : un morceau par page, tourné", %{
      user: user
    } do
      map = map_fixture(user, calibrated: true)

      url =
        AtelierMjWeb.Export.url(
          user,
          "/export/maps/#{map.id}?pw=8175&ph=5475&cols=1&rows=2&tw=4&th=3&trot=1"
        )

      %{path: p, query: q} = URI.parse(url)
      html = build_conn() |> get("#{p}?#{q}") |> html_response(200)
      assert length(Regex.scan(~r/class="export-page"/, html)) == 2
      assert length(Regex.scan(~r/class="tile rotated"/, html)) == 2
      assert html =~ "width: 4.2500in; height: 3.2500in"
      # Second morceau : 3 po plus bas dans le plan.
      assert html =~ "left: 0.1250in; top: -2.8750in"
    end

    test "plateau recadré : colonnes et lignes écartées, le reste recollé", %{user: user} do
      map = map_fixture(user, calibrated: true)
      # 8 × 6 cases ; on retire la 1re colonne, la 4e et la dernière ligne.
      {:ok, map} = Maps.toggle_board_strip(map, :col, 0)
      {:ok, map} = Maps.toggle_board_strip(map, :col, 3)
      {:ok, map} = Maps.toggle_board_strip(map, :row, 5)
      assert AtelierMj.Orders.map_size_in(map) == {6.0, 5.0}

      url = AtelierMjWeb.Export.url(user, "/export/maps/#{map.id}?pw=2475&ph=2475")
      %{path: p, query: q} = URI.parse(url)
      html = build_conn() |> get("#{p}?#{q}") |> html_response(200)
      assert html =~ "width: 6.0000in; height: 5.0000in"
      # Deux morceaux : colonnes 2-3 puis 5-8, image entière dessous.
      assert length(Regex.scan(~r/class="block"/, html)) == 2
      assert html =~ "left: 0.0000in; top: 0.0000in; width: 2.0000in; height: 5.0000in"
      assert html =~ "left: 2.0000in; top: 0.0000in; width: 4.0000in; height: 5.0000in"
      assert html =~ "left: -1.0000in; top: 0.0000in"
      assert html =~ "left: -4.0000in; top: 0.0000in"
    end
  end
end
