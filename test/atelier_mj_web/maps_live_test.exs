defmodule AtelierMjWeb.MapsLiveTest do
  use AtelierMjWeb.ConnCase, async: true

  alias AtelierMj.{Maps, TestPNG}

  setup :register_and_log_in_user

  test "import d'une carte puis redirection vers le calibrage", %{conn: conn, user: user} do
    {:ok, view, html} = live(conn, ~p"/")
    assert html =~ "Mes cartes"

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
      |> form("#print-form", dungeon_map: %{paper: "a3", margin_in: "0.5"})
      |> render_change()

    assert html =~ "page(s)"
    assert html =~ "50 ppp"
    assert html =~ "faible"
    assert Maps.get_map(user, map.id).paper == "a3"

    html = conn |> get(~p"/print/maps/#{map.id}") |> html_response(200)
    assert html =~ "@page { size: 11.693in 16.535in; margin: 0; }"
    assert html =~ ~s(data-tile="A1")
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

  test "impossible d'accéder à la carte d'un autre utilisateur", %{conn: conn} do
    map = map_fixture(user_fixture())
    assert conn |> get(~p"/files/maps/#{map.id}") |> response(404)
    assert conn |> get(~p"/print/maps/#{map.id}") |> response(404)
    assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, ~p"/maps/#{map.id}")
  end
end
