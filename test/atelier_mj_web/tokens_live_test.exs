defmodule AtelierMjWeb.TokensLiveTest do
  use AtelierMjWeb.ConnCase, async: true

  alias AtelierMj.{TestPNG, Tokens}

  setup :register_and_log_in_user

  test "import de jetons avec taille par défaut", %{conn: conn, user: user} do
    {:ok, view, _html} = live(conn, ~p"/tokens")

    upload =
      file_input(view, "#token-upload-form", :tokens, [
        %{name: "dragon.png", content: TestPNG.solid(32, 32), type: "image/png"}
      ])

    render_upload(upload, "dragon.png")

    html =
      view
      |> form("#token-upload-form", defaults: %{size: "2.0", shape: "circle"})
      |> render_submit()

    assert html =~ "1 jeton(s) importé(s)"

    assert [%{name: "dragon", width_in: 2.0, height_in: 2.0, shape: "circle"}] =
             Tokens.list_tokens(user)
  end

  test "modification de la taille en pouces", %{conn: conn, user: user} do
    token = token_fixture(user)
    {:ok, view, _html} = live(conn, ~p"/tokens")

    view
    |> form("#token-form-#{token.id}", token: %{width_in: "1.5", height_in: "1.25"})
    |> render_change()

    assert %{width_in: 1.5, height_in: 1.25} = Tokens.get_token(user, token.id)

    html =
      view
      |> form("#token-form-#{token.id}", token: %{width_in: "0.1"})
      |> render_change()

    assert html =~ "entre 0,25 et 10 pouces"

    view |> element(~s(#token-#{token.id} button[phx-value-size="3.0"])) |> render_click()
    assert %{width_in: 3.0, height_in: 3.0} = Tokens.get_token(user, token.id)
  end

  test "planche : quantités, aperçu et impression", %{conn: conn, user: user} do
    token = token_fixture(user)
    {:ok, view, _html} = live(conn, ~p"/sheets")

    {:error, {:live_redirect, %{to: to}}} =
      view
      |> form("#new-sheet-form", sheet: %{name: "Embuscade", paper: "letter"})
      |> render_submit()

    {:ok, view, _html} = live(conn, to)
    view |> element(~s(#qty-#{token.id} button[phx-value-by="1"])) |> render_click()

    html =
      view
      |> element(~s(#qty-#{token.id} form))
      |> render_change(%{"token_id" => token.id, "qty" => "12"})

    assert html =~ "12 jeton(s)"

    [sheet] = Tokens.list_sheets(user)
    html = conn |> get(~p"/print/sheets/#{sheet.id}") |> html_response(200)
    assert html =~ "@page { size: 8.5in 11in; margin: 0; }"
    assert length(Regex.scan(~r/data-token=/, html)) == 12
    refute html =~ ~s(data-side="back")

    # Recto verso : chaque jeton a son verso sur la page suivante.
    view |> element(~s(#qty-#{token.id} input[type=checkbox])) |> render_click()
    assert render(view) =~ "dont 12 recto verso"
    html = conn |> get(~p"/print/sheets/#{sheet.id}") |> html_response(200)
    assert length(Regex.scan(~r/data-side="back"/, html)) == 12
    assert html =~ "recto verso"

    # Jeton à plier.
    view |> form("#sheet-form", sheet: %{double_sided_mode: "fold"}) |> render_change()
    html = conn |> get(~p"/print/sheets/#{sheet.id}") |> html_response(200)
    assert length(Regex.scan(~r/data-side="fold"/, html)) == 12
  end

  test "ajout d'un verso à un jeton", %{conn: conn, user: user} do
    token = token_fixture(user)
    {:ok, view, _html} = live(conn, ~p"/tokens")

    view |> element("#pick-back-#{token.id}") |> render_click()

    back =
      file_input(view, "#back-form-#{token.id}", :back, [
        %{name: "dos.png", content: TestPNG.solid(20, 20, 30), type: "image/png"}
      ])

    assert render_upload(back, "dos.png") =~ "Verso enregistré"
    assert Tokens.get_token(user, token.id).back_image_path
    assert conn |> get(~p"/files/tokens/#{token.id}/back") |> response(200)
  end

  test "aperçu à la taille du jeton, même cadré sur un visage", %{conn: conn, user: user} do
    token =
      token_fixture(user, %{
        width_in: 1.0,
        height_in: 1.0,
        crop: %{"x" => 0.2, "y" => 0.1, "w" => 0.4, "h" => 0.4}
      })

    {:ok, _view, html} = live(conn, ~p"/tokens")

    # Un seul attribut style : le cadrage ; la taille d'aperçu (80 px, fixe) est
    # celle de son cadre, qui porte aussi l'anneau des jetons ronds.
    doc = Floki.parse_document!(html)
    [img] = Floki.find(doc, "#token-#{token.id} .token-preview img:not(.token-ring)")
    {"img", attrs, _} = img
    assert [style] = for({"style", s} <- attrs, do: s)
    assert style =~ "object-view-box"
    [{"span", frame, _}] = Floki.find(doc, "#token-#{token.id} .token-ringed")
    assert {"style", "width: 80.0px" <> _} = List.keyfind(frame, "style", 0)
  end

  test "recadrage à la main d'un jeton, puis retour au cadrage automatique", %{
    conn: conn,
    user: user
  } do
    token = token_fixture(user)
    {:ok, view, _html} = live(conn, ~p"/tokens")

    view |> element("#frame-btn-#{token.id}") |> render_click()

    # Image 200 × 100 : carré de 50 px (zoom 50 %) centré sur (0,9 ; 0,5), calé dans l'image.
    view
    |> element("#framer-#{token.id}")
    |> render_hook("frame_token", %{
      "id" => token.id,
      "x" => 0.9,
      "y" => 0.5,
      "zoom" => 0.5,
      "iw" => 200,
      "ih" => 100
    })

    assert %{"x" => 0.75, "y" => 0.25, "w" => 0.25, "h" => 0.5} =
             Tokens.get_token(user, token.id).crop

    view |> element("button[phx-click=auto_frame]") |> render_click()
    assert render(view) =~ "Cadrage automatique rétabli"
  end

  test "anneau à frise sur le recto des jetons ronds seulement", %{conn: conn, user: user} do
    round = token_fixture(user, %{shape: "circle"})
    square = token_fixture(user, %{shape: "square"})

    {:ok, _view, html} = live(conn, ~p"/tokens")

    rings = fn html, id ->
      html |> Floki.parse_document!() |> Floki.find("#token-#{id} .token-ring")
    end

    assert [_] = rings.(html, round.id)
    assert [] = rings.(html, square.id)

    {:ok, view, _html} = live(conn, ~p"/sheets")

    {:error, {:live_redirect, %{to: to}}} =
      view
      |> form("#new-sheet-form", sheet: %{name: "Anneaux", paper: "letter"})
      |> render_submit()

    {:ok, view, _html} = live(conn, to)

    for t <- [round, square],
        do: view |> element(~s(#qty-#{t.id} button[phx-value-by="1"])) |> render_click()

    # Recto verso : l'anneau reste au recto.
    view |> element(~s(#qty-#{round.id} input[type=checkbox])) |> render_click()

    [sheet] = Tokens.list_sheets(user)
    html = conn |> get(~p"/print/sheets/#{sheet.id}") |> html_response(200)
    doc = Floki.parse_document!(html)
    assert length(Floki.find(doc, ~s(.token[data-side="front"] .token-ring))) == 1
    assert Floki.find(doc, ~s(.token[data-side="back"] .token-ring)) == []
    assert html =~ "/images/token-ring.svg"
    assert conn |> get("/images/token-ring.svg") |> response(200) =~ "<svg"
  end
end
