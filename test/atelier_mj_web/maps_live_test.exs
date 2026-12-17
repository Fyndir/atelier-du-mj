defmodule AtelierMjWeb.MapsLiveTest do
  use AtelierMjWeb.ConnCase, async: true

  alias AtelierMj.{Maps, TestPNG}

  setup :register_and_log_in_user

  test "import d'une carte puis redirection vers le calibrage", %{conn: conn, user: user} do
    {:ok, view, html} = live(conn, ~p"/")
    assert html =~ "Mes maps"

    upload =
      file_input(view, "#map-upload-form", :map, [
        %{name: "crypte.png", content: TestPNG.grid(200, 150, 25), type: "image/png"}
      ])

    render_upload(upload, "crypte.png")
    {:error, {:live_redirect, %{to: to}}} = view |> form("#map-upload-form") |> render_submit()

    [map] = Maps.list_maps(user)
    assert to == ~p"/maps/#{map.id}"
    assert map.name == "crypte"
  end

  test "calibrage détecté automatiquement puis validé", %{conn: conn, user: user} do
    map = map_fixture(user)
    {:ok, view, html} = live(conn, ~p"/maps/#{map.id}")
    assert html =~ "Recherche d&#39;une grille"

    html =
      render_hook(view, "auto_detected", %{
        "cell_w" => 50.2,
        "cell_h" => 49.8,
        "offset_x" => 0.5,
        "offset_y" => 0,
        "confidence" => 0.9
      })

    assert html =~ "Case étalon détectée"
    view |> form("#calib-form") |> render_submit()

    map = Maps.get_map(user, map.id)
    assert map.calibration_source == "auto"
    assert_in_delta map.cell_w_px, 50.2, 0.001
    assert has_element?(view, "#print-map")
  end

  test "sans grille détectée, placement manuel de la case étalon", %{conn: conn, user: user} do
    map = map_fixture(user)
    {:ok, view, _html} = live(conn, ~p"/maps/#{map.id}")

    html = render_hook(view, "auto_failed", %{})
    assert html =~ "Aucune case étalon détectée"
    assert html =~ "Placement manuel"

    # Rectangle couvrant 2 × 2 cases de 50 px.
    view |> form("#calib-form", calib: %{span: "2", square: "true"}) |> render_change()
    render_hook(view, "manual_rect", %{"x" => 100, "y" => 50, "w" => 101, "h" => 99})
    view |> form("#calib-form") |> render_submit()

    map = Maps.get_map(user, map.id)
    assert map.calibration_source == "manual"
    assert_in_delta map.cell_w_px, 50.0, 0.001
    assert_in_delta map.offset_x, 100.0, 0.001
  end

  test "réglages d'impression et page d'impression", %{conn: conn, user: user} do
    map = map_fixture(user, calibrated: true)
    {:ok, view, _html} = live(conn, ~p"/maps/#{map.id}")

    html =
      view
      |> form("#print-form", dungeon_map: %{paper: "a3", full_page: "false"})
      |> render_change()

    html =
      view
      |> form("#print-form", dungeon_map: %{margin_in: "0.5"})
      |> render_change()

    assert html =~ "page(s)"
    assert html =~ "50 ppp"
    assert html =~ "faible"
    assert Maps.get_map(user, map.id).paper == "a3"

    html = conn |> get(~p"/print/maps/#{map.id}") |> html_response(200)
    assert html =~ "@page { size: 11.693in 16.535in; margin: 0; }"
    assert html =~ ~s(data-tile="A1")
  end

  test "map sans grille : pas de calibrage, impression entière sur une feuille", %{
    conn: conn,
    user: user
  } do
    map = map_fixture(user)
    {:ok, view, _html} = live(conn, ~p"/maps/#{map.id}")

    html = view |> element("#gridless-form") |> render_change(%{"gridless" => "true"})
    assert html =~ "Map sans grille"
    assert html =~ "1 page"
    refute html =~ "calib-form"

    map = Maps.get_map(user, map.id)
    assert map.gridless
    {:ok, plan} = Maps.tile_plan(map)
    assert [tile] = plan.tiles
    # 400 × 300 px sur un A4 portrait en pleine page : toute la largeur.
    {pw, _ph} = AtelierMj.Printing.Paper.dimensions("a4", "portrait")
    assert_in_delta tile.width_in, pw, 0.01
    assert_in_delta tile.height_in, pw * 300 / 400, 0.01

    html = conn |> get(~p"/print/maps/#{map.id}") |> html_response(200)
    assert html =~ ~s(data-tile="A1")
    refute html =~ "Afficher la grille"

    {:ok, _view, html} = live(conn, ~p"/")
    assert html =~ "Sans grille"
    refute html =~ "À calibrer"

    # Retour à une map avec grille.
    {:ok, view, _html} = live(conn, ~p"/maps/#{map.id}")
    view |> element("#gridless-form") |> render_change(%{"gridless" => "false"})
    refute Maps.get_map(user, map.id).gridless
  end

  test "choix des tuiles à imprimer", %{conn: conn, user: user} do
    map = map_fixture(user, calibrated: true)
    # Grandes cases : la carte tient sur plusieurs pages.
    {:ok, map} = Maps.update_print_settings(map, %{cell_size_in: "3", margin_in: "0.25"})
    {:ok, plan} = Maps.tile_plan(map)
    assert [first, second | _] = Enum.map(plan.tiles, & &1.label)
    total = length(plan.tiles)

    # Par défaut : toutes les tuiles, toutes cochées.
    html = conn |> get(~p"/print/maps/#{map.id}") |> html_response(200)
    assert count(html, ~r/data-tile="/) == total
    assert count(html, ~r/name="tiles\[\]" value="[A-Z]\d+" checked/) == total

    # Cases cochées par le formulaire (avec la valeur vide toujours envoyée).
    html =
      conn
      |> get(~p"/print/maps/#{map.id}?#{[tiles: ["", first, second]]}")
      |> html_response(200)

    assert count(html, ~r/data-tile="/) == 2
    assert html =~ ~s(data-tile="#{first}")
    assert html =~ "2 page(s) sur #{total}"
    # La sélection est gardée en affichant la grille.
    assert html =~ "grid=1&amp;tiles=#{first}%2C#{second}"

    # Aucune case cochée : rien à imprimer.
    html = conn |> get(~p"/print/maps/#{map.id}?#{[tiles: [""]]}") |> html_response(200)
    assert count(html, ~r/data-tile="/) == 0
    assert html =~ "Aucune tuile cochée"
  end

  defp count(html, regex), do: length(Regex.scan(regex, html))

  test "écarter des tuiles au calibrage : l'impression en tient compte", %{
    conn: conn,
    user: user
  } do
    map = map_fixture(user, calibrated: true)
    {:ok, map} = Maps.update_print_settings(map, %{cell_size_in: "3", margin_in: "0.25"})
    {:ok, plan} = Maps.tile_plan(map)
    [first | _] = labels = Enum.map(plan.tiles, & &1.label)
    total = length(labels)

    {:ok, view, html} = live(conn, ~p"/maps/#{map.id}")
    assert html =~ "#{total} / #{total} tuile(s) à imprimer"

    # Clic sur une tuile de la map : écartée, et enregistrée avec la map.
    html = view |> element("#tile-#{first}") |> render_click()
    assert html =~ "#{total - 1} / #{total} tuile(s) à imprimer"
    assert Maps.get_map(user, map.id).excluded_tiles == [first]

    # L'impression part de ce choix…
    html = conn |> get(~p"/print/maps/#{map.id}") |> html_response(200)
    assert count(html, ~r/data-tile="/) == total - 1
    refute html =~ ~s(data-tile="#{first}")

    # … mais « Tout cocher » sur la page d'impression les reprend toutes.
    html =
      conn |> get(~p"/print/maps/#{map.id}?#{[tiles: labels]}") |> html_response(200)

    assert count(html, ~r/data-tile="/) == total

    # Un second clic la reprend ; changer l'échelle remet le choix à zéro.
    view |> element("#tile-#{first}") |> render_click()
    assert Maps.get_map(user, map.id).excluded_tiles == []
    view |> element("#tile-#{first}") |> render_click()
    {:ok, map} = Maps.update_print_settings(Maps.get_map(user, map.id), %{cell_size_in: "2"})
    assert map.excluded_tiles == []
  end

  test "renommer une map", %{conn: conn, user: user} do
    map = map_fixture(user)
    {:ok, view, _html} = live(conn, ~p"/maps/#{map.id}")

    html = view |> form("#map-rename", %{"name" => "  Terres de Thyléa "}) |> render_submit()
    assert html =~ "Map renommée."
    assert Maps.get_map(user, map.id).name == "Terres de Thyléa"

    html = view |> form("#map-rename", %{"name" => ""}) |> render_submit()
    assert html =~ "Nom invalide"
  end

  test "impossible d'accéder à la carte d'un autre utilisateur", %{conn: conn} do
    map = map_fixture(user_fixture())
    assert conn |> get(~p"/files/maps/#{map.id}") |> response(404)
    assert conn |> get(~p"/print/maps/#{map.id}") |> response(404)
    assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, ~p"/maps/#{map.id}")
  end

  test "plateau de la boîte : choix des colonnes et lignes", %{conn: conn, user: user} do
    map = map_fixture(user, calibrated: true)
    {:ok, view, html} = live(conn, ~p"/maps/#{map.id}")
    assert html =~ "8 × 6 cases"

    html = view |> element("#board-mode") |> render_click()
    assert html =~ ~s(id="board-editor")

    view |> element("#board-col-7") |> render_click()
    html = view |> element("#board-row-0") |> render_click()
    assert html =~ "7 × 5 cases"
    assert html =~ "map entière : 8 × 6 cases"
    assert Maps.get_map(user, map.id).board_skip_cols == [7]

    html = view |> element("#board-reset") |> render_click()
    assert html =~ "8 × 6 cases"
    assert Maps.get_map(user, map.id).board_skip_rows == []
  end
end
