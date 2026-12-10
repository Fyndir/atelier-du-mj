defmodule AtelierMj.AnalyzerTablesTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Campaigns.Analyzer
  alias AtelierMj.Campaigns.PdfExtractor.Line

  # Page 1 : le tableau des domaines, lu en morceaux (libellé et valeur à part).
  # Page 2 : la fiche qui y renvoie.
  @table [
    {180, 100, 25, "DOMAINES DIVINS"},
    {176, 140, 21, "Chaque empyréen ne dispose que d'un seul domaine divin."},
    {179, 200, 19, "DOMAINE DE LA GUERRE"},
    {201, 230, 21, "Sorts de niveau 1 : bouclier de la foi, frappe tonitruante"},
    {201, 260, 19, "Sorts de niveau 4 : frappe assommante,"},
    {405, 290, 20, "liberté de mouvement"},
    {179, 350, 19, "DOMAINE DU SAVOIR"},
    {882, 50, 19, "TEXTE D'UNE AUTRE COLONNE"},
    {182, 380, 19, "+ Sorts de niveau 1"},
    {182, 410, 19, "+ Sorts de niveau 2"},
    {400, 380, 24, ": balisage, injonction"},
    {400, 410, 21, ": localiser un objet, suggestion"},
    {177, 418, 10, "0"}
  ]

  @statblock [
    "JEUNE EMPYRÉEN",
    "Céleste (titan) de taille G, chaotique bon",
    "Classe d'armure 18 (armure naturelle)",
    "Points de vie 200 (16d12 + 96)",
    "Vitesse 15 m",
    "FOR DEX CON INT SAG CHA",
    "27(+8) 10(+0) 22(+6) 21(+5) 22(+6) 27(+8)",
    "Dangerosité 13 (10 000 PX)",
    "Incantation innée. Il peut lancer les sorts de son domaine.",
    "Niveau 1 (4/jour) : cf. liste de sorts de domaine",
    "ACTIONS",
    "Maillet. Attaque d'arme au corps à corps : +12 pour toucher."
  ]

  test "fiche qui renvoie à un tableau : une carte par section, lignes recollées" do
    table = for {x, y, h, t} <- @table, do: %Line{page: 1, x: x, y: y, h: h * 1.0, text: t}

    sb =
      @statblock
      |> Enum.with_index()
      |> Enum.map(fn {t, i} -> %Line{page: 2, x: 50, y: 40 + i * 30, h: 10.0, text: t} end)

    a = Analyzer.analyze(table ++ sb, [])
    [young] = a["statblocks"]
    tables = Map.new(a["tables"], &{&1["name"], &1})

    assert Enum.sort(Map.keys(tables)) == ["Domaine de la guerre", "Domaine du savoir"]
    assert length(young["tables"]) == 2

    assert tables["Domaine de la guerre"]["text"] ==
             "Niveau 1 : bouclier de la foi, frappe tonitruante\n" <>
               "Niveau 4 : frappe assommante, liberté de mouvement"

    assert tables["Domaine du savoir"]["text"] ==
             "Niveau 1 : balisage, injonction\nNiveau 2 : localiser un objet, suggestion"

    assert tables["Domaine du savoir"]["group"] == "Domaines divins"
  end
end
