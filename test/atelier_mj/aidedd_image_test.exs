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
end
