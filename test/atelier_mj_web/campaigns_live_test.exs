defmodule AtelierMjWeb.CampaignsLiveTest do
  use AtelierMjWeb.ConnCase, async: true

  alias AtelierMj.Campaigns

  @pdf Path.expand("../fixtures/campagne-test.pdf", __DIR__)
  @moduletag :poppler

  setup :register_and_log_in_user

  test "envoi du PDF, fenêtre de sélection, génération", %{conn: conn, user: user} do
    {:ok, view, _} = live(conn, ~p"/campaigns")

    upload =
      file_input(view, "#pdf-form", :pdf, [
        %{name: "campagne-test.pdf", content: File.read!(@pdf), type: "application/pdf"}
      ])

    render_upload(upload, "campagne-test.pdf")
    {:error, {:live_redirect, %{to: to}}} = view |> form("#pdf-form") |> render_submit()

    {:ok, view, html} = live(conn, to)
    assert html =~ "2 donjon(s) identifié(s)"
    assert html =~ "La Crypte des Tisserands"
    assert html =~ "4 × squelette"
    assert html =~ "recherche AideDD"
    assert html =~ "bloc dans le livre"
    [import] = Campaigns.list_imports(user)
    assert conn |> get(~p"/files/imports/#{import.id}/img-003-000") |> response(200)
    assert conn |> get(~p"/files/imports/#{import.id}/..%2Fsource") |> response(404)

    # On ne garde que la crypte.
    view |> element(~s(#candidate-d2 input[type=checkbox])) |> render_click()

    view
    |> form("#generation-options", gen: %{name: "Campagne des brumes", loose: "false"})
    |> render_change()

    html = view |> element("#generate-campaign") |> render_click()
    assert html =~ "Campagne créée : 1 donjon(s)."

    import = Campaigns.get_import(user, import.id)
    campaign = Campaigns.get_campaign(user, import.campaign_id)
    assert campaign.name == "Campagne des brumes"
    assert Enum.map(campaign.dungeons, & &1.name) == ["La Crypte des Tisserands"]
    assert campaign.card_ids == []

    {:ok, _view, html} = live(conn, ~p"/campaigns/#{campaign.id}")
    assert html =~ "La Crypte des Tisserands"
  end

  test "l'import d'un autre utilisateur est inaccessible", %{conn: conn} do
    other = user_fixture()
    {:ok, import} = Campaigns.create_import(other, @pdf, "x.pdf")
    assert {:error, {:live_redirect, _}} = live(conn, ~p"/imports/#{import.id}")
    assert conn |> get(~p"/files/imports/#{import.id}/img-003-000") |> response(404)
  end

  test "cartes d'ensemble listées sur la page de la campagne", %{conn: conn, user: user} do
    map = AtelierMj.Fixtures.map_fixture(user)
    {:ok, campaign} = Campaigns.create_campaign(user, %{"name" => "Thyléa"})
    {:ok, _} = Campaigns.update_campaign(campaign, %{overview_map_ids: [map.id]})

    {:ok, view, _html} = live(conn, ~p"/campaigns/#{campaign.id}")
    assert has_element?(view, "#overview-#{map.id} a[href=\"/maps/#{map.id}\"]")
    refute has_element?(view, "#play-overview-#{map.id}")

    # Plan d'un niveau : mode interactif depuis la carte d'ensemble.
    {:ok, d} =
      AtelierMj.Dungeons.create_dungeon(user, %{"name" => "Cartes d'ensemble", "levels" => 1})

    AtelierMj.Dungeons.set_map(user, hd(d.levels), map.id)
    {:ok, view, _html} = live(conn, ~p"/campaigns/#{campaign.id}")

    assert has_element?(
             view,
             "#play-overview-#{map.id}[href=\"/dungeons/#{d.id}/play?level=#{hd(d.levels).id}\"]"
           )
  end

  test "donjons de la campagne dans l'ordre du livre", %{conn: conn, user: user} do
    {:ok, campaign} = Campaigns.create_campaign(user, %{"name" => "Thyléa"})

    for {name, page} <- [{"Arésie", 255}, {"Thyléa", 10}, {"Oracle", 33}] do
      {:ok, d} = AtelierMj.Dungeons.create_dungeon(user, %{"name" => name, "levels" => 1})
      AtelierMj.Dungeons.update_dungeon(d, %{campaign_id: campaign.id, book_page: page})
    end

    assert Enum.map(Campaigns.get_campaign(user, campaign.id).dungeons, & &1.name) ==
             ~w(Thyléa Oracle Arésie)

    {:ok, _view, html} = live(conn, ~p"/campaigns/#{campaign.id}")
    [_, after_thylea] = String.split(html, "Thyléa</a>", parts: 2)
    assert after_thylea =~ ~r/Oracle.*Arésie/s
  end
end
