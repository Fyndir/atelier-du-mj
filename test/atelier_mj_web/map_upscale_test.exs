defmodule AtelierMjWeb.MapUpscaleTest do
  use AtelierMjWeb.ConnCase, async: true

  import AtelierMj.Fixtures
  alias AtelierMj.Maps
  alias AtelierMj.Maps.DungeonMap

  setup :register_and_log_in_user

  test "agrandir ×4 : dimensions et calibrage suivent, retour possible", %{user: user} do
    map = map_fixture(user, calibrated: true)
    before = map.image_path

    {:ok, _} = Maps.upscale(map)
    map = Maps.get_map(user, map.id)

    assert DungeonMap.upscaled?(map)
    assert {map.width_px, map.height_px} == {1600, 1200}
    assert map.cell_w_px == 200.0 and map.cell_h_px == 200.0
    assert map.upscaled_from_path == before
    assert {:error, :already} = Maps.upscale(map)
    # Même découpage à l'impression : la case reste d'un pouce.
    assert Maps.page_counts(map) == Maps.page_counts(map_fixture(user, calibrated: true))

    {:ok, map} = Maps.undo_upscale(map)
    assert {map.width_px, map.height_px, map.cell_w_px} == {400, 300, 50.0}
    assert map.image_path == before
    refute DungeonMap.upscaled?(map)
  end

  test "trop grande pour être agrandie", %{user: user} do
    map = map_fixture(user, width: 2600, height: 100, cell: 50)
    assert {:error, :too_large} = Maps.upscale(map)
  end

  test "bouton dans la page de la map", %{conn: conn, user: user} do
    map = map_fixture(user, calibrated: true)
    {:ok, view, html} = live(conn, ~p"/maps/#{map.id}")
    assert html =~ "Résolution à l&#39;impression : 50 ppp"

    view |> element("#upscale-button") |> render_click()
    html = render(view)
    assert html =~ "Image agrandie ×4 par IA"
    assert html =~ "200 ppp"

    view |> element("#undo-upscale") |> render_click()
    assert render(view) =~ "Agrandir par IA (×4)"
  end
end
