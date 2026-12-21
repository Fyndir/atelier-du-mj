defmodule AtelierMj.OcrRectsTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Campaigns.Ocr

  describe "merge_stacked/1 : un dessin coupé en deux à l'horizontale" do
    test "la bande du titre sous le plan le rejoint (île de Yonder)" do
      # Plan (cellules à 50 ppp) et bande du titre juste au-dessous.
      assert Ocr.merge_stacked([{5, 29, 36, 18}, {5, 47, 36, 6}]) == [{5, 29, 36, 24}]
    end

    test "deux morceaux qui se chevauchent n'en font qu'un (île Indigo)" do
      assert Ocr.merge_stacked([{4, 4, 36, 24}, {4, 24, 36, 8}]) == [{4, 4, 36, 28}]
    end

    test "deux illustrations côte à côte ou éloignées restent séparées" do
      side = [{2, 10, 18, 20}, {22, 10, 18, 20}]
      assert Enum.sort(Ocr.merge_stacked(side)) == side

      apart = [{2, 2, 36, 10}, {2, 30, 36, 10}]
      assert Enum.sort(Ocr.merge_stacked(apart)) == apart
    end

    test "une vignette étroite sous un grand dessin reste à part" do
      rects = [{2, 2, 36, 20}, {2, 22, 10, 8}]
      assert Enum.sort(Ocr.merge_stacked(rects)) == rects
    end
  end

  describe "widen_map/4" do
    test "le cadre descend tant que les lignes restent dessinées, puis une cellule de marge" do
      # Dessin sur les lignes 0..39 ; le bloc repéré s'arrêtait à 29.
      ink? = fn i, _j -> i < 40 end
      assert Ocr.widen_map({5, 5, 35, 25}, ink?, 42, 55) == {4, 0, 32, 41}
    end

    test "une ligne de texte courant (peu dessinée) n'est pas prise" do
      ink? = fn i, j -> i < 30 or (i == 31 and j < 8) end
      assert Ocr.widen_map({5, 5, 35, 25}, ink?, 42, 55) == {4, 0, 32, 31}
    end
  end
end
