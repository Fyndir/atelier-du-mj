defmodule AtelierMj.ParserOcrTest do
  @moduledoc "Fiches lues par OCR : dés, traits de cadre, lettres parasites."
  use ExUnit.Case, async: true

  alias AtelierMj.Cards.Parser

  defp data(lines), do: Parser.parse(Enum.join(lines, "\n"), "monster").data

  test "le « d » des dés lu « 4 » est rétabli quand la moyenne le confirme" do
    assert data(["GÉANT", "Classe d'armure 20", "Points de vie 615 (30420 + 300)"])["hp"] ==
             "615 (30d20 + 300)"

    assert data(["HÉROS", "Classe d'armure 17", "Points de vie 94 (9410 + 45)"])["hp"] ==
             "94 (9d10 + 45)"

    # La moyenne ne colle pas : on garde ce qui est écrit.
    assert data(["HÉROS", "Classe d'armure 17", "Points de vie 12 (9410 + 45)"])["hp"] ==
             "12 (9410 + 45)"
  end

  test "dés et chiffres mal lus dans les actions" do
    [%{"text" => text}] =
      data([
        "SPECTRE",
        "Classe d'armure 14",
        "Points de vie 64 (10d8 + 20)",
        "ACTIONS",
        "Lance. Attaque d'arme au corps à corps : +6 pour toucher. Touché : 8 (1410 + 3) dégâts.",
        "Passage. Il subit S (1410) dégâts de force. || tombe à O point de vie à 9 mou moins.",
        "Griffes. Touché : 14 (2d8 + S) dégâts."
      ])["sections"]

    assert text =~ "8 (1d10 + 3) dégâts"
    assert text =~ "5 (1d10) dégâts de force. Il tombe à 0 point de vie à 9 m ou moins"
    assert text =~ "14 (2d8 + 5) dégâts"
  end

  test "trait de cadre ou lettre isolée devant un libellé" do
    d =
      data([
        "SEIGNEUR CENTAURE",
        "? 4 Créature monstrueuse de Grande taille, Chaotique Neutre",
        "| Classe d'armure 15",
        "| Points de vie 152 (16d10 + 64)",
        "Vitesse 15 m",
        "Compétences Athlétisme +10, Perception +6,",
        "Survie +6",
        "Sens vision dans le noir 36 m,",
        "| Perception passive 15",
        "À Dangerosité 9 (5000 PX)"
      ])

    assert d["meta"] == "Créature monstrueuse de Grande taille, Chaotique Neutre"
    assert d["ac"] == "15"
    assert d["hp"] == "152 (16d10 + 64)"
    assert d["skills"] == "Athlétisme +10, Perception +6, Survie +6"
    assert d["senses"] == "vision dans le noir 36 m, Perception passive 15"
    assert d["cr"] =~ "9 (5000 PX)"
  end
end
