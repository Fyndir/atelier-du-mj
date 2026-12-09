defmodule AtelierMj.PrintingTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Printing.{Paper, SheetLayout, Tiler}

  defp params(overrides) do
    Map.merge(
      %{
        width_px: 1000,
        height_px: 1500,
        cell_w_px: 100.0,
        cell_h_px: 100.0,
        offset_x: 0.0,
        offset_y: 0.0,
        cell_size_in: 1.0,
        paper: "a4",
        orientation: "portrait",
        margin_in: 0.25
      },
      overrides
    )
  end

  describe "Paper" do
    test "A4 portrait et paysage en pouces" do
      assert {w, h} = Paper.dimensions("a4")
      assert_in_delta w, 8.268, 0.001
      assert_in_delta h, 11.693, 0.001
      assert Paper.dimensions("a4", "landscape") == {h, w}
    end

    test "zone imprimable" do
      assert {w, h} = Paper.printable_area("letter", "portrait", 0.5)
      assert_in_delta w, 7.5, 1.0e-9
      assert_in_delta h, 10.0, 1.0e-9
    end
  end

  describe "Tiler.plan/1" do
    test "découpe alignée sur la grille, 1 case = 1 pouce" do
      assert {:ok, plan} = Tiler.plan(params(%{}))
      # A4 - 2×0,25 po = 7,77 × 11,19 po → 7 × 11 cases par tuile.
      assert plan.cells_per_tile == {7, 11}
      assert {plan.cells_x, plan.cells_y} == {10, 15}
      assert {plan.cols, plan.rows} == {2, 2}
      assert length(plan.tiles) == 4

      [first | _] = plan.tiles
      assert first.label == "A1"
      assert {first.src_x, first.src_y, first.src_w, first.src_h} == {0.0, 0.0, 700.0, 1100.0}
      assert {first.width_in, first.height_in} == {7.0, 11.0}

      last = List.last(plan.tiles)
      assert last.label == "B2"
      assert {last.cells_w, last.cells_h} == {3, 4}
      assert last.src_x == 700.0
    end

    test "un décalage de grille ajoute la case partielle du bord" do
      assert {:ok, plan} = Tiler.plan(params(%{offset_x: 30.0}))
      assert plan.origin_x == -70.0
      assert plan.cells_x == 11
    end

    test "une bande très fine en bord d'image est ignorée" do
      assert {:ok, plan} = Tiler.plan(params(%{offset_x: 10.0}))
      assert plan.origin_x == 10.0
      assert plan.cells_x == 10
    end

    test "la taille de case imprimée change le nombre de cases par tuile" do
      assert {:ok, plan} = Tiler.plan(params(%{cell_size_in: 0.5}))
      assert plan.cells_per_tile == {15, 22}
      assert length(plan.tiles) == 1
    end

    test "le paysage peut réduire le nombre de pages" do
      # 15 × 7 cases : 3 pages en portrait, 2 en paysage.
      counts = Tiler.page_counts(params(%{width_px: 1500, height_px: 700}))
      assert counts["landscape"] < counts["portrait"]
    end

    test "erreurs" do
      assert {:error, :not_calibrated} = Tiler.plan(params(%{cell_w_px: nil}))
      assert {:error, :cell_larger_than_page} = Tiler.plan(params(%{cell_size_in: 9.0}))
    end
  end

  describe "SheetLayout.layout/5" do
    defp token(id, w, h \\ nil), do: %{id: id, name: "t#{id}", width_in: w, height_in: h || w}

    test "range les jetons par lignes" do
      layout = SheetLayout.layout([{token(1, 1.0), 10}], "a4", "portrait", 0.25, 0.1)
      assert [page] = layout.pages
      assert length(page) == 10
      # 7 jetons de 1 po par ligne de 7,77 po (espacement 0,1 po).
      assert Enum.count(page, &(&1.y == 0.0)) == 7
      assert Enum.at(page, 7).y == 1.1
    end

    test "passe à la page suivante quand la page est pleine" do
      layout = SheetLayout.layout([{token(1, 2.0), 20}], "a4", "portrait", 0.25, 0.1)
      # 3 par ligne × 5 lignes = 15 par page.
      assert Enum.map(layout.pages, &length/1) == [15, 5]
    end

    test "les grands jetons passent en premier, les trop grands sont signalés" do
      layout =
        SheetLayout.layout(
          [{token(1, 1.0), 2}, {token(2, 3.0), 1}, {token(3, 12.0), 1}],
          "a4",
          "portrait",
          0.25,
          0.1
        )

      assert [[first | _]] = layout.pages
      assert first.token.id == 2
      assert [%{id: 3}] = layout.too_large
    end
  end
end
