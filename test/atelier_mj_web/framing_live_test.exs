defmodule AtelierMjWeb.FramingLiveTest do
  use AtelierMjWeb.ConnCase, async: true

  import AtelierMj.Fixtures
  alias AtelierMj.{Cards, TestPNG}

  setup :register_and_log_in_user

  # Paysage clair 300 × 150 avec un personnage sombre debout tout à droite.
  defp standing_right do
    TestPNG.encode(300, 150, fn x, y -> if x in 240..270 and y in 10..140, do: 30, else: 235 end)
  end

  defp card_with_image(user) do
    {:ok, card} = Cards.create_card(user, %{kind: "monster", name: "Gygan", data: %{}})
    {:ok, card} = Cards.set_image(card, tmp_png(standing_right()))
    card
  end

  @tag :mupdf
  test "dos de carte : cadrage automatique sur le sujet", %{user: user} do
    card = card_with_image(user)
    # Le point gardé au centre est sur le personnage, vers sa tête.
    assert %{"x" => x, "y" => y, "zoom" => zoom} = card.image_focus
    assert_in_delta x, 255 / 300, 0.08
    assert y < 0.5
    assert zoom >= 1.0 and zoom <= 1.6
  end

  @tag :mupdf
  test "page des cadrages : aperçus et cadrage automatique", %{conn: conn, user: user} do
    card = card_with_image(user)
    {:ok, card} = Cards.set_image_focus(card, 0.1, 0.9, 1.0)
    token_fixture(user, %{name: "Gobelin"})

    {:ok, view, html} = live(conn, ~p"/framing")
    # Le jeton du Gobelin et celui de la carte (créé avec elle).
    assert html =~ "Jetons (2)"
    assert html =~ "Dos de cartes (1)"
    assert html =~ "Gygan"

    view |> element("#framing-card-#{card.id} button", "Auto") |> render_click()
    assert Cards.get_card(user, card.id).image_focus["x"] > 0.6

    # « Régler » ouvre l'outil de recadrage de la carte.
    {:ok, _view, html} = live(conn, ~p"/cards/#{card.id}?framing=1")
    assert html =~ "auto-focus"
    assert html =~ ~s(data-ratio="0.71")
  end

  test "petites images : agrandies par IA d'un clic", %{conn: conn, user: user} do
    {:ok, card} = Cards.create_card(user, %{kind: "monster", name: "Harpie", data: %{}})
    {:ok, card} = Cards.set_image(card, tmp_png(TestPNG.grid(200, 260, 200)))

    {:ok, view, html} = live(conn, ~p"/framing")
    assert html =~ "petite image"
    view |> element("#upscale-small") |> render_click()

    card = Cards.get_card(user, card.id)
    assert AtelierMj.SmallImages.short_side(card.image_path) == 800
    assert render(view) =~ "image(s) agrandie(s)"
    refute has_element?(view, "#upscale-small")
  end
end
