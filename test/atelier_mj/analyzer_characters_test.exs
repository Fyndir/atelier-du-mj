defmodule AtelierMj.AnalyzerCharactersTest do
  use ExUnit.Case, async: true

  alias AtelierMj.Campaigns.Analyzer
  alias AtelierMj.Campaigns.PdfExtractor.Line

  # Mini-livre : un donjon dont les lieux citent des personnages de l'annexe par
  # leur seul nom, au milieu d'une phrase.
  @book [
    {1, 25, "LE FORT"},
    {1, 10, "Les soldats de Gaius obéissent à Gaius sans discuter."},
    {1, 10, "On prie Pythor, car Pythor répond. Le géant Stéros aime Stéros."},
    {1, 10, "Le culte de Sydon vénère Sydon. Un myrmex rôde, puis un myrmex fuit."},
    {1, 13, "C1. Porte"},
    {1, 10, "Un soldat en armure lourde dénommé Gaius (voir annexe B) garde la porte."},
    {1, 13, "C2. Cour"},
    {1, 10, "Le roi Pythor (voir annexe B) attend. Deux reines myrmex (voir annexe B)."},
    {1, 10, "Un fidèle de Sydon (voir annexe B) prie."},
    {1, 13, "C3. Atelier"},
    {1, 10, "L'artisan s'appelle Stéros (voir annexe B). Un garde nommé Lucius (voir annexe B)."},
    {2, 25, "ANNEXE B"},
    {2, 10, "COMMANDANT GAIUS"},
    {2, 10, "Humain de taille M, loyal mauvais"},
    {2, 10, "Classe d'armure 17 (cuirasse)"},
    {2, 10, "Points de vie 114"},
    {2, 10, "PYTHOR, DIEU DES BATAILLES"},
    {2, 10, "Humain de taille M, chaotique bon"},
    {2, 10, "Classe d'armure 16"},
    {2, 10, "Points de vie 175"},
    {2, 10, "STÉROS LE JANCAN"},
    {2, 10, "Géant de taille G, loyal neutre"},
    {2, 10, "Classe d'armure 18"},
    {2, 10, "Points de vie 102"},
    {2, 10, "SYDON"},
    {2, 10, "Céleste (empyréen) de taille TG, loyal mauvais"},
    {2, 10, "Classe d'armure 22"},
    {2, 10, "Points de vie 313"},
    {2, 10, "REINE MYRMEX"},
    {2, 10, "Monstruosité de taille G, non alignée"},
    {2, 10, "Classe d'armure 15"},
    {2, 10, "Points de vie 90"}
  ]

  setup do
    lines =
      @book
      |> Enum.with_index()
      |> Enum.map(fn {{page, h, text}, i} ->
        %Line{page: page, x: 0, y: i * 20, h: h * 1.0, text: text}
      end)

    %{analysis: Analyzer.analyze(lines, [])}
  end

  test "les personnages nommés du livre sont des PNJ", %{analysis: a} do
    kinds = Map.new(a["statblocks"], &{&1["name"], {&1["kind"], &1["character"] != nil}})

    assert kinds["Commandant gaius"] == {"npc", true}
    assert kinds["Pythor, dieu des batailles"] == {"npc", true}
    assert kinds["Stéros le jancan"] == {"npc", true}
    assert kinds["Sydon"] == {"npc", true}
    # « myrmex » s'écrit en minuscules dans le texte : une créature, pas un personnage.
    assert kinds["Reine myrmex"] == {"monster", false}
  end

  test "les mentions d'un personnage renvoient à sa fiche", %{analysis: a} do
    ids = Map.new(a["statblocks"], &{&1["name"], &1["id"]})
    [dungeon] = a["dungeons"]
    [level] = dungeon["levels"]
    creatures = Map.new(level["creatures"], &{&1["name"], &1})

    assert creatures["Commandant gaius"]["statblock"] == ids["Commandant gaius"]
    assert creatures["Commandant gaius"]["count"] == 1

    assert creatures["Pythor, dieu des batailles"]["statblock"] ==
             ids["Pythor, dieu des batailles"]

    assert creatures["Stéros le jancan"]["statblock"] == ids["Stéros le jancan"]
    assert creatures["reine myrmex"]["count"] == 2

    # « un fidèle de Sydon » n'est pas Sydon.
    refute Enum.any?(level["creatures"], &(&1["statblock"] == ids["Sydon"]))

    # Personnage sans fiche : son nom seul, sans le début de phrase.
    assert creatures["Lucius"]["statblock"] == nil

    refute Enum.any?(Map.keys(creatures), &(&1 =~ ~r/dénommé|s'appelle|armure/u))
  end
end
