defmodule AtelierMj.Cards.Parser do
  @moduledoc """
  Découpe le texte d'un bloc de statistiques D&D 2024 (en français) en champs
  de carte : monstre, sort ou objet magique.

  Le texte vient d'une fiche AideDD convertie en texte ou de l'OCR d'une photo :
  il est donc tolérant (libellés suivis ou non de « : », valeurs sur la même
  ligne ou la suivante, signe moins typographique…). Ce qui n'est pas reconnu
  reste dans le texte libre pour être corrigé à la main.
  """

  alias AtelierMj.Cards.Card

  @labels [
    {"skills", ~w(Compétences)},
    {"vulnerabilities", ["Vulnérabilités"]},
    {"resistances", ["Résistances"]},
    {"immunities", ["Immunités"]},
    {"gear", ["Équipement"]},
    {"senses", ["Sens"]},
    {"languages", ["Langues"]},
    {"cr", ["FP", "Facteur de puissance"]}
  ]

  @ability_names %{
    "for" => "FOR",
    "dex" => "DEX",
    "con" => "CON",
    "int" => "INT",
    "sag" => "SAG",
    "cha" => "CHA"
  }

  @sources ~r/^(?:(?:Monster Manual|Player.?s Handbook|Dungeon Master.?s Guide|Manuel des monstres|Manuel des joueurs|Guide du maître|Bestiaire|SRD|Basic Rules)\b|Source\s*:).*$/iu

  @doc "Devine le type de carte d'après le texte."
  def detect_kind(text) do
    cond do
      text =~ ~r/Temps d.incantation|Composantes\s*:/iu -> "spell"
      text =~ ~r/\bCA\b/u and text =~ ~r/\bP[Vv]\b/u -> "monster"
      true -> "item"
    end
  end

  @doc """
  Analyse `text` comme une carte de type `kind` (ou détecté si `nil`).
  Retourne `%{kind: …, name: …, data: …}` ; `data` est déjà normalisé.
  """
  def parse(text, kind \\ nil) do
    text = text |> clean() |> from_2014()
    kind = kind || detect_kind(text)
    lines = lines(text)
    {lines, source} = take_source(lines)

    {name, data} =
      case kind do
        "monster" -> monster(lines)
        "spell" -> spell(lines)
        _ -> item(lines)
      end

    data = Map.put(data, "source", source || "")
    %{kind: kind, name: name, data: Card.normalize(kind, data)}
  end

  # --- Monstre -------------------------------------------------------------------

  defp monster([]), do: {"", %{}}

  defp monster([name | rest]) do
    {meta, rest} =
      take_meta(
        rest,
        ~r/(de taille|^(Aberration|Bête|Céleste|Créature artificielle|Dragon|Élémentaire|Fée|Fiélon|Géant|Humanoïde|Monstruosité|Mort-vivant|Plante|Vase)\b)/iu
      )

    {meta, rest} = wrapped_meta(meta, rest)

    {stat_lines, section_lines} = Enum.split_while(rest, &(section_title(&1) == nil))
    stats = Enum.join(stat_lines, "\n")
    flat = String.replace(stats, ~r/\s+/u, " ")

    data =
      %{
        "meta" => meta,
        "ac" => capture(flat, ~r/\bCA\s*:?\s*(\d+(?:\s*\([^)]*\))?)/u),
        "initiative" => capture(flat, ~r/Initiative\s*:?\s*([+\-−]\s*\d+(?:\s*\(\d+\))?)/u),
        "hp" => capture(flat, ~r/\bP[Vv]\s*:?\s*(\d+(?:\s*\([^)]*\))?)/u),
        "speed" => label_value(stats, ["Vitesse"]),
        "abilities" => abilities(flat)
      }
      |> Map.merge(for {key, names} <- @labels, into: %{}, do: {key, label_value(stats, names)})

    data = Map.update!(data, "cr", &clean_cr/1)

    # Lignes de stats non reconnues (traits sans titre…) : section « Traits ».
    leftover = leftover_traits(stat_lines)

    sections =
      (if(leftover != [], do: [{"Traits", leftover}], else: []) ++ sections(section_lines))
      |> Enum.map(fn {title, entries} ->
        %{"title" => title, "text" => Enum.join(entries, "\n")}
      end)

    {name, Map.put(data, "sections", sections)}
  end

  # Type sur deux lignes : « … de taille Moyenne, » puis « n'importe quel alignement ».
  defp wrapped_meta(meta, [next | rest] = lines) do
    if meta =~ ~r/(,|\bou|-)$/u and not (next =~ ~r/^(CA|PV|Pv|Initiative)\b/u),
      do: {meta <> " " <> next, rest},
      else: {meta, lines}
  end

  defp wrapped_meta(meta, lines), do: {meta, lines}

  defp abilities(flat) do
    # « Jets de sauvegarde For +17, Int +12 » : sauvegardes maîtrisées.
    saves =
      for [_, abbr, v] <- Regex.scan(~r/\b(For|Dex|Con|Int|Sag|Cha)\s*([+\-−]\s*\d+)/u, flat),
          into: %{},
          do: {String.upcase(abbr), sign(v)}

    for {key, abbr} <- @ability_names, into: %{} do
      # « FOR 18 +4 +7 » (score, modificateur, sauvegarde) ou « FOR 18 (+4) ».
      re =
        Regex.compile!(
          "\\b#{abbr}\\s*:?\\s*(\\d{1,2})\\s*\\(?\\s*([+\\-−]\\s*\\d+)?\\s*\\)?\\s*([+\\-−]\\s*\\d+)?",
          "u"
        )

      case Regex.run(re, flat) do
        [_ | groups] ->
          [score, mod, save] = Enum.map(groups ++ List.duplicate("", 3 - length(groups)), &sign/1)
          mod = if mod == "" and score != "", do: modifier(score), else: mod
          save = if(save == "", do: Map.get(saves, abbr, mod), else: save)
          {key, %{"score" => score, "mod" => mod, "save" => save}}

        nil ->
          {key, %{"score" => "", "mod" => "", "save" => ""}}
      end
    end
  end

  defp modifier(score) do
    case Integer.parse(score) do
      {n, _} ->
        m = Integer.floor_div(n - 10, 2)
        if m >= 0, do: "+#{m}", else: "−#{abs(m)}"

      :error ->
        ""
    end
  end

  defp sign(nil), do: ""
  defp sign(v), do: v |> String.replace(~r/\s+/u, "") |> String.replace("-", "−")

  defp clean_cr(""), do: ""
  defp clean_cr(cr), do: String.trim(cr)

  @known_stat ~r/^(CA|Initiative|P[Vv]|Vitesse|FOR|DEX|CON|INT|SAG|CHA|MOD|JdS|Compétences|Vulnérabilités|Résistances|Immunités|Équipement(?! spécial\.)|Sens|Langues|FP|Facteur)\b|^[+\-−]?\s*\d+(\s*\(\d+\))?$/u

  # Traits placés avant la première rubrique : de la première entrée « Nom. … »
  # à la fin, avec les lignes qui les prolongent.
  defp leftover_traits(stat_lines) do
    stat_lines
    |> Enum.drop_while(&(not entry_start?(&1) or &1 =~ @known_stat))
    |> Enum.reject(&(&1 =~ @known_stat))
    |> merge_entries()
  end

  defp sections(lines) do
    lines
    # Chiffre ou lettre isolés lus dans la marge (« 2 », « b 4 »).
    |> Enum.reject(&(&1 =~ ~r/^(\p{L} )?\d$/u))
    |> Enum.chunk_while(
      nil,
      fn line, acc ->
        case section_title(line) do
          nil when acc == nil -> {:cont, {"Traits", [line]}}
          nil -> {:cont, put_elem(acc, 1, elem(acc, 1) ++ [line])}
          title when acc == nil -> {:cont, {title, []}}
          title -> {:cont, acc, {title, []}}
        end
      end,
      fn
        nil -> {:cont, nil}
        acc -> {:cont, acc, nil}
      end
    )
    |> Enum.map(fn {title, body} -> {title, merge_entries(body)} end)
    |> Enum.reject(fn {_t, entries} -> entries == [] end)
  end

  defp section_title(line) do
    Enum.find(Card.section_titles(), fn t ->
      String.downcase(String.trim_trailing(line, ":")) == String.downcase(t)
    end)
  end

  # « Nom. Texte » commence une entrée ; les autres lignes la prolongent.
  defp entry_start?(line), do: line =~ ~r/^[[:upper:]][^.]{0,60}(\([^)]*\))?\.\s+\S/u

  # Fin de phrase, ou fin d'une liste de sorts (« 1/jour chacun : prémonition »).
  defp ends_sentence?(entry) do
    last = entry |> String.split("\n") |> List.last()
    last =~ ~r/[.!?:»)]\s*$/u or spell_list?(last)
  end

  # La ligne prolonge la phrase précédente : « DD 15. … », ou phrase coupée
  # après un mot de liaison (« revient à la vie dans le » + « Temple des Cinq. »).
  defp continues?(entry, line) do
    last = entry |> String.split("\n") |> List.last()

    line =~ ~r/^DD \d/u or
      last =~
        ~r/\b(taille|de|du|des|d'|le|la|les|l'|à|au|aux|et|ou|un|une|dans|sur|en|pour|avec|contre|par|son|sa|ses)$/iu
  end

  defp spell_list?(line),
    do:
      line =~
        ~r/^(À volonté|Tours de magie|\d+\s*\/\s*jour( chacun)?|Niveau \d|\d+\s*(er|e|°)?\s*niveau)\b.*:/iu

  defp merge_entries(lines) do
    lines
    |> Enum.reduce([], fn line, acc ->
      cond do
        acc == [] ->
          [line]

        # « …de Sagesse » puis « DD 15. Si… » : la phrase continue.
        entry_start?(line) and (ends_sentence?(hd(acc)) or not continues?(hd(acc), line)) ->
          [line | acc]

        # Liste de sorts (« À volonté : … », « 3/jour chacun : … ») : une ligne chacune.
        spell_list?(line) ->
          [hd(acc) <> "\n" <> line | tl(acc)]

        true ->
          [hd(acc) <> " " <> line | tl(acc)]
      end
    end)
    |> Enum.reverse()
  end

  # --- Sort ----------------------------------------------------------------------

  defp spell([]), do: {"", %{}}

  defp spell([name | rest]) do
    {meta, rest} =
      take_meta(
        rest,
        ~r/(niveau|tour de magie|cantrip|abjuration|divination|enchantement|évocation|illusion|invocation|nécromancie|transmutation)/iu
      )

    {fields, body} =
      Enum.reduce(
        [
          {"casting_time", ["Temps d'incantation", "Temps d’incantation", "Incantation"]},
          {"range", ["Portée"]},
          {"components", ["Composantes"]},
          {"duration", ["Durée"]}
        ],
        {%{}, rest},
        fn {key, names}, {acc, lines} ->
          {value, lines} = pop_label(lines, names)
          {Map.put(acc, key, value), lines}
        end
      )

    {text, higher} = split_higher(body)

    {name,
     Map.merge(fields, %{
       "meta" => meta,
       "text" => paragraphs(text),
       "higher_levels" => paragraphs(higher)
     })}
  end

  defp split_higher(lines) do
    idx =
      Enum.find_index(
        lines,
        &(&1 =~
            ~r/^(Emplacement de (sort de )?niveau supérieur|Aux niveaux supérieurs|Amélioration de sort mineur|Augmentation du tour de magie)/iu)
      )

    if idx, do: Enum.split(lines, idx), else: {lines, []}
  end

  # --- Objet magique ---------------------------------------------------------------

  defp item([]), do: {"", %{}}

  defp item([name | rest]) do
    {meta, rest} =
      take_meta(
        rest,
        ~r/(commun|peu commun|rare|très rare|légendaire|artefact|harmonisation|objet merveilleux|arme|armure|anneau|baguette|bâton|potion|parchemin|sceptre)/iu
      )

    {name, %{"meta" => meta, "text" => paragraphs(rest)}}
  end

  # --- Blocs au format 2014 ---------------------------------------------------------

  # Les livres de 2014 (et leurs traductions) écrivent « Classe d'armure 16 »,
  # « Points de vie 75 (10d8 + 30) », « Dangerosité 4 (1 100 PX) » et posent
  # les caractéristiques en tableau (FOR DEX … puis les valeurs). On ramène
  # ces blocs aux libellés de 2024 avant l'analyse.
  @abbrs ~w(FOR DEX CON INT SAG CHA)

  @doc false
  def from_2014(text) do
    text
    |> String.split("\n")
    |> join_wrapped_stats()
    # AideDD écrit « For », « Dex »… seuls sur leur ligne, la valeur en dessous.
    |> Enum.map(&if(&1 =~ ~r/^(For|Dex|Con|Int|Sag|Cha)$/u, do: String.upcase(&1), else: &1))
    |> ability_table()
    |> Enum.map(&relabel/1)
    |> merge_immunities()
    |> Enum.join("\n")
  end

  defp relabel(line) do
    line
    |> String.replace(~r/^Classe d'armure\s*:?\s*/iu, "CA ")
    |> String.replace(~r/^Points de vie\s*:?\s*/iu, "PV ")
    # Zéro lu « O » par l'OCR : « Vitesse O m ».
    |> String.replace(~r/^Vitesse O\s*m\b/u, "Vitesse 0 m")
    |> spaced_speed()
    |> String.replace(~r/^(Dangerosité|Puissance)\s*:?\s*/iu, "FP ")
    # Singulier des traductions (« Compétence Perception +10 », « Langue commun »).
    |> String.replace(~r/^Compétence\b/u, "Compétences")
    |> String.replace(~r/^Langue\b/u, "Langues")
    |> String.replace(~r/^Jet de sauvegarde\b/u, "Jets de sauvegarde")
    |> String.replace(~r/^Sauvegardes\b/u, "Jets de sauvegarde")
    # « Résistances (dégâts) acide… » (2014, certaines traductions).
    |> String.replace(
      ~r/^(Résistances?|Vulnérabilités?|Immunités?) \(dégâts\)\s*/iu,
      "\\1 aux dégâts "
    )
    |> String.replace(~r/^Résistances? (contre|aux) (les )?dégâts\s*/iu, "Résistances ")
    |> String.replace(~r/^Vulnérabilités? (contre|aux) (les )?dégâts\s*/iu, "Vulnérabilités ")
    |> String.replace(~r/^Immunités? (contre|aux) (les )?dégâts\s*/iu, "Immunités ")
    |> String.replace(~r/^Immunités? (contre|aux) (les )?états\s*/iu, "Immunités (états) ")
  end

  # « Vitesse 9 m, nage9m » : espaces manquants entre mot, nombre et unité.
  defp spaced_speed("Vitesse" <> _ = line) do
    line
    |> String.replace(~r/(\p{L})(\d)/u, "\\1 \\2")
    |> String.replace(~r/(\d)m\b/u, "\\1 m")
  end

  defp spaced_speed(line), do: line

  # Valeur sur deux lignes (« Résistances … contondants, » puis « perforants et
  # tranchants… ») : la suite, qui commence par une minuscule, rejoint sa ligne.
  @wrapping ~r/^(Résistances?|Immunités?|Vulnérabilités?|Sens|Langues?|Compétences?|Jets? de sauvegarde|Vitesse)\b/iu

  defp join_wrapped_stats(lines) do
    lines
    |> Enum.reduce([], fn
      line, [prev | acc] = all ->
        if prev =~ @wrapping and
             (line =~ ~r/^\s*\p{Ll}/u or
                (prev =~ ~r/,\s*$/u and not (line =~ @wrapping) and line =~ ~r/\d/u)),
           do: [prev <> " " <> String.trim(line) | acc],
           else: [line | all]

      line, [] ->
        [line]
    end)
    |> Enum.reverse()
  end

  # « Immunités feu » + « Immunités (états) charmé » → une seule ligne.
  defp merge_immunities(lines) do
    case Enum.find_index(lines, &String.starts_with?(&1, "Immunités (états) ")) do
      nil ->
        lines

      i ->
        states = lines |> Enum.at(i) |> String.replace_prefix("Immunités (états) ", "")
        lines = List.delete_at(lines, i)

        case Enum.find_index(lines, &String.starts_with?(&1, "Immunités ")) do
          nil -> List.insert_at(lines, i, "Immunités " <> states)
          j -> List.update_at(lines, j, &(&1 <> " ; " <> states))
        end
    end
  end

  # Tableau des caractéristiques : en-têtes (« FOR DEX CON INT SAG CHA ») et
  # valeurs (« 18(+4) 12(+1) … »), sur une ligne chacun ou éclatés par l'OCR
  # en plusieurs lignes (« FOR DEX », « CON INT SAG », « 8(-1) 14(+2) »…).
  # Les en-têtes et les valeurs du bloc sont repris dans l'ordre et associés
  # s'ils sont aussi nombreux ; le modificateur est recalculé d'après la valeur
  # (« S(-3) », 5 mal lu).
  @value_cell ~r/([\dSOlI]{1,2})\s*\(\s*[+\-−–]?\s*[\dSOlI]+\s*\)/u
  @values_line ~r/^(?:\s*[\dSOlI]{1,2}\s*\(\s*[+\-−–]?\s*[\dSOlI]+\s*\)\s*)+$/u

  defp ability_table(lines), do: ability_table(lines, [])

  defp ability_table([], acc), do: Enum.reverse(acc)

  defp ability_table([line | rest] = all, acc) do
    with true <- header_line?(line),
         {block, after_block} = Enum.split_while(all, &(header_line?(&1) or &1 =~ @values_line)),
         headers = block |> Enum.filter(&header_line?/1) |> Enum.flat_map(&abbrs_of/1),
         scores =
           block
           |> Enum.filter(&(&1 =~ @values_line))
           |> Enum.flat_map(&Regex.scan(@value_cell, &1, capture: :all_but_first))
           |> Enum.map(fn [s] -> ocr_digits(s) end),
         true <- scores != [] and length(headers) == length(scores),
         true <- Enum.uniq(headers) == headers do
      merged =
        Enum.zip(headers, scores)
        |> Enum.map_join(" ", fn {abbr, score} -> "#{abbr} #{score} (#{modifier(score)})" end)

      ability_table(after_block, [merged | acc])
    else
      _ -> ability_table(rest, [line | acc])
    end
  end

  defp header_line?(line) do
    tokens = abbrs_of(line)
    tokens != [] and Enum.all?(tokens, &(&1 in @abbrs))
  end

  defp abbrs_of(line), do: line |> String.split() |> Enum.map(&String.upcase/1)

  defp ocr_digits(s) do
    s
    |> String.replace(["S", "s"], "5")
    |> String.replace(["O", "o"], "0")
    |> String.replace(["l", "I"], "1")
  end

  # --- Outils ----------------------------------------------------------------------

  defp clean(text) do
    text
    |> to_string()
    |> String.replace("\r\n", "\n")
    |> String.replace(~r/[ \t\x{00A0}\x{202F}]+/u, " ")
    # Ligatures et apostrophes typographiques fréquentes en OCR.
    |> String.replace("’", "'")
    |> String.replace("ﬁ", "fi")
    |> String.replace("ﬂ", "fl")
    # Barre oblique parasite en fin de ligne (bord de colonne lu par l'OCR).
    |> String.replace(~r/\s*\\\s*$/mu, "")
    |> ocr_noise()
    |> ocr_dice()
  end

  # Libellés d'une fiche qu'un trait de cadre ou une lettre isolée peut précéder.
  @noisy ~r/^(?:\S[ ]+){1,2}(?=(?:Classe d'armure|Points de vie|Vitesse|Jets? de sauvegarde|Sauvegardes|Compétences?|Résistances?|Vulnérabilités?|Immunités?|Sens|Langues?|Dangerosité|Perception passive|Créature)\b)/mu

  # Bruit de l'OCR autour des cadres : « | Points de vie 290 », « À Dangerosité 5 »,
  # « ? 4 Créature monstrueuse », « || peut » (Il peut), « à O point de vie ».
  defp ocr_noise(text) do
    text
    |> String.replace("||", "Il")
    |> String.replace(@noisy, "")
    |> String.replace(~r/ *\| */u, " ")
    |> String.replace(~r/''/u, "'")
    |> String.replace(~r/\b[Oo](?=\s+points?\s+de\s+vie\b)/u, "0")
    |> String.replace(~r/(\d) ?m((?:en|ou)\s+(?:ligne|moins))\b/u, "\\1 m \\2")
    |> String.replace(~r/\bettranchants\b/u, "et tranchants")
    |> String.replace(~r/\bHumanoi(ï)?de\b/u, "Humanoïde")
  end

  # Le « d » des dés lu « 4 » : « 620 (40420 + 200) » → « 620 (40d20 + 200) ».
  # La moyenne imprimée devant la parenthèse confirme la lecture (à peu près : le
  # livre se trompe parfois d'un ou deux points). Le 5 de la
  # moyenne ou du bonus peut être lu « S ».
  defp ocr_dice(text) do
    text
    |> String.replace(~r/\bS(?= ?\(\d+(?:d\d+)?\b)/u, "5")
    |> String.replace(~r/(\(\d+d?\d* ?[+\-−–] ?)S\)/u, "\\g{1}5)")
    |> then(
      &Regex.replace(
        ~r/(\d+)( ?\()(\d{1,2})4(4|6|8|10|12|20)(?:( ?[+\-−–] ?)(\d+))?\)/u,
        &1,
        fn whole, mean, open, n, die, sign, bonus ->
          if abs(dice_mean(n, die, sign, bonus) - String.to_integer(mean)) <= 3,
            do: "#{mean}#{open}#{n}d#{die}#{sign}#{bonus})",
            else: whole
        end
      )
    )
    |> String.replace(~r/(réduits de \d)4(4|6|8|10|12)\b/u, "\\1d\\2")
  end

  defp dice_mean(n, die, sign, bonus) do
    base = div(String.to_integer(n) * (String.to_integer(die) + 1), 2)
    bonus = if bonus == "", do: 0, else: String.to_integer(bonus)
    if String.trim(sign) == "+" or bonus == 0, do: base + bonus, else: base - bonus
  end

  defp lines(text) do
    text
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.reject(&(&1 =~ ~r/^(MOD|JdS|MOD JdS|MOD\s+JdS)$/u))
  end

  defp take_source(lines) do
    case Enum.find_index(lines, &(&1 =~ @sources)) do
      nil -> {lines, nil}
      i -> {Enum.take(lines, i), Enum.at(lines, i)}
    end
  end

  defp take_meta([first | rest] = lines, re) do
    if first =~ re and not (first =~ ~r/:\s/u), do: {first, rest}, else: {"", lines}
  end

  defp take_meta([], _re), do: {"", []}

  defp capture(text, re) do
    case Regex.run(re, text) do
      [_, value | _] -> value |> String.replace("-", "−") |> String.trim()
      _ -> ""
    end
  end

  # Valeur d'un libellé : « Libellé : valeur » ou « Libellé valeur », sur la même
  # ligne (jusqu'au libellé suivant) ou la ligne suivante.
  defp label_value(text, names) do
    all_labels =
      ["CA", "Initiative", "Pv", "PV", "Vitesse"] ++ Enum.flat_map(@labels, &elem(&1, 1))

    stop = Enum.map_join(all_labels, "|", &Regex.escape/1)

    Enum.find_value(names, "", fn name ->
      re =
        Regex.compile!(
          "(?:^|\\s)#{Regex.escape(name)}(?!\\s*spécial\\.)\\s*:?\\s*(.+?)(?=\\s+(?:#{stop})\\b\\s*:?|\\n|$)",
          "u"
        )

      case Regex.run(re, text) do
        [_, value] -> value |> String.trim() |> String.trim_trailing(",")
        _ -> nil
      end
    end)
  end

  defp pop_label(lines, names) do
    idx =
      Enum.find_index(lines, fn line ->
        Enum.any?(names, &String.starts_with?(String.downcase(line), String.downcase(&1)))
      end)

    case idx do
      nil ->
        {"", lines}

      i ->
        line = Enum.at(lines, i)
        name = Enum.find(names, &String.starts_with?(String.downcase(line), String.downcase(&1)))

        value =
          line
          |> String.slice(String.length(name)..-1//1)
          |> String.trim_leading()
          |> String.trim_leading(":")
          |> String.trim()

        {value, List.delete_at(lines, i)}
    end
  end

  # Recolle les lignes coupées (OCR) en paragraphes.
  defp paragraphs(lines) do
    lines
    |> Enum.reduce([], fn line, acc ->
      case acc do
        [prev | rest] ->
          if prev =~ ~r/[.!?:»)]$/u or line =~ ~r/^[•\-–]/u,
            do: [line | acc],
            else: [prev <> " " <> line | rest]

        [] ->
          [line]
      end
    end)
    |> Enum.reverse()
    |> Enum.join("\n")
  end
end
