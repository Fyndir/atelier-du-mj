defmodule AtelierMj.Dungeons.Links do
  @moduledoc """
  Liens d'un point d'intérêt en mode interactif, trouvés dans son texte :
  monstres et objets de l'étage cités (« douze harpies » → Harpie × 12) et
  autres points d'intérêt renvoyés par leur numéro (« (S17) »).
  """

  @numbers %{
    "un" => 1,
    "une" => 1,
    "deux" => 2,
    "trois" => 3,
    "quatre" => 4,
    "cinq" => 5,
    "six" => 6,
    "sept" => 7,
    "huit" => 8,
    "neuf" => 9,
    "dix" => 10,
    "onze" => 11,
    "douze" => 12,
    "treize" => 13,
    "quatorze" => 14,
    "quinze" => 15,
    "seize" => 16,
    "vingt" => 20,
    "trente" => 30
  }

  @doc "Numéro du point d'intérêt (« S6 » pour « S6. L'ascenseur »), ou nil."
  def code(%{title: title}), do: code(title)

  def code(title) when is_binary(title) do
    case Regex.run(~r/^\s*([A-Z]{0,2}\d{1,3})\s*[.:\-–]/u, title) do
      [_, code] -> code
      _ -> nil
    end
  end

  def code(_), do: nil

  @doc """
  Monstres cités : `[{card, nombre}]`, dans l'ordre des cartes. Le nombre est
  le plus grand trouvé devant le nom (« 2 blemmyes », « douze harpies »), 1
  sinon.
  """
  def monsters(text, cards) do
    text = normalize(text)

    for card <- cards, n = mentions(text, card.name), n > 0, do: {card, n}
  end

  @doc "Objets cités (cartes de l'étage dont le nom apparaît dans le texte)."
  def items(text, cards) do
    text = normalize(text)
    for card <- cards, mentions(text, card.name) > 0, do: card
  end

  @doc "Autres points d'intérêt cités par leur numéro, dans l'ordre du texte."
  def refs(text, events, self \\ nil) do
    by_code = for e <- events, c = code(e), c, into: %{}, do: {c, e}
    own = self && code(self)

    ~r/\b([A-Z]{1,2}\d{1,3})\b/u
    |> Regex.scan(text || "", capture: :all_but_first)
    |> Enum.map(&hd/1)
    |> Enum.uniq()
    |> Enum.reject(&(&1 == own))
    |> Enum.flat_map(&List.wrap(by_code[&1]))
  end

  @doc """
  Découpe un texte en morceaux `{:text, s}` et `{:ref, code, event}` pour
  rendre les numéros cités cliquables.
  """
  def segments(text, events) do
    by_code = for e <- events, c = code(e), c, into: %{}, do: {c, e}

    ~r/\b([A-Z]{1,2}\d{1,3})\b/u
    |> Regex.split(text || "", include_captures: true)
    |> Enum.map(fn part ->
      case by_code[part] do
        nil -> {:text, part}
        e -> {:ref, part, e}
      end
    end)
  end

  # 0 : pas cité ; sinon le plus grand nombre lu devant le nom (1 par défaut).
  defp mentions(text, name) do
    names = variants(name)

    if names == [] do
      0
    else
      alt = Enum.map_join(names, "|", &Regex.escape/1)
      count = Enum.map_join(Map.keys(@numbers), "|", &Regex.escape/1)
      re = Regex.compile!("(?:\\b(\\d{1,2}|#{count})\\s+)?\\b(?:#{alt})\\b", "u")

      re
      |> Regex.scan(text, capture: :all_but_first)
      |> Enum.map(fn
        [""] -> 1
        [] -> 1
        [n] -> number(n)
      end)
      |> Enum.max(fn -> 0 end)
    end
  end

  defp number(n) do
    case Integer.parse(n) do
      {i, _} -> i
      :error -> Map.get(@numbers, n, 1)
    end
  end

  # « Soldat, capitaine » → « soldat, capitaine », « soldat capitaine » et leurs
  # pluriels ; « Épée volante animée » → « épées volantes animées ».
  defp variants(name) do
    base = name |> normalize() |> String.trim()
    plain = base |> String.replace(~r/[,()]/u, " ") |> String.split() |> Enum.join(" ")

    [base, plain]
    |> Enum.flat_map(&[&1, plural(&1)])
    |> Enum.uniq()
    |> Enum.reject(&(String.length(&1) < 3))
    |> Enum.sort_by(&(-String.length(&1)))
  end

  defp plural(phrase) do
    phrase
    |> String.split(" ")
    |> Enum.map(fn w ->
      cond do
        String.length(w) <= 2 or w in ~w(de du des la le les l d) -> w
        String.ends_with?(w, ["s", "x", "z"]) -> w
        String.ends_with?(w, ["au", "eu"]) -> w <> "x"
        String.ends_with?(w, "al") -> String.slice(w, 0..-3//1) <> "aux"
        true -> w <> "s"
      end
    end)
    |> Enum.join(" ")
  end

  defp normalize(text) do
    (text || "")
    |> String.downcase()
    |> String.replace(["’", "‘"], "'")
    |> :unicode.characters_to_nfd_binary()
    |> String.replace(~r/\p{Mn}/u, "")
  end
end
