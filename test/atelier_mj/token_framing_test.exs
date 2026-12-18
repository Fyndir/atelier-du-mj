defmodule AtelierMj.TokenFramingTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Tokens.Framing

  # Image grise w × h : fond clair, rectangle sombre aux coordonnées données.
  defp image(w, h, {x0, y0, x1, y1}) do
    for y <- 0..(h - 1), x <- 0..(w - 1), into: <<>> do
      if x in x0..x1 and y in y0..y1, do: <<40>>, else: <<235>>
    end
  end

  test "silhouette debout : carré calé en haut, sur la tête" do
    # Portrait 60 × 90, personnage de x 20 à 39, y 10 à 85.
    crop = Framing.subject_crop(60, 90, image(60, 90, {20, 10, 39, 85}))

    side = crop["w"] * 60
    assert_in_delta crop["h"] * 90, side, 0.5
    # Le carré commence près du haut de la silhouette et ne descend pas aux pieds.
    assert crop["y"] * 90 <= 12
    assert (crop["y"] + crop["h"]) * 90 < 70
    # Centré horizontalement sur le personnage.
    assert_in_delta (crop["x"] + crop["w"] / 2) * 60, 30, 3
  end

  test "créature large : carré centré sur elle" do
    # Paysage 90 × 60, créature de x 50 à 85, y 25 à 50.
    crop = Framing.subject_crop(90, 60, image(90, 60, {50, 25, 85, 50}))
    assert_in_delta (crop["x"] + crop["w"] / 2) * 90, 67.5, 6
    assert_in_delta (crop["y"] + crop["h"] / 2) * 60, 37.5, 8
  end

  test "visage : carré sur la tête, avec les épaules" do
    # Portrait 450 × 570, visage de x 65 à 185, y 76 à 240.
    face = %{"x" => 65 / 450, "y" => 76 / 570, "w" => 120 / 450, "h" => 164 / 570, "score" => 0.9}
    crop = Framing.face_square([face, %{face | "score" => 0.3, "x" => 0.6}], 450, 570)

    side = crop["w"] * 450
    assert_in_delta crop["h"] * 570, side, 0.5
    assert side > 164 * 2 and side <= 450
    # Le visage est dans le carré, dans sa moitié haute.
    assert crop["x"] * 450 <= 65 and (crop["x"] + crop["w"]) * 450 >= 185
    assert crop["y"] * 570 <= 76
    assert 76 + 164 / 2 - crop["y"] * 570 < side * 0.55
  end

  test "visage peu sûr : pas de cadrage sur lui" do
    assert Framing.face_square(
             [%{"x" => 0.1, "y" => 0.1, "w" => 0.2, "h" => 0.2, "score" => 0.4}],
             100,
             100
           ) == nil
  end

  test "image unie : pas de cadrage" do
    assert Framing.subject_crop(40, 40, :binary.copy(<<200>>, 1600)) == nil
  end

  test "style : vue sur le cadrage, position de secours" do
    style = Framing.style(%{"x" => 0.1, "y" => 0.0, "w" => 0.8, "h" => 0.5})
    assert style =~ "object-view-box: inset(0.0% 10.0% 50.0% 10.0%)"
    # Image deux fois plus haute que large : cadrage en haut → position 0 %.
    assert style =~ "object-position: 50.0% 0.0%"
    assert Framing.style(nil) == nil

    # Bords entiers ou qui débordent (rognés à l'entier 0) : pas de plantage.
    assert Framing.style(%{"x" => 0, "y" => -0.05, "w" => 1, "h" => 0.5}) =~
             "inset(0.0% 0.0% 55.0% 0.0%)"
  end
end
