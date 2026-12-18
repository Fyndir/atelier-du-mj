defmodule AtelierMjWeb.MapStraightenTest do
  use AtelierMjWeb.ConnCase, async: true

  alias AtelierMj.{Cards, Dungeons, Maps, Repo, Storage, TestPNG}
  alias AtelierMj.Dungeons.{Event, Piece}

  setup :register_and_log_in_user

  # Étage dont le plan est `map`, avec un point d'intérêt et un jeton posés.
  defp placed(user, map, {x, y}) do
    {:ok, dungeon} = Dungeons.create_dungeon(user, %{"name" => "Crypte", "levels" => 1})
    level = hd(dungeon.levels)
    {:ok, level} = Dungeons.set_map(user, level, map.id)
    {:ok, card} = Cards.create_card(user, %{kind: "monster", name: "Goule", data: %{}})

    event =
      Repo.insert!(%Event{
        dungeon_id: dungeon.id,
        level_id: level.id,
        number: 1,
        title: "A1. Entrée",
        x: x,
        y: y
      })

    piece = Repo.insert!(%Piece{level_id: level.id, card_id: card.id, label: "Goule", x: x, y: y})
    {event, piece}
  end

  defp position(%Event{id: id}), do: Repo.get!(Event, id) |> then(&{&1.x, &1.y})
  defp position(%Piece{id: id}), do: Repo.get!(Piece, id) |> then(&{&1.x, &1.y})

  defp assert_close({x, y}, {ex, ey}) do
    assert_in_delta x, ex, 1.0e-6
    assert_in_delta y, ey, 1.0e-6
  end

  test "image redressée : nouvelle taille, originale gardée, calibrage et positions suivent",
       %{user: user} do
    map = map_fixture(user, width: 200, height: 100, calibrated: true)
    {event, piece} = placed(user, map, {0.25, 0.5})
    {:ok, map} = Maps.toggle_board_strip(map, :col, 0)
    assert map.board_skip_cols == [0]

    # Rotation de 90° : l'image de 200×100 devient 100×200.
    assert {:ok, map} = Maps.save_straightened_image(map, tmp_png(TestPNG.solid(100, 200)), 90)

    assert {map.width_px, map.height_px} == {100, 200}
    assert {map.original_width_px, map.original_height_px} == {200, 100}
    assert map.rotation_deg == 90.0
    assert {:ok, original} = Storage.absolute_path(map.original_image_path)
    assert File.exists?(original)
    # Les cases ont bougé : calibrage à refaire.
    refute AtelierMj.Maps.DungeonMap.calibrated?(map)
    # Colonnes et lignes écartées du plateau : numérotation à refaire.
    assert map.board_skip_cols == []

    # (0,25 ; 0,5) tourne de 90° autour du centre : (0,5 ; 0,25).
    assert_close(position(event), {0.5, 0.25})
    assert_close(position(piece), {0.5, 0.25})

    # Retour à l'original : taille et positions d'avant.
    assert {:ok, map} = Maps.restore_original(map)
    assert {map.width_px, map.height_px} == {200, 100}
    assert map.rotation_deg == 0.0
    refute map.original_image_path
    assert_close(position(event), {0.25, 0.5})
    assert_close(position(piece), {0.25, 0.5})
  end

  test "deux redressements : l'angle s'additionne, l'originale reste la première",
       %{user: user} do
    map = map_fixture(user, width: 200, height: 100)
    first = map.image_path

    {:ok, map} = Maps.save_straightened_image(map, tmp_png(TestPNG.solid(210, 120)), 5)
    {:ok, map} = Maps.save_straightened_image(map, tmp_png(TestPNG.solid(220, 130)), -2)

    assert map.rotation_deg == 3.0
    assert map.original_image_path == first
    assert {map.original_width_px, map.original_height_px} == {200, 100}
  end

  test "rotations successives : le canevas suit l'image d'origine, il ne grandit pas",
       %{user: user} do
    map = map_fixture(user, width: 1140, height: 1500)
    {event, _piece} = placed(user, map, {0.25, 0.5})
    # Jamais tournée : canevas qui contient l'image entière (calculé par le navigateur).
    assert Maps.straighten_target(map, 45) == nil

    {:ok, map} = Maps.save_straightened_image(map, tmp_png(TestPNG.solid(1867, 1867)), 45)
    # 45° puis -90° : l'image d'origine tournée de -45°, pas l'image tournée retournée.
    assert Maps.straighten_target(map, -90) == {1867, 1867}
    {:ok, map} = Maps.save_straightened_image(map, tmp_png(TestPNG.solid(1867, 1867)), -90)
    assert map.rotation_deg == -45.0
    # Retour à 0° : la taille d'origine, pas 2640 × 2640.
    assert Maps.straighten_target(map, 45) == {1140, 1500}
    {:ok, map} = Maps.save_straightened_image(map, tmp_png(TestPNG.solid(1140, 1500)), 45)
    assert map.rotation_deg == 0.0
    assert_close(position(event), {0.25, 0.5})

    # Toujours restaurable, même revenue à 0°.
    assert AtelierMj.Maps.DungeonMap.straightened?(map)
    assert {:ok, map} = Maps.restore_original(map)
    assert {map.width_px, map.height_px} == {1140, 1500}
    assert_close(position(event), {0.25, 0.5})
  end

  test "un demi-tour et plus : angle ramené entre -180 et 180°", %{user: user} do
    map = map_fixture(user, width: 200, height: 100)
    {:ok, map} = Maps.save_straightened_image(map, tmp_png(TestPNG.solid(100, 200)), 90)
    {:ok, map} = Maps.save_straightened_image(map, tmp_png(TestPNG.solid(200, 100)), 90)
    {:ok, map} = Maps.save_straightened_image(map, tmp_png(TestPNG.solid(100, 200)), 90)
    assert map.rotation_deg == -90.0
    assert Maps.straighten_target(map, 90) == {200, 100}
  end

  test "image agrandie par IA : pas de redressement", %{user: user} do
    map = map_fixture(user)
    map = map |> Ecto.Changeset.change(upscaled_from_path: map.image_path) |> Repo.update!()

    assert {:error, :upscaled} =
             Maps.save_straightened_image(map, tmp_png(TestPNG.solid(10, 10)), 10)
  end

  test "redresser à la main depuis la page de la carte", %{conn: conn, user: user} do
    map = map_fixture(user, width: 200, height: 100)
    {:ok, view, _html} = live(conn, ~p"/maps/#{map.id}")

    view |> form("#straighten-form", %{rotation: "90"}) |> render_submit()
    assert_push_event(view, "straighten", %{rotation: 90.0})

    # Le navigateur annonce la rotation puis renvoie l'image tournée.
    assert render_hook(view, "straightening", %{"rotation" => 90.0}) =~ "tournée de 90"

    upload =
      file_input(view, "#straightened-upload-form", :straightened, [
        %{name: "carte-redressee.png", content: TestPNG.solid(100, 200), type: "image/png"}
      ])

    assert render_upload(upload, "carte-redressee.png") =~ "image tournée de 90"
    assert_push_event(view, "detect", %{})
    assert has_element?(view, "#straightened-note")
    assert has_element?(view, ~s(#map-stage[data-straightened="true"]))

    map = Maps.get_map(user, map.id)
    assert {map.width_px, map.height_px, map.rotation_deg} == {100, 200, 90.0}

    # Retour à l'original : pas de nouvelle détection automatique (elle la
    # redresserait encore), calibrage manuel proposé.
    view |> element("#restore-original") |> render_click()
    assert Maps.get_map(user, map.id).rotation_deg == 0.0
    assert has_element?(view, ~s(#map-stage[data-straightened="false"]))
    refute has_element?(view, ~s(#map-stage[data-detect="true"]))
  end

  test "angle hors limites refusé", %{conn: conn, user: user} do
    map = map_fixture(user)
    {:ok, view, _html} = live(conn, ~p"/maps/#{map.id}")

    assert view |> form("#straighten-form", %{rotation: "120"}) |> render_submit() =~
             "Angle invalide"
  end
end
