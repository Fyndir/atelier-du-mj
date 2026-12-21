defmodule AtelierMj.ImportCorrectionsTest do
  # Réglage global de la fausse détection de grille : pas en parallèle.
  use AtelierMj.DataCase, async: false

  import Ecto.Query
  alias AtelierMj.{Campaigns, Cards, Dungeons, ImageInfo, Maps, Repo, Storage}
  alias AtelierMj.Campaigns.Corrections
  alias AtelierMj.TestPNG

  @pdf Path.expand("../fixtures/campagne-test.pdf", __DIR__)
  @moduletag :poppler

  defp png(w, h) do
    path = Path.join(System.tmp_dir!(), "cor-#{System.unique_integer([:positive])}.png")
    File.write!(path, TestPNG.solid(w, h))
    on_exit(fn -> File.rm(path) end)
    path
  end

  defp import_book(user) do
    {:ok, import} = Campaigns.create_import(user, @pdf, "campagne-test.pdf")
    import = Campaigns.get_import(user, import.id)

    {:ok, _} =
      Campaigns.generate(user, import, %{"name" => "Brumes", "dungeons" => ["d1", "d2"]})

    import = Campaigns.get_import(user, import.id)
    assert import.status == "generated"
    {import, Campaigns.get_campaign(user, import.campaign_id)}
  end

  defp plan(user, campaign, name) do
    d = Enum.find(campaign.dungeons, &(&1.name == name))
    Maps.get_map(user, hd(Dungeons.get_dungeon(user, d.id).levels).map_id)
  end

  test "un plan réglé retrouve ses réglages au réimport" do
    user = user_fixture()
    {_, campaign} = import_book(user)
    map = plan(user, campaign, "La Crypte des Tisserands")
    assert is_nil(map.cell_w_px)

    {:ok, map} =
      Maps.calibrate(map, %{
        cell_w_px: 20,
        cell_h_px: 21.5,
        offset_x: 3,
        offset_y: 4,
        calibration_source: "manual"
      })

    {:ok, _} = Maps.toggle_board_strip(map, :col, 1)

    {_, again} = import_book(user)
    copy = plan(user, again, "La Crypte des Tisserands")
    refute copy.id == map.id
    assert {copy.cell_w_px, copy.cell_h_px, copy.offset_x} == {20.0, 21.5, 3.0}
    assert copy.board_skip_cols == [1]
    # Son propre fichier, pas celui de l'ancien plan.
    refute copy.image_path == map.image_path
    {:ok, abs} = Storage.absolute_path(copy.image_path)
    assert File.exists?(abs)
  end

  test "un plan supprimé puis réenvoyé retrouve son image redressée" do
    user = user_fixture()
    source = png(40, 30)
    {:ok, map} = Maps.create_map_from_upload(user, source, "plan.png")
    {:ok, map} = Maps.save_straightened_image(map, png(50, 48), 20.0)

    {:ok, map} =
      Maps.calibrate(map, %{
        cell_w_px: 5,
        cell_h_px: 5,
        offset_x: 0,
        offset_y: 0,
        calibration_source: "manual"
      })

    {:ok, _} = Maps.delete_map(map)

    {:ok, neuf} = Maps.create_map_from_upload(user, source, "plan.png")
    assert {:ok, map} = Maps.Memory.restore(neuf)
    assert {map.rotation_deg, map.width_px, map.original_width_px} == {20.0, 50, 40}
    {:ok, abs} = Storage.absolute_path(map.image_path)
    assert {:ok, %{width: 50}} = ImageInfo.read(abs)
    {:ok, abs} = Storage.absolute_path(map.original_image_path)
    assert {:ok, %{width: 40}} = ImageInfo.read(abs)

    {:ok, autre} = Maps.create_map_from_upload(user, png(41, 30), "autre.png")
    assert Maps.Memory.restore(autre) == :none
  end

  test "grille nettement visible : plan calibré dès l'import" do
    grid = %{
      cell_w_px: 12.5,
      cell_h_px: 12.5,
      offset_x: 1.0,
      offset_y: 2.0,
      calibration_source: "auto"
    }

    Application.put_env(:atelier_mj, :fake_grid, grid)
    on_exit(fn -> Application.delete_env(:atelier_mj, :fake_grid) end)

    user = user_fixture()
    {_, campaign} = import_book(user)
    map = plan(user, campaign, "La Crypte des Tisserands")
    assert {map.cell_w_px, map.calibration_source} == {12.5, "auto"}
  end

  test "image retirée par correction : la fiche la perd, son jeton revient aux initiales" do
    user = user_fixture()
    {:ok, card} = Cards.create_card(user, %{kind: "monster", name: "Taureau", data: %{}})
    {:ok, card} = Cards.set_image(card, png(40, 40), %{credit: "Le livre"})
    assert AtelierMj.Tokens.token_for_card(card).content_type == "image/png"

    dir = Path.join(System.tmp_dir!(), "cor-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf(dir) end)

    File.write!(
      Path.join(dir, "corrections.json"),
      Jason.encode!(%{"cards" => [%{"name" => "Taureau", "image" => false}]})
    )

    assert [] = Corrections.apply_to(user, %{dungeons: []}, dir)
    card = Cards.get_card(user, card.id)
    assert card.image_path == nil
    assert AtelierMj.Tokens.token_for_card(card).content_type == "image/svg+xml"
  end

  test "corrections du livre réappliquées à l'import" do
    user = user_fixture()
    dir = Corrections.dir(user, @pdf)
    File.mkdir_p!(dir)
    File.cp!(png(33, 33), Path.join(dir, "gobelours.png"))

    File.write!(
      Path.join(dir, "corrections.json"),
      Jason.encode!(%{
        "cards" => [
          %{
            "name" => "Gobelours des brumes",
            "data" => %{"hp" => "99 (18d8 + 18)"},
            "rename" => "Gobelours brumeux",
            "image" => "gobelours.png",
            "credit" => "Le livre"
          },
          %{"name" => "Inconnu au bataillon", "data" => %{}}
        ],
        "levels" => [
          %{
            "dungeon" => "La Tour Effondrée",
            "level" => "Étage",
            "rename" => "Sommet",
            "play_cell" => 0.05,
            "creatures" => %{"Gobelours brumeux" => 3}
          }
        ],
        "events" => [
          %{
            "dungeon" => "La Crypte des Tisserands",
            "title" => "C1. Entrée",
            "creatures" => %{"Tisserande spectrale" => 2},
            "x" => 0.25,
            "y" => 0.75
          },
          %{
            "dungeon" => "La Tour Effondrée",
            "title" => "T1. Porte brisée",
            "level" => "Sommet",
            "places" => [%{"level" => "Rez-de-chaussée", "x" => 0.5, "y" => 0.5}]
          }
        ]
      })
    )

    {import, campaign} = import_book(user)
    assert "Correction sans fiche : « Inconnu au bataillon »." in import.warnings
    refute Enum.any?(import.warnings, &(&1 =~ "point d'intérêt")), inspect(import.warnings)

    card = Repo.one!(from c in Cards.Card, where: c.name == "Gobelours brumeux")
    assert card.data["hp"] == "99 (18d8 + 18)"
    assert card.image_credit == "Le livre"
    {:ok, abs} = Storage.absolute_path(card.image_path)
    assert {:ok, %{width: 33}} = ImageInfo.read(abs)

    tower = Enum.find(campaign.dungeons, &(&1.name == "La Tour Effondrée"))
    tower = Dungeons.get_dungeon(user, tower.id)
    sommet = Enum.find(tower.levels, &(&1.name == "Sommet"))

    token = AtelierMj.Tokens.token_for_card(card)

    assert [3] =
             for(
               i <- Dungeons.level_sheet(user, sommet).items,
               i.token_id == token.id,
               do: i.quantity
             )

    assert sommet.play_cell == 0.05
    hall = Enum.find(Dungeons.list_events(tower), &(&1.title == "T1. Porte brisée"))
    assert hall.level_id == sommet.id
    rdc = Enum.find(tower.levels, &(&1.name == "Rez-de-chaussée"))
    assert [%{level_id: rdc_id, x: 0.5}] = Dungeons.placements_by_event(tower)[hall.id]
    assert rdc_id == rdc.id

    crypt = Enum.find(campaign.dungeons, &(&1.name == "La Crypte des Tisserands"))
    event = Enum.find(Dungeons.list_events(crypt), &(&1.title == "C1. Entrée"))
    assert {event.x, event.y} == {0.25, 0.75}

    assert [2] =
             for(
               c <- Dungeons.list_event_creatures(event),
               c.card.name == "Tisserande spectrale",
               do: c.count
             )
  end
end
