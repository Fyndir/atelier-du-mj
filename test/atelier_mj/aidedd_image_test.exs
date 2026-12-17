defmodule AtelierMj.AideDDImageTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Cards.AideDD

  test "l'illustration suit le <base href> de la page" do
    html = """
    <html><head><base href='../'></head>
    <body><h1>Mimique</h1><img src='img/mimic.jpg' alt="Mimique" width='450'></body></html>
    """

    assert AideDD.image_url(html, "https://www.aidedd.org/monster/fr/mimique") ==
             "https://www.aidedd.org/monster/img/mimic.jpg"
  end

  test "sans <base>, relative à la page ; sans image, nil" do
    page = "https://www.aidedd.org/monster/fr/mimique"

    assert AideDD.image_url("<img src='img/a.png'>", page) ==
             "https://www.aidedd.org/monster/fr/img/a.png"

    assert AideDD.image_url("<p>rien</p>", page) == nil
  end

  test "image 2014 : nom exact, ou créature de base d'une variante" do
    AideDD.reset_index()

    assert AideDD.image_2014("Troglodyte") ==
             {:ok, "https://www.aidedd.org/dnd/images/troglodyte.jpg"}

    assert AideDD.image_2014("Troglodyte brutal") ==
             {:ok, "https://www.aidedd.org/dnd/images/troglodyte.jpg"}

    assert AideDD.image_2014("Troglodytes") ==
             {:ok, "https://www.aidedd.org/dnd/images/troglodyte.jpg"}

    # Dans l'index mais page sans image ; absent de l'index.
    assert {:error, _} = AideDD.image_2014("Méphite vaporeux")
    assert {:error, :not_found} = AideDD.image_2014("Jeune cerbère")
  end

  test "pluriel de chaque mot, objets animés renommés en 2024" do
    assert AideDD.find_2024("Épées volantes", [{"Épée volante animée", "epee-volante-animee"}]) ==
             "epee-volante-animee"

    assert AideDD.find_2014("Épées volantes", [{"Épée volante", "epee-volante"}]) ==
             "epee-volante"
  end

  test "fiche 2014 sans version 2024 : pluriel en -aux, nom double « Roi/reine »" do
    index = [{"Guerrier tribal", "guerrier-tribal"}, {"Roi/reine lézard", "roi-reine-lezard"}]

    assert AideDD.find_2014_monster("guerrier tribaux", index) == "guerrier-tribal"
    assert AideDD.find_2014_monster("guerriers tribaux", index) == "guerrier-tribal"
    assert AideDD.find_2014_monster("reine lézard", index) == "roi-reine-lezard"
    # Le nom AideDD lui-même, tel que l'analyse le reprend (la reine consort anonyme).
    assert AideDD.find_2014_monster("Roi/reine lézard", index) == "roi-reine-lezard"
    assert AideDD.find_2014_monster("roi lézard", index) == "roi-reine-lezard"
    assert AideDD.find_2014_monster("lézard", index) == nil

    AideDD.reset_index()
    assert {:ok, %{name: "Guerrier tribal"}} = AideDD.lookup_monster_2014("guerrier tribaux")
    assert {:error, :not_found} = AideDD.lookup_monster_2014("marchand")
  end
end
