defmodule AtelierMj.AnalyzerItemTablesTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Campaigns.Analyzer
  alias AtelierMj.Campaigns.PdfExtractor.Line

  # Une page : l'objet (texte complet malgré des lignes un peu plus hautes),
  # puis la table qui porte son nom, en colonnes.
  @page [
    {150, 100, 20, "ROUE DE LA FORTUNE"},
    {150, 130, 20, "Objet merveilleux, légendaire"},
    {150, 160, 20, "Cette roue de bronze est installée sur un support afin qu'on"},
    {150, 190, 26, "puisse la faire tourner. Reportez-vous à la table"},
    {150, 220, 20, "ci-dessous pour connaître les effets de la roue."},
    {150, 300, 20, "EFFETS DE LA ROUE DE LA FORTUNE"},
    {190, 340, 20, "D20 Constellation"},
    {430, 340, 20, "Effets"},
    {200, 380, 20, "1"},
    {265, 380, 20, "le Gygan"},
    {430, 380, 20, "Un héros gygan a été envoyé pour vous tuer."},
    {430, 410, 20, "L'effet prend fin quand le gygan trépasse."},
    {200, 450, 20, "2"},
    {265, 450, 20, "la Reine"},
    {430, 450, 20, "Votre Charisme augmente de 4."}
  ]

  test "objet qui renvoie à une table : texte complet et table en carte" do
    lines = for {x, y, h, t} <- @page, do: %Line{page: 1, x: x, y: y, h: h * 1.0, text: t}
    a = Analyzer.analyze(lines, [])

    [roue] = a["items"]
    assert roue["text"] =~ "les effets de la roue."
    assert [id] = roue["tables"]

    table = Enum.find(a["tables"], &(&1["id"] == id))
    assert table["name"] == "Effets de la roue de la fortune"

    assert String.split(table["text"], "\n") == [
             "D20 Constellation | Effets",
             "1 | le Gygan | Un héros gygan a été envoyé pour vous tuer. L'effet prend fin quand le gygan trépasse.",
             "2 | la Reine | Votre Charisme augmente de 4."
           ]
  end
end
