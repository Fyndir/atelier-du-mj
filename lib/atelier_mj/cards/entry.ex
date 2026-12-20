defmodule AtelierMj.Cards.Entry do
  @moduledoc """
  Lecture d'une entrée de fiche (trait, attaque, pouvoir) pour la mettre en
  valeur sur la carte : en-tête d'attaque raccourci, recharge, dégâts et DD.

  Rien n'est deviné : une tournure inconnue garde son texte complet.
  """

  @type_words "acide|contondants?|feu|force|foudre|froid|n[ée]crotiques?|perforants?|poison|psychiques?|radiants?|tonnerre|tranchants?"
  @stats "Force|Dextérité|Constitution|Intelligence|Sagesse|Charisme"

  @attack Regex.compile!(
            "^(?<kind>(?:Attaque (?:d['’]arme |de sort )?(?:au |à ))?(?:corps[ -]à[ -]corps ou à distance|corps[ -]à[ -]corps|distance)" <>
              "(?: avec (?:une arme|un sort))?|À distance)\\s*:\\s*" <>
              "(?<bonus>\\+\\s?\\d+)(?: pour toucher| au toucher)?\\s*,\\s*" <>
              "(?<range>(?:allonge|portée) [^.:;]*?)(?:, (?<target>(?:une|un|deux|trois) [^.,:;]+))?\\.\\s+" <>
              "(?:Touché\\s*:\\s*)?(?<rest>\\S.*)$",
            "isu"
          )

  @save Regex.compile!(
          "^JdS (?<stat>#{@stats})\\s*:\\s*DD (?<dc>\\d+)\\s*,\\s*(?<rest>\\S.*)$",
          "su"
        )

  @limit ~r/\s*\(((?:recharge|co[ûu]te)\b[^()]*|\d+\s*\/\s*jour\b[^()]*)\)\s*$/iu

  @dice "\\d+ ?\\(\\d+d\\d+(?: ?[+−–-] ?\\d+)?\\)"

  @marks Regex.compile!(
           "(?<dmg>#{@dice})|" <>
             "(?<dc>(?:(?:#{@stats}) (?:de )?)?DD \\d+)|" <>
             "(?<label>(?:Échec ou réussite|Échec|Réussite|Déclencheur|Conséquences?|Réponse)\\s?:)",
           "u"
         )

  @doc """
  Nom et limite d'usage : « Souffle (recharge 5–6) » → `{"Souffle", "recharge 5–6"}`.
  """
  def split_name(nil), do: {nil, nil}

  def split_name(name) do
    case Regex.run(@limit, name) do
      [all, limit] -> {String.trim_trailing(name, all), String.trim(limit)}
      nil -> {name, nil}
    end
  end

  @doc """
  En-tête raccourci et reste du texte. `chips` : les mots-clés de l'en-tête
  (« +7 », « corps à corps », « allonge 3 m ») ; `strong` : le premier. Pour une
  entrée sans en-tête reconnu, `chips` est vide et le texte est intact.
  """
  def parse(text) do
    cond do
      m = Regex.named_captures(@attack, text) -> attack(m)
      m = Regex.named_captures(@save, text) -> save(m)
      true -> %{type: :text, chips: [], text: text}
    end
  end

  defp attack(m) do
    kind = String.downcase(m["kind"])
    sort = if kind =~ "sort", do: " (sort)", else: ""

    label =
      cond do
        kind =~ "corps" and kind =~ "distance" -> "corps à corps ou à distance"
        kind =~ "corps" -> "corps à corps"
        true -> "à distance"
      end

    # « une cible » est le cas général ; le reste (« une créature ») est écrit.
    target = if m["target"] not in ["", "une cible"], do: [m["target"]], else: []

    %{
      type: :attack,
      chips: [String.replace(m["bonus"], " ", ""), label <> sort, m["range"]] ++ target,
      text: short_damage(m["rest"])
    }
  end

  defp save(m),
    do: %{type: :save, chips: ["#{m["stat"]} DD #{m["dc"]}"], text: capitalize(m["rest"])}

  # « 13 (2d8 + 4) dégâts contondants plus 7 (2d6) dégâts de feu » (première
  # phrase) → « 13 (2d8 + 4) contondants plus 7 (2d6) feu ».
  defp short_damage(text) do
    {first, rest} =
      case String.split(text, ~r/(?<=\.)\s/u, parts: 2) do
        [a, b] -> {a, " " <> b}
        [a] -> {a, ""}
      end

    re = Regex.compile!("(#{@dice}) dégâts? (?:de |d['’])?(?=(?:#{@type_words})\\b)", "u")
    Regex.replace(re, first, "\\1 ") <> rest
  end

  defp capitalize(text) do
    {a, b} = String.split_at(text, 1)
    String.upcase(a) <> b
  end

  @doc """
  Texte en morceaux `{:text | :dmg | :dc | :label, texte}` : dégâts, DD et
  « Échec : » ressortent. Mis bout à bout, ils redonnent le texte exact.
  """
  def segments(text) do
    @marks
    |> Regex.split(text, include_captures: true)
    |> Enum.reject(&(&1 == ""))
    |> Enum.map(fn part -> {segment_type(part), part} end)
  end

  defp segment_type(part) do
    case Regex.named_captures(@marks, part) do
      %{"dmg" => ^part} -> :dmg
      %{"dc" => ^part} -> :dc
      %{"label" => ^part} -> :label
      _ -> :text
    end
  end

  @doc """
  Valeur en gros et précision : « 152 (16d12 + 48) » → `{"152", "16d12 + 48"}`,
  « 9 m, vol 18 m » → `{"9 m", "vol 18 m"}`. Sans nombre au début : `{nil, valeur}`.
  """
  def split_value(value) do
    case Regex.run(
           ~r/^([+−–-]?\d+(?:[.,]\d+)?(?:\s?m\b)?)(?=$|[\s,;(])\s*[,;]?\s*(.*)$/su,
           value || ""
         ) do
      [_, main, rest] -> {main, unwrap(rest)}
      _ -> {nil, value}
    end
  end

  @doc "FP en deux parties : « 7 (PX 2900 ; BM +3) » → `{\"7\", \"PX 2900 ; BM +3\"}`."
  def split_cr(value) do
    case Regex.run(~r/^(\d+(?:\/\d+)?)(?=$|[\s(])\s*(.*)$/su, String.trim(value || "")) do
      [_, main, rest] -> {main, unwrap(rest)}
      _ -> {nil, value}
    end
  end

  # « (16d12 + 48) » → « 16d12 + 48 » ; « (a) puis (b) » reste tel quel.
  defp unwrap(rest) do
    case Regex.run(~r/^\(([^()]*)\)$/su, String.trim(rest)) do
      [_, inner] -> inner
      nil -> String.trim(rest)
    end
  end
end
