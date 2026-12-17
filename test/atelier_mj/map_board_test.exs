defmodule AtelierMj.MapBoardTest do
  use AtelierMj.DataCase, async: true

  alias AtelierMj.Maps

  test "bandes : bords partiels comptés, éclats rattachés à la voisine" do
    user = user_fixture()
    map = map_fixture(user, calibrated: true)

    {:ok, map} =
      Maps.calibrate(map, %{
        cell_w_px: 50.0,
        cell_h_px: 50.0,
        offset_x: 20.0,
        offset_y: 5.0,
        calibration_source: "manual"
      })

    board = Maps.board(map)
    # 400 px, lignes à 20, 70… 370 : bande de 20 px à gauche, de 30 px à droite.
    assert Enum.map(board.cols, & &1.size) == [20.0] ++ List.duplicate(50.0, 7) ++ [30.0]
    # 300 px, lignes à 5 (éclat de 5 px rattaché), 55… 255 : 55 + 4 × 50 + 45.
    assert Enum.map(board.rows, & &1.size) == [55.0, 50.0, 50.0, 50.0, 50.0, 45.0]
  end

  test "garde au moins une colonne ; recalibrage : plateau entier" do
    user = user_fixture()
    map = map_fixture(user, calibrated: true, width: 100, height: 100)
    {:ok, map} = Maps.toggle_board_strip(map, :col, 0)
    assert {:error, :last} = Maps.toggle_board_strip(map, :col, 1)
    assert {:error, :unknown} = Maps.toggle_board_strip(map, :row, 9)

    {:ok, map} =
      Maps.calibrate(map, %{
        cell_w_px: 25.0,
        cell_h_px: 25.0,
        offset_x: 0.0,
        offset_y: 0.0,
        calibration_source: "manual"
      })

    assert map.board_skip_cols == []
    refute Maps.board(map).trimmed?
  end

  test "morceaux recollés" do
    board = %{
      cols: [
        %{i: 0, pos: 0.0, size: 10.0, kept: true},
        %{i: 1, pos: 10.0, size: 10.0, kept: false},
        %{i: 2, pos: 20.0, size: 10.0, kept: true}
      ],
      rows: [%{i: 0, pos: 0.0, size: 5.0, kept: true}]
    }

    assert Maps.board_blocks(board) == [
             %{src_x: 0.0, src_y: 0.0, w: 10.0, h: 5.0, dst_x: 0.0, dst_y: 0.0},
             %{src_x: 20.0, src_y: 0.0, w: 10.0, h: 5.0, dst_x: 10.0, dst_y: 0.0}
           ]
  end
end
