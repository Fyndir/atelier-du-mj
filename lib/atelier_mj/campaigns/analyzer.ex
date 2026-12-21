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
  @appendix_chapter ~r/^(Monstres|Archétypes|Annexe|Appendice|Bestiaire|Objets magiques|Personnages)\b/iu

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
    "douze" => 12,
    "onze" => 11,
    "quinze" => 15,
    "vingt" => 20
  }

  @item_meta ~r/^(Objet merveilleux|Arme|Armure|Anneau|Baguette|Bâton|Potion|Parchemin|Sceptre|Bouclier)\b.*\b(commun|peu commun|courant|peu courant|rare|très rare|légendaire|artefact)\b/iu
  @location ~r/^([A-Z]{0,2}\d{1,3})[.,]?\s+(\p{Lu}.{1,80})$/u
  # Même chose lue par OCR : « ES. L'AGORA » (5 lu S), « TI. ENTRÉE » (1 lu I),
  # « ZA. L'ABATTOIR » (4 lu A), « SG. L'ASCENSEUR » (6 lu G).
  # Titre de lieu mal lu : « Eli. » (E11), « Bi. » (B1), « "P10. » (guillemet
  # parasite) ; sans point (« K8 LE TERRIER DES LOUPS ») si le numéro est un chiffre.
  @ocr_location ~r/^[\s"'«“*•-]*([A-Z]{1,2})([\dSOIlGBAi]{0,3})\.\s+(\p{Lu}[^\p{Ll}]{1,80})$/u
  @ocr_location_bare ~r/^[\s"'«“*•-]*([A-Z]{1,2})(\d{1,3})\s+(\p{Lu}[^\p{Ll}]{2,80})$/u
  @stat_titles ~w(Traits Actions Réactions) ++
                 ["Actions bonus", "Actions légendaires", "Actions de repaire"]

  @doc """
  `lines` : `[%Line{}]` ; `images` : `[%{key, page, width, height}]` (avec
  éventuellement `role` et `zone` quand l'OCR a déjà classé l'image).
  Option `:outline` : signets du PDF (`[%{title, page}]`), qui donnent les
  chapitres plus sûrement que la taille des titres.
  Retourne une analyse sérialisable (clés texte).
  """
  def analyze(lines, images, opts \\ []) do
    # Avancement (0..1, message), pour la barre de progression de l'import.
    step = opts[:on_step] || fn _fraction, _message -> :ok end

    lines = lines |> Enum.reject(&watermark?/1) |> Enum.with_index()
    body = body_height(lines)
    levels = Map.new(lines, fn {l, i} -> {i, heading_level(l, body)} end)

    step.(0.0, "Repérage des fiches de stats et des objets…")
    statblocks = find_statblocks(lines, levels)
    items = find_items(lines, levels)
    step.(0.04, "Classement des illustrations et des plans…")

    chapters =
      case outline_chapters(opts[:outline] || [], lines) do
        [] -> chapters(lines, levels)
        from_outline -> from_outline
      end
      |> merge_continued_zones(lines, levels)

    images =
      Enum.map(images, fn img ->
        role =
          Map.get(img, :role) ||
            if(img.width * img.height >= @map_min_pixels, do: "map", else: "art")

        %{
          "key" => img.key,
          "page" => img.page,
          "width" => img.width,
          "height" => img.height,
          "role" => role,
          "zone" => Map.get(img, :zone),
          "title" => Map.get(img, :title),
          "subtitle" => Map.get(img, :subtitle),
          # Carte d'ensemble selon l'OCR (nil : pas d'OCR, on ne sait pas).
          "overview" => Map.get(img, :overview),
          # Numéros lus sur le plan : [%{"n", "x", "y"}].
          "markers" => Map.get(img, :markers) || [],
          # Grands mots lus sur la carte (son titre), en morceaux.
          "title_words" => Map.get(img, :title_words) || [],
          "box" => Map.get(img, :box),
          # Seconde lecture de l'illustration seule (légende manuscrite).
          "readings" => Map.get(img, :readings) || []
        }
      end)
      |> stray_pictures_as_art()
      |> put_captions(lines)

    caps = capitalization(lines)
    captioned = caption_matches(images, statblocks, items)

    statblocks =
      statblocks
      |> attach_art(images, lines, opts[:page_offset], captioned)
      |> rejoin_names(caps)
      |> mark_characters(caps)
      |> classify_by_appendix(lines, levels)
      |> add_variants(lines, levels)

    {statblocks, tables} = add_tables(statblocks, lines)

    items =
      attach_item_art(items, images, lines, MapSet.new(statblocks, & &1["image"]), captioned)

    {items, item_tables} = item_tables(items, lines, length(tables))
    tables = tables ++ item_tables

    # Noms à afficher sur les cartes : « SYDON » → « Sydon », « COURONNE DE
    # SEIGNEUR DRAGON » → « Couronne de Seigneur Dragon » (noms propres du livre).
    statblocks = Enum.map(statblocks, &Map.put(&1, "title", display_name(&1["name"], caps)))
    items = Enum.map(items, &Map.put(&1, "title", display_name(&1["name"], caps)))

    tables =
      Enum.map(tables, fn t ->
        %{t | "name" => display_name(t["name"], caps)}
        |> Map.update("group", nil, &(&1 && display_name(&1, caps)))
      end)

    known = known_creatures(statblocks, opts[:creature_names] || [])

    by_name =
      statblocks
      |> Map.new(&{normalize_name(&1["name"]), &1["id"]})
      |> Map.put(:characters, character_index(statblocks))
      |> Map.put(:known, known)
      |> Map.put(:appendix_profiles, appendix_profiles(lines, known, character_index(statblocks)))
      # Contexte du nommage des donjons (titres, noms propres).
      |> Map.put(:caps, caps)
      |> Map.put(:levels, levels)
      |> Map.put(:zone_spans, zone_spans(chapters, lines, levels))
      |> Map.put(:item_patterns, item_patterns(items, opts[:item_names] || []))

    total = max(length(chapters), 1)

    # Deux passages sur les chapitres : de 4 % à 70 % de l'analyse (temps mesuré).
    build = fn by_name, pass ->
      chapters
      |> Enum.with_index(1)
      |> Enum.flat_map(fn {chapter, i} ->
        step.(
          0.04 + 0.66 * ((pass - 1) * total + i) / (2 * total),
          "Donjons : chapitre #{i}/#{total}, passage #{pass}/2…"
        )

        build_dungeons(chapter, lines, levels, statblocks, items, images, by_name)
      end)
    end

    # Second passage : le grand titre d'un autre donjon (« LA NÉCROPOLE DE
    # TELAMOK ») termine le dernier lieu du précédent (pas de liche au temple Moussu).
    first = build.(by_name, 1)
    titles = MapSet.new(first, &normalize_name(&1["name"]))

    # Lieux d'une carte décrits sous leur grand titre (« ÎLE DE FEU », « ÎLE DU TEMPS ») :
    # ce titre commence le lieu, les pages d'avant sont celles des voisins.
    places =
      lines
      |> Enum.map(&elem(&1, 0))
      |> List.to_tuple()
      |> described_sections(
        add_islands(first, lines, levels, statblocks, items, images, by_name),
        caps
      )
      |> Enum.group_by(& &1.core, & &1.from)

    by_name = by_name |> Map.put(:stop_titles, titles) |> Map.put(:place_titles, places)

    dungeons =
      build.(by_name, 2)
      |> tap(fn _ -> step.(0.71, "Îles, cartes manquantes et numéros des plans…") end)
      |> drop_borrowed_levels()
      |> drop_place_levels(places)
      |> add_islands(lines, levels, statblocks, items, images, by_name)
      |> add_described_places(lines, levels, statblocks, items, images, by_name)
      |> fill_missing_maps(images, statblocks, items)
      |> place_by_markers(images)
      |> Enum.map(&same_profile/1)
      |> Enum.map(&named_to_lair/1)
      |> Enum.map(&uniq_named/1)
      |> Enum.with_index(1)
      |> Enum.map(fn {d, i} -> Map.put(d, "id", "d#{i}") end)

    used_sb = dungeons |> Enum.flat_map(&statblock_refs/1) |> MapSet.new()
    used_maps = for d <- dungeons, l <- d["levels"], l["map"], into: MapSet.new(), do: l["map"]

    # Vocabulaire du livre, pour compléter les titres gravés lus en morceaux.
    vocab =
      if Enum.any?(images, &(&1["title_words"] != [])), do: word_vocab(lines), else: %{}

    # Plans des niveaux après le premier plan du donjon : jamais des cartes d'ensemble (le
    # rez-de-chaussée de Praxys, sombre, sans légende lisible).
    later_maps =
      for d <- dungeons,
          l <- d["levels"] |> Enum.filter(& &1["map"]) |> Enum.drop(1),
          into: MapSet.new(),
          do: l["map"]

    # Donjon dont un plan porte le nom en titre (« LES MINES DE MITHRAL (NIVEAU
    # INFÉRIEUR) ») : tous ses plans sont des plans de donjon, même un premier plan
    # dont l'OCR n'a pas lu le titre ni l'échelle (le niveau supérieur des mines).
    titles = Map.new(images, &{&1["key"], &1["title"]})

    # Illustration d'une fiche (le héros centaure) : jamais une carte d'ensemble.
    art_used = for(x <- statblocks ++ items, x["image"], into: MapSet.new(), do: x["image"])

    plan_maps =
      for d <- dungeons,
          maps = for(l <- d["levels"], l["map"], do: l["map"]),
          short = d["name"] |> String.split(",") |> hd() |> normalize_name(),
          short != "",
          Enum.any?(maps, fn m ->
            t = titles[m]
            is_binary(t) and String.contains?(normalize_name(t), short)
          end),
          m <- maps,
          into: MapSet.new(),
          do: m

    step.(0.81, "Notes des PNJ…")
    notes = character_notes(lines, levels, statblocks, dungeons, caps)
    step.(0.85, "Portraits légendés…")
    portraits = named_portraits(images, dungeons, art_used, lines)
    step.(0.99, "Cartes d'ensemble…")

    used_items =
      dungeons
      |> Enum.flat_map(fn d ->
        d["items"] ++ for(l <- d["levels"], it <- l["items"] || [], it["item"], do: it["item"])
      end)
      |> MapSet.new()

    %{
      "title" => title(lines, levels),
      "dungeons" => dungeons,
      "statblocks" => Enum.map(statblocks, &Map.delete(&1, "line_indexes")),
      # Ce que le livre dit de chaque PNJ, page par page (pour le MJ).
      "notes" => notes,
      "items" => items,
      "tables" => tables,
      "images" => Enum.map(images, &Map.delete(&1, "readings")),
      # Portraits légendés des personnages nommés sans fiche : %{nom => image}.
      "portraits" => portraits,
      # Cartes d'ensemble (continent, îles, cité), sans grille : celles que
      # l'OCR reconnaît comme telles, même si un niveau s'en sert aussi, et
      # les plans qui ne sont celui d'aucun niveau.
      "overviews" =>
        for(
          img <- images,
          img["role"] == "map",
          img["key"] not in later_maps,
          img["key"] not in plan_maps,
          img["key"] not in art_used,
          img["overview"] == true or
            (img["key"] not in used_maps and img["overview"] != false),
          do: %{
            "image" => img["key"],
            "page" => img["page"],
            "name" =>
              (img["title"] && display_name(img["title"], caps)) ||
                engraved_title(img["title_words"], vocab) ||
                overview_name(img, dungeons, opts[:outline] || [], opts[:page_offset] || 0)
          }
        )
        # Annexes (bestiaire, archétypes) : peintures dont la citation gravée en
        # capitales passe pour des noms de lieux, jamais des cartes.
        |> Enum.reject(&((&1["name"] || "") =~ @appendix_chapter))
        |> merge_overviews(place_overviews(lines, dungeons, images, statblocks, items, caps)),
      "loose" => %{
        "statblocks" => for(sb <- statblocks, sb["id"] not in used_sb, do: sb["id"]),
        "items" => for(it <- items, it["id"] not in used_items, do: it["id"])
      }
    }
  end

  # --- Îles du périple -----------------------------------------------------------------

  # Île décrite sous « POINTS D'INTÉRÊT » avec des lieux numérotés sans lettre
  # (« 1. LES QUAIS », « 2. LE VILLAGE ») et sa carte d'ensemble à côté : l'île
  # des Exilés, l'île du Scorpion. Trop peu de lieux et pas de code de zone pour
  # les donjons ordinaires ; la section (du grand titre de l'île au suivant) et
  # la carte toute proche suffisent à les reconnaître.
  @poi_heading ~r/^POINTS D.INT[ÉE]R[ÊE]TS?$/u
  @numbered_place ~r/^(\d{1,2})\.\s+(\p{Lu}[^\p{Ll}]{2,80})$/u

  defp add_islands(dungeons, lines, levels, statblocks, items, images, by_name) do
    # Lignes indexées (`{ligne, index}`), comme partout dans l'analyse.
    arr = lines |> Enum.map(&elem(&1, 0)) |> List.to_tuple()
    n = tuple_size(arr)
    big? = &big_title?/1

    known =
      for d <- dungeons, l <- d["levels"], loc <- l["locations"] || [], into: MapSet.new() do
        loc |> String.replace(~r/^\S+\.\s*/u, "") |> normalize_name()
      end

    names = MapSet.new(dungeons, &normalize_name(&1["name"]))

    taken =
      MapSet.new(
        for(d <- dungeons, l <- d["levels"], l["map"], do: l["map"]) ++
          for(x <- statblocks ++ items, x["image"], do: x["image"])
      )

    lines
    |> Enum.filter(fn {l, _} -> l.text =~ @poi_heading end)
    |> Enum.reduce({[], taken}, fn {poi, p}, {acc, taken} ->
      start = Enum.find(p..max(p - 400, 0)//-1, &(&1 != p and big?.(elem(arr, &1))))
      stop = Enum.find((p + 1)..(n - 1)//1, n, &big?.(elem(arr, &1))) - 1

      title = start && elem(arr, start)

      locs =
        for i <- (p + 1)..stop//1,
            l = elem(arr, i),
            [_, code, name] <- [Regex.run(@numbered_place, l.text)] do
          %{index: i, page: l.page, code: code, name: clean_location_name(name)}
        end

      name = title && display_name(String.trim(title.text), Map.get(by_name, :caps, %{}))
      codes = MapSet.new(locs, & &1.code)

      with true <- title != nil and title.text =~ ~r/^[^\p{Ll}]{5,60}$/u,
           true <- MapSet.member?(codes, "1") and MapSet.member?(codes, "2"),
           true <- normalize_name(name) not in names,
           true <- not Enum.all?(locs, &(normalize_name(&1.name) in known)),
           %{"key" => key} <-
             island_map(images, taken, title.page, poi.page, elem(arr, stop).page) do
        s = %{name: name, from: start, to: stop, locations: locs, map: key}

        level = %{
          "name" => name,
          "map" => key,
          "locations" => place_labels(locs),
          "creatures" => creatures(lines, s, statblocks, by_name),
          "items" => level_items(lines, s, by_name),
          :section => s,
          "events" => location_events(lines, levels, locs, stop)
        }

        dungeon = %{
          "name" => name,
          "pages" => [title.page, elem(arr, stop).page],
          "levels" =>
            [level]
            |> add_domain_characters(name, lines, statblocks)
            |> place_characters(lines, statblocks, by_name),
          "items" => for(it <- items, it["index"] >= start and it["index"] <= stop, do: it["id"]),
          "statblocks" =>
            for(sb <- statblocks, sb["index"] >= start and sb["index"] <= stop, do: sb["id"])
        }

        {[dungeon | acc], MapSet.put(taken, key)}
      else
        _ -> {acc, taken}
      end
    end)
    |> then(fn {islands, _} -> dungeons ++ Enum.reverse(islands) end)
  end

  # Niveau d'un donjon qui est en fait un autre lieu de la carte, décrit sous son
  # propre titre (« Île du temps » dans l'île du Dragon) : il a son propre donjon.
  defp drop_place_levels(dungeons, places) do
    Enum.map(dungeons, fn d ->
      own = place_core(d["name"])

      levels =
        Enum.reject(d["levels"], fn l ->
          core = place_core(l["name"])
          core != own and Map.has_key?(places, core)
        end)

      if levels == [], do: d, else: %{d | "levels" => levels}
    end)
  end

  # --- Lieux d'une carte décrits sous leur propre titre ----------------------------------
  #
  # « 8. Île Indigo » sur la carte du périple, puis « L'ÎLE INDIGO » en grand titre
  # plus loin : la section qu'ouvre ce titre (jusqu'au grand titre suivant) décrit
  # le lieu. Sans donjon à son nom, elle en devient un, d'un niveau : la carte de
  # l'île s'il y en a une, ses lieux numérotés ou à défaut ses sous-titres pour
  # points d'intérêt, ses créatures.

  defp add_described_places(dungeons, lines, levels, statblocks, items, images, by_name) do
    arr = lines |> Enum.map(&elem(&1, 0)) |> List.to_tuple()
    names = MapSet.new(dungeons, &place_core(&1["name"]))

    taken =
      MapSet.new(
        for(d <- dungeons, l <- d["levels"], l["map"], do: l["map"]) ++
          for(x <- statblocks ++ items, x["image"], do: x["image"])
      )

    sections = described_sections(arr, dungeons, Map.get(by_name, :caps, %{}))

    sections
    |> Enum.reject(fn s -> s.core in names end)
    |> Enum.uniq_by(& &1.core)
    |> Enum.reduce({[], taken}, fn s, {acc, taken} ->
      map = place_art(images, taken, s, sections)
      locs = section_places(arr, levels, s.from, s.to, by_name)
      section = %{name: s.name, from: s.from, to: s.to, locations: locs, map: map}

      level = %{
        "name" => s.name,
        "map" => map,
        "locations" => place_labels(locs),
        "creatures" => creatures(lines, section, statblocks, by_name),
        "items" => level_items(lines, section, by_name),
        :section => section,
        "events" => location_events(lines, levels, locs, s.to)
      }

      dungeon = %{
        "name" => s.name,
        "pages" => [s.page, elem(arr, s.to).page],
        "levels" =>
          [level]
          |> add_domain_characters(s.name, lines, statblocks)
          |> place_characters(lines, statblocks, by_name),
        "items" => for(it <- items, it["index"] >= s.from and it["index"] <= s.to, do: it["id"]),
        "statblocks" =>
          for(sb <- statblocks, sb["index"] >= s.from and sb["index"] <= s.to, do: sb["id"])
      }

      {[dungeon | acc], if(map, do: MapSet.put(taken, map), else: taken)}
    end)
    |> then(fn {places, _} -> dungeons ++ Enum.reverse(places) end)
  end

  # Grands titres (« L'ÎLE INDIGO ») qui nomment un lieu numéroté d'une carte
  # (« 8. Île Indigo ») : la section du livre qu'ils ouvrent.
  defp described_sections(arr, dungeons, caps) do
    n = tuple_size(arr)
    big? = &big_title?/1

    places =
      for d <- dungeons,
          l <- d["levels"],
          loc <- l["locations"] || [],
          [_, name] <- [Regex.run(~r/^\d{1,2}\.\s+(.+)$/u, loc)],
          core = place_core(name),
          core != "",
          into: %{},
          do: {core, name}

    for i <- 0..(n - 1)//1,
        l = elem(arr, i),
        big?.(l),
        Map.has_key?(places, place_core(l.text)) do
      stop = Enum.find((i + 1)..(n - 1)//1, n, &big?.(elem(arr, &1))) - 1
      core = place_core(l.text)

      # Titre en deux morceaux (« L'ÎLE DE LA » puis « CHIMÈRE ») ou ponctué
      # (« TYPHON, ») : le nom du lieu sur la carte.
      name =
        if core == normalize_name(l.text),
          do: places[core],
          else: display_name(String.trim(l.text), caps)

      %{core: core, name: name, from: i, to: stop, page: l.page, last: elem(arr, stop).page}
    end
  end

  # Grand titre de lieu (« ÎLE DU DRAGON ») : grand et en capitales. Pas le
  # texte lu en gros dans une illustration (« dragon vert », « 77 »).
  defp big_title?(l) do
    letters = String.replace(l.text, ~r/[^\p{L}]/u, "")
    upper = String.replace(letters, ~r/[^\p{Lu}]/u, "")

    l.h >= 38 and String.length(letters) >= 3 and
      String.length(upper) >= 0.8 * String.length(letters)
  end

  # « L'Île Indigo », « Île Indigo » → « indigo » ; « L'Aire du Roc » → « aire roc ».
  defp place_core(name) do
    name
    |> normalize_name()
    |> String.split()
    |> Enum.reject(&(&1 in ~w(l le la les ile de du des d)))
    |> Enum.join(" ")
  end

  # Lieux de la section : numérotés (« 1. LES QUAIS ») s'il y en a au moins deux,
  # sinon ses sous-titres (« TRIBU DU REQUIN »), numérotés dans l'ordre.
  defp section_places(arr, levels, from, to, by_name) do
    numbered =
      for i <- (from + 1)..to//1,
          l = elem(arr, i),
          [_, code, name] <- [Regex.run(@numbered_place, l.text)] do
        %{index: i, page: l.page, code: code, name: clean_location_name(name)}
      end

    if length(numbered) >= 2 do
      numbered
    else
      caps = Map.get(by_name, :caps, %{})

      for i <- (from + 1)..to//1,
          l = elem(arr, i),
          levels[i] in [1, 2, 3],
          l.text =~ ~r/^[^\p{Ll}]{4,60}$/u,
          not (l.text =~ ~r/^(?:POINTS? D|ÉVÉNEMENT|RENCONTRES?\b|[\d—–-])/u),
          not (l.text =~ ~r/[:\-–]\s*$/u),
          # Début d'un titre coupé (« L'ÎLE DE LA » avant « CHIMÈRE »).
          not (l.text =~ ~r/\b(?:DE LA|DE|DU|DES|LA|LE|L['’])\s*$/u) do
        {i, l}
      end
      |> Enum.with_index(1)
      |> Enum.map(fn {{i, l}, k} ->
        %{index: i, page: l.page, code: "#{k}", name: display_name(String.trim(l.text), caps)}
      end)
    end
  end

  # Carte du lieu : grande image libre (souvent rangée parmi les illustrations,
  # sa légende étant gravée) dans les pages de la section, la plus proche du
  # titre ; ou une carte pleine page juste avant lui, hors d'une autre section
  # (l'île de Thémis, face à son titre).
  defp place_art(images, taken, s, sections) do
    elsewhere? = fn page ->
      Enum.any?(sections, &(&1.core != s.core and page >= &1.page and page <= &1.last))
    end

    images
    |> Enum.filter(fn img ->
      img["key"] not in taken and img["role"] in ["map", "art"] and img["width"] >= 1000 and
        img["height"] >= 500 and
        ((img["page"] >= s.page and img["page"] <= s.last) or
           (img["page"] == s.page - 1 and img["height"] >= 1000 and not elsewhere?.(img["page"])))
    end)
    |> Enum.min_by(&{abs(&1["page"] - s.page), -&1["width"] * &1["height"]}, fn -> nil end)
    |> then(&(&1 && &1["key"]))
  end

  # Cartes d'ensemble des lieux décrits sous leur titre (l'île de Yonder, de
  # Thémis), même quand le lieu a déjà son donjon : celui-ci a pour plan sa
  # forteresse, pas l'île.
  # Carte d'un lieu décrit sous son titre : nommée d'après lui, même si elle
  # figure déjà parmi les cartes d'ensemble sans nom.
  defp merge_overviews(overviews, places) do
    named = Map.new(places, &{&1["image"], &1})

    Enum.map(overviews, fn o ->
      case {named[o["image"]], o["name"]} do
        {%{"name" => name}, blank} when blank in [nil, ""] -> %{o | "name" => name}
        _ -> o
      end
    end) ++ Enum.reject(places, fn p -> Enum.any?(overviews, &(&1["image"] == p["image"])) end)
  end

  defp place_overviews(lines, dungeons, images, statblocks, items, caps) do
    arr = lines |> Enum.map(&elem(&1, 0)) |> List.to_tuple()
    art = MapSet.new(for(x <- statblocks ++ items, x["image"], do: x["image"]))

    # Plans des autres donjons : pas la carte de ce lieu.
    plans =
      for d <- dungeons, l <- d["levels"], l["map"], do: {l["map"], place_core(d["name"])}

    sections = described_sections(arr, dungeons, caps)

    sections
    |> Enum.uniq_by(& &1.core)
    |> Enum.reduce({[], MapSet.new()}, fn s, {acc, used} ->
      others = for {k, c} <- plans, c != s.core, into: MapSet.new(), do: k
      taken = art |> MapSet.union(used) |> MapSet.union(others)

      case place_art(images, taken, s, sections) do
        nil ->
          {acc, used}

        key ->
          {[%{"image" => key, "page" => s.page, "name" => s.name} | acc], MapSet.put(used, key)}
      end
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  # Carte de l'île : plan ou grande image pleine page (l'OCR range parfois la
  # carte parmi les illustrations), libre, entre deux pages avant le titre et la
  # fin de la section (deux pages après) ; la plus proche des points d'intérêt.
  defp island_map(images, taken, from_page, poi_page, to_page) do
    images
    |> Enum.filter(fn img ->
      img["key"] not in taken and img["page"] >= from_page - 2 and img["page"] <= to_page + 2 and
        (img["role"] == "map" or
           (img["role"] == "art" and min(img["width"], img["height"]) >= 800))
    end)
    |> Enum.min_by(&abs(&1["page"] - poi_page), fn -> nil end)
  end

  # Niveau sans plan alors qu'une image pleine page, libre, est dans les pages du
  # donjon : c'est son plan, que l'OCR a pris pour une illustration faute d'en
  # lire la légende (la cité de Mytros, « Zone M », sans un mot lu sur la page).
  defp fill_missing_maps(dungeons, images, statblocks, items) do
    taken =
      MapSet.new(
        for(d <- dungeons, l <- d["levels"], l["map"], do: l["map"]) ++
          for(x <- statblocks ++ items, x["image"], do: x["image"])
      )

    {dungeons, _} =
      Enum.map_reduce(dungeons, taken, fn d, taken ->
        [from, to] = d["pages"]

        {levels, taken} =
          Enum.map_reduce(d["levels"], taken, fn level, taken ->
            first = level_first_page(level, from)

            pick =
              level["map"] == nil &&
                images
                |> Enum.filter(fn img ->
                  img["key"] not in taken and img["page"] >= from - 1 and img["page"] <= to + 1 and
                    img["overview"] != true and img["role"] in ["map", "art"] and full_page?(img)
                end)
                |> Enum.min_by(&abs(&1["page"] - first), fn -> nil end)

            case pick do
              %{"key" => key} -> {Map.put(level, "map", key), MapSet.put(taken, key)}
              _ -> {level, taken}
            end
          end)

        {Map.put(d, "levels", levels), taken}
      end)

    dungeons
  end

  defp full_page?(img), do: img["width"] >= 1000 and img["height"] >= 1350

  defp level_first_page(level, default) do
    case level[:section] do
      %{locations: [loc | _]} -> loc.page
      _ -> default
    end
  end

  @doc """
  Points d'intérêt rangés d'après les numéros lus sur les plans : chacun va au
  niveau dont le plan porte son numéro (le premier s'il est sur deux plans,
  comme un escalier), ou dont le plan encadre son numéro (5 entre 4 et 6) ; il
  y prend la position du marqueur. Sans numéro lu, rien ne change.
  """
  def place_by_markers(dungeons, images) do
    marks = Map.new(images, &{&1["key"], &1["markers"] || []})
    Enum.map(dungeons, &place_dungeon_events(&1, marks))
  end

  defp place_dungeon_events(d, marks) do
    levels = d["levels"]
    level_marks = Enum.map(levels, &Map.get(marks, &1["map"], []))

    if Enum.all?(level_marks, &(&1 == [])) do
      d
    else
      numbers = Enum.map(level_marks, fn ms -> MapSet.new(ms, & &1["n"]) end)

      events =
        levels
        |> Enum.with_index()
        |> Enum.flat_map(fn {l, i} -> Enum.map(l["events"] || [], &{&1, i}) end)

      multi = multi_map?(level_marks) and unique_markers?(events)

      # Numéros des lieux que le texte range dans chaque niveau.
      home_numbers =
        for i <- 0..(length(levels) - 1),
            do: for({ev, ^i} <- events, n = marker_number(ev), do: n)

      placed =
        Enum.map(events, fn {ev, home} ->
          n = marker_number(ev)
          home_set = Enum.at(numbers, home)

          # Un lieu ne quitte son niveau que si le plan de ce niveau a des
          # numéros lus mais pas le sien (un plan mal lu ne vide pas les autres).
          i =
            if multi and n != nil and MapSet.size(home_set) > 0 and
                 not MapSet.member?(home_set, n),
               do: marker_level(numbers, n, home_numbers) || home,
               else: home

          mark = n && Enum.find(Enum.at(level_marks, i), &(&1["n"] == n))
          ev = if mark, do: Map.merge(ev, %{"x" => mark["x"], "y" => mark["y"]}), else: ev
          {ev, i}
        end)

      levels =
        for {l, i} <- Enum.with_index(levels) do
          evs = for {ev, ^i} <- placed, do: ev
          Map.put(l, "events", Enum.sort_by(evs, &(marker_number(&1) || 999)))
        end

      Map.put(d, "levels", follow_events(levels))
    end
  end

  # Créatures dont tous les lieux sont passés sur un autre niveau : elles les
  # suivent (le tapis étrangleur de O7 va avec O7 dans la grotte).
  defp follow_events(levels) do
    level_of =
      for {l, i} <- Enum.with_index(levels), ev <- l["events"] || [], into: %{} do
        {"#{ev["code"]}. #{ev["name"]}", i}
      end

    moves =
      for {l, i} <- Enum.with_index(levels),
          c <- l["creatures"] || [],
          targets = creature_levels(c, level_of),
          [j] <- [targets],
          j != i,
          do: {i, j, c}

    Enum.reduce(moves, levels, fn {i, j, c}, levels ->
      levels
      |> List.update_at(i, &Map.update!(&1, "creatures", fn cs -> List.delete(cs, c) end))
      |> List.update_at(j, fn l ->
        Map.put(l, "creatures", Enum.sort_by((l["creatures"] || []) ++ [c], & &1["name"]))
      end)
    end)
  end

  defp creature_levels(c, level_of) do
    labels =
      case c["locations"] do
        [_ | _] = places -> Enum.map(places, & &1["location"])
        _ -> String.split(c["location"] || "", " ; ", trim: true)
      end

    targets = Enum.map(labels, &Map.get(level_of, &1))
    if labels != [] and nil not in targets, do: Enum.uniq(targets), else: []
  end

  defp multi_map?(level_marks), do: Enum.count(level_marks, &(&1 != [])) >= 2

  # Chaque niveau repart à 1 : les numéros ne disent pas le plan.
  defp unique_markers?(events) do
    ns = for {ev, _} <- events, n = marker_number(ev), do: n
    length(ns) == length(Enum.uniq(ns))
  end

  defp marker_number(ev) do
    case Integer.parse(ev["marker"] || "") do
      {n, ""} -> n
      _ -> nil
    end
  end

  # Plan qui porte le numéro, sinon qui l'encadre (5 entre 4 et 6). Entre
  # plusieurs, celui dont les lieux sont les plus proches : un « 7 » mal lu sur
  # le plan des lieux 1 à 4 perd face au plan du lieu 8.
  defp marker_level(numbers, n, home_numbers) do
    indexed = Enum.with_index(numbers)

    candidates =
      case for({set, i} <- indexed, MapSet.member?(set, n), do: i) do
        [] ->
          for {set, i} <- indexed,
              Enum.any?(set, &(&1 < n)) and Enum.any?(set, &(&1 > n)),
              do: i

        found ->
          found
      end

    Enum.min_by(
      candidates,
      fn i ->
        {home_numbers |> Enum.at(i) |> Enum.map(&abs(&1 - n)) |> Enum.min(fn -> 999 end), i}
      end,
      fn -> nil end
    )
  end

  # Un personnage cité dans deux passages du même lieu (« le roi troglodyte »
  # p. 57 et p. 61) : une seule entrée, la première.
  # « Le roi troglodyte » cité dans plusieurs lieux, et décrit dans l'un d'eux
  # comme « un troglodyte brutal » : le même personnage partout, avec ce profil.
  defp same_profile(d) do
    creatures = for l <- d["levels"], c <- l["creatures"] || [], is_binary(c["named"]), do: c

    profiles =
      creatures
      |> Enum.group_by(& &1["named"])
      |> Map.new(fn {named, cs} ->
        best =
          Enum.max_by(cs, fn c -> length(String.split(normalize_name(c["name"]))) end)

        best_words = String.split(normalize_name(best["name"]))

        variants? =
          Enum.all?(cs, fn c ->
            Enum.all?(String.split(normalize_name(c["name"])), &(&1 in best_words))
          end)

        {named, if(variants?, do: best)}
      end)

    levels =
      for l <- d["levels"] do
        Map.update(l, "creatures", [], fn cs ->
          Enum.map(cs, fn c ->
            case is_binary(c["named"]) && profiles[c["named"]] do
              %{} = best ->
                %{c | "name" => best["name"]} |> Map.put("statblock", best["statblock"])

              _ ->
                c
            end
          end)
        end)
      end

    %{d | "levels" => levels}
  end

  defp uniq_named(d) do
    levels =
      for l <- d["levels"] do
        Map.update(l, "creatures", [], fn cs ->
          Enum.uniq_by(cs, fn c ->
            if c["named"], do: {c["named"], c["location"]}, else: make_ref()
          end)
        end)
      end

    %{d | "levels" => levels}
  end

  @doc """
  Créature nommée dont un lieu porte le nom (« Graxis, un minotaure féroce »,
  « X21. Tanière de Graxis ») : elle est dans ce lieu, même si le texte la
  cite d'abord ailleurs. Une seule (le personnage) y part, les autres restent.
  """
  def named_to_lair(%{"levels" => levels} = d) do
    lairs =
      for {l, j} <- Enum.with_index(levels), ev <- l["events"] || [] do
        {normalize_name(ev["name"] || ""), "#{ev["code"]}. #{ev["name"]}", j}
      end

    moves =
      for {l, i} <- Enum.with_index(levels),
          c <- l["creatures"] || [],
          is_binary(c["named"]),
          key = normalize_name(c["named"]),
          {_, location, j} <- [Enum.find(lairs, fn {n, _, _} -> key in String.split(n) end)],
          c["location"] != location,
          do: {i, j, c, location}

    Enum.reduce(moves, d, fn {i, j, c, location}, d ->
      moved = %{
        c
        | "count" => 1,
          "location" => location,
          "locations" => [%{"location" => location, "count" => 1}]
      }

      rest =
        if c["count"] > 1, do: [%{c | "count" => c["count"] - 1} |> Map.delete("named")], else: []

      levels =
        d["levels"]
        |> List.update_at(i, fn l ->
          %{l | "creatures" => List.delete(l["creatures"], c) ++ rest}
        end)
        |> List.update_at(j, fn l ->
          %{l | "creatures" => Enum.sort_by((l["creatures"] || []) ++ [moved], & &1["name"])}
        end)

      %{d | "levels" => levels}
    end)
  end

  def named_to_lair(d), do: d

  # Mots du livre : forme normalisée (minuscules, sans accents) → {fréquence,
  # forme la plus courante}.
  defp word_vocab(lines) do
    lines
    |> Enum.flat_map(fn {l, _} -> Regex.scan(~r/\p{L}{3,}/u, l.text) end)
    |> Enum.map(fn [w] -> w end)
    |> Enum.reject(&(String.upcase(&1) == &1))
    |> Enum.frequencies()
    |> Enum.group_by(fn {form, _} -> plain(form) end)
    |> Map.new(fn {key, forms} ->
      {best, _} = Enum.max_by(forms, &elem(&1, 1))
      {key, {forms |> Enum.map(&elem(&1, 1)) |> Enum.sum(), best}}
    end)
  end

  defp plain(word) do
    word
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.downcase()
  end

  @doc """
  Titre gravé sur une carte, d'après ses grands mots lus en morceaux :
  chacun est complété par le mot du livre qui le contient (« HYLE » →
  Thyléa, « L’Apoc » et « LYPSE » → L'Apocalypse), dans l'ordre de lecture.
  Nil sans mot reconnu.
  """
  def engraved_title([], _vocab), do: nil

  def engraved_title(words, vocab) when is_list(words) do
    # Le titre : les plus grands mots (les petits sont des noms de lieux).
    top = words |> Enum.map(& &1["h"]) |> Enum.max()
    words = Enum.filter(words, &(&1["h"] >= top / 2))
    rows = words |> Enum.sort_by(&{&1["y"], &1["x"]}) |> group_rows()

    parts =
      rows
      |> Enum.flat_map(fn row -> Enum.sort_by(row, & &1["x"]) end)
      |> Enum.flat_map(&complete_word(&1["text"], vocab))
      |> Enum.dedup()

    if Enum.any?(parts, &(String.length(&1) >= 4)) do
      parts |> Enum.join(" ") |> String.replace("' ", "'") |> upcase_first()
    end
  end

  def engraved_title(_, _), do: nil

  # Mots d'une même ligne : leurs hauts à moins d'une demi-hauteur.
  defp group_rows(words) do
    Enum.reduce(words, [], fn %{"y" => wy} = w, rows ->
      case rows do
        [[%{"y" => ly, "h" => lh} | _] = row | rest] when abs(wy - ly) < lh / 2 ->
          [[w | row] | rest]

        _ ->
          [[w] | rows]
      end
    end)
    |> Enum.reverse()
  end

  defp complete_word(text, vocab) do
    {article, text} =
      case Regex.run(~r/^([LlDd])['’](.+)$/u, text) do
        [_, a, rest] -> {[String.downcase(a) <> "'"], rest}
        _ -> {[], text}
      end

    frag = text |> plain() |> String.replace(~r/[^a-z]/, "")

    word =
      cond do
        String.length(frag) < 3 ->
          nil

        Map.has_key?(vocab, frag) ->
          elem(vocab[frag], 1)

        true ->
          vocab
          |> Enum.filter(fn {k, _} ->
            String.contains?(k, frag) and String.length(k) <= String.length(frag) + 8
          end)
          |> Enum.max_by(fn {k, {n, _}} -> {n, -String.length(k)} end, fn -> nil end)
          |> case do
            nil -> nil
            {_, {_, form}} -> form
          end
      end

    if word, do: article ++ [word], else: []
  end

  defp upcase_first(<<c::utf8, rest::binary>>), do: String.upcase(<<c::utf8>>) <> rest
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

  # Un grand titre au milieu d'un donjon (« POINTS D'INTÉRÊT », « LES CHUTES »)
  # ouvre un faux chapitre : un chapitre dont le premier lieu continue la zone
  # du précédent (E11 puis E12) lui est rattaché, avec les chapitres sans lieu
  # qui les séparent.
  @generic_heading ~r/^(POINTS? D.INT[ÉE]R[ÊE]TS?|LIEUX|DESCRIPTION DES LIEUX)\b/iu

  defp merge_continued_zones(chapters, lines, levels) do
    arr = List.to_tuple(lines)

    zones_of = fn ch ->
      for i <- ch.from..ch.to//1,
          {l, ^i} = elem(arr, i),
          loc = location(l, levels[i]),
          loc != nil,
          p = prefix(elem(loc, 0)),
          p != "",
          do: p
    end

    {groups, pending} =
      Enum.reduce(chapters, {[], []}, fn ch, {groups, pending} ->
        zones = zones_of.(ch)

        case {groups, zones} do
          {_, []} ->
            {groups, pending ++ [ch]}

          {[{last, last_zone} | rest], [first | _]} when first == last_zone ->
            to = ch.to
            {[{%{last | to: to}, List.last(zones)} | rest], []}

          _ ->
            # « POINTS D'INTÉRÊT » ouvre la description des lieux : le chapitre
            # qui le précède (« LE TEMPLE DE L'ORACLE ») en est le début.
            {ch, pending} =
              case {ch.name =~ @generic_heading, Enum.split(pending, -1)} do
                {true, {rest, [intro]}} -> {%{ch | from: intro.from, name: intro.name}, rest}
                _ -> {ch, pending}
              end

            {[{ch, List.last(zones)} | Enum.map(pending, &{&1, nil}) ++ groups], []}
        end
      end)

    (Enum.map(pending, &{&1, nil}) ++ groups)
    |> Enum.map(&elem(&1, 0))
    |> Enum.sort_by(& &1.from)
  end

  # Pages des chapitres qui décrivent des lieux.
  defp zone_spans(chapters, lines, levels) do
    for ch <- chapters,
        ch_lines = Enum.slice(lines, ch.from..ch.to//1),
        Enum.any?(ch_lines, fn {l, i} -> location(l, levels[i]) != nil end),
        do: page_span(ch_lines)
  end

  # Chapitres d'après les signets : de la page du signet à la suivante.
  defp outline_chapters(outline, lines) do
    entries = outline |> Enum.sort_by(& &1.page) |> Enum.uniq_by(& &1.page)

    entries
    |> Enum.with_index()
    |> Enum.flat_map(fn {e, n} ->
      next_page =
        case Enum.at(entries, n + 1) do
          nil -> :infinity
          nxt -> nxt.page
        end

      idx = for {l, i} <- lines, l.page >= e.page and l.page < next_page, do: i

      case idx do
        [] -> []
        _ -> [%{name: e.title, from: Enum.min(idx), to: Enum.max(idx)}]
      end
    end)
  end

  # Filigrane d'achat ajouté par les boutiques en ligne (nom et n° de commande) :
  # jamais repris dans l'analyse.
  defp watermark?(%Line{text: text}), do: text =~ ~r/\bOrde[rn]\b\W{0,3}#\s*\d/iu

  @doc "« PORTE NORD » → « Porte nord » (titres en capitales des livres)."
  def pretty(text) do
    letters = String.replace(text, ~r/[^\p{L}]/u, "")
    lower = String.replace(letters, ~r/[^\p{Ll}]/u, "")

    if String.length(lower) > String.length(letters) * 0.2 do
      text
    else
      {first, rest} = String.split_at(String.downcase(text), 1)
      String.upcase(first) <> rest
    end
  end

  # --- Donjons ---------------------------------------------------------------------------

  # Un chapitre donne un donjon ; s'il décrit plusieurs zones dont les lieux
  # ont des lettres différentes (E1… pour la cité, F1… pour la mine), chaque
  # zone devient un donjon.
  defp build_dungeons(ch, lines, levels, statblocks, items, images, by_name) do
    ch_lines = Enum.slice(lines, ch.from..ch.to//1)

    roman = roman_locations(ch_lines)
    legend = legend_block(ch_lines)
    taken = MapSet.union(MapSet.new(roman, & &1.index), MapSet.new(legend, & &1.index))

    locations =
      for {l, i} <- ch_lines,
          i not in taken,
          loc = location(l, levels[i]),
          loc != nil do
        {code, name} = loc
        %{index: i, page: l.page, code: code, name: clean_location_name(name)}
      end
      |> Kernel.++(roman)
      |> Kernel.++(legend)
      |> Enum.sort_by(& &1.index)
      |> drop_legend_entries(lines)

    zones =
      locations
      |> Enum.group_by(&prefix(&1.code))
      |> Enum.filter(fn {p, locs} -> p != "" and sequence?(locs) end)
      |> Enum.sort_by(fn {_, locs} -> Enum.min_by(locs, & &1.index).index end)

    # Une seule zone, mais des plans titrés : les niveaux suivent les plans.
    {first_page, last_page} = page_span(ch_lines)

    titled_maps? =
      Enum.any?(
        images,
        &(&1["role"] == "map" and &1["title"] != nil and &1["page"] >= first_page and
            &1["page"] <= last_page)
      )

    if length(zones) >= 2 or (length(zones) == 1 and titled_maps?) do
      starts =
        Enum.map(zones, fn {_, locs} ->
          locs |> Enum.map(&Map.get(&1, :seen, &1.index)) |> Enum.min()
        end)

      zones
      |> Enum.with_index()
      |> Enum.map(fn {{zone, locs}, n} ->
        from =
          if n == 0, do: intro_start(lines, levels, ch.from, hd(starts)), else: Enum.at(starts, n)

        to = if n == length(zones) - 1, do: ch.to, else: Enum.at(starts, n + 1) - 1
        prev = if n == 0, do: ch.from, else: Enum.at(starts, n - 1)
        name = zone_name(lines, levels, prev, Enum.at(starts, n), zone, ch.name)

        zone_dungeon(
          %{ch | from: from, to: to, name: name},
          lines,
          zone,
          locs,
          statblocks,
          items,
          images,
          by_name,
          {first_page, last_page}
        )
      end)
    else
      List.wrap(
        build_dungeon(ch, ch_lines, locations, lines, levels, statblocks, items, images, by_name)
      )
    end
  end

  # Lieux numérotés en chiffres romains (« XVII. CONSTELLATION DU RÊVEUR ») :
  # retenus seulement quand le chapitre en a au moins trois bien lus, pour ne
  # pas confondre « V1. » (zone V) avec un numéro romain. L'OCR lit souvent
  # les I comme des 1 (« VI11. » pour VIII).
  @roman_heading ~r/^([IVX][IVX1l]{0,5})\.\s+(\p{Lu}[^\p{Ll}]{2,80})$/u

  defp roman_locations(ch_lines) do
    found =
      for {l, i} <- ch_lines, [_, token, name] <- [Regex.run(@roman_heading, l.text)] do
        %{
          index: i,
          page: l.page,
          code: String.replace(token, ~r/[1l]/, "I"),
          name: clean_location_name(name),
          clean: token =~ ~r/^[IVX]+$/
        }
      end
      |> Enum.filter(&roman?(&1.code))

    if Enum.count(found, & &1.clean) >= 3, do: Enum.map(found, &Map.delete(&1, :clean)), else: []
  end

  defp roman?(code), do: code =~ ~r/^X{0,3}(IX|IV|V?I{0,3})$/ and code != ""

  # Valeur d'un numéro romain (ordre des lieux).
  def roman_value(code) do
    values = %{"I" => 1, "V" => 5, "X" => 10}

    code
    |> String.graphemes()
    |> Enum.map(&values[&1])
    |> Enum.chunk_every(2, 1, [0])
    |> Enum.reduce(0, fn [a, b], acc -> if a < b, do: acc - a, else: acc + a end)
  end

  # Légende d'un plan, lue ligne à ligne (« 3. Le Cœur d'Or 12. Aire du Roc »,
  # deux colonnes ensemble) ou entrée par entrée (« 1. Yonder », « 10. Folie du
  # Titan ») : une suite d'au moins cinq entrées courtes sur une même page (une
  # liste numérotée du texte a des phrases, pas des noms).
  @legend_pair ~r/^(\d{1,2})\.\s+(\p{Lu}.{1,40}?)\s+(\d{1,2})\.\s+(\p{Lu}.{1,40})$/u
  @legend_single ~r/^(\d{1,2})\.\s+(\p{Lu}[^.]{1,40})$/u

  defp legend_entries(text) do
    case Regex.run(@legend_pair, text) || Regex.run(@legend_single, text) do
      nil -> []
      [_ | parts] -> Enum.chunk_every(parts, 2)
    end
  end

  defp legend_block(ch_lines) do
    ch_lines
    |> Enum.chunk_while(
      [],
      fn {l, i}, acc ->
        cond do
          legend_entries(l.text) == [] -> {:cont, Enum.reverse(acc), []}
          acc == [] or elem(hd(acc), 0).page == l.page -> {:cont, [{l, i} | acc]}
          true -> {:cont, Enum.reverse(acc), [{l, i}]}
        end
      end,
      &{:cont, Enum.reverse(&1), []}
    )
    |> Enum.filter(fn run ->
      run |> Enum.flat_map(fn {l, _} -> legend_entries(l.text) end) |> length() >= 5
    end)
    |> Enum.flat_map(fn run ->
      for {l, i} <- run, [code, name] <- legend_entries(l.text) do
        %{index: i, page: l.page, code: code, name: clean_location_name(name)}
      end
    end)
  end

  # Début d'un donjon dans un long chapitre (signets du PDF) : le dernier grand
  # titre qui précède son premier lieu (« LE TEMPLE | DE L'ORACLE »), en sautant
  # « RÉSUMÉ DES ÉVÉNEMENTS » ou « POINTS D'INTÉRÊT ». Un titre sur deux colonnes
  # commence à sa première moitié.
  defp intro_start(lines, levels, from, first_loc) do
    arr = List.to_tuple(lines)

    heading =
      Enum.find((first_loc - 1)..from//-1, fn i ->
        {l, _} = elem(arr, i)

        levels[i] == 1 and zone_title?(l.text) and not (l.text =~ @generic_heading) and
          not floor_title?(l.text)
      end)

    case heading do
      nil ->
        from

      h ->
        {hl, _} = elem(arr, h)

        Enum.find(from..h//1, h, fn i ->
          {l, _} = elem(arr, i)
          levels[i] == 1 and l.page == hl.page and abs(l.y - hl.y) < 30
        end)
    end
  end

  # Peu après le plan d'une zone (« E », « H »), une image sans lettre de zone ni
  # titre que l'OCR a prise pour une carte d'ensemble est une illustration (une
  # rue d'Estoria, Luthéria) : ni niveau, ni carte d'ensemble.
  defp stray_pictures_as_art(images) do
    maps = images |> Enum.filter(&(&1["role"] == "map")) |> Enum.sort_by(& &1["page"])

    strays =
      for {prev, m} <- Enum.zip(maps, Enum.drop(maps, 1)),
          m["overview"] == true and m["zone"] == nil and m["title"] == nil,
          prev["zone"] != nil and m["page"] - prev["page"] <= 5,
          into: MapSet.new(),
          do: m["key"]

    Enum.map(images, fn img ->
      if img["key"] in strays, do: %{img | "role" => "art", "overview" => false}, else: img
    end)
  end

  # Légende d'un plan (« S27. Écuries des dragons » en petit, à côté du plan) lue
  # comme un lieu : quand un code revient, seul le titre le plus grand (celui de
  # la description) compte.
  defp drop_legend_entries(locations, lines) do
    arr = List.to_tuple(lines)
    line = fn loc -> elem(elem(arr, loc.index), 0) end
    h = &line.(&1).h

    # Deux titres en capitales pour un même code : deux lieux, dont un code mal
    # lu (« AI. JARDINS SUSPENDUS » et « A1. TEMPLE DE L'ÉPÉE », réparé en A11
    # ensuite). Une légende de plan est en minuscules (« A2. Palais de la reine »).
    title? = fn loc, max_h -> h.(loc) >= 0.85 * max_h and not (line.(loc).text =~ ~r/\p{Ll}/u) end

    keep =
      locations
      |> Enum.group_by(& &1.code)
      |> Enum.flat_map(fn {_, locs} ->
        main = Enum.max_by(locs, h)
        max_h = h.(main)
        seen = Enum.min_by(locs, & &1.index).index

        titles =
          if title?.(main, max_h), do: Enum.filter(locs, &title?.(&1, max_h)), else: [main]

        Enum.map(titles, &{&1.index, seen})
      end)
      |> Map.new()

    # :seen : première mention du code (tableau des habitants), pour situer le
    # début du donjon et son titre.
    for loc <- locations, Map.has_key?(keep, loc.index), do: Map.put(loc, :seen, keep[loc.index])
  end

  # Plan d'un lieu : celui qui suit le grand titre de sa partie (« LA FORGE », puis
  # le plan de l'étage de la forge une page plus loin) ; sans titre, le dernier
  # plan imprimé avant le lieu.
  defp map_owner(maps, loc, openers) do
    by_heading =
      case openers |> Enum.filter(&(&1.index < loc.index)) |> List.last() do
        nil ->
          nil

        o ->
          near = Enum.filter(maps, &(&1["page"] >= o.page and &1["page"] <= loc.page + 2))
          Enum.find(near, &(&1["overview"] != true)) || List.first(near)
      end

    by_heading || maps |> Enum.filter(&(&1["page"] <= loc.page)) |> List.last() || hd(maps)
  end

  defp prefix(code), do: String.replace(code, ~r/\d+$/, "")

  # « LE HALL DE XANDER basilic d'un… » (deux colonnes lues ensemble) → « Le hall de xander ».
  defp clean_location_name(name) do
    name =
      case Regex.run(~r/^([^\p{Ll}]{3,}?)\s+\p{Ll}/u, name) do
        [_, caps] -> caps
        _ -> name
      end

    name |> String.trim() |> String.trim_trailing(",") |> pretty()
  end

  # Nom de zone : dernier titre (capitales, sans chiffre) avant son premier lieu.
  defp zone_name(lines, levels, prev, start, zone, chapter) do
    candidates =
      for i <- max(prev, start - 400)..(start - 1)//1,
          {l, ^i} = Enum.at(lines, i),
          levels[i] in [1, 2, 3],
          zone_title?(l.text),
          do: l.text

    case List.last(candidates) do
      nil -> "#{chapter_name(chapter)} — zone #{zone}"
      t -> pretty(t)
    end
  end

  defp zone_title?(text) do
    letters = String.replace(text, ~r/[^\p{L}]/u, "")

    String.length(letters) >= 6 and String.length(text) <= 50 and
      not (text =~ ~r/\d/) and String.upcase(text) == text and
      length(String.split(text)) >= 2 and
      not (text =~
             ~r/^(PNJ|ACTIONS|RÉACTIONS|TRAITS|CAPACITÉS|POINTS D.INTÉRÊT|CARACTÉRISTIQUES|ÉVÉNEMENT|AVENTURE|RÉSUMÉ|DÉVELOPPEMENT|TRÉSOR)/u)
  end

  defp chapter_name(name),
    do: name |> String.replace(~r/^Chapitre\s+\d+\s*[:.–-]\s*/iu, "") |> String.trim()

  # Zone : un niveau par plan de la zone ; chaque lieu va au dernier plan qui le précède.
  defp zone_dungeon(ch, lines, zone, locs, statblocks, items, images, by_name, chapter_pages) do
    ch_lines = Enum.slice(lines, ch.from..ch.to//1)
    {first_page, last_page} = page_span(ch_lines)

    # Plans des pages de la zone (la lettre lue par l'OCR peut être fausse), et
    # plans de cette zone placés hors du chapitre (annexe).
    # Le plan précède souvent la description : jusqu'à 3 pages avant le
    # premier lieu, s'il n'est pas marqué d'une autre zone.
    {ch_first, ch_last} = chapter_pages
    before = (locs |> Enum.map(& &1.page) |> Enum.min(fn -> first_page end)) - 3

    maps =
      images
      |> Enum.filter(fn img ->
        img["role"] == "map" and
          ((img["page"] >= first_page and img["page"] <= last_page) or
             (img["page"] >= before and img["page"] < first_page and img["zone"] in [nil, zone]) or
             (img["zone"] == zone and (img["page"] < ch_first or img["page"] > ch_last) and
                not Enum.any?(Map.get(by_name, :zone_spans, []), fn {a, b} ->
                  img["page"] in a..b
                end)))
      end)
      |> Enum.sort_by(& &1["page"])

    # Le titre imprimé sur le plan (« TEMPLE DE L'ORACLE ») nomme le donjon ;
    # son sous-titre (« Gouffre ») nomme le niveau.
    # Sinon (titre du plan non confirmé par le livre, ou pas de titre), le
    # grand titre centré du lieu (« ÎLE DE FEU »), à défaut le nom de la zone.
    from_map =
      case Enum.find(maps, & &1["title"]) do
        nil -> nil
        m -> named_from_map(m["title"], lines, ch, maps, by_name)
      end

    first_loc = locs |> Enum.map(&Map.get(&1, :seen, &1.index)) |> Enum.min()
    name = pick_name(from_map, ch.name, lines, first_loc, by_name)
    own = place_start(name, ch.from, first_loc, by_name)

    if own > ch.from do
      # Les pages d'avant le grand titre du lieu sont celles d'autres lieux.
      zone_dungeon(
        %{ch | from: own},
        lines,
        zone,
        locs,
        statblocks,
        items,
        images,
        by_name,
        chapter_pages
      )
    else
      zone_levels(%{ch | name: name}, lines, ch_lines, locs, maps, statblocks, items, by_name)
    end
  end

  # Début d'un lieu nommé sur une carte : son premier grand titre avant ses lieux.
  defp place_start(name, from, first_loc, by_name) do
    by_name
    |> Map.get(:place_titles, %{})
    |> Map.get(place_core(name), [])
    |> Enum.filter(&(&1 >= from and &1 < first_loc))
    |> Enum.min(fn -> from end)
  end

  defp zone_levels(ch, lines, ch_lines, locs, maps, statblocks, items, by_name) do
    {first_page, last_page} = page_span(ch_lines)

    groups =
      case maps do
        [] ->
          [{ch.name, nil, locs}]

        [m] ->
          [{level_name(m, ch.name), m["key"], locs}]

        _ ->
          levels = Map.get(by_name, :levels, %{})

          openers =
            for {l, i} <- ch_lines, section_opener?(l, levels[i]), do: %{index: i, page: l.page}

          maps
          |> Enum.with_index(1)
          |> Enum.map(fn {m, n} ->
            mine =
              Enum.filter(locs, fn loc ->
                owner = map_owner(maps, loc, openers)
                owner["key"] == m["key"]
              end)

            {level_name(m, "#{ch.name} — niveau #{n}"), m["key"], mine}
          end)
      end

    floors = floor_sections(groups, ch, ch_lines, locs, Map.get(by_name, :levels, %{}))

    level_list =
      groups
      |> Enum.with_index()
      |> Enum.map(fn {{name, map, glocs}, n} ->
        section =
          case glocs do
            [] ->
              Map.get(floors, n, %{from: ch.from, to: ch.from - 1, locations: []})

            _ ->
              first = Enum.min_by(glocs, & &1.index)
              # Le premier niveau reçoit aussi l'introduction (résumé, PNJ cités).
              from = if first == Enum.min_by(locs, & &1.index), do: ch.from, else: first.index
              last = Enum.max_by(glocs, & &1.index)

              next =
                Enum.find(
                  Enum.sort_by(locs, & &1.index),
                  &(&1.index > last.index and &1 not in glocs)
                )

              %{from: from, to: if(next, do: next.index - 1, else: ch.to), locations: glocs}
          end

        %{
          "name" => name,
          "map" => map,
          "locations" => place_labels(glocs),
          "creatures" =>
            lines |> without_floors(section, floors) |> creatures(section, statblocks, by_name),
          "items" => lines |> without_floors(section, floors) |> level_items(section, by_name),
          :section => section,
          "events" => location_events(lines, by_name[:levels], glocs, section.to)
        }
      end)

    %{
      "name" => ch.name,
      "pages" => [first_page, last_page],
      "levels" =>
        level_list
        |> add_domain_characters(ch.name, lines, statblocks)
        |> place_characters(lines, statblocks, by_name),
      "items" => for(it <- items, it["index"] >= ch.from and it["index"] <= ch.to, do: it["id"]),
      "statblocks" =>
        for(sb <- statblocks, sb["index"] >= ch.from and sb["index"] <= ch.to, do: sb["id"])
    }
  end

  # Étages sans lieu numéroté (« LE SOUS-SOL », « REZ-DE-CHAUSSÉE », « ÉTAGES
  # INTERMÉDIAIRES » de Praxys), chacun avec son plan avant celui des premiers
  # lieux : leur texte, sous leur titre, est à eux et pas au premier niveau
  # numéroté. Il faut autant de titres d'étage que de plans sans lieu.
  # → %{rang du plan => section}
  # (« sous » se lit « sou » une fois normalisé.)
  @floor_title ~r/^(?:l[ea]?s? )?(?:sou sol|cave|rez de chaussee|(?:premier |deuxieme |second |troisieme |quatrieme |dernier )?etage(?: intermediaire| superieur| inferieur)?|grenier|comble|toit)s?$/

  defp floor_title?(text), do: normalize_name(text) =~ @floor_title

  defp floor_sections(groups, ch, ch_lines, locs, levels) do
    empty = groups |> Enum.take_while(fn {_, _, glocs} -> glocs == [] end) |> length()
    first_loc = locs |> Enum.map(& &1.index) |> Enum.min(fn -> ch.from end)

    {titles, others} =
      ch_lines
      |> Enum.filter(fn {l, i} -> i < first_loc and section_opener?(l, levels[i]) end)
      |> Enum.split_with(fn {l, _} -> floor_title?(l.text) end)

    # Le titre est répété dans la légende du plan.
    starts =
      titles |> Enum.uniq_by(fn {l, _} -> normalize_name(l.text) end) |> Enum.map(&elem(&1, 1))

    if empty > 0 and length(starts) == empty do
      # Le dernier étage va jusqu'au titre du niveau numéroté (« LA FORGE »).
      stop =
        others
        |> Enum.map(&elem(&1, 1))
        |> Enum.filter(&(&1 > List.last(starts)))
        |> Enum.max(fn -> first_loc end)

      starts
      |> Enum.zip(Enum.drop(starts, 1) ++ [stop])
      |> Enum.with_index()
      |> Map.new(fn {{from, next}, n} -> {n, %{from: from, to: next - 1, locations: []}} end)
    else
      %{}
    end
  end

  # Le niveau numéroté garde l'introduction, sans le texte des étages. Les lignes
  # sont vidées, pas retirées : leur rang est leur adresse.
  defp without_floors(lines, %{locations: []}, _floors), do: lines

  defp without_floors(lines, _section, floors) do
    spans = for {_, s} <- floors, do: s.from..s.to//1

    if spans == [],
      do: lines,
      else:
        Enum.map(lines, fn {l, i} ->
          if Enum.any?(spans, &(i in &1)), do: {%{l | text: ""}, i}, else: {l, i}
        end)
  end

  # --- Nom d'un donjon d'après le titre de son plan ---------------------------------------
  #
  # Le titre du plan, en grandes lettres décorées, est mal lu par l'OCR
  # (« LE TEMPLE) L'ORA », « LA TOMBE DE ANDER »). Ses mots sont corrigés par le
  # vocabulaire du livre ; puis, si un titre de section des pages du donjon
  # contient tous ces mots (« LE TEMPLE DE L'ORACLE »), c'est lui le nom.

  @stopwords ~w(les des une aux sur par pour dans avec)
  @heading_window 3

  @doc false
  def dungeon_name(title, lines, ch, maps, ctx),
    do: title |> named_from_map(lines, ch, maps, ctx) |> elem(0)

  # Nom tiré du titre du plan, et sa fiabilité : :heading (titre de section du
  # livre), :phrase (tournure du texte), :words (mots corrigés, non confirmés)
  # ou :chapter (titre illisible, nom du chapitre).
  defp named_from_map(title, lines, ch, maps, ctx) do
    {first_page, last_page} = page_span(Enum.slice(lines, ch.from..ch.to//1))

    window =
      Enum.filter(lines, fn {l, _} ->
        l.page >= first_page - @heading_window and l.page <= last_page
      end)

    vocab = vocabulary(window)
    raw = title_words(title)
    words = raw |> rejoin_split(vocab) |> Enum.flat_map(&correct_word(&1, vocab))
    wanted = significant(words)
    # Titre trop abîmé : plus de la moitié de ses mots n'ont pas d'équivalent.
    garbled? = length(wanted) * 2 < length(significant(raw))

    candidates =
      window
      |> headings(Map.get(ctx, :levels, %{}))
      |> Enum.reject(&map_own_title?(&1, maps))

    best =
      candidates
      |> Enum.map(fn h -> {h, significant(title_words(h.text))} end)
      |> Enum.filter(fn {_, toks} -> wanted != [] and Enum.all?(wanted, &(&1 in toks)) end)
      |> Enum.min_by(
        fn {h, toks} -> {generic_heading?(h.text), length(toks -- wanted), h.index} end,
        fn -> nil end
      )

    {text, kind} =
      case best do
        {h, _} ->
          {h.text, :heading}

        nil ->
          case proper_heading(words, candidates, Map.get(ctx, :caps, %{})) ||
                 named_phrase(words, window, Map.get(ctx, :caps, %{})) do
            %{text: text} -> {text, :heading}
            nil when garbled? or wanted == [] -> {ch.name, :chapter}
            nil -> {Enum.join(words, " "), :words}
            phrase -> {phrase, :phrase}
          end
      end

    {display_name(text, Map.get(ctx, :caps, %{})), kind}
  end

  # Nom affiché : minuscules, noms propres du livre en majuscule, sans mot
  # doublé (« La la prison ») ni élision fautive (« L'bibliothèque »).
  defp display_name(text, caps) do
    text
    |> String.replace("’", "'")
    |> String.replace(~r/\s+/u, " ")
    |> String.replace(~r/\s*'\s*/u, "'")
    |> String.trim()
    # Titre en capitales : en minuscules ; un titre déjà écrit reste tel quel.
    |> then(&if(String.upcase(&1) == &1, do: String.downcase(&1), else: &1))
    |> String.replace(~r/\b(\p{L}+) \1\b/iu, "\\1")
    |> String.replace(~r/^l'(?=[^aeiouyhâàéèêëîïôöûüœ\W])/iu, "la ")
    |> then(fn t ->
      {first, rest} = String.split_at(t, 1)
      String.upcase(first) <> rest
    end)
    |> proper_nouns(caps)
  end

  # Nom d'un donjon : celui du plan s'il est confirmé par le livre ; sinon le
  # grand titre centré du lieu qui précède son premier lieu numéroté (« ÎLE DE
  # FEU », « LE COLOSSE DE PYTHOR ») ; sinon les mots du plan, puis le nom du
  # chapitre ou de la zone.
  defp pick_name(from_map, fallback, lines, first_loc, ctx) do
    caps = Map.get(ctx, :caps, %{})

    case from_map do
      {name, kind} when kind in [:heading, :phrase] ->
        name

      _ ->
        case site_title(lines, Map.get(ctx, :levels, %{}), first_loc) do
          nil ->
            case from_map do
              {name, :words} -> name
              _ -> display_name(fallback, caps)
            end

          site ->
            display_name(site, caps)
        end
    end
  end

  @site_generic ~r/^(POINTS? D.INT|HABITANTS|CARACT[ÉE]RISTIQUES|RENCONTRES?|RUMEURS?|ÉV[ÉE]NEMENTS?|HISTOIRE|FACTIONS?|EXPLOR|ENTRER|DIRIGER|PASSAGE SECRET|ÉCLAIRAGE|CRÉATURES|CHAPITRE|RÉSUMÉ|TRÉSORS?|LIEUX|DESCRIPTION|VOYAGE)/iu
  @site_pages 4

  # Grand titre centré (entre les colonnes) le plus proche avant le premier
  # lieu, sur les pages qui précèdent : le nom du lieu dans ces livres.
  defp site_title(lines, levels, first_loc) do
    {head, _} = Enum.at(lines, first_loc)

    page_lines =
      lines
      |> Enum.filter(fn {l, _} -> l.page >= head.page - @site_pages and l.page <= head.page end)

    by_page = Enum.group_by(page_lines, fn {l, _} -> l.page end, &elem(&1, 0))

    page_lines
    |> Enum.filter(fn {_, i} -> i < first_loc end)
    |> Enum.reverse()
    |> Enum.find_value(fn {l, i} ->
      t = String.trim(l.text)

      if levels[i] in [1, 2] and site_text?(t) and centered?(l, by_page[l.page]), do: t
    end)
  end

  # Titre d'une rubrique (« HABITANTS DE PRAXYS », « MINOTAURES DE PRAXYS ») :
  # écarté au profit du titre du lieu (« PRAXYS, LA TOUR DE SYDON »).
  defp generic_heading?(t), do: t =~ @site_generic or t =~ ~r/^\p{Lu}+S DE\b/u

  defp site_text?(t) do
    letters = String.replace(t, ~r/[^\p{L}]/u, "")

    String.length(letters) >= 5 and String.length(t) <= 50 and String.upcase(t) == t and
      not (t =~ ~r/[\d{}\\|$=<>«»]/u) and not (t =~ @site_generic)
  end

  # Titre centré : à droite du début de la colonne de gauche, et avant celui de
  # la colonne de droite.
  defp centered?(l, page) do
    body = Enum.filter(page, &(String.length(&1.text) > 35))

    case body do
      [] ->
        false

      _ ->
        left = body |> Enum.map(& &1.x) |> Enum.min()
        rights = for b <- body, b.x > left + 300, do: b.x

        right =
          if length(rights) >= 3, do: rights |> Enum.sort() |> Enum.at(div(length(rights), 2))

        l.x > left + 80 and (right == nil or l.x < right - 40)
    end
  end

  # Titre du lieu qui commence par le nom propre du plan : « PRAXYS » (plan
  # « PRAXYS ÉTAGES INTERMÉDIAIRES ») → « PRAXYS, LA TOUR DE SYDON ».
  defp proper_heading(words, headings, caps) do
    proper =
      for w <- words,
          {cap, low} = Map.get(caps, normalize_name(w), {0, 0}),
          String.length(w) >= 3 and cap >= 3 and low * 5 <= cap,
          do: normalize_name(w)

    Enum.find(headings, fn h ->
      case String.split(h.text, ~r/[\s,]+/u, trim: true) do
        [first, _ | _] ->
          normalize_name(first) in proper and h.text =~ ~r/^\S+,/u and
            not generic_heading?(h.text)

        _ ->
          false
      end
    end)
  end

  # Titre mal lu mais qui garde un nom propre (« … D'ESTORIA ») : la tournure
  # la plus fréquente du texte autour de ce nom (« la cité d'Estoria »).
  defp named_phrase(words, window, caps) do
    proper =
      Enum.find(words, fn w ->
        {cap, low} = Map.get(caps, normalize_name(w), {0, 0})
        String.length(w) >= 3 and cap >= 3 and low * 5 <= cap
      end)

    text = Enum.map_join(window, " ", fn {l, _} -> l.text end)

    with p when is_binary(p) <- proper,
         re = ~r/(\p{L}{3,})\s+(de\s+|d['’]\s*)#{Regex.escape(p)}\b/iu,
         [_ | _] = found <- Regex.scan(re, text) do
      {[_, w, de], n} =
        found
        |> Enum.reject(fn [_, w, _] -> normalize_name(w) in @stopwords end)
        |> Enum.map(fn [_, w, de] ->
          [
            nil,
            String.downcase(w),
            de |> String.trim() |> String.downcase() |> String.replace("’", "'")
          ]
        end)
        |> Enum.frequencies()
        |> Enum.max_by(&elem(&1, 1), fn -> {[nil, nil, nil], 0} end)

      if n >= 2, do: "#{w} #{if de == "de", do: "de ", else: "d'"}#{p}"
    else
      _ -> nil
    end
  end

  # Mot coupé (et parfois inversé) par l'OCR : « TROS MY » → « Mytros ».
  defp rejoin_split([a, b | rest], vocab) do
    known? = &Map.has_key?(vocab, normalize_name(&1))

    joined =
      if not known?.(a) and not known?.(b) and not String.ends_with?(a, "'"),
        do: Enum.find([a <> b, b <> a], known?)

    case joined do
      nil -> [a | rejoin_split([b | rest], vocab)]
      w -> [vocab[normalize_name(w)] | rejoin_split(rest, vocab)]
    end
  end

  defp rejoin_split(words, _vocab), do: words

  # « LE TEMPLE) L'ORA » → ["LE", "TEMPLE", "L'", "ORA"].
  defp title_words(text) do
    ~r/\p{L}+['’]|\p{L}+/u
    |> Regex.scan(String.replace(text, "’", "'"))
    |> Enum.map(&hd/1)
  end

  defp significant(words) do
    for w <- words,
        n = normalize_name(w),
        String.length(n) >= 3 and n not in @stopwords,
        do: n
  end

  # Mots du texte : forme normalisée → forme écrite la plus courante.
  defp vocabulary(window) do
    window
    |> Enum.flat_map(fn {l, _} -> Regex.scan(~r/\p{L}{3,}/u, l.text) end)
    |> Enum.map(&hd/1)
    |> Enum.group_by(&normalize_name/1)
    |> Map.new(fn {n, forms} ->
      {n, forms |> Enum.frequencies() |> Enum.max_by(&elem(&1, 1)) |> elem(0)}
    end)
  end

  # Mot du titre ramené au mot du livre le plus proche (« ORA » → « oracle »,
  # « ANDER » → « Xander ») ; un mot sans équivalent est du bruit, retiré.
  defp correct_word(word, vocab) do
    n = normalize_name(word)

    cond do
      String.length(n) < 3 or String.ends_with?(word, "'") ->
        [word]

      Map.has_key?(vocab, n) ->
        [vocab[n]]

      true ->
        vocab
        |> Enum.map(fn {v, form} ->
          score = if String.starts_with?(v, n), do: 0.95, else: String.jaro_distance(n, v)
          {score, form}
        end)
        |> Enum.max_by(&elem(&1, 0), fn -> {0, nil} end)
        |> case do
          {score, form} when score >= 0.9 -> [form]
          _ -> one_letter_off(n, vocab)
        end
    end
  end

  # Une seule lettre mal lue (« GITE » → « cité »), pour un mot d'au moins
  # 4 lettres.
  defp one_letter_off(n, vocab) when byte_size(n) >= 4 do
    vocab
    |> Enum.find(fn {v, _} ->
      String.length(v) == String.length(n) and
        Enum.count(Enum.zip(String.graphemes(v), String.graphemes(n)), fn {x, y} -> x != y end) ==
          1
    end)
    |> case do
      {_, form} -> [form]
      nil -> []
    end
  end

  defp one_letter_off(_, _), do: []

  # Titres de section en capitales ; deux lignes qui se suivent sur la même
  # page (« LE TEMPLE » / « DE L'ORACLE ») n'en font qu'un.
  defp headings(window, levels) do
    window
    |> Enum.filter(fn {l, i} -> levels[i] in [1, 2, 3] and heading_text?(l.text) end)
    |> Enum.map(fn {l, i} ->
      %{text: l.text, page: l.page, x: l.x || 0, y: l.y, h: l.h, index: i}
    end)
    |> Enum.reduce([], fn h, acc ->
      # Titre coupé sur deux colonnes (même hauteur, à droite) ou sur deux
      # lignes de la même colonne.
      joins? = fn prev ->
        size = max(prev.h, h.h)

        prev.page == h.page and
          ((abs(h.y - prev.y) <= 0.6 * size and h.x > prev.x) or
             (h.y > prev.y and h.y - prev.y <= 2.5 * size and abs(h.x - prev.x) <= 4 * size))
      end

      case Enum.find_index(Enum.take(acc, 4), joins?) do
        nil ->
          [h | acc]

        k ->
          List.update_at(acc, k, fn prev ->
            %{prev | text: prev.text <> " " <> h.text, y: max(prev.y, h.y), h: h.h}
          end)
      end
    end)
    |> Enum.reverse()
  end

  defp heading_text?(text) do
    letters = String.replace(text, ~r/[^\p{L}]/u, "")

    String.length(letters) >= 3 and String.length(text) <= 60 and not (text =~ ~r/\d/) and
      String.upcase(text) == text
  end

  # Le titre du plan lui-même, lu comme du texte sur sa page.
  defp map_own_title?(h, maps) do
    Enum.any?(maps, fn m ->
      m["page"] == h.page and m["title"] != nil and
        String.contains?(
          " " <> Enum.join(significant(title_words(m["title"])), " ") <> " ",
          " " <> Enum.join(significant(title_words(h.text)), " ") <> " "
        )
    end)
  end

  # Noms propres du livre remis en majuscule : « nécropole de telamok » → « Telamok ».
  defp proper_nouns(text, caps) do
    Regex.replace(~r/\p{L}{3,}/u, text, fn w ->
      {cap, low} = Map.get(caps, normalize_name(w), {0, 0})
      if cap >= 3 and low * 5 <= cap, do: String.capitalize(w), else: w
    end)
  end

  defp level_name(%{"subtitle" => s}, _default) when is_binary(s) and s != "",
    do: s |> pretty() |> String.capitalize()

  defp level_name(_map, default), do: default

  defp build_dungeon(ch, ch_lines, locations, lines, levels, statblocks, items, images, by_name) do
    {first_page, last_page} = page_span(ch_lines)

    maps =
      images
      |> Enum.filter(
        &(&1["role"] == "map" and &1["page"] >= first_page and &1["page"] <= last_page)
      )

    cond do
      sequence?(locations) ->
        sections = sections(ch_lines, levels, locations)
        {sections, _} = assign_maps(sections, maps)

        first_loc = locations |> Enum.min_by(& &1.index) |> Map.get(:index)
        name = pick_name(nil, chapter_name(ch.name), lines, first_loc, by_name)

        level_list =
          sections
          |> Enum.with_index(1)
          |> Enum.map(fn {s, n} ->
            %{
              "name" => level_title(s.name, name, n, length(sections), by_name),
              "map" => s.map,
              "locations" => place_labels(s.locations),
              "creatures" => creatures(lines, s, statblocks, by_name),
              "items" => level_items(lines, s, by_name),
              :section => s,
              "events" => location_events(lines, levels, s.locations, s.to)
            }
          end)

        %{
          "name" => name,
          "pages" => [first_page, last_page],
          "levels" =>
            level_list
            |> add_domain_characters(name, lines, statblocks)
            |> place_characters(lines, statblocks, by_name),
          "items" =>
            for(it <- items, it["index"] >= ch.from and it["index"] <= ch.to, do: it["id"]),
          "statblocks" =>
            for(sb <- statblocks, sb["index"] >= ch.from and sb["index"] <= ch.to, do: sb["id"])
        }

      true ->
        nil
    end
  end

  # Nom d'un niveau : son titre de section s'il en a l'air ; sinon (légende de
  # plan, phrase mal lue par l'OCR) « <donjon> — niveau n », ou le nom du
  # donjon s'il n'a qu'un niveau.
  defp level_title(title, dungeon, n, count, ctx) do
    t = String.trim(title)
    letters = String.replace(t, ~r/[^\p{L}]/u, "")

    cond do
      count == 1 and t =~ ~r/^niveau \d+$/iu ->
        dungeon

      t =~ ~r/^\p{Lu}/u and String.length(t) <= 50 and String.length(letters) >= 5 and
          not (t =~ ~r/[{}\\|$=<>«»]|\.\s/u) ->
        display_name(t, Map.get(ctx, :caps, %{}))

      count == 1 ->
        dungeon

      true ->
        "#{dungeon} — niveau #{n}"
    end
  end

  # Au moins trois lieux, dont deux qui se suivent (C1, C2) : sinon ce sont des
  # listes numérotées du texte, pas un donjon.
  defp sequence?(locations) do
    nums =
      locations
      |> Enum.map(fn loc ->
        case Regex.run(~r/\d+$/, loc.code) do
          [n] -> String.to_integer(n)
          nil -> if roman?(loc.code), do: roman_value(loc.code)
        end
      end)
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    length(locations) >= 3 and Enum.any?(nums, &MapSet.member?(nums, &1 + 1))
  end

  defp location(%Line{text: text}, level) do
    cond do
      # « ZG6. » : une lettre est un chiffre mal lu, voir plus bas.
      level in [2, 3] and Regex.match?(@location, text) and
          not Regex.match?(~r/^[A-HJ-UWYZ][SOIGAB]\d/, text) ->
        [_, code, name] = Regex.run(@location, text)
        {code, name}

      m = Regex.run(@ocr_location, text) || Regex.run(@ocr_location_bare, text) ->
        [_, prefix, digits, name] = m

        # « ZA. » (Z4), « FS. » (F5), « ZG6. » (Z6) : la deuxième lettre est un chiffre mal lu,
        # sauf pour un numéro romain (« XI1. CONSTELLATION »).
        {prefix, digits} =
          case String.graphemes(prefix) do
            [p, d] when d in ~w(S O I G A B) and p not in ~w(I V X) -> {p, d <> digits}
            _ -> {prefix, digits}
          end

        digits =
          digits
          |> String.replace("S", "5")
          |> String.replace("O", "0")
          |> String.replace(~r/[Ili]/, "1")
          # « SG. L'ASCENSEUR » : S6 ; « Y6G. CASERNE », « ZG6. » : le 6 lu deux fois.
          |> String.replace(~r/6G|G6/, "6")
          |> String.replace("G", "6")
          |> String.replace("B", "8")
          |> String.replace("A", "4")

        if digits == "", do: nil, else: {prefix <> digits, name}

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

    # « ÉVÉNEMENT : POURCHASSÉS PAR HEXIA » raconte une scène, il n'ouvre pas un
    # niveau : sinon la présentation de l'île qui précède (Hexia, un dragon
    # vert adulte, vit ici) serait perdue.
    h2s =
      for {l, i} <- ch_lines,
          levels[i] == 2,
          i not in location_idx,
          not (l.text =~ ~r/^\s*[ÉE]V[ÉE]NEMENTS?\b/iu),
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

        # Présentation sous le grand titre du lieu (« ÎLE DU DRAGON » : Hexia,
        # un dragon vert adulte, vit ici), avant le premier intertitre et sans
        # lieu entre les deux : elle ouvre le premier niveau.
        title =
          ch_lines
          |> Enum.filter(fn {l, i} -> i < first.from and big_title?(l) end)
          |> List.last()

        first =
          case title do
            {_, i} when early == [] ->
              if Enum.any?(locations, &(&1.index > i and &1.index < first.from)),
                do: first,
                else: %{first | from: i}

            _ ->
              first
          end

        merge_roman_series([%{first | locations: early ++ first.locations} | rest])
    end
  end

  # Une série en chiffres romains (« 0. CONSTELLATION DE L'OURS », « I. »…
  # « XVII. ») coupée par des intertitres reste un seul niveau.
  defp merge_roman_series(sections) do
    series? = fn s -> Enum.all?(s.locations, &(&1.code == "0" or roman?(&1.code))) end

    sections
    |> Enum.chunk_while(
      [],
      fn s, acc ->
        case acc do
          [prev | _] ->
            if series?.(s) and series?.(prev),
              do: {:cont, [s | acc]},
              else: {:cont, Enum.reverse(acc), [s]}

          [] ->
            {:cont, [s]}
        end
      end,
      &{:cont, Enum.reverse(&1), []}
    )
    |> Enum.map(fn
      [s] ->
        s

      [first | _] = run ->
        last = List.last(run)

        %{
          first
          | to: last.to,
            pages: {elem(first.pages, 0), elem(last.pages, 1)},
            locations: Enum.flat_map(run, & &1.locations)
        }
    end)
  end

  # Chaque niveau reçoit le premier plan non utilisé situé au plus tard sur sa dernière page.
  # Un plan qui indique sa zone (« Zone T ») va au niveau dont les lieux sont T1, T2…
  defp assign_maps(sections, maps) do
    Enum.map_reduce(sections, maps, fn s, available ->
      {_from_page, to_page} = s.pages
      prefixes = MapSet.new(s.locations, &String.replace(&1.code, ~r/\d+$/, ""))

      by_zone = Enum.find(available, &(&1["zone"] && MapSet.member?(prefixes, &1["zone"])))

      # Le plan le plus proche du premier lieu, au plus tard la page qui suit la
      # section (le plan des îles de Thyléa suit sa légende).
      first_loc = s.locations |> Enum.map(& &1.page) |> Enum.min(fn -> to_page end)

      by_page =
        available
        |> Enum.filter(&(&1["page"] <= to_page + 1 and (&1["zone"] == nil or by_zone == nil)))
        |> Enum.min_by(&abs(&1["page"] - first_loc), fn -> nil end)

      case by_zone || by_page do
        nil -> {s, available}
        map -> {%{s | map: map["key"]}, List.delete(available, map)}
      end
    end)
  end

  # --- Créatures citées ---------------------------------------------------------------------

  @mention ~r/(?:\b(\d{1,2}|un|une|deux|trois|quatre|cinq|six|sept|huit|neuf|dix|douze)\s+)?((?:\p{L}[\p{L}'’-]*)(?:\s+(?:de|des|du|d'|de la)?\s*\p{L}[\p{L}'’-]*){0,3})\s*\((?:voir\s+(?:le\s+|l['’])?(Manuel des monstres|annexes?(?:\s+[A-Z0-9]+)?)|cf\.\s*(?:les?\s+|l['’])?(Manuel des monstres|appendices?(?:\s+[A-Z0-9]+)?)|(MM))\)/iu

  # Style 2014 : « dix soldats (gardes LN) », « une liche (liche N) ».
  @alignment_mention ~r/(?:\b(\d{1,2}|un|une|deux|trois|quatre|cinq|six|sept|huit|neuf|dix|douze)\s+(?:[\p{L}'’-]+\s+){0,3})?\(((?:\p{L}[\p{L}'’-]*)(?:\s+\p{L}[\p{L}'’-]*){0,3}?)\s+(?:LB|NB|CB|LN|N|CN|LM|NM|CM|NA)\)/u

  # Race qui suit le nom d'une créature (« capitaine demi-orc »).
  @race_suffix ~r/(?<=\S)(?:\s+(?:demi-(?:orc|orque|elfe)|humaine?|elfe|naine?|halfeline?|gnome|tieffeline?|drakéide|goliath|aasimar|genasi)s?)+$/iu

  defp creatures(lines, section, statblocks, by_name) do
    text_by_location =
      location_texts(
        lines,
        section,
        Map.get(by_name, :levels, %{}),
        Map.get(by_name, :stop_titles, MapSet.new())
      )

    mentioned =
      Enum.flat_map(text_by_location, fn {location, text, marks} ->
        page_at = fn pos -> page_at(marks, pos) end

        # « Gaius, le commandant de l'Ordre de Sydon (cf. appendice) » : le
        # renvoi est celui du personnage nommé juste avant.
        part = fn
          {s, l} when s >= 0 -> binary_part(text, s, l)
          _ -> ""
        end

        refs =
          for [{start, _}, count, name | sources] <- Regex.scan(@mention, text, return: :index) do
            {n, singular} = count_and_name(part.(count), part.(name))
            before = binary_part(text, 0, start)

            # « croisé la route de Pholon (cf. appendice) » : le personnage que
            # l'appendice présente sous son profil (« PHOLON LE CENTAURE »).
            profiled =
              if part.(Enum.at(sources, 1, {-1, 0})) =~ ~r/^appendice/iu,
                do: appendix_character(before <> part.(name), by_name)

            case {appositive(before, by_name), profiled} do
              {word, _} when is_binary(word) -> {n, word, page_at.(start), nil}
              {_, {who, profile}} -> {1, profile, page_at.(start), {:introduced, who}}
              _ -> {n, singular, page_at.(start), nil}
            end
          end

        aligned =
          for [{start, _}, count, name] <- Regex.scan(@alignment_mention, text, return: :index) do
            {n, singular} = plural_group(count_and_name(part.(count), part.(name)), part.(count))

            # « Démétria (dryade CM) », « le gnome Herkus (druide CB) » : le nom
            # propre juste avant la parenthèse est celui de la créature.
            named = if n == 1 and part.(count) == "", do: name_before(binary_part(text, 0, start))
            {n, singular, page_at.(start), named && {:introduced, named}}
          end

        cited =
          for {n, singular, page, named} <- refs ++ aligned do
            %{"name" => singular, "count" => n, "location" => location, "page" => page}
            |> resolve_mention(by_name)
            |> put_named_mention(named)
          end

        proper = proper_names(text)
        # Une introduction raconte aussi le passé : ces bêtes-là ne sont plus là.
        present = if location, do: text, else: without_tales(text)

        named =
          for {n, entry, key} <-
                scan_known(present, Map.get(by_name, :known, %{})) ++
                  confronted(text, Map.get(by_name, :known, %{})) ++
                  lead_ins(text, Map.get(by_name, :known, %{})) do
            %{"name" => entry.name, "count" => n, "location" => location}
            |> Map.put("page", page_at.(name_position(text, entry.name)))
            |> Map.put("statblock", entry.statblock)
            |> put_named(proper, key)
          end

        # « le roi troglodyte » : un personnage sans nom propre, désigné par son
        # titre ; il prend le profil de la créature.
        titled =
          for {entry, title} <- titled(text, Map.get(by_name, :known, %{})) do
            %{"name" => entry.name, "count" => 1, "location" => location, "named" => title}
            |> Map.put("titled", true)
            |> Map.put("page", page_at.(name_position(text, entry.name)))
            |> Map.put("statblock", entry.statblock)
          end

        cited ++ named ++ titled
      end)

    # Blocs de stats placés dans la section (ex. : créature unique d'une salle).
    inline =
      for sb <- statblocks, sb["index"] >= section.from and sb["index"] <= section.to do
        %{"name" => sb["name"], "count" => 1, "location" => nil, "statblock" => sb["id"]}
      end

    characters = for sb <- statblocks, sb["character"] != nil, into: MapSet.new(), do: sb["id"]

    (mentioned ++ inline)
    |> Enum.group_by(&normalize_name(&1["name"]))
    |> Enum.flat_map(fn {key, all} ->
      statblock = Enum.find_value(all, & &1["statblock"]) || by_name[key]

      # Créatures nommées (« Démétria (dryade CM) », « Graxis, un minotaure ») :
      # une entrée chacune, là où le texte la nomme, hors du compte des autres
      # (Démétria « en compagnie de quatre dryades » : Démétria et quatre dryades).
      {named, anonymous} =
        if statblock in characters,
          do: {[], all},
          else: Enum.split_with(all, &is_binary(&1["named"]))

      individuals =
        for m <- Enum.uniq_by(named, &normalize_name(&1["named"])) do
          places = if m["location"], do: [%{"location" => m["location"], "count" => 1}], else: []

          # Lieux où le texte le présente avec son profil (« Jocaste (assassin…) »).
          introduced =
            for o <- named,
                o["introduced"] == true and o["location"] != nil,
                normalize_name(o["named"]) == normalize_name(m["named"]),
                uniq: true,
                do: o["location"]

          m =
            m
            |> Map.delete("introduced")
            |> put_if("introduced", if(introduced != [], do: introduced))

          m
          |> Map.merge(%{"count" => 1, "location" => m["location"], "locations" => places})
          |> Map.put("statblock", statblock)
        end

      # Une seule créature anonyme là où une créature nommée du même profil se
      # trouve : c'est elle (« le gnome Herkus (druide CB) … le druide »).
      named_places = MapSet.new(individuals, & &1["location"])

      anonymous =
        Enum.reject(anonymous, fn m ->
          m["count"] == 1 and m["location"] != nil and m["location"] in named_places and
            not Enum.any?(anonymous, &(&1["location"] == m["location"] and &1["count"] > 1))
        end)

      # Mentions anonymes hors de tout lieu (introduction) à côté de créatures
      # nommées : ce sont elles (« Théo, un roturier » et « un roturier »).
      cond do
        anonymous == [] -> individuals
        individuals != [] and places(anonymous) == [] -> individuals
        true -> [merge_mentions(anonymous, statblock, characters) | individuals]
      end
    end)
    |> drop_named_duplicates()
    |> Enum.sort_by(& &1["name"])
  end

  defp merge_mentions([first | _] = all, statblock, characters) do
    places = places(all)

    count =
      cond do
        statblock in characters -> 1
        places == [] -> all |> Enum.map(& &1["count"]) |> Enum.max()
        true -> places |> Enum.map(& &1["count"]) |> Enum.sum()
      end

    first
    |> Map.delete("named")
    |> Map.put("count", count)
    |> Map.put("location", Enum.map_join(places, " ; ", & &1["location"]) |> blank_to_nil())
    |> Map.put("locations", places)
    |> Map.put("statblock", statblock)
    |> Map.put(
      "page",
      all |> Enum.map(& &1["page"]) |> Enum.reject(&is_nil/1) |> Enum.min(fn -> nil end)
    )
  end

  # « Graxis, un minotaure féroce » et Graxis, héros minotaure du livre : un
  # seul personnage, celui qui a sa fiche dans le livre.
  defp drop_named_duplicates(creatures) do
    with_book =
      for c <- creatures, c["named"] && c["statblock"], into: MapSet.new(), do: c["named"]

    # « le roi loup » là où Karpathos est nommé : c'est lui.
    named_at =
      for c <- creatures, c["named"] && !c["titled"], into: MapSet.new(), do: c["location"]

    Enum.reject(creatures, fn c ->
      (c["named"] in with_book and is_nil(c["statblock"]) and c["count"] == 1) or
        (c["titled"] == true and c["location"] in named_at)
    end)
    |> Enum.uniq_by(fn c -> if c["named"], do: {c["named"], c["location"]}, else: make_ref() end)
    |> Enum.map(&Map.delete(&1, "titled"))
  end

  # Effectif par lieu : le plus grand nombre cité dans le texte du lieu (« quatre
  # hommes… quatre soldats » ne fait pas huit). Les lieux s'additionnent ensuite :
  # quatre soldats au portique (O2) et quatre dans la chambre (O3) font huit.
  # Une mention hors lieu (introduction du donjon) ne compte que s'il n'y a
  # aucun lieu.
  defp places(mentions) do
    located = Enum.filter(mentions, & &1["location"])

    located
    |> Enum.map(& &1["location"])
    |> Enum.uniq()
    |> Enum.map(fn loc ->
      n =
        located |> Enum.filter(&(&1["location"] == loc)) |> Enum.map(& &1["count"]) |> Enum.max()

      %{"location" => loc, "count" => n}
    end)
  end

  defp put_named_mention(m, {:introduced, named}),
    do: m |> Map.put("named", named) |> Map.put("introduced", true)

  defp put_named_mention(m, named), do: put_if(m, "named", named)

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(s), do: s

  defp put_if(map, _key, nil), do: map
  defp put_if(map, key, value), do: Map.put(map, key, value)

  # « une guenaude aquatique dénommée Héléka » : nom propre donné à une créature
  # générique. → [{mots normalisés qui précèdent, "Héléka"}].
  @proper_name ~r/((?:[\p{L}'’-]+\s+){1,5})(?:dénommée?s?|nommée?s?|appelée?s?|surnommée?s?)\s+(\p{Lu}[\p{L}'’-]+)/u

  # « Graxis, un minotaure féroce », « Graxis est un héros minotaure » : le nom
  # d'abord. Chaque début de la description peut être la créature.
  @proper_name_first ~r/(?<![\p{L}.'’])(\p{Lu}\p{Ll}[\p{L}'’-]+)(?:,\s+|\s+est\s+)(?:un|une)\s+((?:[\p{L}'’-]+\s*){1,4})/u

  @not_names ~w(ensuite soudain puis alors enfin cependant toutefois parfois sinon pourtant néanmoins heureusement malheureusement chaque lorsque quand mais dans derrière devant ainsi ici aussi seul seule)

  defp proper_names(text) do
    before =
      for [_, before, name] <- Regex.scan(@proper_name, text),
          do: {normalize_name(before), name}

    first =
      for [_, name, rest] <- Regex.scan(@proper_name_first, text),
          String.downcase(name) not in @not_names and not String.ends_with?(name, "ment"),
          words = String.split(normalize_name(rest)),
          i <- 1..length(words)//1,
          do: {Enum.join(Enum.take(words, i), " "), name}

    before ++ first
  end

  # Nom propre qui termine le texte (« … Le gnome Herkus », « la Reine des
  # Drachmes ») ; sans les mots de début de phrase (« Ensuite », « Le »).
  @title_name ~r/(?<![\p{L}'’-])((?:\p{Lu}[\p{Ll}'’-]+)(?:\s+(?:(?:du|des|de\s+la|de|d['’]|l['’])\s*)?\p{Lu}[\p{Ll}'’-]+)*)\s*$/u

  defp name_before(text) do
    with [_, title] <- Regex.run(@title_name, text),
         name when name != "" <- strip_leading(title),
         false <- String.ends_with?(name, "ment") do
      name
    else
      _ -> nil
    end
  end

  defp strip_leading(title) do
    case String.split(title, " ", parts: 2) do
      [first, rest] ->
        if String.downcase(first) in (@not_names ++
                                        ~w(le la les une des ces cet cette voici voilà)),
           do: strip_leading(rest),
           else: title

      [word] ->
        if String.downcase(word) in (@not_names ++ ~w(le la les une des ces cet cette voici voilà)),
          do: "",
          else: word
    end
  end

  defp put_named(mention, proper, key) do
    key = Enum.join(key, " ")

    case Enum.find(proper, fn {before, _} -> String.ends_with?(before, key) end) do
      nil -> mention
      {_, name} -> Map.put(mention, "named", name)
    end
  end

  # --- Personnages : dans le lieu où ils se trouvent ------------------------------------
  #
  # Un personnage est cité un peu partout (« Protéus implore Braeca d'empêcher
  # la sorcière de faire du mal à Versi », dès le lieu O3), mais il se trouve
  # là où le texte parle le plus de lui : Versi et Héléka en O8, la chambre de
  # l'Oracle. Il quitte le niveau où il a été repéré pour ce lieu (le dernier
  # en cas d'égalité), sur tous les niveaux du donjon.
  # Personnage cité seulement par son nom dans son domaine : « Hypnos est le
  # domaine de Luthéria », « Praxys, la tour de Sydon ». Il rejoint le premier
  # niveau, puis le lieu où il est le plus cité.
  @domain ~r/\b(?:domaine|residence|trone|repaire|antre|palais|demeure|royaume|tour)\s+(?:de|d)\s+(?:la\s+|le\s+)?(\w+)/

  defp add_domain_characters([first | rest] = level_list, name, lines, statblocks) do
    placed = for l <- level_list, c <- l["creatures"], into: MapSet.new(), do: c["statblock"]
    key = normalize_name(name)

    intro =
      lines
      |> Enum.chunk_every(13, 1)
      |> Enum.filter(fn [{l, _} | _] -> normalize_name(l.text) == key end)
      |> Enum.map_join(" ", fn chunk ->
        Enum.map_join(chunk, " ", &normalize_name(elem(&1, 0).text))
      end)

    # « Hypnos est le domaine de … », ou le nom du donjon lui-même.
    site = key |> String.split() |> Enum.reject(&(&1 in ~w(le la les l))) |> List.first("")
    re = ~r/\b#{site} est (?:le |la |l )?(?:lieu de )?#{Regex.source(@domain)}/

    owners =
      (Regex.scan(@domain, key, capture: :all_but_first) ++
         Regex.scan(re, intro, capture: :all_but_first))
      |> List.flatten()
      |> MapSet.new()

    added =
      for sb <- statblocks,
          words = sb["character"],
          words != nil,
          sb["id"] not in placed,
          Enum.any?(words, &(&1 in owners)),
          do: %{
            "name" => sb["name"],
            "count" => 1,
            "location" => nil,
            "locations" => [],
            "statblock" => sb["id"],
            "page" => nil
          }

    case added do
      [] ->
        level_list

      _ ->
        [%{first | "creatures" => Enum.sort_by(first["creatures"] ++ added, & &1["name"])} | rest]
    end
  end

  defp add_domain_characters([], _, _, _), do: []

  defp place_characters(level_list, lines, statblocks, by_name) do
    level_list = Enum.map(level_list, &Map.put_new(&1, :section, nil))
    sb_by_id = Map.new(statblocks, &{&1["id"], &1})

    texts =
      for {level, li} <- Enum.with_index(level_list),
          level.section != nil,
          {loc, text, _page} <-
            location_texts(
              lines,
              level.section,
              Map.get(by_name, :levels, %{}),
              Map.get(by_name, :stop_titles, MapSet.new())
            ),
          loc != nil,
          do: {li, loc, normalize_name(text)}

    moves =
      for {level, li} <- Enum.with_index(level_list),
          c <- level["creatures"],
          person = person_name(c, sb_by_id),
          person != nil,
          target = main_place(texts, person, introduced(c)),
          target != nil,
          do: {li, c, target}

    level_list
    |> Enum.with_index()
    |> Enum.map(fn {level, li} ->
      kept =
        Enum.flat_map(level["creatures"], fn c ->
          case Enum.find(moves, fn {from, m, _} -> from == li and m == c end) do
            nil ->
              [c]

            _ ->
              if c["count"] > 1,
                do: [c |> Map.put("count", c["count"] - 1) |> Map.delete("named")],
                else: []
          end
        end)

      arrived =
        for {_, c, {^li, loc}} <- moves do
          Map.merge(c, %{
            "count" => 1,
            "location" => loc,
            "locations" => [%{"location" => loc, "count" => 1}]
          })
        end

      level
      |> Map.put("creatures", Enum.sort_by(kept ++ arrived, & &1["name"]))
      |> Map.delete(:section)
    end)
    |> drop_repeats()
  end

  # L'introduction d'un donjon annonce ses habitants (« Habitants de Praxys »),
  # que les lieux d'un autre niveau placent ensuite : ils ne sont que là. Une
  # troupe plus nombreuse que celles des lieux (24 minotaures en marche) reste.
  defp drop_repeats(level_list) do
    for level <- level_list do
      elsewhere =
        for other <- level_list,
            other != level,
            c <- other["creatures"],
            c["locations"] not in [nil, []] or other["locations"] == [],
            do: c

      count = fn name ->
        elsewhere
        |> Enum.filter(&(normalize_name(&1["name"]) == normalize_name(name)))
        |> Enum.map(& &1["count"])
        |> Enum.sum()
      end

      repeat? = fn c ->
        c["locations"] in [nil, []] and c["named"] == nil and count.(c["name"]) >= c["count"]
      end

      if level["locations"] in [nil, []],
        do: level,
        else: Map.put(level, "creatures", Enum.reject(level["creatures"], repeat?))
    end
  end

  # Nom sous lequel le texte parle du personnage : « Versi » pour la fiche
  # « Versi l'oracle », « Héléka » pour la guenaude ainsi nommée.
  defp person_name(c, sb_by_id) do
    sb = c["statblock"] && sb_by_id[c["statblock"]]

    name =
      cond do
        c["named"] ->
          normalize_name(c["named"])

        sb && (sb["character"] != nil or sb["kind"] == "npc") ->
          sb["name"] |> character_core() |> normalize_name()

        true ->
          nil
      end

    if name in [nil, ""], do: nil, else: name
  end

  # « Il retient en otage Protéus (acolyte LB) » (O3) : présenté avec son profil
  # dans un lieu, il y est, même si la suite du chapitre le cite plus souvent ;
  # présenté dans plusieurs, le plus cité d'entre eux.
  defp introduced(c), do: (is_list(c["introduced"]) && c["introduced"]) || []

  defp main_place(texts, person, introduced) do
    re = ~r/(?:^|\s)#{Regex.escape(person)}(?=\s|$)/

    # Lieu à son nom (« S35. Chambre de Sydon ») d'abord.
    own = Enum.find(texts, fn {_, loc, _} -> normalize_name(loc) =~ re end)

    best =
      texts
      |> Enum.filter(fn {_, loc, _} -> introduced == [] or loc in introduced end)
      |> Enum.map(fn {li, loc, text} -> {length(Regex.scan(re, text)), li, loc} end)
      |> Enum.filter(fn {n, _, _} -> n > 0 end)
      |> Enum.reduce(nil, fn
        {n, li, loc}, nil -> {n, {li, loc}}
        {n, li, loc}, {top, _} when n >= top -> {n, {li, loc}}
        _, acc -> acc
      end)

    if own, do: {elem(own, 0), elem(own, 1)}, else: best && elem(best, 1)
  end

  # --- Créatures nommées sans renvoi --------------------------------------------------------
  #
  # « Quatre méphites de vapeur sont tapis dans le gouffre », « un mimique »,
  # « une guenaude aquatique dénommée Héléka » : créatures connues (bestiaire du
  # livre, monstres AideDD 2024) précédées d'un nombre. Après « le / la », c'est
  # souvent un rappel (« vous avez tué le sanglier corrompu »), pas une présence.

  # Noms de 2014 (traduction des livres) → noms des monstres AideDD 2024.
  @aliases %{
    "méphite de vapeur" => "Méphite vaporeux",
    "méphite de magma" => "Méphite magmatique",
    "méphite de boue" => "Méphite boueux",
    "méphite de glace" => "Méphite gelé",
    "méphite de poussière" => "Méphite poussiéreux",
    "méphite de fumée" => "Méphite fumant",
    "guenaude aquatique" => "Guenaude marine",
    "acolyte" => "Acolyte"
  }

  @counts %{
    "un" => 1,
    "une" => 1,
    "deux" => 2,
    "deu" => 2,
    "troi" => 3,
    "quatre" => 4,
    "cinq" => 5,
    "six" => 6,
    "sept" => 7,
    "huit" => 8,
    "neuf" => 9,
    "dix" => 10,
    "douze" => 12,
    "onze" => 11,
    "quinze" => 15,
    "vingt" => 20
  }

  # « deux » et « trois » se lisent « deu » et « troi » une fois normalisés.

  # Noms AideDD qui sont aussi des mots courants (« un roc », « un élan de »).
  @ambiguous_names ["roc", "elan", "fanatique"]

  # Index des noms connus : liste de mots normalisés → `%{name, statblock}`.
  # Les blocs du livre passent avant AideDD ; « Tapis étrangleur animé » se
  # reconnaît aussi sans « animé ».
  defp known_creatures(statblocks, aidedd_names) do
    # Les noms 2024 (en tête de liste) priment sur ceux de 2014 : Map.new garde le dernier.
    aidedd_names = Enum.reverse(aidedd_names)

    aidedd =
      for name <- aidedd_names,
          normalize_name(name) not in @ambiguous_names,
          entry = %{name: name, statblock: nil},
          words <- name_forms(name),
          variant <- animated_forms(words),
          do: {variant, entry}

    aliases =
      for {from, to} <- @aliases,
          do: {String.split(normalize_name(from)), %{name: to, statblock: nil}}

    book =
      for sb <- statblocks, sb["character"] == nil, sb["kind"] == "monster" or sb["book"] do
        {String.split(normalize_name(sb["name"])), %{name: sb["name"], statblock: sb["id"]}}
      end

    # Nom générique cité seul (« Talieus (empyréen LN) ») alors que le livre n'a
    # que des variantes (« Jeune empyréen », « Ancien empyréen ») : la fiche du
    # livre prime sur AideDD, la variante la plus puissante.
    variants =
      for {words, %{statblock: nil}} <- aidedd ++ aliases,
          sb = book_variant(statblocks, words),
          do: {words, %{name: sb["name"], statblock: sb["id"]}}

    # Fiche au féminin (« Sorcière lestrygonne ») citée au masculin (« sorcière
    # lestrygon »).
    book_masculine =
      for {words, entry} <- book,
          masc = Enum.map(words, &masculine_word/1),
          masc != words,
          do: {masc, entry}

    Map.new(aidedd ++ aliases ++ variants ++ book_masculine ++ book)
  end

  # Formes d'un nom AideDD telles que le texte les écrit : « Homme-lézard,
  # chaman » (2014) → « chaman homme-lézard » ; « Roi/reine lézard » → « roi
  # lézard », « reine lézard » ; « Gnome des profondeurs (svirfnebelin) ».
  defp name_forms(name) do
    {base, aside} =
      case Regex.run(~r/^(.*?)\s*\(([^)]+)\)\s*$/u, name) do
        [_, base, aside] -> {base, [aside]}
        _ -> {name, []}
      end

    ordered =
      case String.split(base, ",", parts: 2) do
        [a, b] -> [b <> " " <> a, a <> " " <> b]
        [a] -> [a]
      end

    (ordered ++ aside)
    |> Enum.flat_map(fn form ->
      case Regex.run(~r/^(\p{L}+)\/(\p{L}+)\s+(.+)$/u, String.trim(form)) do
        [_, a, b, rest] -> [a <> " " <> rest, b <> " " <> rest]
        _ -> [form]
      end
    end)
    |> Enum.map(&(&1 |> normalize_name() |> String.split()))
    |> Enum.reject(&(&1 == []))
    |> Enum.uniq()
  end

  # « Épée volante animée » citée « une épée volante ».
  defp animated_forms(words) do
    case List.last(words) do
      w when w in ["anime", "animee"] and length(words) > 2 -> [words, Enum.drop(words, -1)]
      _ -> [words]
    end
  end

  defp masculine_word(w),
    do: w |> String.replace(~r/enne$/, "en") |> String.replace(~r/onne$/, "on")

  # Seuls les âges font une variante : « Chef gobelin » n'est pas « un gobelin ».
  @ages ~w(jeune ancien ancienne adulte vieux vieil vieille)

  defp book_variant(statblocks, words) do
    n = length(words)

    statblocks
    |> Enum.filter(fn sb ->
      own = String.split(normalize_name(sb["name"] || ""))

      sb["character"] == nil and (sb["kind"] == "monster" or sb["book"] == true) and
        length(own) == n + 1 and Enum.take(own, -n) == words and hd(own) in @ages
    end)
    |> Enum.max_by(&challenge/1, fn -> nil end)
  end

  defp challenge(sb) do
    case Regex.run(~r/(?:Dangerosité|FP)\s*:?\s*(\d+)(?:\s*\/\s*(\d+))?/iu, sb["text"] || "") do
      [_, a, b] -> String.to_integer(a) / String.to_integer(b)
      [_, a] -> String.to_integer(a)
      _ -> 0
    end
  end

  # Intertitre qui nomme une créature (« Le gygan fidèle. Le gygan qui sert
  # Démétria… ») : elle est là, même sans nombre. Une phrase de quelques mots
  # seulement : « Vous avez tué le sanglier corrompu » reste un rappel.
  defp lead_ins(_text, known) when map_size(known) == 0, do: []

  defp lead_ins(text, known) do
    longest = known |> Map.keys() |> Enum.map(&length/1) |> Enum.max()

    for sentence <- String.split(text, ~r/(?<=[.!?])\s+/u),
        [_, rest] <- [
          Regex.run(~r/^(?:Le|La|L['’])\s*([^.!?,;:]{2,60})\.$/u, String.trim(sentence))
        ],
        words = rest |> normalize_name() |> String.split() |> List.to_tuple(),
        tuple_size(words) <= 4,
        {0, len, entry} <- [known_at(words, 0, known, longest)],
        tuple_size(words) - len <= 2,
        do: {1, entry, words |> Tuple.to_list() |> Enum.take(len)}
  end

  # « AFFRONTER L'ANDROSPHINX » : l'adversaire d'un combat annoncé par un titre,
  # même si le texte ne le dit jamais « un » androsphinx.
  @confronted ~r/(?<!\p{L})(?:AFFRONTER|COMBATTRE|VAINCRE)\s+(?:LE\s+|LA\s+|L['’]\s*)((?:\p{Lu}[\p{Lu}'’-]+(?!\p{Ll})\s*){1,4})/u

  defp confronted(_text, known) when map_size(known) == 0, do: []

  defp confronted(text, known) do
    longest = known |> Map.keys() |> Enum.map(&length/1) |> Enum.max()

    for [rest] <- Regex.scan(@confronted, text, capture: :all_but_first),
        words = rest |> normalize_name() |> String.split() |> List.to_tuple(),
        {0, len, entry} <- [known_at(words, 0, known, longest)],
        do: {1, entry, words |> Tuple.to_list() |> Enum.take(len)}
  end

  # Passé simple : « il proposa un concours dont le but était de tuer un cerf
  # blanc », « ils capturèrent un lion ». Pas « cela », ni les présents en
  # « -èrent » (« gèrent », « préfèrent »).
  @past ~r/(?<!\p{L})(?!(?:cela|agora|naga|villa|lava)(?!\p{L}))(?!\p{Ll}*(?:gèr|opèr|spèr|préfèr|diffèr|libèr|sidèr|vénèr|dhèr|génèr|cupèr|xagèr|nsèr|ltèr|lifèr|tolèr|digèr|célèr|lacèr|repèr|odèr)ent)\p{Ll}{2,}(?:èrent|[^\W\dr]a)(?!\p{L})/u

  # « Le personnage est métamorphosé en arbre. Il possède les caractéristiques
  # d'un sylvanien » (table d'effets) : pas de sylvanien non plus.
  @borrowed ~r/caractéristiques\s+d['’]une?\s/iu

  defp without_tales(text) do
    text
    |> String.split(~r/(?<=[.!?])\s+/u)
    |> Enum.reject(&(&1 =~ @past or &1 =~ @borrowed))
    |> Enum.join(" ")
  end

  # Pas « seigneur » : « le Seigneur Dragon » est un héros, pas un dragon.
  @titles ~w(roi reine chef cheffe prince princesse matriarche patriarche chaman chamane)

  defp titled(_text, known) when map_size(known) == 0, do: []

  defp titled(text, known) do
    longest = known |> Map.keys() |> Enum.map(&length/1) |> Enum.max()

    for [_, title, rest] <-
          Regex.scan(
            ~r/\b(?:[Ll]e|[Ll]a)\s+(#{Enum.join(@titles, "|")})\s+((?:[\p{L}'’-]+\s*){1,4})/u,
            text
          ),
        words = rest |> normalize_name() |> String.split() |> List.to_tuple(),
        {0, len, entry} <- [known_at(words, 0, known, longest)],
        # « le chef gobelin » est une créature à part entière.
        # « le roi » puis « loups corrompus » (ligne suivante) : pas un roi loup.
        not plural_word?(rest, entry.name),
        known_at(List.to_tuple([title | Tuple.to_list(words)]), 0, known, longest) == nil,
        uniq: true do
      name = words |> Tuple.to_list() |> Enum.take(len) |> Enum.join(" ")
      {own_profile(text, entry, known, longest), String.capitalize(title) <> " " <> name}
    end
  end

  # « Le roi troglodyte … Quant à lui, c'est un troglodyte brutal » : le profil
  # dit par le texte, une variante de celui du titre, prime.
  defp own_profile(text, entry, known, longest) do
    base = String.split(normalize_name(entry.name))

    ~r/(?:c['’]est|il s['’]agit d['’])\s*une?\s+((?:[\p{L}'’-]+\s*){1,4})/iu
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.find_value(entry, fn [rest] ->
      words = rest |> normalize_name() |> String.split() |> List.to_tuple()

      case known_at(words, 0, known, longest) do
        {0, _len, other} ->
          own = String.split(normalize_name(other.name))
          if other.name != entry.name and Enum.all?(base, &(&1 in own)), do: other

        _ ->
          nil
      end
    end)
  end

  defp plural_word?(rest, name) do
    [first | _] = String.split(rest)
    String.match?(first, ~r/[sx]$/u) and not String.match?(name, ~r/[sx]$/u)
  end

  defp scan_known(_text, known) when map_size(known) == 0, do: []

  # Phrase par phrase : une statue décrite au début de la phrase ne cache pas
  # les gardes de la phrase suivante.
  defp scan_known(text, known) do
    longest = known |> Map.keys() |> Enum.map(&length/1) |> Enum.max()

    text
    |> String.split(~r/[.;!?,]/u)
    |> Enum.flat_map(fn clause ->
      words = clause |> normalize_name() |> String.split() |> List.to_tuple()
      scan_known(words, 0, known, longest, [])
    end)
  end

  # Créature représentée, pas présente : « une statue de molosse », « un motif :
  # des tridents au-dessus d'une pieuvre géante », « une image de lion ».
  @depictions ~w(statue statuette image frise moule embleme effigie sculpture sculpte
                 tableau portrait mannequin motif fresque gravure relief tapisserie blason
                 armoirie mosaique dessin peinture peint represente representant figurine
                 symbole tatouage silhouette banniere ecusson medaillon ressemble
                 ressemblant apparence)

  # « La statue est un chien du trépas pétrifié », « une statue et deux gardes » :
  # la créature est là.
  @copulas ~w(est et son etait devient)

  # Comparaison : « plus petites qu'un cyclope », « même pour un minotaure ».
  # « qu' » seul ne compare pas : « il explique qu'une guenaude est arrivée ».
  @comparisons ~w(comme pour tel telle)
  # Mots déjà mis au singulier : « plus » se lit « plu ».
  @comparatives ~w(plu moin aussi autant si meme davantage mieu pire moindre)

  # « assez larges pour une créature de la taille d'un centaure » : une mesure.
  # « Un homme de la taille d'un ogre », lui, est là, avec le profil d'un ogre.
  defp compared?(words, i) when i > 0 do
    case elem(words, i - 1) do
      "d" when i > 4 ->
        Enum.map((i - 5)..(i - 2), &elem(words, &1)) == ~w(creature de la taille)

      w when w in ~w(qu que) ->
        Enum.any?(max(i - 7, 0)..(i - 2)//1, &(elem(words, &1) in @comparatives))

      w ->
        w in @comparisons
    end
  end

  defp compared?(_words, _i), do: false

  # Restes, pas créatures : « 25 squelettes de nains », « un squelette d'elfe ».
  @remains ~w(squelette cadavre)

  defp remains?(words, from, len) do
    len == 1 and elem(words, from) in @remains and from + 1 < tuple_size(words) and
      elem(words, from + 1) in ~w(de d du des)
  end

  defp depicted?(words, i) do
    before = for k <- max(i - 12, 0)..(i - 1)//1, do: elem(words, k)

    case before |> Enum.reverse() |> Enum.find_index(&(&1 in @depictions)) do
      nil -> false
      k -> not Enum.any?(Enum.take(Enum.reverse(before), k), &(&1 in @copulas))
    end
  end

  # « une vieille chimère », « un énorme troglodyte » : un adjectif entre le
  # nombre et le nom.
  @adjectives ~w(vieux vieil vieille jeune grand grande gros grosse petit petite enorme
                 immense redoutable terrible feroce puissant puissante autre dernier
                 derniere farouche colossal colossale gigantesque monstrueux monstrueuse)

  defp scan_known(words, i, _known, _longest, acc) when i >= tuple_size(words),
    do: Enum.reverse(acc)

  defp scan_known(words, i, known, longest, acc) do
    {count, start} = count_at(words, i)

    match =
      if count do
        known_at(words, start, known, longest) ||
          ((start < tuple_size(words) and elem(words, start) in @adjectives) &&
             known_at(words, start + 1, known, longest))
      end

    case match do
      {from, len, _entry} when is_integer(from) ->
        if depicted?(words, i) or compared?(words, i) or remains?(words, from, len),
          do: scan_known(words, from + len, known, longest, acc),
          else: found(words, count, match, known, longest, acc)

      _ ->
        scan_known(words, i + 1, known, longest, acc)
    end
  end

  defp found(words, count, {from, len, entry}, known, longest, acc) do
    key = for k <- from..(from + len - 1)//1, do: elem(words, k)
    scan_known(words, from + len, known, longest, [{count, entry, key} | acc])
  end

  defp known_at(words, start, known, longest) do
    Enum.find_value(min(longest, tuple_size(words) - start)..1//-1, fn len ->
      key = for k <- start..(start + len - 1)//1, do: elem(words, k)
      if entry = known[key], do: {start, len, entry}
    end)
  end

  # « un couple de salamandres », « une douzaine d'océanides », « un trio de
  # ménades » : quantités collectives. « un seul héros minotaure » : un.
  @collectives %{
    "couple" => 2,
    "duo" => 2,
    "paire" => 2,
    "trio" => 3,
    "quatuor" => 4,
    "dizaine" => 10,
    "douzaine" => 12,
    "quinzaine" => 15,
    "vingtaine" => 20,
    "trentaine" => 30
  }

  # {nombre, indice du premier mot du nom} pour le mot `i`, ou {nil, _}.
  defp count_at(words, i) do
    at = fn k -> if k < tuple_size(words), do: elem(words, k) end
    w = at.(i)

    {count, start} =
      cond do
        n = @counts[w] -> {n, i + 1}
        w =~ ~r/^\d{1,2}$/ -> {String.to_integer(w), i + 1}
        true -> {nil, i + 1}
      end

    cond do
      count && @collectives[at.(start)] && at.(start + 1) in ["de", "d"] ->
        {count * @collectives[at.(start)], start + 2}

      # « une demi-douzaine de babéliens ».
      count == 1 && at.(start) == "demi" && at.(start + 1) == "douzaine" &&
          at.(start + 2) in ["de", "d"] ->
        {6, start + 3}

      count && at.(start) in ["seul", "seule"] ->
        {count, start + 1}

      true ->
        {count, start}
    end
  end

  # --- Variantes d'un monstre -----------------------------------------------------------------
  #
  # « VARIANTE : JEUNE CERBÈRE. Les cerbères qui n'ont pas atteint l'âge adulte…
  # Leur FP est de 5 (1 800 PX)… De Grande taille, ils disposent de 126
  # (12d10 + 60) points de vie. » : une fiche à part, celle du monstre de base
  # avec la taille, les points de vie et la dangerosité de l'encadré, et son
  # texte en trait.

  # Début d'une capacité (« Morsure. », « Incantation innée. ») et titre de
  # section (« ACTIONS LÉGENDAIRES »).
  @entry_start ~r/^\p{Lu}[\p{L}'’ -]{1,40}(?:\s\([^)]*\))?\.\s/u
  @heading ~r/^[\p{Lu}'’ ]{4,}$/u
  @variant ~r/^VARIANTE\s*:\s*(.+?)\s*$/u
  @variant_cr ~r/\b(?:FP|ID|facteur de puissance|dangerosité)\s+(?:est\s+)?de\s+(\d+(?:\/\d+)?)\s*\(([\d\s ]+?)\s*PX\)/iu
  @variant_size ~r/\bde\s+(très\s+petite|petite|moyenne|très\s+grande|grande|gigantesque)\s+taille\b/iu
  @variant_hp ~r/(\d+)\s*\((\d+d\d+(?:\s*[+−-]\s*\d+)?)\)\s*points de vie/iu

  defp add_variants(statblocks, lines, levels) do
    arr = List.to_tuple(Enum.map(lines, &elem(&1, 0)))

    {variants, _} =
      for(
        {l, i} <- lines,
        [_, name] <- [Regex.run(@variant, String.trim(l.text))],
        do: {l, i, name}
      )
      |> Enum.map_reduce(length(statblocks), fn {l, i, name}, k ->
        wanted = String.split(normalize_name(name))

        base =
          Enum.find(statblocks, fn sb ->
            sb["page"] in [l.page, l.page - 1] and
              variant_of?(wanted, String.split(normalize_name(sb["name"])))
          end)

        case base do
          nil -> {nil, k}
          sb -> {variant(sb, name, variant_body(arr, levels, i), i, l.page, k + 1), k + 1}
        end
      end)

    # Le bloc du monstre de base s'arrête à l'encadré de la variante.
    statblocks = Enum.map(statblocks, &cut_at_variant/1)
    statblocks ++ Enum.reject(variants, &is_nil/1)
  end

  defp cut_at_variant(sb) do
    lines = String.split(sb["text"], "\n")

    case Enum.find_index(lines, &(&1 =~ @variant)) do
      nil -> sb
      i -> %{sb | "text" => lines |> Enum.take(i) |> Enum.join("\n")}
    end
  end

  # Chaque mot du monstre de base se retrouve dans le nom de la variante, au
  # besoin au féminin (« Lestrygon » → « Sorcière lestrygonne »).
  defp variant_of?(wanted, base) do
    base != [] and
      Enum.all?(base, fn bw ->
        Enum.any?(wanted, fn w ->
          w == bw or (String.starts_with?(w, bw) and String.length(w) - String.length(bw) <= 3)
        end)
      end)
  end

  # Texte de l'encadré : les lignes de sa colonne jusqu'au titre suivant.
  defp variant_body(arr, levels, i) do
    head = elem(arr, i)

    (i + 1)..min(i + 30, tuple_size(arr) - 1)//1
    |> Enum.take_while(fn j ->
      l = elem(arr, j)

      not (levels[j] in [1, 2, 3] and l.text =~ @heading) and l.page == head.page and
        abs(l.x - head.x) < 80
    end)
    |> Enum.map(&elem(arr, &1).text)
    |> join_block()
  end

  # Taille de la ligne de description (« Créature monstrueuse de Très Grande
  # taille ») remplacée par celle de l'encadré (« De Grande taille »).
  defp variant_size(meta, body) do
    case Regex.run(@variant_size, body) do
      [_, size] ->
        size = size |> String.split() |> Enum.map_join(" ", &String.capitalize/1)
        Regex.replace(@variant_size, meta, "de #{size} taille")

      nil ->
        meta
    end
  end

  @no_use ~r/ne\s+peu(?:t|vent)\s+(?:pas\s+)?utiliser\s+(?:ni\s+)?(.+?)(?:\.|\s+et\s+(?:il|elle)s?\s)/iu

  defp variant(base, name, body, index, page, k) do
    base = cut_at_variant(base)
    name = pretty(name)
    flat = String.replace(body, "\n", " ")

    # « avec les ajouts suivants : Incantation innée. … Provoquer la rage. … »
    {intro, additions} = variant_additions(body)

    text =
      base["text"]
      |> String.split("\n")
      |> List.replace_at(0, String.upcase(name))
      |> List.update_at(1, &variant_size(&1, flat))
      |> Enum.map(fn line ->
        cond do
          line =~ ~r/^Points de vie/iu ->
            case Regex.run(@variant_hp, flat) do
              [_, hp, dice] -> "Points de vie #{hp} (#{dice})"
              nil -> line
            end

          line =~ ~r/^Dangerosité/iu ->
            case Regex.run(@variant_cr, flat) do
              [_, cr, px] -> "Dangerosité #{cr} (#{String.trim(px)} PX)"
              nil -> line
            end

          true ->
            line
        end
      end)
      |> remove_forbidden(flat)

    # Les ajouts de l'encadré rejoignent les traits, les actions ou les actions
    # bonus ; son texte reste à part (règle de variante, montrée à l'édition
    # de la carte mais pas imprimée).
    {traits, rest} = Enum.split_while(text, &(not (&1 =~ ~r/^ACTIONS\b/u)))
    by_kind = Enum.group_by(additions, &elem(&1, 0), &elem(&1, 1))

    text =
      (traits ++ (by_kind[:trait] || []) ++ rest)
      |> add_to_section("ACTIONS", by_kind[:action] || [])
      |> add_to_section("ACTIONS BONUS", by_kind[:bonus] || [])
      |> add_to_section("RÉACTIONS", by_kind[:reaction] || [])
      |> Enum.join("\n")

    base
    |> Map.merge(%{
      "id" => "sb#{k}",
      "index" => index,
      "name" => name,
      "page" => page,
      "text" => text,
      "variant_of" => base["id"],
      "variant_rule" => "#{name}. #{intro}"
    })
  end

  defp variant_additions(body) do
    flat = String.replace(body, "\n", " ")

    # Capacités en plus : annoncées (« avec les ajouts suivants ») ou simplement
    # décrites après la présentation de la variante (chevrotins farceurs).
    if flat =~ ~r/ajouts?\s+suivants?/iu or
         Enum.any?(tl(String.split(body, "\n")), &(&1 =~ @entry_start)) do
      {intro, entries} =
        body
        |> String.split("\n")
        |> Enum.chunk_while(
          [],
          fn line, acc ->
            if line =~ @entry_start and acc != [],
              do: {:cont, Enum.reverse(acc), [line]},
              else: {:cont, [line | acc]}
          end,
          fn acc -> {:cont, Enum.reverse(acc), []} end
        )
        |> Enum.split_while(fn [first | _] -> not (first =~ @entry_start) end)

      additions =
        for chunk <- entries do
          entry = Enum.join(chunk, " ")

          kind =
            cond do
              entry =~ ~r/action bonus/iu -> :bonus
              entry =~ ~r/^[^.]+\.\s*(?:Au prix d.une réaction|En réaction)/iu -> :reaction
              entry =~ ~r/^[^.]+\.\s*(?:Attaque|Corps à corps|À distance)/iu -> :action
              true -> :trait
            end

          {kind, entry}
        end

      intro = intro |> List.flatten() |> Enum.join(" ") |> String.replace(~r/\s*:\s*$/u, ".")
      {intro, additions}
    else
      {flat, []}
    end
  end

  # « Ils ne peuvent utiliser ni l'action d'aboiement ni les actions d'antre » :
  # la capacité (et ce qui la suit jusqu'à la suivante) et la section retirées.
  defp remove_forbidden(lines, flat) do
    forbidden =
      for [_, list] <- Regex.scan(@no_use, flat),
          part <- String.split(list, ~r/\s+(?:ni|ou)\s+/u),
          [_, word] <- [Regex.run(~r/(\p{L}+)\s*$/u, part)],
          do: normalize_name(word)

    Enum.reduce(forbidden, lines, fn word, lines ->
      if word in ["antre", "repaire"],
        do: drop_block(lines, &(&1 =~ ~r/^ACTIONS\s+(?:D.ANTRE|DE\s+REPAIRE)/u), @heading),
        else:
          drop_block(
            lines,
            &(&1 =~ @entry_start and String.starts_with?(normalize_name(&1), word)),
            @entry_start
          )
    end)
  end

  # Retire la ligne qui répond à `start?` et les suivantes, jusqu'au prochain
  # titre ou début de capacité.
  defp drop_block(lines, start?, _stop) do
    case Enum.find_index(lines, start?) do
      nil ->
        lines

      i ->
        {before, [_ | after_]} = Enum.split(lines, i)
        rest = Enum.drop_while(after_, &(not (&1 =~ @entry_start or &1 =~ @heading)))
        before ++ rest
    end
  end

  # Ajoute des capacités à la fin d'une section, créée après ACTIONS au besoin.
  defp add_to_section(lines, _title, []), do: lines

  defp add_to_section(lines, title, entries) do
    case Enum.find_index(lines, &(&1 == title)) do
      nil ->
        # Nouvelle section : après la section ACTIONS (avant la suivante).
        at =
          case Enum.find_index(lines, &(&1 == "ACTIONS")) do
            nil -> length(lines)
            a -> next_heading(lines, a)
          end

        List.insert_at(lines, at, [title | entries]) |> List.flatten()

      i ->
        List.insert_at(lines, next_heading(lines, i), entries) |> List.flatten()
    end
  end

  defp next_heading(lines, i) do
    lines
    |> Enum.drop(i + 1)
    |> Enum.find_index(&(&1 =~ @heading))
    |> case do
      nil -> length(lines)
      j -> i + 1 + j
    end
  end

  # Nom d'une carte d'ensemble dont l'OCR n'a pas lu le titre (dessiné dans
  # l'image) : le donjon dont elle est le plan ou qui la contient, sinon le
  # chapitre du livre ; avec sa page.
  defp overview_name(img, dungeons, outline, offset) do
    page = img["page"]

    used = Enum.find(dungeons, fn d -> Enum.any?(d["levels"], &(&1["map"] == img["key"])) end)

    around =
      Enum.find(dungeons, fn d ->
        case d["pages"] do
          [from, to] -> page >= from and page <= to
          _ -> false
        end
      end)

    chapter =
      outline
      |> Enum.filter(&(&1.page <= page))
      |> Enum.max_by(& &1.page, fn -> nil end)
      |> case do
        nil ->
          nil

        e ->
          e.title
          |> String.replace(~r/^(?:Chapitre|Appendice)\s+[\w]+\s*:\s*/u, "")
      end

    case (used && used["name"]) || (around && around["name"]) || chapter do
      nil -> nil
      name -> "#{name} (p. #{page - offset})"
    end
  end

  # Plan sur la page où un donjon finit et le suivant commence (Hypnos après
  # la Prison cubique) : rattaché aux deux. Le niveau sans aucun lieu qui
  # reprend le plan d'un niveau d'un autre donjon, qui lui en a, est retiré.
  defp drop_borrowed_levels(dungeons) do
    owned =
      for d <- dungeons,
          l <- d["levels"],
          l["map"] && (l["events"] || []) != [],
          into: MapSet.new(),
          do: {l["map"], d["name"]}

    Enum.map(dungeons, fn d ->
      levels =
        Enum.reject(d["levels"], fn l ->
          (l["events"] || []) == [] and l["map"] != nil and
            Enum.any?(owned, fn {map, name} -> map == l["map"] and name != d["name"] end)
        end)

      cond do
        levels == [] -> d
        length(levels) == length(d["levels"]) -> d
        # Un seul niveau restant : il porte le nom du donjon, sans « — niveau 1 ».
        length(levels) == 1 -> %{d | "levels" => [%{hd(levels) | "name" => d["name"]}]}
        true -> %{d | "levels" => levels}
      end
    end)
  end

  # --- Tables des objets ----------------------------------------------------------------
  #
  # Objet qui renvoie à une table (« Reportez-vous à la table ci-dessous »,
  # « ci-contre ») : la table dont le titre contient son nom (« OBJETS À CRÉER
  # AVEC LE MARTEAU DE PYTHOR », « EFFETS DE LA ROUE DE LA FORTUNE »), sur sa
  # page ou l'une des deux suivantes, devient une carte « tableau de référence ».

  defp item_tables(items, lines, n) do
    all = Enum.map(lines, &elem(&1, 0))

    {items, tables} =
      Enum.map_reduce(items, [], fn it, tables ->
        wanted = normalize_name(it["name"])

        heading =
          if it["text"] =~ ~r/\btable\b/iu do
            Enum.find(all, fn l ->
              l.page in it["page"]..(it["page"] + 2) and caps_heading?(l.text) and
                normalize_name(l.text) != wanted and
                String.contains?(" #{normalize_name(l.text)} ", " #{wanted} ")
            end)
          end

        rows = if heading, do: item_table_rows(all, heading), else: []

        if length(rows) >= 2 do
          id = "ti#{n + length(tables) + 1}"

          table = %{
            "id" => id,
            "name" => pretty(heading.text),
            "group" => pretty(it["name"]),
            "page" => heading.page,
            "text" => Enum.join(rows, "\n")
          }

          {Map.put(it, "tables", [id]), tables ++ [table]}
        else
          {it, tables}
        end
      end)

    {items, tables}
  end

  # Lignes de la table : sous son titre, jusqu'au titre suivant. Une ligne de
  # la table commence à chaque entrée de sa colonne « clé » (la colonne de
  # textes courts la plus remplie) ; les morceaux des autres colonnes à la
  # même hauteur ou plus bas s'y rattachent (« le Gygan » + son effet sur trois
  # lignes).
  defp item_table_rows(all, heading) do
    below = Enum.filter(all, &(&1.page == heading.page and &1.y > heading.y))

    stop =
      below
      |> Enum.filter(&caps_heading?(&1.text))
      |> Enum.map(& &1.y)
      |> Enum.min(fn -> :infinity end)

    cells =
      below
      |> Enum.filter(&(&1.y < stop))
      |> Enum.map(&%{&1 | text: String.trim(&1.text)})
      # Bruit d'OCR (« il », « À » lus à la place des numéros).
      |> Enum.reject(&(&1.text =~ ~r/^\D{0,2}$/u))

    columns =
      cells
      |> Enum.sort_by(& &1.x)
      |> Enum.chunk_while(
        [],
        fn c, acc ->
          case acc do
            [prev | _] when c.x - prev.x <= 30 -> {:cont, [c | acc]}
            [] -> {:cont, [c]}
            _ -> {:cont, acc, [c]}
          end
        end,
        fn
          [] -> {:cont, []}
          acc -> {:cont, acc, []}
        end
      )

    case columns do
      [] ->
        []

      _ ->
        key =
          columns
          |> Enum.filter(fn col -> Enum.all?(col, &(String.length(&1.text) <= 40)) end)
          |> case do
            [] -> hd(columns)
            short -> Enum.max_by(short, &length/1)
          end

        # En-tête : la première ligne de la table ; une entrée au-dessus de la
        # première clé (clé illisible) forme sa propre ligne.
        top = cells |> Enum.map(& &1.y) |> Enum.min()
        starts = key |> Enum.map(& &1.y) |> Enum.filter(&(&1 > top + 14)) |> Enum.sort()

        starts =
          case Enum.filter(cells, &(&1.y > top + 14 and (starts == [] or &1.y < hd(starts) - 8))) do
            [] -> starts
            early -> [early |> Enum.map(& &1.y) |> Enum.min() | starts]
          end

        header =
          cells
          |> Enum.filter(&(&1.y <= top + 14))
          |> Enum.sort_by(& &1.x)
          |> Enum.map_join(" | ", & &1.text)

        body =
          starts
          |> Enum.zip(tl(starts) ++ [:infinity])
          |> Enum.map(fn {from, to} ->
            cells
            |> Enum.filter(&(&1.y >= from - 8 and (to == :infinity or &1.y < to - 8)))
            |> Enum.group_by(fn c -> Enum.find_index(columns, &(c in &1)) end)
            |> Enum.sort_by(&elem(&1, 0))
            |> Enum.map_join(" | ", fn {_, parts} ->
              parts |> Enum.sort_by(& &1.y) |> Enum.map_join(" ", & &1.text)
            end)
            |> String.replace(~r/(\p{L})- (\p{Ll})/u, "\\1\\2")
          end)

        Enum.reject([header | body], &(&1 == ""))
    end
  end

  # --- Tableaux de référence ------------------------------------------------------------------
  #
  # Fiche qui renvoie à un tableau du livre (« cf. liste de sorts de domaine »
  # pour les empyréens) : chaque section du tableau (« DOMAINE DE LA GUERRE »)
  # devient une carte « tableau de référence », reconstruite ligne par ligne
  # d'après la position des morceaux lus par l'OCR (libellé et valeur séparés).

  @table_ref ~r/\bcf\.\s+((?:la |le |les )?(?:liste|table|tableau)(?: [\p{Ll}'’-]+){1,6})/u
  @table_generic ~w(liste table tableau sort sorts la le les de des du)

  defp add_tables(statblocks, lines) do
    {statblocks, tables} =
      Enum.map_reduce(statblocks, [], fn sb, tables ->
        refs =
          Regex.scan(@table_ref, String.replace(sb["text"], "\n", " "), capture: :all_but_first)
          |> List.flatten()
          |> Enum.uniq()

        Enum.reduce(refs, {sb, tables}, fn phrase, {sb, tables} ->
          keys =
            phrase |> normalize_name() |> String.split() |> Enum.reject(&(&1 in @table_generic))

          # Tableau déjà lu pour une autre fiche (jeune et ancien empyréen) : le même.
          {ids, tables} =
            lines
            |> table_sections(keys, sb, phrase, length(tables))
            |> Enum.reduce({[], tables}, fn t, {ids, tables} ->
              case Enum.find(tables, &(&1["name"] == t["name"] and &1["page"] == t["page"])) do
                nil -> {ids ++ [t["id"]], tables ++ [t]}
                same -> {ids ++ [same["id"]], tables}
              end
            end)

          {Map.update(sb, "tables", ids, &Enum.uniq(&1 ++ ids)), tables}
        end)
      end)

    {statblocks, tables}
  end

  # Sections du tableau : titres en capitales qui contiennent le mot clé
  # (« DOMAINE »), sur les pages qui précèdent la fiche.
  defp table_sections(_lines, [], _sb, _phrase, _n), do: []

  defp table_sections(lines, keys, sb, phrase, n) do
    window =
      for {l, i} <- lines, l.page >= sb["page"] - 4, l.page <= sb["page"], i < sb["index"], do: l

    heading? = fn l ->
      t = String.trim(l.text)

      String.length(t) >= 6 and String.length(t) <= 50 and String.upcase(t) == t and
        t =~ ~r/\p{Lu}{3}/u
    end

    sections =
      for l <- window,
          heading?.(l),
          words = String.split(normalize_name(l.text)),
          Enum.any?(keys, &(&1 in words)),
          do: l

    # Le titre général (« DOMAINES DIVINS ») sert de sous-titre ; seules les
    # sections qui ont des lignes deviennent des cartes.
    group =
      case sections do
        [first | _] -> pretty(first.text)
        [] -> nil
      end

    sections
    |> Enum.map(fn h -> {h, table_rows(window, h, heading?)} end)
    |> Enum.filter(fn {_, rows} -> length(rows) >= 2 end)
    |> Enum.with_index(n + 1)
    |> Enum.map(fn {{h, rows}, k} ->
      %{
        "id" => "tb#{k}",
        "name" => pretty(h.text),
        "group" => group,
        "page" => h.page,
        "ref" => phrase,
        "text" => Enum.join(rows, "\n")
      }
    end)
  end

  # Lignes d'une section : celles de sa colonne, sous le titre et jusqu'au
  # titre suivant ; les morceaux à la même hauteur forment une ligne
  # (« Sorts de niveau 1 » + « : balisage, injonction »).
  defp table_rows(window, h, heading?) do
    column = Enum.filter(window, &(&1.page == h.page and &1.x >= h.x - 40 and &1.x < h.x + 650))

    stop =
      column
      |> Enum.filter(&(&1.y > h.y and heading?.(&1)))
      |> Enum.map(& &1.y)
      |> Enum.min(fn -> :infinity end)

    column
    |> Enum.filter(&(&1.y > h.y and &1.y < stop and not heading?.(&1)))
    |> Enum.map(&%{&1 | text: clean_cell(&1.text)})
    |> Enum.reject(&(&1.text == ""))
    |> Enum.sort_by(& &1.y)
    |> Enum.chunk_while(
      [],
      fn l, acc ->
        case acc do
          [prev | _] when abs(l.y - prev.y) <= 14 -> {:cont, [l | acc]}
          [] -> {:cont, [l]}
          _ -> {:cont, Enum.reverse(acc), [l]}
        end
      end,
      fn
        [] -> {:cont, []}
        acc -> {:cont, Enum.reverse(acc), []}
      end
    )
    |> Enum.map(fn parts ->
      parts
      |> Enum.sort_by(&{if(&1.text =~ ~r/^\p{Lu}/u, do: 0, else: 1), &1.x})
      |> Enum.map_join(" ", & &1.text)
    end)
    # Ligne coupée (« liberté de mouvement ») : suite de la précédente.
    |> Enum.reduce([], fn row, acc ->
      case acc do
        [prev | rest] when row != "" ->
          if(row =~ ~r/^\p{Ll}/u, do: ["#{prev} #{row}" | rest], else: [row | acc])

        _ ->
          [row | acc]
      end
    end)
    |> Enum.reverse()
    |> Enum.map(fn row ->
      row
      |> String.replace(~r/\s*:\s*(?::\s*)?/u, " : ")
      |> String.replace(~r/['’]{2,}/u, "'")
      |> String.replace(~r/^Sorts de niveau\s+(\d)\s*(?::\s*)?/iu, "Niveau \\1 : ")
      |> String.replace(~r/\s+/u, " ")
      |> String.trim()
    end)
    |> Enum.reject(&(&1 == ""))
  end

  # Puces et bruit d'OCR (« + », « 0 », « L2 ») retirés d'un morceau de ligne.
  defp clean_cell(text) do
    text
    |> String.replace(~r/^[+•*·]\s*/u, "")
    |> String.trim()
    |> then(fn t -> if t =~ ~r/^(?:\p{L}?\d{1,2}|\p{L})$/u, do: "", else: t end)
  end

  # --- Notes sur les personnages ----------------------------------------------------------------
  #
  # Ce que le livre dit d'un PNJ, page par page : sa présentation (un paragraphe
  # qui s'ouvre sur son nom, gardé entier) et les phrases qui le citent. Pour le
  # MJ, à l'édition de la carte : jamais imprimé.

  @max_notes 20
  @max_paragraph 1500
  @sentence_split ~r/(?<=[.!?…»])\s+(?=[«\p{Lu}])/u

  defp character_notes(lines, levels, statblocks, dungeons, caps) do
    in_blocks =
      for sb <- statblocks, i <- sb["line_indexes"] || [], into: MapSet.new(), do: i

    # Phrases découpées et normalisées une fois pour toutes : chaque
    # personnage parcourt ensuite tout le livre.
    paragraphs =
      for {page, text, box} <- note_paragraphs(lines, levels, in_blocks) do
        sentences =
          for s <- String.split(text, @sentence_split, trim: true),
              do: {s, " " <> normalize_name(s) <> " "}

        {page, text, box, sentences, Enum.map_join(sentences, " ", &elem(&1, 1))}
      end

    characters =
      for sb <- statblocks, sb["kind"] == "npc" or sb["character"] not in [nil, []] do
        case sb["character"] do
          [_ | _] = words -> {sb["id"], {:words, words}}
          _ -> {sb["id"], name_matcher(character_core(sb["name"]), caps)}
        end
      end

    named =
      for d <- dungeons,
          l <- d["levels"],
          c <- l["creatures"] || [],
          named = c["named"],
          is_binary(named) and named != "" do
        {"named:" <> normalize_name(named), name_matcher(named, caps)}
      end

    (characters ++ named)
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.map(fn {key, matcher} -> {key, notes_for(paragraphs, matcher)} end)
    |> Enum.reject(fn {_, notes} -> notes == [] end)
    |> Map.new()
  end

  # Nom propre (« Braeca ») : ses mots ; sinon l'expression entière (« roi
  # troglodyte »), avec sa majuscule si elle tient en un mot (« Scorpion »,
  # pas chaque scorpion du livre).
  defp name_matcher(named, caps) do
    case proper_words(named, caps) do
      [] ->
        case String.split(named, ~r/\s+/u, trim: true) do
          [one] -> {:capitalized, one |> String.downcase() |> String.capitalize()}
          _ -> {:phrase, normalize_name(named)}
        end

      words ->
        {:words, words}
    end
  end

  # Phrase `{texte, forme normalisée entourée d'espaces}`.
  defp mentions?({_, norm}, {:words, words}),
    do: Enum.any?(words, &String.contains?(norm, " #{&1} "))

  defp mentions?({_, norm}, {:phrase, phrase}), do: String.contains?(norm, " #{phrase} ")

  defp mentions?({sentence, _}, {:capitalized, word}),
    do: Regex.match?(~r/(?<![\p{L}])#{Regex.escape(word)}(?![\p{L}])/u, sentence)

  # Condition nécessaire de `mentions?/2` sur une phrase du paragraphe.
  defp may_mention?(norm, {:words, words}), do: Enum.any?(words, &String.contains?(norm, &1))
  defp may_mention?(norm, {:phrase, phrase}), do: String.contains?(norm, phrase)

  defp may_mention?(norm, {:capitalized, word}),
    do: String.contains?(norm, normalize_name(word))

  # Paragraphes du texte courant (hors titres et fiches), avec leur page : une
  # nouvelle page, une autre colonne ou un blanc vertical en commencent un.
  defp note_paragraphs(lines, levels, skip) do
    lines
    |> Enum.reject(fn {l, i} -> i in skip or levels[i] in [1, 2, 3] or l.text == "" end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.chunk_while(
      [],
      fn l, acc ->
        case acc do
          [prev | _] ->
            if l.page != prev.page or abs(l.x - prev.x) > 80 or
                 l.y - prev.y > 1.8 * max(prev.h, 1) or l.y < prev.y,
               do: {:cont, Enum.reverse(acc), [l]},
               else: {:cont, [l | acc]}

          [] ->
            {:cont, [l]}
        end
      end,
      fn
        [] -> {:cont, []}
        acc -> {:cont, Enum.reverse(acc), []}
      end
    )
    |> Enum.map(fn [first | _] = ls ->
      text =
        ls
        |> Enum.map(& &1.text)
        |> join_block()
        |> String.replace(~r/\s*\n\s*/u, " ")
        |> String.trim()

      last = List.last(ls)

      right =
        ls |> Enum.map(&Map.get(&1, :x1)) |> Enum.reject(&is_nil/1) |> Enum.max(fn -> nil end)

      # Cadre du paragraphe sur la page (unités de l'extraction), pour le
      # montrer surligné dans le livre.
      box = %{
        "x" => ls |> Enum.map(& &1.x) |> Enum.min(),
        "y" => first.y,
        "x1" => right,
        "y1" => last.y + last.h
      }

      {first.page, text, box}
    end)
  end

  defp notes_for(paragraphs, matcher) do
    paragraphs
    # Filtre rapide sur le paragraphe entier avant de chercher phrase par phrase.
    |> Enum.filter(fn {_, _, _, _, norm} -> may_mention?(norm, matcher) end)
    |> Enum.flat_map(fn {page, text, box, sentences, _} ->
      hits = for {s, i} <- Enum.with_index(sentences), mentions?(s, matcher), do: i
      sentences = Enum.map(sentences, &elem(&1, 0))

      cond do
        hits == [] ->
          []

        # Présentation : le paragraphe s'ouvre sur son nom.
        hd(hits) == 0 and String.length(text) <= @max_paragraph ->
          [%{"page" => page, "text" => text, "box" => box}]

        true ->
          [%{"page" => page, "text" => join_hits(sentences, hits), "box" => box}]
      end
    end)
    |> Enum.uniq_by(& &1["text"])
    |> Enum.take(@max_notes)
  end

  # Phrases qui citent le personnage, « … » entre deux passages disjoints.
  defp join_hits(sentences, hits) do
    hits
    |> Enum.chunk_while(
      [],
      fn i, acc ->
        case acc do
          [prev | _] when i == prev + 1 -> {:cont, [i | acc]}
          [] -> {:cont, [i]}
          _ -> {:cont, Enum.reverse(acc), [i]}
        end
      end,
      fn
        [] -> {:cont, []}
        acc -> {:cont, Enum.reverse(acc), []}
      end
    )
    |> Enum.map_join(" … ", fn run -> Enum.map_join(run, " ", &Enum.at(sentences, &1)) end)
  end

  # --- Annexes du livre -----------------------------------------------------------------------
  #
  # « APPENDICE D : DRAMATIS PERSONAE » : fiches des PNJ ; « APPENDICE E : MONSTRES »
  # (ou bestiaire) : fiches des monstres. Ces fiches sont celles du livre, à
  # prendre avant les versions génériques.
  defp classify_by_appendix(statblocks, lines, levels) do
    heads = for {l, i} <- lines, levels[i] in [1, 2], do: {i, l}
    start = fn re -> Enum.find_value(heads, fn {i, l} -> l.text =~ re && i end) end

    npc_from = start.(~r/DRAMATIS/u)
    monster_from = start.(~r/^(APPENDICE\s+\p{Lu}\s*:?\s*)?(MONSTRES|BESTIAIRE)\b/u)

    next_appendix = fn from ->
      from &&
        Enum.find_value(heads, fn {i, l} ->
          (i > from and l.page > elem(Enum.at(lines, from), 0).page and
             l.text =~ ~r/^APPENDICE\b/u) && i
        end)
    end

    ranges = [
      {npc_from, monster_from || next_appendix.(npc_from), "npc"},
      {monster_from, next_appendix.(monster_from), "monster"}
    ]

    Enum.map(statblocks, fn sb ->
      case Enum.find(ranges, fn {from, to, _} ->
             from && sb["index"] > from && sb["index"] < (to || length(lines))
           end) do
        nil -> sb
        {_, _, kind} -> sb |> Map.put("kind", kind) |> Map.put("book", true)
      end
    end)
  end

  # --- Personnages du livre -----------------------------------------------------------------
  #
  # Les personnages nommés du livre (« Commandant Gaius », « Pythor, dieu des
  # batailles », « Stéros le jancan ») ont leur fiche en annexe, mais le texte les
  # cite par leur seul nom, souvent dans une phrase : « un soldat en armure lourde
  # dénommé Gaius (voir annexe B) », « le roi Pythor », « l'artisan s'appelle
  # Stéros ». On relie ces mentions à la fiche du personnage.

  @titles ~w(roi reine commandant commandante capitaine seigneur dame sire général générale
             prince princesse duc duchesse baron baronne chef maître maîtresse dieu déesse
             lord lady oncle tante père mère frère sœur)
  @naming ~r/^.*?\b(?:dénommée?|nommée?|appelée?|surnommée?|s['’]appelle|du nom d['’e]\s*)\s*(?=\p{Lu})/iu

  # Mot écrit avec une majuscule là où il n'ouvre pas une phrase : compte par mot
  # normalisé des emplois en majuscule et en minuscule dans tout le livre.
  defp capitalization(lines) do
    Enum.reduce(lines, %{}, fn {l, _}, acc ->
      ~r/(?<=[\p{L}\d,;’'»)]\s)(\p{L}[\p{L}’'-]*)/u
      |> Regex.scan(l.text, capture: :all_but_first)
      |> Enum.reduce(acc, fn [w], acc ->
        # « l'Ultros », « d'Estoria » : le mot après l'élision.
        w = String.replace(w, ~r/^[ldjmnstcqu]{1,2}['’](?=\p{L})/iu, "")
        cap? = w =~ ~r/^\p{Lu}/u

        Map.update(acc, normalize_name(w), {b2i(cap?), b2i(!cap?)}, fn {c, m} ->
          {c + b2i(cap?), m + b2i(!cap?)}
        end)
      end)
    end)
  end

  defp b2i(true), do: 1
  defp b2i(false), do: 0

  # Nom coupé par l'OCR (« Luth éria ») : recollé quand le mot entier est un
  # nom propre du livre et que l'un de ses morceaux n'y apparaît (presque) pas.
  defp rejoin_names(statblocks, caps) do
    seen? = fn w ->
      {c, l} = Map.get(caps, normalize_name(w), {0, 0})
      c + l >= 3
    end

    Enum.map(statblocks, fn sb ->
      words = String.split(sb["name"], ~r/\s+/u, trim: true)
      name = words |> rejoin_pairs(seen?, caps) |> Enum.join(" ")

      # Le titre du bloc aussi (« LUTH ÉRIA » → « LUTHÉRIA »).
      [title | rest] = String.split(sb["text"], "\n")

      title =
        title |> String.split(~r/\s+/u, trim: true) |> rejoin_pairs(seen?, caps) |> Enum.join(" ")

      %{sb | "name" => name, "text" => Enum.join([title | rest], "\n")}
    end)
  end

  defp rejoin_pairs([a, b | rest], seen?, caps) do
    # « LUTH ÉRIA » (nom propre), « BLE MMYE » (nom commun du livre).
    {cap, low} = Map.get(caps, normalize_name(a <> b), {0, 0})

    if cap + low >= 3 and not (seen?.(a) and seen?.(b)),
      do: rejoin_pairs([a <> b | rest], seen?, caps),
      else: [a | rejoin_pairs([b | rest], seen?, caps)]
  end

  defp rejoin_pairs(words, _, _), do: words

  # Un bloc dont le nom porte un nom propre (« Gaius », « Pythor ») est celui d'un
  # personnage du livre : un PNJ, même quand c'est un dieu ou un géant.
  defp mark_characters(statblocks, caps) do
    Enum.map(statblocks, fn sb ->
      case proper_words(sb["name"], caps) do
        [] -> sb
        words -> sb |> Map.put("character", words) |> Map.put("kind", "npc")
      end
    end)
  end

  # Le nom doit commencer par un nom propre : « Bras de Kentimane » est une
  # créature, pas le personnage Kentimane.
  defp proper_words(name, caps) do
    proper? = fn w ->
      {cap, low} = Map.get(caps, w, {0, 0})
      String.length(w) >= 3 and not title?(w) and cap >= 2 and low * 5 <= cap
    end

    words =
      name
      |> character_core()
      |> String.split(~r/\s+/u, trim: true)
      |> Enum.map(&normalize_name/1)

    case words do
      [first | _] -> if proper?.(first), do: Enum.filter(words, proper?), else: []
      [] -> []
    end
  end

  # « Pythor, dieu des batailles » → « Pythor » ; « Stéros le jancan » → « Stéros » ;
  # « Commandant gaius » → « gaius ».
  defp character_core(name) do
    name
    |> String.split(",", parts: 2)
    |> hd()
    |> String.split(~r/\s+(?:le|la|les|l['’])\s*(?=\p{L})/iu, parts: 2)
    |> hd()
    |> String.split(~r/\s+/u, trim: true)
    |> Enum.drop_while(&title?(normalize_name(&1)))
    |> Enum.join(" ")
  end

  defp title?(word), do: word in Enum.map(@titles, &normalize_name/1)

  @shape_suffix ~r/\s+m[ée]tamorphos[ée]e?s?$/iu

  # Profils entre parenthèses sans fiche de ce nom (« Aketa (marchand
  # tieffeline NB) », « Karpathos (vampire combattant NM) ») : la fiche la plus
  # proche. Seulement pour ces profils : « deux marchands » dans le texte ne
  # sont pas des roturiers à placer.
  @profile_aliases %{
    "marchand" => "Roturier",
    "vampire combattant" => "Vampire"
  }

  defp profile_aliases, do: Map.new(@profile_aliases, fn {k, v} -> {normalize_name(k), v} end)

  defp character_index(statblocks) do
    # Premier bloc d'un nom gardé (le personnage précède ses variantes).
    for sb <- Enum.reverse(statblocks), w <- sb["character"] || [], into: %{}, do: {w, sb}
  end

  # Mention d'un personnage du livre : rattachée à sa fiche, sous son nom.
  # « armure lourde dénommé Gaius » → Commandant Gaius ; « roi Pythor » → Pythor.
  defp resolve_mention(%{"name" => name} = mention, by_name) do
    characters = Map.get(by_name, :characters, %{})

    cond do
      Map.has_key?(by_name, normalize_name(name)) ->
        mention

      # Fiche du livre sous un nom générique ou au féminin (« empyréen » →
      # « Ancien empyréen », « jeune empyréenne » → « Jeune empyréen »).
      entry = book_entry(name, by_name) ->
        %{mention | "name" => entry.name} |> Map.put("statblock", entry.statblock)

      sb = mentioned_character(name, characters) ->
        %{mention | "name" => sb["name"], "count" => 1} |> Map.put("statblock", sb["id"])

      name =~ @naming ->
        %{mention | "name" => String.replace(name, @naming, ""), "count" => 1}

      # Race après le nom (« vétéran demi-elfe », « marchand tieffeline ») :
      # la fiche générique.
      name =~ @race_suffix ->
        resolve_mention(%{mention | "name" => String.replace(name, @race_suffix, "")}, by_name)

      # « dragon d'or adulte métamorphosé » (Hélios) : la créature elle-même.
      name =~ @shape_suffix ->
        resolve_mention(%{mention | "name" => String.replace(name, @shape_suffix, "")}, by_name)

      sheet = Map.get(profile_aliases(), normalize_name(name)) ->
        %{mention | "name" => sheet}

      true ->
        mention
    end
  end

  # Fiche d'une mention : celle du livre telle quelle ou au masculin ; sinon,
  # sans la race qui suit le nom (« capitaine demi-orc », « maître d'armes
  # elfe »), la fiche connue (livre ou AideDD) ; sinon la seule fiche du livre
  # aux mêmes mots, dans un autre ordre ou avec un mot de plus (« satyre
  # ménestrel » → « Ménestrel satyre », « capitaine » → « Soldat, capitaine »).
  defp book_entry(name, by_name) do
    known = Map.get(by_name, :known, %{})
    words = String.split(normalize_name(name))
    masculine = Enum.map(words, &masculine_word/1)
    bare = strip_race(masculine)

    book = fn w ->
      entry = known[w]
      entry && entry.statblock && entry
    end

    # Peuple + profil (« sirène noble », « mage sirène ») : le profil, s'il a
    # une fiche.
    profile = strip_people(bare)

    cond do
      entry = book.(words) || book.(masculine) -> entry
      Map.has_key?(known, words) or Map.has_key?(known, masculine) -> nil
      bare != masculine and Map.has_key?(known, bare) -> known[bare]
      profile != bare and Map.has_key?(known, profile) -> known[profile]
      true -> unordered_book_entry(known, bare)
    end
  end

  @peoples ~w(sirene centaure triton minotaure gygan satyre)

  defp strip_people([first, second]) do
    cond do
      first in @peoples -> [second]
      second in @peoples -> [first]
      true -> [first, second]
    end
  end

  defp strip_people(words), do: words

  @races ~w(humain humaine elfe nain naine halfelin halfeline gnome
            tieffelin tieffeline drakeide goliath aasimar genasi)

  defp strip_race([_] = words), do: words

  defp strip_race(words) do
    case Enum.take(words, -2) do
      ["demi", w] when w in ["orc", "orque", "elfe"] and length(words) > 2 ->
        strip_race(Enum.drop(words, -2))

      [_, last] when last in @races ->
        strip_race(Enum.drop(words, -1))

      _ ->
        words
    end
  end

  defp unordered_book_entry(_known, []), do: nil

  defp unordered_book_entry(known, words) do
    set = MapSet.new(words)

    known
    |> Enum.filter(fn {k, e} ->
      e.statblock != nil and (length(k) - length(words)) in 0..1 and
        MapSet.subset?(set, MapSet.new(k))
    end)
    |> Enum.uniq_by(fn {_, e} -> e.statblock end)
    |> case do
      [{_, entry}] -> entry
      _ -> nil
    end
  end

  # Dernier nom propre de la phrase (pas son premier mot) que l'appendice
  # présente : `{nom, profil}`.
  defp appendix_character(text, by_name) do
    profiles = Map.get(by_name, :appendix_profiles, %{})
    sentence = text |> String.split(~r/[.!?]\s/u) |> List.last()

    ~r/(?<=\s)(\p{Lu}\p{Ll}[\p{L}'’-]*)/u
    |> Regex.scan(sentence, capture: :all_but_first)
    |> List.flatten()
    |> Enum.reverse()
    |> Enum.find_value(fn word ->
      if profile = profiles[normalize_name(word)], do: {word, profile}
    end)
  end

  # Titres de l'appendice « NESSA LA CENTAURE », « PHOLON LE CENTAURE » des
  # personnages sans fiche (Stéros le jancan a la sienne) :
  # %{nom normalisé => créature connue}.
  @appendix_title ~r/^(\p{Lu}[\p{Lu}'’-]+)\s+L(?:E|A|['’])\s*(\p{Lu}[\p{Lu}\s'’-]+)$/u

  defp appendix_profiles(lines, known, characters) do
    for {l, _} <- lines,
        [_, who, what] <- [Regex.run(@appendix_title, String.trim(l.text))],
        not Map.has_key?(characters, normalize_name(who)),
        %{name: name} <- [known[String.split(normalize_name(what))]],
        into: %{},
        do: {normalize_name(who), name}
  end

  defp appositive(before, by_name) do
    with [_, word] <-
           Regex.run(~r/(\p{Lu}[\p{L}'’-]+),\s*(?:(?:le|la|les|l['’])\s*)?$/u, before),
         %{} <- Map.get(by_name, :characters, %{})[normalize_name(word)] do
      word
    else
      _ -> nil
    end
  end

  # Nom propre de la mention qui est celui d'un personnage, sauf en complément
  # (« l'Ordre de Sydon » n'est pas Sydon).
  defp mentioned_character(name, characters) do
    ~r/(?:^|(\S+)\s+)(\p{Lu}[\p{L}’'-]*)/u
    |> Regex.scan(name)
    |> Enum.find_value(fn
      [_, before, word] ->
        if normalize_name(before) not in ["de", "d", "du", "des"],
          do: characters[normalize_name(word)]

      [_, word] ->
        characters[normalize_name(word)]
    end)
  end

  # --- Événements (lieux numérotés des plans) ------------------------------------------------
  #
  # Chaque lieu (« O1. Geysers bouillonnants », marqueur 1 du plan de la zone O)
  # devient un événement : son texte jusqu'au lieu suivant ou au prochain titre
  # plus important, découpé en paragraphes (intertitres « Sbires d'Héléka »,
  # entrées « Trésor. … »).

  @event_max 3900

  defp location_events(_lines, _levels, [], _to), do: []

  defp location_events(lines, levels, locations, to) do
    arr = List.to_tuple(lines)
    locs = Enum.sort_by(locations, & &1.index)
    next_index = locs |> Enum.drop(1) |> Enum.map(& &1.index) |> Kernel.++([to + 1])

    events =
      for {loc, stop} <- Enum.zip(locs, next_index) do
        own = levels[loc.index] || 3

        body =
          (loc.index + 1)..min(stop - 1, tuple_size(arr) - 1)//1
          |> Enum.map(&elem(arr, &1))
          |> drop_map_legends()
          |> Enum.take_while(fn {l, i} ->
            levels[i] == nil or levels[i] >= own or not heading_line?(l.text)
          end)

        %{
          "code" => loc.code,
          "name" => loc.name,
          "marker" => String.replace(loc.code, ~r/^\D+/, ""),
          "text" => body |> event_paragraphs(levels) |> String.slice(0, @event_max)
        }
      end

    repair_codes(events)
  end

  @doc """
  Code mal lu au milieu d'une suite : « A10, A1, A12 » → A11 (l'OCR perd un
  chiffre ; « A3 » entre A12 et A14 → A13). Le reste est laissé tel quel.
  """
  def repair_codes(events) do
    parsed = Enum.map(events, &split_code(&1["code"]))
    prevs = [nil | Enum.drop(parsed, -1)]
    nexts = Enum.drop(parsed, 1) ++ [nil]

    for {ev, {cur, {prev, next}}} <- Enum.zip(events, Enum.zip(parsed, Enum.zip(prevs, nexts))) do
      with {p, n} <- cur,
           {^p, k} <- prev,
           {^p, m} <- next,
           true <- m == k + 2 and n != k + 1,
           true <- String.contains?(Integer.to_string(k + 1), Integer.to_string(n)) do
        %{ev | "code" => "#{p}#{k + 1}", "marker" => Integer.to_string(k + 1)}
      else
        _ -> ev
      end
    end
  end

  # « A11. Temple de l'épée » : le nom d'un lieu, avec le même code réparé que
  # son événement, sans quoi ses créatures ne le retrouvent pas.
  defp place_labels(locations) do
    places = sorted_places(locations)

    places
    |> Enum.map(&%{"code" => &1.code, "marker" => nil})
    |> repair_codes()
    |> Enum.zip_with(places, fn repaired, loc -> "#{repaired["code"]}. #{loc.name}" end)
  end

  defp sorted_places(locations), do: Enum.sort_by(locations, & &1.index)

  defp split_code(code) do
    case Regex.run(~r/^(\D*)(\d+)$/u, code || "") do
      [_, p, n] -> {p, String.to_integer(n)}
      _ -> nil
    end
  end

  # Légende imprimée sur le plan, lue au milieu du texte : « TEMPLE DE / L'ORACLE /
  # 1 carré = 1,5 m / Grotte du temple / (Zone O) » : lignes courtes autour de l'échelle.
  defp drop_map_legends(body) do
    arr = List.to_tuple(body)

    scales =
      for {{l, _}, k} <- Enum.with_index(body),
          l.text =~ ~r/^\s*\d+\s*(carré|case)s?\s*=/iu,
          do: k

    legend =
      for k <- scales,
          j <- (k - 3)..(k + 2)//1,
          j >= 0 and j < tuple_size(arr),
          {l, _} = elem(arr, j),
          t = String.trim(l.text),
          String.length(t) <= 30 and not String.ends_with?(t, [".", ",", ";"]),
          into: MapSet.new(),
          do: j

    for {line, k} <- Enum.with_index(body), k not in legend, do: line
  end

  defp event_paragraphs(body, levels) do
    body
    |> Enum.chunk_while(
      [],
      fn {l, i}, acc ->
        cond do
          levels[i] != nil and heading_line?(l.text) ->
            {:cont, Enum.reverse(acc), [{:heading, pretty(String.trim(l.text))}]}

          match?([{:heading, _}], acc) ->
            {:cont, Enum.reverse(acc), [l.text]}

          acc != [] and l.text =~ ~r/^\p{Lu}[\p{L}'’ ]{2,40}\.\s/u and
              hd_text(acc) =~ ~r/[.!?»:]\s*$/u ->
            {:cont, Enum.reverse(acc), [l.text]}

          true ->
            {:cont, [l.text | acc]}
        end
      end,
      fn acc -> {:cont, Enum.reverse(acc), []} end
    )
    |> Enum.reject(&(&1 == []))
    |> Enum.map(fn
      [{:heading, h}] -> h
      texts -> join_lines(texts)
    end)
    |> Enum.join("\n")
  end

  defp hd_text([{:heading, h} | _]), do: h
  defp hd_text([t | _]), do: t

  # Un chapitre qui s'ouvre sous un grand titre au milieu d'une page : la colonne
  # voisine, au-dessus du titre, termine encore le chapitre précédent. Un titre de
  # la colonne de gauche ne coupe que la sienne : le haut de la colonne de droite
  # est sa suite (« E1. Amphithéâtre public », à côté de « RENCONTRES ALÉATOIRES »).
  defp below_title([{start, i} | rest] = section_lines, levels) do
    if levels[i] == 1 and start.x > 260 do
      [
        {start, i}
        | Enum.reject(rest, fn {l, _} -> l.page == start.page and l.y < start.y - 5 end)
      ]
    else
      section_lines
    end
  end

  defp below_title([], _levels), do: []

  # --- Objets cités dans les lieux --------------------------------------------------------
  #
  # « une cuirasse en mithral, une épée courte en adamantium » (F8), « un bandeau
  # d'intelligence » (F9), « un xiphos en mithral +1 » (F19) : objets de l'annexe
  # du livre cités par leur nom, objets magiques d'AideDD (index 2024) cités par
  # leur nom, armes et armures de mithral, d'adamantium ou +1, +2, +3.

  @armor_words ~w(armure cuirasse broigne harnois cotte clibanion brigandine plastron bouclier)
  @weapon_words ~w(epee lance trident javeline hache xiphos dague marteau masse arc fleche
                   cimeterre rapiere fleau pique hallebarde glaive coutille kopis)

  @doc false
  def item_patterns_for_test(items, aidedd_names), do: item_patterns(items, aidedd_names)

  defp item_patterns(items, aidedd_names) do
    book =
      for it <- items, words = item_words(it["name"]), words != [] do
        {item_regex(words), %{"name" => it["name"], "item" => it["id"]}}
      end

    aidedd =
      for n <- aidedd_names,
          words = item_words(n),
          length(words) >= 2,
          not String.contains?(n, "+"),
          do: {item_regex(words), %{"name" => n, "aidedd" => n}}

    %{book: book, aidedd: aidedd, known: MapSet.new(aidedd_names, &item_key/1)}
  end

  defp item_words(name), do: name |> item_text() |> String.split()
  defp item_key(name), do: name |> item_text() |> String.trim()

  defp item_text(text) do
    text
    |> to_string()
    |> String.downcase()
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.replace(~r/[^a-z0-9+]+/, " ")
  end

  # Chaque mot accepte son pluriel (« javelines »).
  defp item_regex(words) do
    body = Enum.map_join(words, " ", &(Regex.escape(&1) <> "(?:s|x)?"))
    Regex.compile!("(?<![a-z0-9+])" <> body <> "(?![a-z0-9])")
  end

  @doc false
  def items_in(text, %{book: book, aidedd: aidedd, known: known}) do
    norm = item_text(text)
    gear = Enum.join(@armor_words ++ @weapon_words, "|")

    hits = fn re, entry_fun, acc ->
      re
      |> Regex.scan(norm, return: :index)
      |> Enum.reduce(acc, fn [{s, l} | groups], acc ->
        overlaps? = Enum.any?(acc, fn {s2, l2, _} -> s < s2 + l2 and s2 < s + l end)

        parts =
          Enum.map(groups, fn {gs, gl} -> if gs < 0, do: "", else: binary_part(norm, gs, gl) end)

        case not overlaps? && entry_fun.(binary_part(norm, s, l), parts) do
          %{} = entry -> [{s, l, entry} | acc]
          _ -> acc
        end
      end)
    end

    material = fn _, [kind, metal] ->
      armor? = kind in @armor_words

      name =
        case {armor?, metal} do
          {true, "mithral"} -> "Armure de mithral"
          {true, "adamantium"} -> "Armure en adamantium"
          {false, "adamantium"} -> "Arme en adamantium"
          _ -> nil
        end

      if name && MapSet.member?(known, item_key(name)), do: %{"name" => name, "aidedd" => name}
    end

    bonus = fn _, [kind] ->
      name = if kind in @armor_words, do: "Armure +1, +2 ou +3", else: "Arme +1, +2 ou +3"
      if MapSet.member?(known, item_key(name)), do: %{"name" => name, "aidedd" => name}
    end

    acc =
      Enum.reduce(book ++ aidedd, [], fn {re, entry}, acc ->
        hits.(re, fn _, _ -> entry end, acc)
      end)

    acc =
      hits.(
        ~r/(?<![a-z0-9])(#{gear})(?:s|x)?(?: [a-z]+){0,2} (?:en|de|d) (mithral|adamantium)(?![a-z])/,
        material,
        acc
      )

    acc = hits.(~r/(?<![a-z0-9])(#{gear})(?:s|x)?(?: [a-z]+){0,3} \+[123](?![0-9])/, bonus, acc)

    acc |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 2)) |> Enum.uniq()
  end

  defp level_items(lines, section, by_name) do
    case by_name[:item_patterns] do
      nil ->
        []

      patterns ->
        for {loc, text, marks} <-
              location_texts(
                lines,
                section,
                Map.get(by_name, :levels, %{}),
                Map.get(by_name, :stop_titles, MapSet.new())
              ),
            entry <- items_in(text, patterns) do
          page =
            case marks do
              [{_, p} | _] -> p
              _ -> nil
            end

          Map.merge(entry, %{"location" => loc, "page" => page})
        end
        |> Enum.group_by(&(&1["item"] || &1["aidedd"]))
        |> Enum.map(fn {_, [first | _] = all} ->
          locs = all |> Enum.map(& &1["location"]) |> Enum.reject(&is_nil/1) |> Enum.uniq()

          first
          |> Map.put("location", locs |> Enum.join(" ; ") |> blank_to_nil())
          |> Map.put(
            "page",
            all |> Enum.map(& &1["page"]) |> Enum.reject(&is_nil/1) |> Enum.min(fn -> nil end)
          )
        end)
        |> Enum.sort_by(& &1["name"])
    end
  end

  defp location_texts(lines, section, levels, stops) do
    arr = List.to_tuple(lines)

    # Titre du donjon suivant, même coupé sur deux lignes (« LE TEMPLE » /
    # « MOUSSU ») s'il ouvre un paragraphe ; une légende de plan (« LES MINES DE »
    # / « MITHRAL ») n'en ouvre pas.
    opener? = fn l, i ->
      key = normalize_name(l.text)

      section_opener?(l, levels[i]) and
        (key in stops or
           (length(String.split(key)) >= 2 and
              Enum.any?(stops, &String.starts_with?(&1, key <> " ")) and
              i + 1 < tuple_size(arr) and
              String.length(elem(elem(arr, i + 1), 0).text) >= 30))
    end

    # Ses lieux d'abord : le titre peut être lu après les premiers (légende du
    # plan du royaume Englouti, après L1 à L5).
    from = Enum.min([section.from | Enum.map(section.locations, & &1.index)])

    section_lines =
      Enum.slice(lines, from..section.to//1)
      |> below_title(levels)
      |> above_first(opener?)

    labels = Map.new(Enum.zip(sorted_places(section.locations), place_labels(section.locations)))

    # {lieu, texte, [{position dans le texte, page du PDF}]} : la page de chaque
    # ligne, pour situer une mention.
    {acc, current, buf} =
      Enum.reduce(section_lines, {[], nil, []}, fn {l, i}, {acc, cur, buf} ->
        case Enum.find(section.locations, &(&1.index == i)) do
          nil ->
            cond do
              cur == :skip -> {acc, cur, buf}
              cur != nil and opener?.(l, i) -> {[chunk(cur, buf) | acc], :skip, []}
              true -> {acc, cur, [l | buf]}
            end

          loc ->
            {[chunk(cur, buf) | acc], labels[loc], []}
        end
      end)

    [chunk(current, buf) | acc] |> Enum.reverse() |> Enum.reject(&(elem(&1, 0) == :skip))
  end

  # Grand titre centré sur la page (« LA NÉCROPOLE DE TELAMOK ») : un nouveau
  # chapitre ou donjon commence, le texte qui suit n'appartient plus au dernier
  # lieu. Les titres internes (« SE RENDRE… », « POINTS D'INTÉRÊT ») sont alignés
  # sur une colonne.
  defp section_opener?(l, level) do
    level in [1, 2] and l.x > 260 and l.x < 820 and String.length(l.text) <= 60 and
      String.upcase(l.text) == l.text
  end

  # Le texte imprimé au-dessus d'un tel titre dans l'autre colonne est lu après
  # lui : il est remis avant, avec le lieu qu'il termine.
  defp above_first(section_lines, opener?) do
    case Enum.find(section_lines, fn {l, i} -> opener?.(l, i) end) do
      nil ->
        section_lines

      {h, hi} ->
        {before, [head | after_head]} = Enum.split_while(section_lines, fn {_, i} -> i != hi end)

        {above, rest} =
          Enum.split_with(after_head, fn {l, _} -> l.page == h.page and l.y < h.y end)

        before ++ above ++ [head | above_first(rest, opener?)]
    end
  end

  defp chunk(location, buf) do
    {text, marks} =
      buf
      |> Enum.reverse()
      |> Enum.reduce({"", []}, fn l, {text, marks} ->
        cond do
          text == "" ->
            {l.text, [{0, l.page} | marks]}

          # Mot coupé en fin de ligne (« tis- » + « serands »).
          text =~ ~r/\p{L}-$/u and l.text =~ ~r/^\p{Ll}/u ->
            text = String.slice(text, 0..-2//1)
            {text <> l.text, [{byte_size(text), l.page} | marks]}

          true ->
            {text <> " " <> l.text, [{byte_size(text) + 1, l.page} | marks]}
        end
      end)

    {location, text, Enum.reverse(marks)}
  end

  defp page_at(marks, pos) do
    Enum.reduce_while(marks, nil, fn {at, page}, found ->
      if at <= pos, do: {:cont, page}, else: {:halt, found}
    end)
  end

  # Position d'un nom dans le texte (au singulier comme au pluriel), sinon début.
  defp name_position(text, name) do
    stem = name |> String.split() |> hd() |> String.slice(0..-2//1)

    case :binary.match(String.downcase(text), String.downcase(stem)) do
      {pos, _} -> pos
      :nomatch -> 0
    end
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

  # « (roturiers CN) » sans nombre : un groupe, compté 2 par défaut.
  defp plural_group({1, name}, count) when count in [nil, ""] do
    [first | _] = String.split(name, " ")

    if String.length(first) > 3 and String.ends_with?(first, ["s", "x"]),
      do: {2, singularize(name)},
      else: {1, name}
  end

  defp plural_group(res, _), do: res

  defp strip_article(name), do: String.replace(name, ~r/^(un|une|le|la|les|l['’]|des)\s+/iu, "")

  # « nuées de rats » → « nuée de rats » ; « squelettes » → « squelette » ;
  # « guerriers tribaux » → « guerrier tribal » (les adjectifs aussi, jusqu'au
  # complément).
  defp singularize(name) do
    {head, tail} =
      name
      |> String.split(" ")
      |> Enum.split_while(&(String.downcase(&1) not in ~w(de des du d' d’ à au aux en)))

    head
    |> Enum.with_index()
    |> Enum.map(fn {w, i} ->
      # Adjectif au pluriel (« tribaux », « amazones ») ; pas « myrmex ».
      if i == 0 or (w =~ ~r/^\p{Ll}/u and w =~ ~r/(?:s|aux)$/u),
        do: singular_word(w),
        else: w
    end)
    |> Kernel.++(tail)
    |> Enum.join(" ")
  end

  defp singular_word(w) do
    cond do
      String.ends_with?(w, "eaux") -> String.slice(w, 0..-2//1)
      # « brutaux » → « brutal », « chevaux » → « cheval ».
      String.length(w) > 4 and String.ends_with?(w, "aux") -> String.slice(w, 0..-4//1) <> "al"
      String.ends_with?(w, ["ours", "os"]) -> w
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

  @column_gap 300

  defp find_statblocks(lines, levels) do
    arr = List.to_tuple(Enum.map(lines, &elem(&1, 0)))
    n = tuple_size(arr)

    anchors =
      for {l, i} <- lines, l.text =~ ~r/^[|=:_?*•.\s]*(CA|Classe d['’]armure)\s+\d+/u, do: i

    anchors
    |> Enum.flat_map(fn i ->
      a = elem(arr, i)

      # Lignes de la même colonne (une autre colonne peut être lue entre elles).
      same_column =
        (i - 1)..max(i - 20, 0)//-1
        |> Enum.filter(fn j ->
          l = elem(arr, j)
          l.page == a.page and abs(l.x - a.x) < @column_gap
        end)
        |> Enum.take(4)

      meta_i =
        Enum.find(same_column, fn j ->
          elem(arr, j).text =~ ~r/\bde\s+(?:\p{L}+\s+){0,2}taille\b/iu
        end)

      if meta_i && meta_i > 0 do
        [{meta_i - 1, meta_i, i}]
      else
        []
      end
    end)
    |> Enum.uniq()
    |> then(fn starts ->
      starts
      |> Enum.with_index()
      |> Enum.map(fn {{start, meta_i, anchor}, k} ->
        indexes =
          if side_by_side?(arr, starts, start, anchor) or interleaved?(arr, meta_i, anchor) do
            column_block(arr, levels, starts, start, meta_i, anchor)
          else
            next_start =
              case Enum.at(starts, k + 1) do
                {s, _, _} -> s
                nil -> n
              end

            limit = min(next_start, n)
            stop = block_end(arr, levels, meta_i + 1, limit)
            Enum.to_list(start..(stop - 1)//1) ++ next_column(arr, levels, start, stop, limit)
          end

        indexes = framed_block(arr, levels, starts, start, meta_i, indexes)
        meta = elem(arr, meta_i).text
        name = statblock_name(arr, start)

        # Le bloc commence par son nom, même quand la ligne avant le type est
        # une citation.
        texts = Enum.map(indexes, &elem(arr, &1).text)

        title = clean_title(hd(texts))

        # Divinité dont la fiche ne porte que le titre : on y ajoute son nom.
        {name, title} =
          case with_owner(arr, start, title) do
            nil -> {name, title}
            owned -> {pretty(owned), owned}
          end

        texts = if title_like?(title), do: [title | tl(texts)], else: [name | tl(texts)]

        text = join_block(texts)

        %{
          "id" => "sb#{k + 1}",
          "index" => start,
          "line_indexes" => indexes,
          "name" => name,
          "kind" => if(meta =~ ~r/Humanoïde/iu, do: "npc", else: "monster"),
          "page" => elem(arr, start).page,
          "text" => text,
          "image" => nil
        }
      end)
    end)
  end

  # Deux blocs côte à côte sur une page (Héros centaure à gauche, Seigneur
  # centaure à droite) : l'OCR entrelace leurs lignes. Chaque bloc est alors
  # recomposé à partir de sa seule colonne.

  # Texte de l'autre colonne lu entre le type et la CA (OCR).
  defp interleaved?(arr, meta_i, anchor) do
    x = elem(arr, anchor).x
    Enum.any?((meta_i + 1)..(anchor - 1)//1, &(abs(elem(arr, &1).x - x) >= @column_gap))
  end

  # Bout du tableau des caractéristiques, lu à part à droite du bloc (« CHA »,
  # « 24 (+7) »).
  defp ability_cell?(text) do
    t = String.trim(text)

    t =~ ~r/^((FOR|DEX|CON|INT|SAG|CHA)\s*)+$/u or
      t =~ ~r/^(\d{1,2}\s*\(\s*[+\-−–]?\s*\d+\s*\)\s*)+$/u
  end

  defp side_by_side?(arr, starts, start, anchor) do
    page = elem(arr, start).page
    x = elem(arr, anchor).x

    Enum.any?(starts, fn {s, _, a} ->
      s != start and elem(arr, s).page == page and abs(elem(arr, a).x - x) > @column_gap
    end)
  end

  defp column_block(arr, levels, starts, start, meta_i, anchor) do
    %{page: page, y: y0} = elem(arr, start)
    x = elem(arr, anchor).x
    others = for {s, _, _} <- starts, s != start, do: s

    seq =
      0..(tuple_size(arr) - 1)
      |> Enum.filter(fn j ->
        l = elem(arr, j)

        l.page == page and l.y >= y0 and
          (abs(l.x - x) < @column_gap or
             (l.x > x and l.x < x + 2 * @column_gap and ability_cell?(l.text)))
      end)
      |> Kernel.++([start, meta_i])
      |> Enum.uniq()
      |> Enum.sort_by(&elem(arr, &1).y)
      |> Enum.take_while(&(&1 == start or &1 not in others))

    sub = List.to_tuple(Enum.map(seq, &elem(arr, &1)))
    sub_levels = seq |> Enum.with_index() |> Map.new(fn {j, k} -> {k, levels[j]} end)
    meta_k = Enum.find_index(seq, &(&1 == meta_i))
    stop = block_end(sub, sub_levels, meta_k + 1, length(seq))
    Enum.take(seq, stop)
  end

  # Fin du bloc : titre de chapitre ou de section, lieu numéroté, objet magique,
  # ou titre de niveau 3 qui n'est pas une rubrique du bloc (Actions…).
  defp block_end(_arr, _levels, from, limit) when from >= limit, do: limit

  defp block_end(arr, levels, from, limit) do
    head = elem(arr, from - 1)

    Enum.find(from..(limit - 1)//1, limit, fn j ->
      l = elem(arr, j)
      lvl = levels[j]

      cond do
        # Haut de la colonne voisine, au-dessus du début du bloc : un autre
        # texte (encadré, histoire) ; la suite du bloc, plus bas, est reprise
        # par next_column.
        l.page == head.page and l.x > head.x + 300 and l.y < head.y - 3 * head.h ->
          true

        # Ligne de texte que l'OCR a grossie (« blessures », fin d'une phrase).
        lvl in [1, 2, 3] and body_text?(l.text) ->
          false

        lvl in [1, 2] ->
          true

        l.text =~ @location and lvl == 3 ->
          true

        # Suite d'une ligne de caractéristiques (« Compétences Athlétisme +7, »
        # puis « Perception +6 ») : pas un titre.
        lvl == 3 and String.ends_with?(String.trim(elem(arr, j - 1).text), ",") ->
          false

        lvl == 3 and heading_line?(l.text) and not item_meta_next?(arr, j) and j > from + 2 ->
          true

        item_meta_next?(arr, j) ->
          true

        true ->
          false
      end
    end)
  end

  # Un titre ne commence pas par une minuscule et ne parle pas de dégâts.
  defp body_text?(text) do
    text =~ ~r/^\s*\p{Ll}/u or
      text =~ ~r/Touché\s*:|\bdégâts\b|pour toucher|jets? de sauvegarde (de|d['’])/u
  end

  # Ligne un peu plus haute que le texte, mais qui est bien un titre : l'OCR
  # grossit les lignes à parenthèses (« 7 (-2) ») ou à jambages, qui ne sont
  # pas des titres pour autant.
  defp heading_line?(text) do
    t = String.trim(text)

    not in_block?(t) and t =~ ~r/^\p{Lu}/u and t =~ ~r/\p{L}{3}/u and
      not String.ends_with?(t, [".", ",", ";", ":"]) and String.length(t) <= 60 and
      not (t =~ ~r/[\p{L})]\.\s+\p{L}/u)
  end

  # Bloc coupé en bas de colonne : sa suite est en haut de la colonne voisine, à
  # partir de la hauteur où il commence (un encadré sur deux colonnes ; le texte
  # au-dessus, dans la colonne voisine, est hors du bloc).
  defp next_column(arr, levels, start, stop, limit) do
    first = elem(arr, start)
    last = elem(arr, stop - 1)

    page_lines =
      for j <- 0..(tuple_size(arr) - 1), elem(arr, j).page == first.page, do: elem(arr, j)

    {min_x, max_x} = page_lines |> Enum.map(& &1.x) |> Enum.min_max(fn -> {0, 0} end)
    bottom = page_lines |> Enum.map(& &1.y) |> Enum.max(fn -> 0 end)
    column_gap = (max_x - min_x) * 0.4

    at_bottom? = last.page == first.page and last.y >= first.y + (bottom - first.y) * 0.85

    beside? = fn l ->
      l.page == first.page and l.x > first.x + column_gap and l.y >= first.y - first.h
    end

    if stop < limit and at_bottom? and column_gap > 0 do
      stop..(limit - 1)//1
      |> Enum.drop_while(&(not beside?.(elem(arr, &1))))
      |> Enum.take_while(fn j ->
        l = elem(arr, j)
        beside?.(l) and levels[j] not in [1, 2] and not (levels[j] == 3 and heading_line?(l.text))
      end)
    else
      []
    end
  end

  # Dans le cadre, seul un titre en capitales arrête la suite : une phrase
  # grossie par l'OCR (« L'empyréen peut effectuer 2 actions légendaires ») non.
  defp capitals_heading?(text), do: heading_line?(text) and String.upcase(text) == text

  # Encadré sur deux colonnes : ses lignes de gauche s'arrêtent au grand blanc
  # qui suit le cadre (le texte d'ambiance est dessous), et sa suite est en face,
  # à la hauteur du nom. Les lignes de l'autre colonne qui ne sont pas cette
  # suite (histoire, note manuscrite) sortent du bloc.
  defp framed_block(arr, levels, starts, start, meta_i, indexes) do
    first = elem(arr, start)
    x0 = elem(arr, meta_i).x
    page = for j <- 0..(tuple_size(arr) - 1), elem(arr, j).page == first.page, do: j
    {min_x, max_x} = page |> Enum.map(&elem(arr, &1).x) |> Enum.min_max()
    beside_x = x0 + (max_x - min_x) * 0.4
    right_x = right_column(arr, page, beside_x)

    {here, elsewhere} = Enum.split_with(indexes, &(elem(arr, &1).page == first.page))
    # Ni la colonne de droite, ni celle de gauche pour une fiche à droite.
    left = Enum.filter(here, &(elem(arr, &1).x < right_x and elem(arr, &1).x > x0 - @column_gap))
    {kept, cut} = cut_at_gap(arr, left)

    others = for {s, _, _} <- starts, s != start, do: s

    # Ce qui suit sur la page d'après n'est à lui que s'il n'a pas été coupé
    # dans sa colonne, et si cela ressemble encore à une fiche.
    elsewhere =
      if cut == [] and Enum.any?(elsewhere, &stat_line?(elem(arr, &1).text)),
        do: elsewhere,
        else: []

    case frame_tail(arr, levels, others, page, first, {beside_x, right_x}) do
      [] -> kept ++ elsewhere
      tail -> kept ++ tail
    end
  end

  # Abscisse de la colonne voisine : la plus fréquente au-delà de `from`.
  defp right_column(arr, page, from) do
    page
    |> Enum.map(&elem(arr, &1).x)
    |> Enum.filter(&(&1 > from))
    |> Enum.frequencies_by(&div(round(&1), 20))
    |> Enum.max_by(fn {_, n} -> n end, fn -> nil end)
    |> case do
      {bucket, n} when n >= 3 -> bucket * 20 - 40
      _ -> :infinity
    end
  end

  # Premier blanc de deux interlignes et demi après lequel plus rien ne
  # ressemble à une fiche (une ligne perdue par l'OCR laisse aussi un blanc).
  defp cut_at_gap(_arr, indexes) when length(indexes) < 4, do: {indexes, []}

  defp cut_at_gap(arr, indexes) do
    ys = Enum.map(indexes, &elem(arr, &1).y)
    steps = Enum.zip_with(tl(ys), ys, &-/2)

    pitch =
      steps |> Enum.filter(&(&1 > 5)) |> Enum.sort() |> then(&Enum.at(&1, div(length(&1), 2)))

    at =
      pitch &&
        steps
        |> Enum.with_index(1)
        |> Enum.find_value(fn {step, k} ->
          step > 2.5 * pitch and
            not Enum.any?(Enum.drop(indexes, k), &stat_line?(elem(arr, &1).text)) and k
        end)

    if at, do: Enum.split(indexes, at), else: {indexes, []}
  end

  defp stat_line?(text),
    do: in_block?(text) or text =~ ~r/Attaque (d['’]arme|de sort) |Touché\s*:/u

  defp stat_text?(text),
    do: stat_line?(text) or text =~ ~r/jets? de sauvegarde de|\bDD \d|points? de vie/u

  # Suite de l'encadré dans la colonne voisine : elle commence à la hauteur du
  # nom, sans titre, et contient bien des lignes de fiche.
  defp frame_tail(_arr, _levels, _others, _page, _first, {_, :infinity}), do: []

  defp frame_tail(arr, levels, others, page, first, {beside_x, right_x}) do
    # Une autre fiche commence plus haut dans la colonne voisine : la suite de la
    # colonne est à elle. Une autre fiche plus bas dans la même colonne borne le
    # cadre (deux encadrés l'un sous l'autre).
    blocks = others |> Enum.map(&elem(arr, &1)) |> Enum.filter(&(&1.page == first.page))
    taken? = Enum.any?(blocks, &(&1.x >= beside_x and &1.y <= first.y + 2 * first.h))

    floor =
      blocks
      |> Enum.filter(&(&1.x < beside_x and &1.y > first.y))
      |> Enum.map(&(&1.y - &1.h / 2))
      |> Enum.min(fn -> :infinity end)

    column =
      page
      |> Enum.filter(fn j ->
        l = elem(arr, j)
        l.x >= right_x and l.y >= first.y - first.h and l.y < floor
      end)
      |> Enum.sort_by(&elem(arr, &1).y)
      |> Enum.take_while(fn j ->
        l = elem(arr, j)

        j not in others and
          (body_text?(l.text) or
             (levels[j] not in [1, 2] and not (levels[j] == 3 and capitals_heading?(l.text))))
      end)

    with false <- taken?,
         [top | _] <- column,
         true <- elem(arr, top).y <= first.y + 2 * first.h,
         {tail, _} = cut_at_gap(arr, column),
         true <- Enum.any?(tail, &stat_text?(elem(arr, &1).text)) do
      tail
    else
      _ -> []
    end
  end

  # Nom du bloc : la ligne avant le type (« Créature artificielle de taille… ») ;
  # si c'est une citation ou une phrase, le titre court juste au-dessus.
  # Sous une citation (« — Tiré de la Ballade de la Reine des Néréides ») les
  # lignes au-dessus sont des vers : le nom est le titre de la section
  # (« NÉRÉIDE »), plus haut sur la page.
  defp statblock_name(arr, start) do
    start..max(start - 3, 0)//-1
    |> Enum.map(&clean_title(elem(arr, &1).text))
    |> Enum.take_while(&(not quote_source?(&1)))
    |> Enum.find(&title_like?/1)
    |> Kernel.||(heading_above(arr, start))
    |> case do
      nil -> "Créature (p. #{elem(arr, start).page})"
      name -> pretty(name)
    end
  end

  # Divinité dont la fiche ne porte que son titre (« DÉESSE DE LA SAGESSE ») :
  # son nom est sur la ligne au-dessus (« KYRAH, ») ou dans la section qui
  # précède (« JOUER VALLUS », « VÉRITABLE FORME DE VALLUS »).
  @divine_title ~r/^(?:D[ÉE]ESSE|DIEU)\s+(?:DE|DU|DES)\b/u
  @owner_section ~r/^(?:JOUER|V[ÉE]RITABLE FORME DE)\s+(\p{Lu}[\p{Lu}'’-]{2,})$/iu

  defp with_owner(arr, start, title) do
    if title =~ @divine_title do
      above = if start > 0, do: clean_title(elem(arr, start - 1).text), else: ""
      page = elem(arr, start).page

      owner =
        case Regex.run(~r/^(\p{Lu}[\p{Lu}'’-]{2,}),$/u, above) do
          [_, n] ->
            n

          nil ->
            (start - 1)..max(start - 120, 0)//-1
            |> Enum.take_while(&(elem(arr, &1).page >= page - 1))
            |> Enum.find_value(fn j ->
              case Regex.run(@owner_section, clean_title(elem(arr, j).text)) do
                [_, n] -> n
                nil -> nil
              end
            end)
        end

      owner && "#{String.upcase(owner)}, #{String.replace(title, ~r/^DEESSE/u, "DÉESSE")}"
    end
  end

  defp clean_title(text),
    do:
      text
      |> String.replace(~r/^[|=:_?*•.\s]+/u, "")
      |> String.trim_trailing("|")
      |> String.trim()

  defp quote_source?(t), do: t =~ ~r/^[-—–]\s*(Tiré|Extrait|D['’]après)\b/iu

  defp heading_above(arr, start) do
    page = elem(arr, start).page

    (start - 1)..max(start - 150, 0)//-1
    |> Enum.take_while(&(elem(arr, &1).page == page))
    |> Enum.map(&clean_title(elem(arr, &1).text))
    |> Enum.find(fn t ->
      title_like?(t) and String.upcase(t) == t and String.length(t) >= 4 and
        not in_block?(t)
    end)
  end

  defp title_like?(t),
    do:
      t != "" and String.length(t) <= 45 and not String.ends_with?(t, [".", ",", ";", ":"]) and
        not (t =~ ~r/^[-—–=«"]/u) and t =~ ~r/^\p{Lu}/u

  # Rubriques et lignes d'un bloc de stats, souvent en capitales (donc « titres »).
  defp in_block?(text) do
    # Bruit OCR en marge (« F Compétence… », « À | Immunité… »).
    text = Regex.replace(~r/^(?:\S{1,2}\s+)?(?:[|?]\s+)?(?=\p{Lu}\p{Ll}{3})/u, text, "")
    t = text |> String.trim() |> String.trim_trailing(":") |> String.downcase()

    # Liste de sorts : « Niveau 1 (4/jour) », « À volonté : … », « 3/jour chacun ».
    t in Enum.map(@stat_titles, &String.downcase/1) or
      text =~ ~r/^(FOR|DEX|CON|INT|SAG|CHA)\b/u or
      text =~
        ~r/^(Classe d|Points de vie|Vitesse|Compétences?|Sens|Langues?|Dangerosité|FP|Jets? de sauvegarde|Sauvegardes|Immunit|Résistance|Vulnérabilit)/iu or
      text =~
        ~r/^(Niveau \d+|\d+(?:er|e|ème)? niveau|À volonté|Tours? de magie|Sorts mineurs|\d+\s*\/\s*jour)\b/iu
  end

  defp item_meta_next?(arr, j) do
    j + 1 < tuple_size(arr) and elem(arr, j + 1).text =~ @item_meta
  end

  defp join_block(texts) do
    texts
    # Pied de page (« APPENDICE D | DRAMATIS PERSONAE »).
    |> Enum.reject(&(&1 =~ ~r/^\s*APPENDICE\s+\p{Lu}\s*[|:]/u))
    |> Enum.join("\n")
    |> String.replace(~r/(\p{L})-\n(\p{Ll})/u, "\\1\\2")
  end

  # Portrait d'une fiche, dans l'ordre :
  # 1. la peinture pleine page qui ouvre sa section (Sydon avant « Empyréens »,
  #    le requin avant Cétus), sauf si elle fait face à la fiche d'une autre
  #    créature (le serpent de mer, face à sa fiche, n'est pas le cerbère) ;
  # 2. la peinture pleine page en vis-à-vis de sa page dans le livre imprimé
  #    (pages paires à gauche) : le cerbère, Sydon ;
  # 3. une illustration de sa page (ou d'une voisine) légendée à son nom
  #    (« Versi [Oradk » pour Versi l'oracle) ;
  # 4. une illustration de sa page, puis de la précédente, sauf si celle-ci est
  #    légendée au nom d'une autre fiche ;
  # 5. ailleurs dans le livre, une illustration sous un titre à son nom (la
  #    Reine des Drachmes, dans le chapitre de son repaire).
  defp attach_art(statblocks, images, lines, offset, captioned) do
    # 0. l'illustration légendée à son nom, où qu'elle soit dans le livre ; une
    #    illustration légendée au nom d'une autre fiche ne lui est jamais donnée.
    by_caption = for {key, {:sb, id}} <- captioned, into: %{}, do: {id, key}
    arts = Enum.filter(images, &(&1["role"] == "art" and not Map.has_key?(captioned, &1["key"])))
    names = Enum.map(statblocks, & &1["name"])
    max_w = images |> Enum.map(& &1["width"]) |> Enum.max(fn -> 0 end)
    max_h = images |> Enum.map(& &1["height"]) |> Enum.max(fn -> 0 end)

    full? =
      &(&1["width"] * &1["height"] >= @map_min_pixels and &1["width"] >= 0.9 * max_w and
          &1["height"] >= 0.85 * max_h)

    family = &(&1 |> normalize_name() |> String.split() |> List.last())

    captioned_on? = fn page, name ->
      Enum.any?(lines, fn {l, _} -> l.page == page and caption_of?(l.text, name) end)
    end

    # Page en vis-à-vis (numéro imprimé = page du PDF - décalage).
    facing = fn page ->
      if offset, do: if(rem(page - offset, 2) == 0, do: page + 1, else: page - 1)
    end

    names_on = Enum.group_by(statblocks, & &1["page"], & &1["name"])

    faces_other? = fn img, sb ->
      case facing.(img["page"]) do
        nil -> false
        page -> Enum.any?(Map.get(names_on, page, []), &(not kin?(&1, sb["name"])))
      end
    end

    {result, used} =
      Enum.map_reduce(statblocks, %{}, fn
        %{"id" => id} = sb, used when is_map_key(by_caption, id) ->
          {Map.put(sb, "image", by_caption[id]), used}

        sb, used ->
          page = sb["page"]
          fam = sb["name"]
          free = Enum.filter(arts, &(not Map.has_key?(used, &1["key"])))
          others = names -- [sb["name"]]
          foreign? = fn img -> Enum.any?(others, &captioned_on?.(img["page"], &1)) end

          # Une peinture déjà prise ne sert qu'à la même famille (cerbère et
          # jeune cerbère, reine myrmex et myrmex supérieur), pas à la voisine
          # (naïade et ouranie).
          openers =
            Enum.filter(
              arts,
              &(kin?(Map.get(used, &1["key"], fam), fam) and not faces_other?.(&1, sb))
            )

          # Deux fiches différentes sur la page (lion d'or, puis bélier d'or) : la
          # peinture en vis-à-vis montre la dernière.
          last_on_page = names_on |> Map.get(page, []) |> List.last()

          facing_art =
            case facing.(page) do
              nil ->
                nil

              other ->
                if kin?(last_on_page || fam, fam),
                  do: Enum.find(arts, &(&1["page"] == other and full?.(&1)))
            end

          captioned =
            free
            |> Enum.filter(&(&1["page"] in (page - 1)..(page + 1)))
            |> Enum.sort_by(&abs(&1["page"] - page))
            |> Enum.find(fn img ->
              captioned_on?.(img["page"], sb["name"]) and
                (img["page"] == page or not foreign?.(img))
            end)

          candidate =
            opener(sb, openers, arts, statblocks, full?, family) ||
              facing_art ||
              captioned ||
              Enum.find(free, &(&1["page"] == page)) ||
              Enum.find(
                free,
                &(&1["page"] == page - 1 and not foreign?.(&1) and
                    not (facing.(&1["page"]) == page and not kin?(last_on_page || fam, fam)))
              )

          case candidate do
            nil -> {sb, used}
            img -> {Map.put(sb, "image", img["key"]), Map.put(used, img["key"], fam)}
          end
      end)

    titled_art(result, arts, lines, used)
  end

  @kin_generic ~w(heros jeune ancien seigneur reine roi grand petit)

  defp kin?(a, b) when is_binary(a) and is_binary(b) do
    words =
      &(&1
        |> normalize_name()
        |> String.split()
        |> Enum.reject(fn w -> w in @kin_generic or String.length(w) < 4 end))

    a == b or not MapSet.disjoint?(MapSet.new(words.(a)), MapSet.new(words.(b)))
  end

  defp kin?(_, _), do: false

  # Fiche sans portrait : une illustration encore libre, sur une page dont un
  # titre en capitales est son nom (« LA REINE DES DRACHMES », p. 111).
  defp titled_art(statblocks, arts, lines, used) do
    {result, _} =
      Enum.map_reduce(statblocks, used, fn
        %{"image" => nil} = sb, used ->
          wanted = normalize_name(sb["name"])

          titled =
            for {l, _} <- lines,
                t = String.trim(l.text),
                String.upcase(t) == t,
                normalize_name(t) == wanted,
                into: MapSet.new(),
                do: l.page

          case Enum.filter(arts, &(&1["page"] in titled and not Map.has_key?(used, &1["key"]))) do
            [img] -> {Map.put(sb, "image", img["key"]), Map.put(used, img["key"], :titled)}
            _ -> {sb, used}
          end

        sb, used ->
          {sb, used}
      end)

    result
  end

  # Peinture pleine page qui ouvre la section de la créature : jusqu'à 3 pages
  # avant sa fiche, sans autre illustration ni fiche d'une autre famille entre
  # les deux.
  defp opener(sb, candidates, arts, statblocks, full?, family) do
    page = sb["page"]

    Enum.find(candidates, fn img ->
      between = (img["page"] + 1)..(page - 1)//1

      full?.(img) and img["page"] in (page - 3)..(page - 1) and
        not Enum.any?(arts, &(&1 != img and &1["page"] in between)) and
        Enum.all?(statblocks, fn o ->
          o["page"] not in between or family.(o["name"]) == family.(sb["name"])
        end)
    end)
  end

  # Illustration d'un objet : une image de sa page (ou de la suivante) dont la
  # légende ressemble à son nom (« Xiphos de massacre », lu « Aphos de massacre »
  # par l'OCR) ; à défaut, l'image d'une page où l'objet est seul.
  defp attach_item_art(items, images, lines, used, captioned) do
    # Illustration légendée à son nom, où qu'elle soit (la corne de Balmytria,
    # p. 74, loin de sa fiche) ; une illustration légendée pour une autre fiche
    # n'est jamais prise.
    by_caption = for {key, {:item, index}} <- captioned, into: %{}, do: {index, key}

    arts =
      Enum.filter(
        images,
        &(&1["role"] == "art" and &1["key"] not in used and not Map.has_key?(captioned, &1["key"]))
      )

    by_page = Enum.group_by(items, & &1["page"])

    caption_line = fn it, page ->
      Enum.find(lines, fn {l, i} ->
        i != it["index"] and l.page == page and
          (caption_of?(l.text, it["name"]) or
             (l.h >= 26 and caption_start_of?(l.text, it["name"])))
      end)
    end

    # Plusieurs vignettes légendées sur une page (bouclier doré de Volkan à
    # gauche, caducée à droite) : légendes et images appariées dans l'ordre de
    # lecture (les images sont numérotées de haut en bas, de gauche à droite).
    paired =
      arts
      |> Enum.group_by(& &1["page"])
      |> Enum.flat_map(fn {page, imgs} ->
        hits =
          for it <- items,
              it["page"] in [page, page - 1],
              hit = caption_line.(it, page),
              hit != nil,
              do: {it["index"], elem(hit, 0)}

        if length(hits) >= 2 and length(hits) == length(imgs) do
          hits
          |> Enum.sort_by(fn {_, l} -> {div(l.y, 300), l.x} end)
          |> Enum.zip(Enum.sort_by(imgs, & &1["key"]))
          |> Enum.map(fn {{index, _}, img} -> {index, img} end)
        else
          []
        end
      end)
      |> Map.new()

    {result, _} =
      Enum.map_reduce(items, used, fn it, used ->
        near =
          Enum.filter(
            arts,
            &(&1["key"] not in used and &1["page"] in [it["page"], it["page"] + 1])
          )

        # Plusieurs images sur la page de la légende : la vignette légendée
        # (l'épée), pas la peinture en bandeau.
        captioned =
          near
          |> Enum.filter(fn img ->
            Enum.any?(lines, fn {l, i} ->
              i != it["index"] and l.page == img["page"] and
                (caption_of?(l.text, it["name"]) or
                   (l.h >= 26 and caption_start_of?(l.text, it["name"])))
            end)
          end)
          |> Enum.min_by(&(&1["width"] * &1["height"]), fn -> nil end)

        alone =
          case {near, by_page[it["page"]]} do
            {[img], [_only]} -> if img["page"] == it["page"], do: img
            _ -> nil
          end

        pair = if (p = paired[it["index"]]) && p["key"] not in used, do: p

        own = if key = by_caption[it["index"]], do: %{"key" => key}

        case own || pair || captioned || alone do
          nil -> {Map.put(it, "image", nil), used}
          img -> {Map.put(it, "image", img["key"]), MapSet.put(used, img["key"])}
        end
      end)

    result
  end

  # --- Légendes des illustrations ----------------------------------------------------------
  #
  # Portraits de PNJ et vignettes d'objets portent une légende manuscrite, souvent
  # sur le dessin (« Versi l'Oracle », « Bouclier doré de Volkan ») : de grandes
  # lettres, en minuscules, quelques mots. Elle dit qui est sur l'image, mieux que
  # la page où se trouve l'image (la corne de Balmytria est légendée p. 74, sa
  # fiche est p. 447).

  # Marge autour de l'image (pixels OCR, 200 ppp) : légende juste au-dessous.
  @caption_margin 80
  @caption_stop ~w(les des une aux sur pour dans avec)

  defp put_captions(images, lines) do
    by_page =
      for({l, _} <- lines, caption_line?(l), do: l)
      |> Enum.group_by(& &1.page)

    arts_on = images |> Enum.filter(&(&1["role"] == "art")) |> Enum.group_by(& &1["page"])

    Enum.map(images, fn img ->
      on_page = Map.get(by_page, img["page"], [])

      near =
        cond do
          img["role"] != "art" -> []
          is_map(img["box"]) -> Enum.filter(on_page, &in_box?(&1, img["box"]))
          # Sans emplacement (OCR d'avant) : seule illustration de la page.
          length(Map.get(arts_on, img["page"], [])) == 1 -> on_page
          true -> []
        end

      # Plus de deux « légendes » : un tableau dessiné (les courtisans de la
      # sirène, une liste de sorts), pas le nom de l'image.
      groups = caption_groups(near)
      Map.put(img, "captions", if(length(groups) <= 2, do: groups, else: []))
    end)
  end

  defp caption_line?(l) do
    t = String.trim(l.text)
    words = String.split(t)

    l.h >= 26 and String.length(t) in 3..40 and t =~ ~r/^\p{L}/u and String.upcase(t) != t and
      not (t =~ ~r/[.:,;»!?]$/u) and length(words) <= 5 and
      Enum.any?(words, &(String.length(&1) >= 4))
  end

  defp in_box?(l, box) do
    cx = (l.x + (l.x1 || l.x)) / 2
    cy = l.y + l.h / 2

    cx >= box["x"] - @caption_margin and cx <= box["x1"] + @caption_margin and
      cy >= box["y"] - @caption_margin and cy <= box["y1"] + @caption_margin
  end

  # Lignes d'une même légende (« Bouclier doré / de Volkan ») réunies.
  defp caption_groups(lines) do
    lines
    |> Enum.sort_by(&{&1.y, &1.x})
    |> Enum.reduce([], fn
      l, [[prev | _] = group | rest] ->
        if l.y - (prev.y + prev.h) <= prev.h and abs(l.x - prev.x) <= 200,
          do: [[l | group] | rest],
          else: [[l], group | rest]

      l, [] ->
        [[l]]
    end)
    |> Enum.reverse()
    |> Enum.map(fn group ->
      group |> Enum.reverse() |> Enum.map_join(" ", &String.trim(&1.text))
    end)
  end

  # Illustrations dont la légende nomme une fiche ou un objet du livre :
  # %{clé de l'image => {:sb, id} | {:item, index}}.
  def caption_matches(images, statblocks, items) do
    cards =
      for(sb <- statblocks, do: {{:sb, sb["id"]}, sb["name"]}) ++
        for(it <- items, do: {{:item, it["index"]}, it["name"]})

    for img <- images,
        captions = img["captions"] || [],
        captions != [],
        ref = best_caption_match(captions, cards),
        ref != nil,
        into: %{},
        do: {img["key"], ref}
  end

  # Nom (parmi `named`, des {réf, nom}) que la légende désigne seul.
  defp best_caption_match(captions, named) do
    scored =
      for {ref, name} <- named,
          score = captions |> Enum.map(&caption_score(&1, name)) |> Enum.max(),
          score > 0,
          do: {score, ref}

    case Enum.sort_by(scored, &elem(&1, 0), :desc) do
      [{top, ref} | rest] -> if Enum.any?(rest, &(elem(&1, 0) == top)), do: nil, else: ref
      [] -> nil
    end
  end

  # Légende qui nomme `name`, erreurs d'OCR comprises (« Leucler doré de Voban »,
  # « Le roi Acasle » pour Acaste, roi de Mytros) : un mot d'au moins 4 lettres
  # presque identique (« Versi », « Balmytria »), et au moins la moitié des mots
  # de la légende et du nom qui se ressemblent, tous d'un côté (même longueur à 2
  # lettres près : « Charybde » n'est pas « Char » ; « Seigneur Loup » n'est pas
  # le Seigneur des Fantômes). Rend la somme des ressemblances, 0 sinon.
  defp caption_score(caption, name) do
    c = caption_words(caption)
    n = caption_words(name)

    likeness = fn w, words ->
      words
      |> Enum.filter(&(abs(String.length(&1) - String.length(w)) <= 2))
      |> Enum.map(&String.jaro_distance(w, &1))
      |> Enum.filter(&(&1 >= 0.78))
      |> Enum.max(fn -> 0 end)
    end

    hits = for w <- c, s = likeness.(w, n), s > 0, do: {w, s}
    named = Enum.count(n, &(likeness.(&1, c) > 0))
    anchor? = Enum.any?(hits, fn {w, s} -> String.length(w) >= 4 and s >= 0.88 end)

    # Nom d'un seul mot reconnu : il faut aussi toute la légende (« La Déesse
    # de Seti », pour Soleil, n'est pas Septia).
    full? = length(hits) == length(c) or (named == length(n) and length(n) >= 2)

    if c != [] and n != [] and anchor? and full? and 2 * length(hits) >= length(c) and
         2 * named >= length(n),
       do: hits |> Enum.map(&elem(&1, 1)) |> Enum.sum(),
       else: 0
  end

  defp caption_words(s) do
    s
    |> normalize_name()
    |> String.split()
    |> Enum.reject(&(String.length(&1) < 3 or &1 in @caption_stop))
  end

  # Portraits légendés des personnages nommés sans fiche dans le livre
  # (« Le Maître des Ombres ») : %{nom => clé de l'image}.
  defp named_portraits(images, dungeons, used, lines) do
    named =
      for d <- dungeons,
          l <- d["levels"],
          c <- l["creatures"] || [],
          is_binary(c["named"]),
          uniq: true,
          do: {c["named"], c["named"]}

    free = Enum.filter(images, &(&1["role"] == "art" and &1["key"] not in used))

    by_caption =
      for img <- free,
          (img["captions"] || []) != [],
          name = best_caption_match(img["captions"], named),
          name != nil,
          into: %{},
          do: {name, img["key"]}

    taken = Map.values(by_caption)

    # Légende que seule la seconde lecture a vue, déformée (« Hoggébal le ») :
    # la meilleure image de chaque nom, la meilleure d'abord.
    pages = words_by_page(lines)

    scored =
      for img <- free,
          img["key"] not in taken,
          {name, _} <- named,
          not is_map_key(by_caption, name),
          score = reading_score(img["readings"] || [], name, cited_near?(pages, img, name)),
          score > 0,
          do: {score, name, img["key"]}

    scored
    |> Enum.sort(:desc)
    |> Enum.reduce(by_caption, fn {_, name, key}, acc ->
      if is_map_key(acc, name) or key in Map.values(acc), do: acc, else: Map.put(acc, name, key)
    end)
  end

  defp words_by_page(lines) do
    lines
    |> Enum.group_by(fn {l, _} -> l.page end, fn {l, _} -> l.text end)
    |> Map.new(fn {page, texts} ->
      {page, texts |> Enum.join(" ") |> normalize_name() |> String.split() |> MapSet.new()}
    end)
  end

  # Le texte parle de lui sur la page du portrait ou une page voisine.
  defp cited_near?(pages, img, name) do
    words = caption_words(name)

    Enum.any?((img["page"] - 1)..(img["page"] + 1), fn page ->
      on_page = Map.get(pages, page, MapSet.new())
      words != [] and Enum.all?(words, &MapSet.member?(on_page, &1))
    end)
  end

  # Ressemblance entre un nom et la seconde lecture d'une image : une ligne
  # courte, commencée par une capitale, dont les premiers mots sont ce nom. Les
  # lettres déformées ne passent que si le texte voisin parle de lui, et pour un
  # nom assez long (« Théo » se lit partout). Un titre gravé, tout en
  # capitales (« ÎLE DU SCORPION »), n'est pas une légende.
  defp reading_score(readings, name, cited?) do
    wanted = caption_words(name)

    readings
    |> Enum.filter(
      &(length(String.split(&1)) <= 5 and &1 =~ ~r/^\p{Lu}/u and String.upcase(&1) != &1)
    )
    |> Enum.map(fn line ->
      read = line |> caption_words() |> Enum.take(length(wanted) + 1)

      likeness =
        for w <- wanted do
          floor = if cited? and String.length(w) >= 6, do: 0.8, else: 0.93

          read
          |> Enum.filter(
            &(abs(String.length(&1) - String.length(w)) <= 2 and
                String.jaro_distance(&1, w) >= floor)
          )
          |> Enum.map(&(1 - edits(&1, w) / max(String.length(&1), String.length(w))))
          |> Enum.max(fn -> 0 end)
        end

      score = Enum.sum(likeness) / max(length(likeness), 1)

      if Enum.any?(wanted, &(String.length(&1) >= 5)) and Enum.all?(likeness, &(&1 > 0)) and
           score >= 0.75,
         do: score,
         else: 0
    end)
    |> Enum.max(fn -> 0 end)
  end

  # Lettres à changer, ajouter ou ôter pour passer d'un mot à l'autre.
  defp edits(a, b) do
    b = String.graphemes(b)

    a
    |> String.graphemes()
    |> Enum.reduce(Enum.to_list(0..length(b)), fn x, [corner | above] ->
      {line, _, _} =
        Enum.zip(b, above)
        |> Enum.reduce({[corner + 1], corner, corner + 1}, fn {y, up}, {acc, diagonal, left} ->
          cost = min(min(up, left) + 1, diagonal + if(x == y, do: 0, else: 1))
          {[cost | acc], up, cost}
        end)

      Enum.reverse(line)
    end)
    |> List.last()
  end

  # Légende courte dont les mots ressemblent à ceux du nom (erreurs d'OCR comprises).
  defp caption_of?(text, name) do
    words = fn s ->
      s |> normalize_name() |> String.split() |> Enum.filter(&(String.length(&1) >= 3))
    end

    caption = words.(text)
    wanted = words.(name)

    caption != [] and wanted != [] and length(caption) <= length(wanted) + 1 and
      not (text =~ ~r/[.:]\s*$/u) and
      Enum.all?(wanted, fn w -> Enum.any?(caption, &(String.jaro_distance(&1, w) >= 0.75)) end)
  end

  # Légende manuscrite coupée en deux lignes dont l'OCR n'a lu que la première
  # (« Heaune des » pour le heaume des ténèbres, « veu des » pour le jeu des
  # vingt cases) : ses mots sont le début du nom.
  defp caption_start_of?(text, name) do
    words = fn s ->
      s |> normalize_name() |> String.split() |> Enum.filter(&(String.length(&1) >= 3))
    end

    caption = words.(text)
    wanted = words.(name)

    caption != [] and length(caption) < length(wanted) and length(caption) <= 2 and
      not (text =~ ~r/[.:,]\s*$/u) and
      Enum.zip(caption, wanted) |> Enum.all?(fn {c, w} -> String.jaro_distance(c, w) >= 0.75 end)
  end

  # --- Objets magiques -----------------------------------------------------------------------------

  # Titre en capitales (« CHAKRAM EN MITHRAL +1 », « PENDENTIF DE BULLE »).
  defp caps_heading?(text) do
    t = String.trim(text)
    String.length(t) <= 60 and String.upcase(t) == t and t =~ ~r/\p{Lu}{3,}.*\p{Lu}{2,}/u
  end

  defp continues?(prev, line) do
    prev = String.trim(prev)

    line =~ ~r/^\p{Ll}/u or
      (prev != "" and not String.ends_with?(prev, [".", ":", "!", "?", "»"]) and
         not (String.upcase(String.trim(line)) == String.trim(line) and line =~ ~r/\p{Lu}{3}/u))
  end

  defp find_items(lines, levels) do
    arr = List.to_tuple(Enum.map(lines, &elem(&1, 0)))
    n = tuple_size(arr)

    for({l, i} <- lines, i > 0, l.text =~ @item_meta, do: i)
    |> Enum.with_index(1)
    |> Enum.map(fn {meta_i, k} ->
      start = meta_i - 1

      stop =
        Enum.find((meta_i + 1)..(n - 1)//1, n, fn j ->
          # Ligne un peu plus haute (jambages, accents) qui continue la phrase
          # d'avant (« ensor- » puis « celeur… », « de » puis « Sagesse. ») :
          # pas un titre.
          (levels[j] != nil and not continues?(elem(arr, j - 1).text, elem(arr, j).text)) or
            caps_heading?(elem(arr, j).text) or
            elem(arr, j).text =~ ~r/^(CA|Classe d['’]armure)\s+\d+/u or
            (j + 1 < n and elem(arr, j + 1).text =~ @item_meta) or
            (j + 2 < n and elem(arr, j + 1).text =~ ~r/\bde\s+(?:\p{L}+\s+){0,2}taille\b/iu and
               elem(arr, j + 2).text =~ ~r/^(CA|Classe d['’]armure)\s+\d+/u)
        end)

      text =
        start..(stop - 1)//1
        |> Enum.map(&elem(arr, &1).text)
        |> join_block()
        # Puce lue « + » par l'OCR (pouvoirs du caducée).
        |> String.replace(~r/^[+*·]\s+(?=\p{Lu})/mu, "• ")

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
