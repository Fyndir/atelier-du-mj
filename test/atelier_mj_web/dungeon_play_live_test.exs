defmodule AtelierMjWeb.DungeonPlayLiveTest do
  use AtelierMjWeb.ConnCase, async: true

  alias AtelierMj.{Cards, Dungeons}

  setup :register_and_log_in_user

  setup %{user: user} do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Praxys", "levels" => "1"})
    [level] = d.levels
    map = map_fixture(user, calibrated: true)
    {:ok, level} = Dungeons.set_map(user, level, map.id)
    {:ok, harpie} = Cards.create_card(user, %{kind: "monster", name: "Harpie", data: %{}})
    {:ok, _} = Dungeons.add_card(user, level, harpie.id, :npc)

    {:ok, s6} =
      Dungeons.add_event(d, %{
        "title" => "S6. L'ascenseur",
        "text" => "Douze harpies tractent la cabine jusqu'au Paradis (S17).",
        "level_id" => level.id
      })

    {:ok, s17} = Dungeons.add_event(d, %{"title" => "S17. Le Paradis", "level_id" => level.id})
    %{dungeon: d, level: level, harpie: harpie, s6: s6, s17: s17}
  end

  test "fiche d'un point d'intérêt, renvoi et apparition des jetons", ctx do
    %{conn: conn, dungeon: d, level: level, harpie: harpie, s6: s6, s17: s17} = ctx
    {:ok, view, html} = live(conn, ~p"/dungeons/#{d.id}/play")
    assert html =~ "S6. L&#39;ascenseur"

    html = view |> element("#poi-#{s6.id} button") |> render_click()
    assert html =~ "poi-modal"
    assert html =~ "× 12"

    # Placer le point sur le plan, puis faire apparaître les harpies autour.
    view |> element("#place-poi") |> render_click()
    assert render(view) =~ "placing-banner"
    view |> element("#play-board") |> render_hook("board_click", %{"x" => 0.4, "y" => 0.6})
    assert %{x: 0.4, y: 0.6} = Dungeons.get_event(d, s6.id)
    assert has_element?(view, "#marker-#{s6.id}")

    view |> element("#marker-#{s6.id}") |> render_click()
    view |> element("#spawn-#{harpie.id}") |> render_click()
    pieces = Dungeons.list_pieces(level)
    assert length(pieces) == 12
    assert Enum.any?(pieces, &(&1.label == "Harpie 12"))
    # Serrées case par case autour du point (case : 50 px sur un plan de 400 × 300),
    # sans se recouvrir.
    cell = 50 / 400
    assert Enum.any?(pieces, &(&1.x == 0.4 and &1.y == 0.6))
    assert Enum.all?(pieces, &(abs(&1.x - 0.4) <= 2 * cell + 1.0e-6))

    for a <- pieces, b <- pieces, a.id < b.id do
      assert max(abs(a.x - b.x), abs(a.y - b.y) * 300 / 400) >= cell * 0.9
    end

    # Déplacer puis retirer un jeton.
    [p | _] = pieces

    view
    |> element("#play-board")
    |> render_hook("move_piece", %{"id" => p.id, "x" => 0.9, "y" => 0.1})

    assert %{x: 0.9} = Enum.find(Dungeons.list_pieces(level), &(&1.id == p.id))
    view |> element("#piece-#{p.id} .play-piece-remove") |> render_click()
    assert length(Dungeons.list_pieces(level)) == 11

    # Le renvoi « S17 » ouvre l'autre point d'intérêt.
    view |> element("#marker-#{s6.id}") |> render_click()
    html = view |> element("#poi-text .play-ref", "S17") |> render_click()
    assert html =~ "S17. Le Paradis"
    assert html =~ "poi-title"
    _ = s17

    view |> element("#poi-modal button[aria-label=Fermer]") |> render_click()
    view |> element("#clear-pieces") |> render_click()
    assert Dungeons.list_pieces(level) == []
  end

  test "jetons à l'échelle des cases du plan", %{conn: conn, user: user, dungeon: d, level: level} do
    {:ok, blemmye} =
      Cards.create_card(user, %{
        kind: "monster",
        name: "Blemmye",
        data: %{"meta" => "Géant de Très Grande taille, Chaotique Mauvais"}
      })

    {:ok, _} = Dungeons.spawn_pieces(user, level, blemmye.id, 1)
    {:ok, view, _} = live(conn, ~p"/dungeons/#{d.id}/play")

    # Plan calibré (fixture) : case = cell_w_px / width_px ; Très Grande = 3 cases.
    cell = Dungeons.play_cell(Dungeons.get_level(user, d.id, level.id))
    [piece] = Dungeons.list_pieces(level)
    assert render(view) =~ "width: #{Float.round(cell * 3 * 100, 3)}%; height: "
    assert has_element?(view, "#piece-#{piece.id}")

    # Réglage à la main : plus grand.
    view |> element("#scale-up") |> render_click()
    assert Dungeons.get_level(user, d.id, level.id).play_cell > cell

    # Une case détectée n'écrase pas un réglage existant.
    before = Dungeons.get_level(user, d.id, level.id).play_cell
    view |> element("#play-board") |> render_hook("grid_detected", %{"cell" => 0.1})
    assert Dungeons.get_level(user, d.id, level.id).play_cell == before
  end

  test "taille des créatures écrite en toutes lettres" do
    assert AtelierMj.Tokens.size_from_meta("Géant de Très Grande taille, Chaotique Mauvais") ==
             3.0

    assert AtelierMj.Tokens.size_from_meta("Monstruosité de Grande taille") == 2.0
    assert AtelierMj.Tokens.size_from_meta("Dragon de taille Gigantesque") == 4.0
    assert AtelierMj.Tokens.size_from_meta("Humanoïde de taille Moyenne") == 1.0
    assert AtelierMj.Tokens.size_from_meta("Élémentaire de taille G, Neutre") == 2.0
  end

  test "zoom du plan", %{conn: conn, dungeon: d} do
    {:ok, view, _} = live(conn, ~p"/dungeons/#{d.id}/play")
    assert render(view) =~ "width: 100%"
    view |> element("#zoom-in") |> render_click()
    assert render(view) =~ "width: 150%"
    view |> element("#zoom-in") |> render_click()
    view |> element("#zoom-out") |> render_click()
    assert render(view) =~ "width: 150%"
    view |> element("#zoom-reset") |> render_click()
    assert render(view) =~ "width: 100%"
  end

  test "lien depuis la préparation du donjon", %{conn: conn, dungeon: d} do
    {:ok, view, _} = live(conn, ~p"/dungeons/#{d.id}")
    assert has_element?(view, "#play-dungeon[href='/dungeons/#{d.id}/play']")
  end

  test "point d'intérêt changé d'étage depuis sa fiche", %{conn: conn, user: user} do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Temple", "levels" => "2"})
    [haut, bas] = d.levels

    {:ok, o7} =
      Dungeons.add_event(d, %{
        "title" => "O7. Grotte de l'oracle",
        "trigger" => "Marqueur 7 du plan « #{haut.name} »",
        "level_id" => haut.id
      })

    {:ok, o7} = Dungeons.place_event(o7, 0.3, 0.4)

    {:ok, view, _html} = live(conn, ~p"/dungeons/#{d.id}/play?level=#{haut.id}")
    view |> element("#poi-#{o7.id} button") |> render_click()
    assert has_element?(view, ~s(#poi-level option[value="#{haut.id}"][selected]))

    html = view |> form("#poi-level-form", level_id: bas.id) |> render_change()
    assert html =~ "déplacé vers"
    refute has_element?(view, "#poi-#{o7.id}")

    # Sur le nouvel étage : à replacer sur le plan, déclencheur mis à jour.
    moved = Dungeons.get_event(d, o7.id)
    assert moved.level_id == bas.id
    assert is_nil(moved.x) and is_nil(moved.y)
    assert moved.trigger == "Marqueur 7 du plan « #{bas.name} »"
  end

  test "point d'intérêt sur deux plans : le puits des mines", %{conn: conn, user: user} do
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Mines", "levels" => "2"})
    [haut, bas] = d.levels
    {:ok, _} = Dungeons.set_map(user, bas, map_fixture(user, calibrated: true).id)

    {:ok, f17} =
      Dungeons.add_event(d, %{"title" => "F17. Le puits profond", "level_id" => haut.id})

    {:ok, f17} = Dungeons.place_event(f17, 0.3, 0.2)

    {:ok, view, _html} = live(conn, ~p"/dungeons/#{d.id}/play?level=#{haut.id}")
    view |> element("#poi-#{f17.id} button") |> render_click()
    html = view |> form("#poi-also-form", level_id: bas.id) |> render_submit()
    assert html =~ "figure aussi sur"
    assert has_element?(view, "#poi-also-#{bas.id}")

    # Sur le plan du bas : présent, à placer, à sa propre position.
    {:ok, view, _html} = live(conn, ~p"/dungeons/#{d.id}/play?level=#{bas.id}")
    assert has_element?(view, "#poi-#{f17.id}")
    view |> element("#poi-#{f17.id} button") |> render_click()
    view |> element("#place-poi") |> render_click()
    view |> element("#play-board") |> render_hook("board_click", %{"x" => 0.26, "y" => 0.21})

    # Sa position sur son étage ne bouge pas.
    assert %{x: 0.3, y: 0.2, level_id: lid} = Dungeons.get_event(d, f17.id)
    assert lid == haut.id
    assert [%{level_id: bid, x: 0.26, y: 0.21}] = Dungeons.placements_by_event(d)[f17.id]
    assert bid == bas.id

    # Changé d'étage vers le bas : il n'y figure plus « en plus ».
    {:ok, _} = Dungeons.update_event(Dungeons.get_event(d, f17.id), %{"level_id" => bas.id})
    assert Dungeons.placements_by_event(d) == %{}
  end
end
