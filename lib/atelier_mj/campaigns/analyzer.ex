defmodule AtelierMj.Campaigns.Analyzer do
  @moduledoc """
  Analyse d'un livre de campagne (lignes de texte avec leur taille, images) :

  - **chapitres** : titres de premier niveau ;
  - **donjons** : chapitres qui décrivent des lieux numérotés (« C1. Entrée »,
    « 12. Salle du trône ») ou qui contiennent un plan ; leurs **niveaux** sont
    les sections (titres de second niveau) qui regroupent ces lieux, chacune
    associée au plan le plus proche ;
  - **blocs de statistiques** (monstres, PNJ), repérés par « CA … » et la
    ligne « … de taille … » ; illustration = image (non plan) de la même page ;
  - **objets magiques**, repérés par leur ligne de type et de rareté ;
  - **créatures citées** (« quatre squelettes (voir le Manuel des monstres) »),
    avec leur nombre, rattachées au lieu où elles apparaissent.

  Tout est heuristique : le résultat est présenté à l'utilisateur pour qu'il
  choisisse et corrige avant la génération.
  """

  alias AtelierMj.Campaigns.PdfExtractor.Line

  @map_min_pixels 400_000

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
    "douze" => 12
  }

  @item_meta ~r/^(Objet merveilleux|Arme|Armure|Anneau|Baguette|Bâton|Potion|Parchemin|Sceptre|Bouclier)\b.*\b(commun|peu commun|rare|très rare|légendaire|artefact)\b/iu
  @location ~r/^([A-Z]{0,2}\d{1,3})\.?\s+(\p{Lu}.{1,80})$/u
  @stat_titles ~w(Traits Actions Réactions) ++
                 ["Actions bonus", "Actions légendaires", "Actions de repaire"]

  @doc """
  `lines` : `[%Line{}]` ; `images` : `[%{key, page, width, height}]`.
  Retourne une analyse sérialisable (clés texte).
  """
  def analyze(lines, images) do
    lines = Enum.with_index(lines)
    body = body_height(lines)
    levels = Map.new(lines, fn {l, i} -> {i, heading_level(l, body)} end)

    statblocks = find_statblocks(lines, levels)
    items = find_items(lines, levels)
    chapters = chapters(lines, levels)

    images =
      Enum.map(images, fn img ->
        role = if img.width * img.height >= @map_min_pixels, do: "map", else: "art"

        %{
          "key" => img.key,
          "page" => img.page,
          "width" => img.width,
          "height" => img.height,
          "role" => role
        }
      end)

    statblocks = attach_art(statblocks, images)
    by_name = Map.new(statblocks, &{normalize_name(&1["name"]), &1["id"]})

    dungeons =
      chapters
      |> Enum.map(&build_dungeon(&1, lines, levels, statblocks, items, images, by_name))
      |> Enum.reject(&is_nil/1)
      |> Enum.with_index(1)
      |> Enum.map(fn {d, i} -> Map.put(d, "id", "d#{i}") end)

    used_sb = dungeons |> Enum.flat_map(&statblock_refs/1) |> MapSet.new()
    used_items = dungeons |> Enum.flat_map(& &1["items"]) |> MapSet.new()

    %{
      "title" => title(lines, levels),
      "dungeons" => dungeons,
      "statblocks" => statblocks,
      "items" => items,
      "images" => images,
      "loose" => %{
        "statblocks" => for(sb <- statblocks, sb["id"] not in used_sb, do: sb["id"]),
        "items" => for(it <- items, it["id"] not in used_items, do: it["id"])
      }
    }
  end

  # --- Titres ------------------------------------------------------------------------

  defp body_height(lines) do
    heights = lines |> Enum.map(fn {l, _} -> Float.round(l.h, 1) end)

    heights
    |> Enum.frequencies()
    |> Enum.max_by(fn {_h, n} -> n end, fn -> {10.0, 0} end)
    |> elem(0)
  end

  defp heading_level(%Line{h: h, text: text}, body) do
    short? = String.length(text) <= 90
    ratio = h / body

    cond do
      ratio >= 2.0 and short? -> 1
      ratio >= 1.45 and short? -> 2
      ratio >= 1.15 and short? -> 3
      true -> nil
    end
  end

  defp title(lines, levels) do
    case Enum.find(lines, fn {_l, i} -> levels[i] == 1 end) do
      {l, _} -> l.text
      nil -> "Campagne"
    end
  end

  defp chapters(lines, levels) do
    starts = for {l, i} <- lines, levels[i] == 1, do: {i, l}
    last = length(lines)

    starts
    |> Enum.with_index()
    |> Enum.map(fn {{i, l}, n} ->
      stop =
        case Enum.at(starts, n + 1) do
          {j, _} -> j - 1
          nil -> last - 1
        end

      %{name: l.text, from: i, to: stop}
    end)
  end

  # --- Donjons ---------------------------------------------------------------------------

  defp build_dungeon(ch, lines, levels, statblocks, items, images, by_name) do
    ch_lines = Enum.slice(lines, ch.from..ch.to//1)
    {first_page, last_page} = page_span(ch_lines)

    locations =
      for {l, i} <- ch_lines, levels[i] in [2, 3], m = Regex.run(@location, l.text), m != nil do
        [_, code, name] = m
        %{index: i, page: l.page, code: code, name: name}
      end

    maps =
      images
      |> Enum.filter(
        &(&1["role"] == "map" and &1["page"] >= first_page and &1["page"] <= last_page)
      )

    cond do
      length(locations) >= 2 or (maps != [] and locations != []) ->
        sections = sections(ch_lines, levels, locations)
        {sections, _} = assign_maps(sections, maps)

        level_list =
          Enum.map(sections, fn s ->
            %{
              "name" => s.name,
              "map" => s.map,
              "locations" => Enum.map(s.locations, &"#{&1.code}. #{&1.name}"),
              "creatures" => creatures(lines, s, statblocks, by_name)
            }
          end)

        %{
          "name" =>
            ch.name |> String.replace(~r/^Chapitre\s+\d+\s*[:.–-]\s*/iu, "") |> String.trim(),
          "pages" => [first_page, last_page],
          "levels" => level_list,
          "items" =>
            for(it <- items, it["index"] >= ch.from and it["index"] <= ch.to, do: it["id"]),
          "statblocks" =>
            for(sb <- statblocks, sb["index"] >= ch.from and sb["index"] <= ch.to, do: sb["id"])
        }

      true ->
        nil
    end
  end

  defp page_span(ch_lines) do
    pages = Enum.map(ch_lines, fn {l, _} -> l.page end)
    {Enum.min(pages, fn -> 1 end), Enum.max(pages, fn -> 1 end)}
  end

  # Sections de lieux : titre de niveau 2 précédant les lieux (sinon une seule).
  defp sections(ch_lines, levels, locations) do
    location_idx = MapSet.new(locations, & &1.index)

    h2s =
      for {l, i} <- ch_lines,
          levels[i] == 2,
          i not in location_idx,
          do: %{index: i, name: l.text, page: l.page}

    {_, last_i} = List.last(ch_lines)

    groups =
      h2s
      |> Enum.with_index()
      |> Enum.map(fn {h, n} ->
        stop =
          case Enum.at(h2s, n + 1) do
            nil -> last_i
            nxt -> nxt.index - 1
          end

        locs = Enum.filter(locations, &(&1.index > h.index and &1.index <= stop))

        last_page =
          ch_lines
          |> Enum.filter(fn {_, i} -> i <= stop end)
          |> List.last()
          |> elem(0)
          |> Map.get(:page)

        %{
          name: h.name,
          from: h.index,
          to: stop,
          pages: {h.page, last_page},
          locations: locs,
          map: nil
        }
      end)
      |> Enum.filter(&(&1.locations != []))

    case groups do
      [] ->
        {first_page, last_page} = page_span(ch_lines)
        {_, from} = hd(ch_lines)

        [
          %{
            name: "Niveau 1",
            from: from,
            to: last_i,
            pages: {first_page, last_page},
            locations: locations,
            map: nil
          }
        ]

      _ ->
        # Les lieux placés avant la première section rejoignent celle-ci.
        [first | rest] = groups
        early = Enum.filter(locations, &(&1.index < first.from))
        [%{first | locations: early ++ first.locations} | rest]
    end
  end

  # Chaque niveau reçoit le premier plan non utilisé situé au plus tard sur sa dernière page.
  defp assign_maps(sections, maps) do
    Enum.map_reduce(sections, maps, fn s, available ->
      {_from_page, to_page} = s.pages

      case Enum.find(available, &(&1["page"] <= to_page)) do
        nil -> {s, available}
        map -> {%{s | map: map["key"]}, List.delete(available, map)}
      end
    end)
  end

  # --- Créatures citées ---------------------------------------------------------------------

  @mention ~r/(?:\b(\d{1,2}|un|une|deux|trois|quatre|cinq|six|sept|huit|neuf|dix|douze)\s+)?((?:\p{L}[\p{L}'’-]*)(?:\s+(?:de|des|du|d'|de la)?\s*\p{L}[\p{L}'’-]*){0,3})\s*\((?:voir\s+(?:le\s+|l['’])?(Manuel des monstres|annexe\s+[A-Z0-9]+)|(MM))\)/iu

  defp creatures(lines, section, statblocks, by_name) do
    text_by_location = location_texts(lines, section)

    mentioned =
      Enum.flat_map(text_by_location, fn {location, text} ->
        for [_, count, name | _] <- Regex.scan(@mention, text) do
          {n, singular} = count_and_name(count, name)
          %{"name" => singular, "count" => n, "location" => location}
        end
      end)

    # Blocs de stats placés dans la section (ex. : créature unique d'une salle).
    inline =
      for sb <- statblocks, sb["index"] >= section.from and sb["index"] <= section.to do
        %{"name" => sb["name"], "count" => 1, "location" => nil}
      end

    (mentioned ++ inline)
    |> Enum.group_by(&normalize_name(&1["name"]))
    |> Enum.map(fn {key, [first | _] = all} ->
      first
      |> Map.put("count", all |> Enum.map(& &1["count"]) |> Enum.max())
      |> Map.put("statblock", by_name[key])
    end)
    |> Enum.sort_by(& &1["name"])
  end

  defp location_texts(lines, section) do
    section_lines = Enum.slice(lines, section.from..section.to//1)

    {acc, current, buf} =
      Enum.reduce(section_lines, {[], nil, []}, fn {l, i}, {acc, cur, buf} ->
        case Enum.find(section.locations, &(&1.index == i)) do
          nil -> {acc, cur, [l.text | buf]}
          loc -> {[{cur, join_lines(Enum.reverse(buf))} | acc], "#{loc.code}. #{loc.name}", []}
        end
      end)

    Enum.reverse([{current, join_lines(Enum.reverse(buf))} | acc])
  end

  # Recolle les mots coupés en fin de ligne (« tis- » + « serands »).
  defp join_lines(texts) do
    texts
    |> Enum.join("\n")
    |> String.replace(~r/(\p{L})-\n(\p{Ll})/u, "\\1\\2")
    |> String.replace("\n", " ")
  end

  defp count_and_name(count, name) do
    n =
      case count do
        "" -> 1
        nil -> 1
        c -> Map.get(@numbers, String.downcase(c)) || String.to_integer(c)
      end

    name = name |> String.trim() |> strip_article()
    {n, if(n > 1, do: singularize(name), else: name)}
  end

  defp strip_article(name), do: String.replace(name, ~r/^(un|une|le|la|les|l['’]|des)\s+/iu, "")

  # « nuées de rats » → « nuée de rats » ; « squelettes » → « squelette ».
  defp singularize(name) do
    case String.split(name, " ", parts: 2) do
      [first | rest] -> Enum.join([singular_word(first) | rest], " ")
    end
  end

  defp singular_word(w) do
    cond do
      String.ends_with?(w, "eaux") -> String.slice(w, 0..-2//1)
      String.ends_with?(w, "ours") -> w
      String.length(w) > 3 and String.ends_with?(w, ["s", "x"]) -> String.slice(w, 0..-2//1)
      true -> w
    end
  end

  @doc "Nom normalisé pour comparer des noms de créatures."
  def normalize_name(name) do
    name
    |> to_string()
    |> String.downcase()
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.replace(~r/[^a-z0-9]+/, " ")
    |> String.trim()
    |> singularize_all()
  end

  defp singularize_all(name),
    do: name |> String.split(" ") |> Enum.map_join(" ", &singular_word/1)

  defp statblock_refs(dungeon) do
    from_levels =
      for l <- dungeon["levels"], c <- l["creatures"], c["statblock"], do: c["statblock"]

    dungeon["statblocks"] ++ from_levels
  end

  # --- Blocs de statistiques --------------------------------------------------------------------

  defp find_statblocks(lines, levels) do
    arr = List.to_tuple(Enum.map(lines, &elem(&1, 0)))
    n = tuple_size(arr)

    anchors =
      for {l, i} <- lines, l.text =~ ~r/^(CA|Classe d['’]armure)\s+\d+/u, do: i

    anchors
    |> Enum.flat_map(fn i ->
      meta_i =
        Enum.find((i - 1)..max(i - 4, 0)//-1, fn j -> elem(arr, j).text =~ ~r/de taille/iu end)

      if meta_i && meta_i > 0 do
        [{meta_i - 1, meta_i}]
      else
        []
      end
    end)
    |> Enum.uniq()
    |> then(fn starts ->
      starts
      |> Enum.with_index()
      |> Enum.map(fn {{start, meta_i}, k} ->
        next_start =
          case Enum.at(starts, k + 1) do
            {s, _} -> s
            nil -> n
          end

        stop = block_end(arr, levels, meta_i + 1, min(next_start, n))
        text = start..(stop - 1)//1 |> Enum.map(&elem(arr, &1).text) |> join_block()
        meta = elem(arr, meta_i).text
        name = elem(arr, start).text

        %{
          "id" => "sb#{k + 1}",
          "index" => start,
          "name" => name,
          "kind" => if(meta =~ ~r/Humanoïde/iu, do: "npc", else: "monster"),
          "page" => elem(arr, start).page,
          "text" => text,
          "image" => nil
        }
      end)
    end)
  end

  # Fin du bloc : titre de chapitre ou de section, lieu numéroté, objet magique,
  # ou titre de niveau 3 qui n'est pas une rubrique du bloc (Actions…).
  defp block_end(arr, levels, from, limit) do
    Enum.find(from..(limit - 1)//1, limit, fn j ->
      l = elem(arr, j)
      lvl = levels[j]

      cond do
        lvl in [1, 2] ->
          true

        l.text =~ @location and lvl == 3 ->
          true

        lvl == 3 and l.text not in @stat_titles and not item_meta_next?(arr, j) and j > from + 2 ->
          true

        item_meta_next?(arr, j) ->
          true

        true ->
          false
      end
    end)
  end

  defp item_meta_next?(arr, j) do
    j + 1 < tuple_size(arr) and elem(arr, j + 1).text =~ @item_meta
  end

  defp join_block(texts) do
    texts
    |> Enum.join("\n")
    |> String.replace(~r/(\p{L})-\n(\p{Ll})/u, "\\1\\2")
  end

  defp attach_art(statblocks, images) do
    {result, _} =
      Enum.map_reduce(statblocks, MapSet.new(), fn sb, used ->
        candidate =
          Enum.find(images, fn img ->
            img["role"] == "art" and img["key"] not in used and
              img["page"] in [sb["page"], sb["page"] - 1]
          end)

        case candidate do
          nil -> {sb, used}
          img -> {Map.put(sb, "image", img["key"]), MapSet.put(used, img["key"])}
        end
      end)

    result
  end

  # --- Objets magiques -----------------------------------------------------------------------------

  defp find_items(lines, levels) do
    arr = List.to_tuple(Enum.map(lines, &elem(&1, 0)))
    n = tuple_size(arr)

    for({l, i} <- lines, i > 0, l.text =~ @item_meta, do: i)
    |> Enum.with_index(1)
    |> Enum.map(fn {meta_i, k} ->
      start = meta_i - 1

      stop =
        Enum.find((meta_i + 1)..(n - 1)//1, n, fn j ->
          levels[j] != nil or elem(arr, j).text =~ ~r/^(CA|Classe d['’]armure)\s+\d+/u or
            (j + 1 < n and elem(arr, j + 1).text =~ @item_meta) or
            (j + 1 < n and elem(arr, j + 1).text =~ ~r/de taille/iu)
        end)

      text = start..(stop - 1)//1 |> Enum.map(&elem(arr, &1).text) |> join_block()

      %{
        "id" => "it#{k}",
        "index" => start,
        "name" => elem(arr, start).text,
        "page" => elem(arr, start).page,
        "text" => text
      }
    end)
  end
end
