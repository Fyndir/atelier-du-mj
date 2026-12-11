defmodule AtelierMj.LibraryTest do
  use AtelierMj.DataCase, async: true

  alias AtelierMj.{Maps, Storage, Tokens}

  setup do
    %{user: user_fixture(), other: user_fixture()}
  end

  test "une carte importée est stockée et isolée par utilisateur", %{user: user, other: other} do
    map = map_fixture(user)
    assert map.name == "donjon"
    assert {map.width_px, map.height_px} == {400, 300}
    assert {:ok, path} = Storage.absolute_path(map.image_path)
    assert File.exists?(path)

    assert Maps.get_map(user, map.id)
    refute Maps.get_map(other, map.id)
    assert [_] = Maps.list_maps(user)
    assert [] = Maps.list_maps(other)

    {:ok, _} = Maps.delete_map(map)
    refute File.exists?(path)
  end

  test "un fichier qui n'est pas une image est refusé", %{user: user} do
    path = Path.join(System.tmp_dir!(), "faux-#{System.unique_integer([:positive])}.png")
    File.write!(path, "ceci n'est pas une image")
    assert {:error, :unsupported} = Maps.create_map_from_upload(user, path, "faux.png")
  end

  test "Storage refuse de sortir du dossier racine" do
    assert {:error, :invalid_path} = Storage.absolute_path("../../etc/passwd")
  end

  test "calibrage et plan d'impression", %{user: user} do
    map = map_fixture(user, calibrated: true)
    assert {:ok, plan} = Maps.tile_plan(map)
    # 400 × 300 px, cases de 50 px → 8 × 6 cases → tient sur une page A4.
    assert {plan.cells_x, plan.cells_y} == {8, 6}
    # Pleine page : un A4 portrait fait 8,27 cases de large, une seule feuille.
    assert length(plan.tiles) == 1

    # Avec marges : tuiles de cases entières, 7 de large en A4 portrait.
    {:ok, map} = Maps.update_print_settings(map, %{full_page: false})
    assert {:ok, plan} = Maps.tile_plan(map)
    assert length(plan.tiles) == 2
  end

  test "jetons et planches", %{user: user, other: other} do
    goblin = token_fixture(user)
    ogre = token_fixture(user, %{width_in: 2.0, height_in: 2.0, shape: "circle"})
    assert goblin.width_in == 1.0
    assert ogre.shape == "circle"

    assert {:error, cs} = Tokens.update_token(goblin, %{width_in: 0.1})
    assert %{width_in: [_]} = errors_on(cs)

    {:ok, sheet} = Tokens.create_sheet(user, %{name: "Rencontre", paper: "a4"})
    {:ok, sheet} = Tokens.set_quantity(sheet, goblin.id, 6)
    {:ok, sheet} = Tokens.set_quantity(sheet, ogre.id, 1)

    assert Enum.sort(Enum.map(Tokens.sheet_entries(user, sheet), fn {t, q, _} -> {t.id, q} end)) ==
             Enum.sort([{goblin.id, 6}, {ogre.id, 1}])

    {:ok, sheet} = Tokens.set_quantity(sheet, goblin.id, 0)
    assert [{%{id: id}, 1, false}] = Tokens.sheet_entries(user, sheet)
    assert id == ogre.id

    {:ok, sheet} = Tokens.set_item(sheet, ogre.id, %{double_sided: true})
    assert [{_, 1, true}] = Tokens.sheet_entries(user, sheet)

    # Les jetons d'un autre utilisateur ne sont jamais utilisés.
    assert [] = Tokens.sheet_entries(other, sheet)
    assert %{pages: [%{front: [_], back: [_]}]} = Tokens.sheet_layout(user, sheet)

    # Verso : image dédiée, puis retrait.
    {:ok, ogre} = Tokens.set_back_image(ogre, tmp_png(AtelierMj.TestPNG.solid(16, 16)))
    assert {:ok, back_path} = Storage.absolute_path(ogre.back_image_path)
    assert File.exists?(back_path)
    {:ok, ogre} = Tokens.remove_back_image(ogre)
    refute ogre.back_image_path
    refute File.exists?(back_path)
  end
end
