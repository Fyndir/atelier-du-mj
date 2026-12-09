defmodule AtelierMjWeb.CardsLiveTest do
  use AtelierMjWeb.ConnCase, async: true

  alias AtelierMj.Cards
  alias AtelierMj.Fixtures.StatBlocks

  setup :register_and_log_in_user

  test "import d'une fiche AideDD", %{conn: conn, user: user} do
    {:ok, view, _html} = live(conn, ~p"/cards")

    view
    |> form("#aidedd-form",
      aidedd: %{url: "https://www.aidedd.org/monster/fr/rodeur-des-tourbieres"}
    )
    |> render_submit()

    {path, flash} = assert_redirect(view)
    assert flash["info"] =~ "Fiche importée"
    [card] = Cards.list_cards(user)
    assert path == ~p"/cards/#{card.id}"
    assert card.source_url =~ "aidedd.org"
  end

  test "import refusé hors AideDD, erreur réseau signalée", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/cards")

    html = view |> form("#aidedd-form", aidedd: %{url: "https://exemple.com"}) |> render_submit()
    assert html =~ "Collez l&#39;adresse d&#39;une fiche AideDD"

    view
    |> form("#aidedd-form", aidedd: %{url: "https://www.aidedd.org/monster/fr/inconnu"})
    |> render_submit()

    assert render_async(view) =~ "Fiche introuvable sur AideDD."
  end

  test "photo lue (texte OCR envoyé par le navigateur)", %{conn: conn, user: user} do
    {:ok, view, _html} = live(conn, ~p"/cards")
    render_hook(view, "ocr_text", %{"text" => StatBlocks.spell_text()})
    {path, _flash} = assert_redirect(view)

    [card] = Cards.list_cards(user)
    assert path == ~p"/cards/#{card.id}"
    assert card.kind == "spell"
    assert card.data["range"] == "18 mètres"
  end

  test "édition, aperçu et impression", %{conn: conn, user: user} do
    %{kind: kind, name: name, data: data} =
      AtelierMj.Cards.Parser.parse(StatBlocks.monster_text())

    {:ok, card} = Cards.create_card(user, %{kind: kind, name: name, data: data})

    {:ok, view, html} = live(conn, ~p"/cards/#{card.id}")
    assert html =~ "data-card-source"
    assert html =~ "Rôdeur des tourbières"

    view
    |> form("#card-form", card: %{name: "Rôdeur ancien", data: %{"ac" => "16"}})
    |> render_change()

    card = Cards.get_card(user, card.id)
    assert card.name == "Rôdeur ancien"
    assert card.data["ac"] == "16"
    # Les autres champs sont conservés.
    assert card.data["hp"] == "45 (7d8 + 14)"
    assert length(card.data["sections"]) == 3

    view |> element("#add-section") |> render_click()
    assert length(Cards.get_card(user, card.id).data["sections"]) == 4

    html = view |> form("#preview-format", %{format: "tarot"}) |> render_change()
    assert html =~ ~s(data-format="tarot")

    html = conn |> get(~p"/print/cards?ids=#{card.id}&format=a6") |> html_response(200)
    assert html =~ ~s(data-width="105")
    assert html =~ ~s(data-height="148")
    assert html =~ "Rôdeur ancien"

    # Les cartes d'un autre utilisateur ne sont jamais imprimées.
    other = user_fixture()

    html =
      conn |> log_in_user(other) |> get(~p"/print/cards?ids=#{card.id}") |> html_response(200)

    refute html =~ "Rôdeur ancien"
  end

  test "nouvelle carte vierge et sélection à imprimer", %{conn: conn, user: user} do
    {:ok, view, _html} = live(conn, ~p"/cards")
    view |> element("button[phx-value-kind=item]") |> render_click()
    {_path, _} = assert_redirect(view)
    [card] = Cards.list_cards(user)
    assert card.kind == "item"

    {:ok, view, _html} = live(conn, ~p"/cards")
    view |> element("#select-all") |> render_click()
    view |> form("#card-format", %{format: "tarot"}) |> render_change()
    assert view |> element("#print-cards") |> render() =~ "format=tarot"
    assert view |> element("#print-cards") |> render() =~ "ids=#{card.id}"
  end
end
