defmodule AtelierMjWeb.TextCleaningTest do
  use AtelierMjWeb.ConnCase, async: true

  alias AtelierMj.{Maps, Storage, TestPNG}

  setup :register_and_log_in_user

  test "la case « effacer les textes » à l'import lance l'analyse", %{conn: conn, user: user} do
    {:ok, view, _html} = live(conn, ~p"/")

    upload =
      file_input(view, "#map-upload-form", :map, [
        %{name: "titre.png", content: TestPNG.grid(200, 150, 25), type: "image/png"}
      ])

    render_upload(upload, "titre.png")

    {:error, {:live_redirect, %{to: to}}} =
      view |> form("#map-upload-form", %{clean: "true"}) |> render_submit()

    [map] = Maps.list_maps(user)
    assert map.clean_requested

    {:ok, view, html} = live(conn, to)
    assert html =~ ~s(data-ocr="true")
    assert html =~ "Recherche des textes"

    html =
      render_hook(view, "ocr_done", %{
        "zones" => [
          %{"x" => 10, "y" => 10, "w" => 30, "h" => 12, "text" => "TITRE"},
          %{"x" => 100, "y" => 80, "w" => 20, "h" => 20, "text" => "14"}
        ]
      })

    assert html =~ "2 zone(s) à effacer"
    assert has_element?(view, "#zone-1")

    # Clic sur une zone : elle est conservée (retirée de la liste).
    view |> element("#zone-1") |> render_click()
    refute has_element?(view, "#zone-1")

    # Zone tracée à la main.
    view |> element("#zones-mode") |> render_click()
    render_hook(view, "add_zone", %{"x" => 50, "y" => 50, "w" => 10, "h" => 10})
    assert render(view) =~ "2 zone(s) à effacer"

    # Effacer : le navigateur reçoit les zones et le calibrage.
    view |> element("#erase-button") |> render_click()
    assert_push_event(view, "erase", %{zones: [_, _]})

    # Le navigateur renvoie l'image nettoyée.
    cleaned =
      file_input(view, "#cleaned-upload-form", :cleaned, [
        %{name: "carte-sans-textes.png", content: TestPNG.solid(200, 150), type: "image/png"}
      ])

    assert render_upload(cleaned, "carte-sans-textes.png") =~ "Textes effacés"

    map = Maps.get_map(user, map.id)
    assert map.original_image_path
    refute map.clean_requested
    assert {:ok, original} = Storage.absolute_path(map.original_image_path)
    assert File.exists?(original)

    # Retour à l'original.
    view |> element("#restore-original") |> render_click()
    map = Maps.get_map(user, map.id)
    refute map.original_image_path
    assert map.image_path =~ "maps/"
  end

  test "une image nettoyée de taille différente est refusée", %{user: user} do
    map = map_fixture(user)
    assert {:error, :size_mismatch} = Maps.save_cleaned_image(map, tmp_png(TestPNG.solid(10, 10)))
    refute Maps.get_map(user, map.id).original_image_path
  end

  test "un second nettoyage garde la toute première image d'origine", %{user: user} do
    map = map_fixture(user)
    original = map.image_path
    {:ok, map} = Maps.save_cleaned_image(map, tmp_png(TestPNG.solid(400, 300)))
    first_clean = map.image_path
    {:ok, map} = Maps.save_cleaned_image(map, tmp_png(TestPNG.solid(400, 300, 90)))
    assert map.original_image_path == original
    assert {:ok, path} = Storage.absolute_path(first_clean)
    refute File.exists?(path)
  end
end
