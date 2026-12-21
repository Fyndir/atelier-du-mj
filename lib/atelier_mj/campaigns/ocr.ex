defmodule AtelierMj.Campaigns.Ocr do
  @moduledoc """
  Lecture des livres dont le texte n'est pas exploitable directement : pages
  numérisées, ou PDF dont chaque page est une seule image avec une couche de
  texte OCR invisible mal découpée (« l e s g ol e ms »).

  Chaque page est rendue (`pdftoppm`) puis reconnue par Tesseract (français).
  On en tire :

  - les lignes de texte (`%Line{}`), avec la hauteur médiane de leurs mots,
    qui permet ensuite de reconnaître les titres ;
  - les zones d'image de la page : la plus grande zone sans texte et non vide
    devient une illustration (`role: "art"`) ; une page presque sans texte et
    couverte de dessin devient un plan (`role: "map"`), avec sa zone
    (« (Zone T) ») quand l'échelle du plan l'indique. Ces zones sont
    découpées en couleur dans le PDF.

  Les bandeaux de page (titre courant, numéro, filigrane en marge) sont
  retirés : ils sont dans les bords haut et bas et se répètent.
  """

  require Logger

  alias AtelierMj.Campaigns.PdfExtractor.{Image, Line}

  @ocr_dpi 200
  @grid_dpi 50
  # 1 cellule = 10 px à 50 ppp (≈ 5 mm).
  @cell 10
  @crop_dpi 150

  @doc "Tesseract et la langue française sont-ils installés ?"
  def available? do
    case System.find_executable("tesseract") do
      nil ->
        false

      exe ->
        case System.cmd(exe, ["--list-langs"], stderr_to_stdout: true) do
          {out, 0} -> out |> String.split() |> Enum.member?("fra")
          _ -> false
        end
    end
  end

  @doc """
  Reconnaît les pages `pages` de `pdf`. Les illustrations découpées sont
  écrites dans `dir`. `on_page.(done, total)` est appelé après chaque page.
  Retourne `{:ok, lines, images}`.
  """
  def run(pdf, pages, dir, on_page \\ fn _, _ -> :ok end) do
    File.mkdir_p!(dir)
    work = Path.join(dir, "ocr-tmp")
    File.mkdir_p!(work)
    total = Enum.count(pages)

    results =
      pages
      |> Task.async_stream(&page(pdf, &1, dir, work),
        max_concurrency: System.schedulers_online(),
        timeout: 180_000,
        on_timeout: :kill_task
      )
      |> Stream.with_index(1)
      |> Enum.map(fn {res, done} ->
        on_page.(done, total)

        case res do
          {:ok, {:ok, r}} -> r
          other -> Logger.warning("OCR : page ignorée (#{inspect(other)})") && {[], []}
        end
      end)

    File.rm_rf(work)
    raw = Enum.flat_map(results, &elem(&1, 0))
    images = Enum.flat_map(results, &elem(&1, 1))
    {:ok, drop_running_heads(raw), images, page_offset(raw)}
  end

  # --- Une page --------------------------------------------------------------------------------

  defp page(pdf, n, dir, work) do
    base = Path.join(work, "p#{n}")

    with {:ok, _} <-
           cmd("pdftoppm", ~w(-r #{@ocr_dpi} -gray -f #{n} -l #{n} -singlefile) ++ [pdf, base]),
         {:ok, tsv} <-
           cmd(
             "tesseract",
             [
               base <> ".pgm",
               "stdout",
               "-l",
               "fra",
               "--psm",
               "3",
               "--dpi",
               "#{@ocr_dpi}",
               "-c",
               "debug_file=/dev/null",
               "tsv"
             ],
             env: [{"OMP_THREAD_LIMIT", "1"}]
           ),
         {:ok, _} <-
           cmd(
             "pdftoppm",
             ~w(-r #{@grid_dpi} -gray -f #{n} -l #{n} -singlefile) ++ [pdf, base <> "-g"]
           ),
         {:ok, grid} <- read_pgm(base <> "-g.pgm"),
         {:ok, {w, h}} <- pgm_size(base <> ".pgm") do
      words = parse_tsv(tsv)
      lines = lines(words, n, h, w)
      images = regions(pdf, n, words, grid, {w, h}, dir)
      File.rm(base <> ".pgm")
      File.rm(base <> "-g.pgm")
      {:ok, {lines, images}}
    end
  end

  # --- Texte -----------------------------------------------------------------------------------

  @doc false
  def parse_tsv(tsv) do
    tsv
    |> String.split("\n")
    |> Enum.flat_map(fn row ->
      case String.split(row, "\t") do
        ["5", _page, block, par, line, _word, x, y, w, h, conf, text] ->
          text = String.trim(text)

          with false <- text == "",
               {conf, _} <- Float.parse(conf) do
            [
              %{
                key: {block, par, line},
                x: String.to_integer(x),
                y: String.to_integer(y),
                w: String.to_integer(w),
                h: String.to_integer(h),
                conf: conf,
                text: text
              }
            ]
          else
            _ -> []
          end

        _ ->
          []
      end
    end)
  end

  defp lines(words, page, page_h, page_w) do
    words
    |> Enum.chunk_by(&elem(&1.key, 0))
    |> Enum.flat_map(&block_lines(&1, page_w))
    |> columns_in_order(page_w)
    |> Enum.flat_map(fn ws ->
      conf = Enum.sum(Enum.map(ws, & &1.conf)) / length(ws)
      y = ws |> Enum.map(& &1.y) |> Enum.min()
      text = Enum.map_join(ws, " ", & &1.text)

      cond do
        # Bruit reconnu dans les illustrations.
        conf < 50 ->
          []

        not (text =~ ~r/[\p{L}\d]/u) ->
          []

        # Filigrane, marge basse.
        y > page_h * 0.975 ->
          []

        true ->
          [
            %Line{
              page: page,
              x: Enum.min(Enum.map(ws, & &1.x)),
              x1: Enum.max(Enum.map(ws, &(&1.x + &1.w))),
              y: y,
              h: median(Enum.map(ws, & &1.h)),
              text: text
            }
          ]
      end
    end)
  end

  # Ordre de lecture d'une page sur deux colonnes : l'OCR rend parfois un bloc de
  # la colonne de droite avant celui de gauche (« V. CONSTELLATION DE L'AËDE »
  # avant « III. »). Entre deux lignes pleine largeur, la colonne de gauche passe
  # d'abord ; l'ordre dans chaque colonne ne change pas.
  defp columns_in_order(lines, nil), do: lines

  defp columns_in_order(lines, page_w) do
    mid = page_w / 2
    margin = page_w * 0.04
    left? = fn ws -> hd(ws).x < mid end

    full? = fn ws ->
      x0 = ws |> Enum.map(& &1.x) |> Enum.min()
      x1 = ws |> Enum.map(&(&1.x + &1.w)) |> Enum.max()
      x0 < mid - margin and x1 > mid + margin
    end

    lines
    |> Enum.chunk_while(
      [],
      fn ws, acc ->
        if full?.(ws), do: {:cont, Enum.reverse(acc), [ws]}, else: {:cont, [ws | acc]}
      end,
      &{:cont, Enum.reverse(&1), []}
    )
    |> Enum.flat_map(fn band ->
      {full, rest} =
        case band do
          [first | tail] -> if full?.(first), do: {[first], tail}, else: {[], band}
          [] -> {[], []}
        end

      {left, right} = Enum.split_with(rest, left?)
      full ++ left ++ right
    end)
  end

  # Lignes d'un bloc de l'OCR ; si des lignes chevauchent les deux colonnes, la
  # colonne de gauche d'abord, puis celle de droite.
  defp block_lines(block, page_w) do
    parts = block |> Enum.chunk_by(& &1.key) |> Enum.map(&split_columns(&1, page_w))

    if Enum.any?(parts, &(length(&1) >= 2)) do
      mid = page_w / 2
      {left, right} = parts |> Enum.concat() |> Enum.split_with(fn ws -> hd(ws).x < mid end)
      left ++ right
    else
      Enum.concat(parts)
    end
  end

  # Une ligne de l'OCR coupée à chaque grand blanc :
  # - deux colonnes lues ensemble (page du blemmye : « BLEMMYE Classe d'armure
  #   14 ») : blanc qui traverse le milieu de la page ;
  # - cellules d'un tableau (« Lame porte-bonheur   10   20000   une épée
  #   magique ») : blanc d'au moins trois hauteurs de lettre, sauf entre les
  #   colonnes du tableau des caractéristiques (« FOR  DEX  CON »).
  defp split_columns(ws, nil), do: [ws]

  defp split_columns(ws, page_w) do
    mid = page_w / 2
    h = median(Enum.map(ws, & &1.h))

    ws
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.with_index()
    |> Enum.filter(fn {[a, b], _} ->
      gap = b.x - (a.x + a.w)

      (a.x + a.w < mid and b.x > mid and gap >= 2.5 * h) or
        (gap >= 3.0 * h and not (ability_token?(a.text) and ability_token?(b.text)))
    end)
    |> Enum.map(fn {_, k} -> k + 1 end)
    |> then(&split_at(ws, &1))
  end

  defp ability_token?(t),
    do: t =~ ~r/^(FOR|DEX|CON|INT|SAG|CHA|For|Dex|Con|Int|Sag|Cha|\d{1,2}\s*\(.*\)?)$/u

  defp split_at(ws, cuts) do
    {parts, rest, _} =
      Enum.reduce(cuts, {[], ws, 0}, fn cut, {parts, rest, done} ->
        {part, rest} = Enum.split(rest, cut - done)
        {[part | parts], rest, cut}
      end)

    Enum.reverse([rest | parts]) |> Enum.reject(&(&1 == []))
  end

  defp median(list) do
    sorted = Enum.sort(list)
    Enum.at(sorted, div(length(sorted), 2)) * 1.0
  end

  # Décalage entre la page du PDF et le numéro imprimé (couverture et pages de
  # garde non numérotées) : le plus fréquent parmi les numéros lus en marge.
  @doc false
  def page_offset(lines) do
    page_h = lines |> Enum.map(&(&1.y + &1.h)) |> Enum.max(fn -> 0 end)

    lines
    |> Enum.filter(&(&1.y < page_h * 0.06 or &1.y > page_h * 0.92))
    |> Enum.flat_map(fn l ->
      case Regex.run(~r/^\W*(\d{1,4})\b|\b(\d{1,4})\W*$/u, l.text, capture: :all_but_first) do
        nil -> []
        groups -> [l.page - (groups |> Enum.find(&(&1 != "")) |> String.to_integer())]
      end
    end)
    |> Enum.frequencies()
    |> Enum.max_by(&elem(&1, 1), fn -> {0, 0} end)
    |> then(fn {offset, n} -> if n >= 3, do: offset, else: 0 end)
  end

  # Titres courants et numéros de page : lignes des bords haut et bas qui se
  # répètent d'une page à l'autre (ou ne contiennent qu'un nombre).
  @doc false
  def drop_running_heads(lines) do
    page_h = lines |> Enum.map(&(&1.y + &1.h)) |> Enum.max(fn -> 0 end)
    edge? = fn l -> l.y < page_h * 0.06 or l.y > page_h * 0.92 end

    repeated =
      lines
      |> Enum.filter(edge?)
      |> Enum.group_by(&head_key/1, & &1.page)
      |> Enum.filter(fn {k, pages} -> k != "" and length(Enum.uniq(pages)) >= 3 end)
      |> MapSet.new(&elem(&1, 0))

    Enum.reject(lines, fn l ->
      edge?.(l) and (head_key(l) in repeated or l.text =~ ~r/^\W*\d{1,4}\W*$/u)
    end)
  end

  defp head_key(l), do: l.text |> String.downcase() |> String.replace(~r/[^\p{L}]+/u, "")

  # --- Illustrations et plans --------------------------------------------------------------------

  defp regions(pdf, page, words, {gw_px, gh_px, pixels}, {w, h}, dir) do
    gw = div(gw_px, @cell)
    gh = div(gh_px, @cell)
    stats = cell_stats(pixels, gw_px, gw, gh)

    bg =
      stats
      |> Map.values()
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()
      |> then(&Enum.at(&1, div(length(&1), 2)))

    scale = @grid_dpi / @ocr_dpi
    good = Enum.filter(words, &good_word?/1)

    occupied =
      for wd <- good,
          i <-
            div(trunc((wd.y - 10) * scale), @cell)..div(trunc((wd.y + wd.h + 10) * scale), @cell),
          j <-
            div(trunc((wd.x - 10) * scale), @cell)..div(trunc((wd.x + wd.w + 10) * scale), @cell),
          into: MapSet.new(),
          do: {i, j}

    top = trunc(gh * 0.07)
    bottom = gh - trunc(gh * 0.05)

    drawn? = fn i, j ->
      {mean, std} = Map.get(stats, {i, j}, {255.0, 0.0})
      i >= top and i < bottom and (std > 18 or mean < bg - 35)
    end

    content =
      for i <- 0..(gh - 1),
          j <- 0..(gw - 1),
          drawn?.(i, j),
          not MapSet.member?(occupied, {i, j}),
          into: MapSet.new(),
          do: {i, j}

    content = fill_holes(content, occupied, gw, gh)
    coverage = MapSet.size(content) / max(gw * gh, 1)
    # Peinture pleine page (Sydon, le requin) : presque aucun mot (le crédit de
    # l'illustrateur), sur un fond coloré ou sombre (un plan
    # d'ensemble est sur parchemin clair). Ce n'est pas
    # un plan, qui porte des noms de lieux, des numéros ou une échelle.
    painting? = length(good) <= 5 and bg < 140
    full_map? = not painting? and length(good) < 80 and coverage >= 0.35

    # Rectangle candidat pour un plan : la page entière dessinée, la zone dense
    # autour d'une légende lue, ou à défaut le plus grand bloc dense de la page.
    first = map_legend(words)

    # Tout ce qui n'est pas du papier, hors des mots du texte : le cadre d'un
    # plan s'y prolonge, pas sur les lignes du texte courant. Comparé au papier
    # (les cellules les plus claires) et non au fond médian : sur un plan sombre
    # qui couvre la page (l'eau de l'Ultros), le fond médian est le dessin.
    paper =
      stats
      |> Map.values()
      |> Enum.map(&elem(&1, 0))
      |> Enum.sort()
      |> then(&Enum.at(&1, trunc(length(&1) * 0.9)))

    ink? = fn i, j ->
      {mean, std} = Map.get(stats, {i, j}, {255.0, 0.0})
      (std > 18 or mean < paper - 35) and not MapSet.member?(occupied, {i, j})
    end

    candidate =
      cond do
        full_map? ->
          drawn = for i <- 0..(gh - 1), j <- 0..(gw - 1), drawn?.(i, j), do: {i, j}
          {is, js} = Enum.unzip(drawn)

          widen_map(
            {Enum.min(js), Enum.min(is), Enum.max(js) + 1, Enum.max(is) + 1},
            ink?,
            gw,
            gh
          )

        first.anchor != nil ->
          case map_rect(content, div(trunc(first.anchor.y * scale), @cell), gw, gh) do
            {x, y, w, h} -> widen_map({x, y, x + w, y + h}, ink?, gw, gh)
            other -> other
          end

        true ->
          dense_block(content, gw, gh)
      end

    # La légende, souvent en clair sur le dessin, se lit mal sur la page
    # entière : seconde lecture du rectangle candidat, plus finement.
    legend =
      case candidate && legend_pass(pdf, page, candidate, dir) do
        %{anchor: a} = second when a != nil ->
          Enum.max_by([second, first], &String.length(&1.title || ""))

        _ ->
          first
      end

    zone = legend.zone || zone(words)

    cond do
      painting? and first.anchor == nil ->
        crop(pdf, page, {0, 0, gw, gh}, dir, "art", nil, {w, h}, %{title: nil, subtitle: nil})

      full_map? ->
        # Presque sans mots ni échelle : carte d'ensemble (continent, îles).
        overview = length(good) <= 8 and legend.anchor == nil
        crop(pdf, page, candidate, dir, "map", zone, {w, h}, Map.put(legend, :overview, overview))

      # Plan sur une partie de la page (texte au-dessous ou à côté) : repéré par
      # sa légende (« 1 case = 1,5 m », « (Zone E) »).
      candidate != nil and legend.anchor != nil ->
        crop(pdf, page, candidate, dir, "map", zone, {w, h}, legend)

      true ->
        content
        |> art_rects(occupied, gw, gh)
        |> Enum.with_index(1)
        |> Enum.flat_map(fn {rect, n} ->
          # Dessin couvert de noms de lieux (« LES TERRES CENTRALES », les
          # constellations) : une carte d'ensemble, pas une illustration.
          inside = words_in(good, rect, scale)
          role = if overview_words?(inside), do: "map", else: "art"
          legend = %{title: nil, subtitle: nil, overview: role == "map"}
          crop(pdf, page, rect, dir, role, nil, {w, h}, legend, n)
        end)
    end
  end

  # Capture d'un plan un peu plus large que le bloc repéré : le dessin dépasse
  # souvent des bandes du haut et du bas écartées pour les titres courants, ou
  # du bloc dense (cadre, titre en clair, disque au bord). On prolonge le cadre
  # tant que les lignes restent dessinées sur au moins 30 % de sa largeur hors
  # des mots du texte (une ligne de texte ou un numéro de page n'y suffit pas),
  # puis on laisse une cellule de marge tout autour (≈ 5 mm), dans la page.
  @doc false
  def widen_map({x0, y0, x1, y1}, ink?, gw, gh) do
    dense? = fn i ->
      Enum.count(x0..(x1 - 1), &ink?.(i, &1)) >= 0.3 * (x1 - x0)
    end

    y0 =
      Enum.reduce_while((y0 - 1)..0//-1, y0, &if(dense?.(&1), do: {:cont, &1}, else: {:halt, &2}))

    y1 =
      Enum.reduce_while(
        y1..(gh - 1)//1,
        y1,
        &if(dense?.(&1), do: {:cont, &1 + 1}, else: {:halt, &2})
      )

    {x0, y0, x1, y1} = {max(x0 - 1, 0), max(y0 - 1, 0), min(x1 + 1, gw), min(y1 + 1, gh)}
    {x0, y0, x1 - x0, y1 - y0}
  end

  defp words_in(words, {x, y, w, h}, scale) do
    Enum.filter(words, fn wd ->
      j = wd.x * scale / @cell
      i = wd.y * scale / @cell
      j >= x and j <= x + w and i >= y and i <= y + h
    end)
  end

  @overview_title ~r/\b(TERRES|CONTINENT|CONSTELLATIONS?|ARCHIPEL|R[ÉE]GION|ROYAUME)\b/u

  # Noms de lieux : surtout des mots en capitales (le texte courant est en minuscules).
  defp overview_words?(inside) do
    caps = Enum.count(inside, &(String.upcase(&1.text) == &1.text))

    (length(inside) >= 8 and caps >= 0.6 * length(inside)) or
      Enum.any?(inside, &(&1.text =~ @overview_title))
  end

  # Illustrations de la page : chaque bloc de dessin d'un seul tenant, cadré en
  # entier — et non le plus grand rectangle intérieur, qui rognait les dessins
  # détourés (Versi). Le cadre est resserré sur les lignes et colonnes bien
  # remplies : une ombre fine le long du bord de page ne l'étire pas sur le texte.
  # Colonnes d'abord : la colonne de texte voisine écartée, la tête d'un
  # portrait (plus étroite que les épaules) reste dans le cadre (Acaste).
  @art_min_share 0.03
  @art_max 4
  @art_fill 0.25

  def art_rects(content, occupied, gw, gh) do
    content
    |> components()
    |> Enum.filter(&(length(&1) >= gw * gh * @art_min_share / 3))
    |> Enum.map(fn cells ->
      {x, y, rw, rh} = rect = bounding_rect(cells)
      inside = MapSet.new(cells)

      text =
        Enum.count(occupied, fn {i, j} = c ->
          i >= y and i < y + rh and j >= x and j < x + rw and not MapSet.member?(inside, c)
        end)

      if text > rw * rh * 0.15, do: tight_rect(cells), else: rect
    end)
    |> merge_stacked()
    |> Enum.filter(fn {_, _, rw, rh} -> rw * rh >= gw * gh * @art_min_share end)
    |> Enum.filter(fn {_, _, rw, rh} -> rw >= 6 and rh >= 6 end)
    |> Enum.sort_by(fn {_, _, rw, rh} -> -rw * rh end)
    |> Enum.take(@art_max)
    |> Enum.sort_by(fn {x, y, _, _} -> {y, x} end)
  end

  @doc """
  Réunit les rectangles d'un même dessin coupé en deux à l'horizontale : un
  plan dont le titre en gros (« ÎLE INDIGO », « ÎLE DE YONDER ») est lu comme
  du texte, ce qui détache la bande du bas. Deux rectangles qui se chevauchent
  ou se touchent (une cellule d'écart au plus) l'un au-dessus de l'autre, sur
  au moins 80 % de la largeur du plus large, n'en font qu'un.
  """
  def merge_stacked(rects) do
    case find_stacked(rects) do
      nil -> rects
      {a, b} -> merge_stacked([union(a, b) | rects -- [a, b]])
    end
  end

  defp find_stacked(rects) do
    pairs = for a <- rects, b <- rects, a < b, do: {a, b}
    Enum.find(pairs, fn {a, b} -> stacked?(a, b) or stacked?(b, a) end)
  end

  # `b` sous `a` (ou le chevauche), sur presque la même largeur que le plus large.
  defp stacked?({ax, ay, aw, ah}, {bx, by, bw, bh}) do
    overlap = min(ax + aw, bx + bw) - max(ax, bx)

    overlap >= 0.8 * max(aw, bw) and by >= ay and by <= ay + ah + 1 and
      by + bh >= ay + ah
  end

  defp union({ax, ay, aw, ah}, {bx, by, bw, bh}) do
    {x0, y0} = {min(ax, bx), min(ay, by)}
    {x0, y0, max(ax + aw, bx + bw) - x0, max(ay + ah, by + bh) - y0}
  end

  defp bounding_rect(cells) do
    {is, js} = Enum.unzip(cells)
    {x, y} = {Enum.min(js), Enum.min(is)}
    {x, y, Enum.max(js) - x + 1, Enum.max(is) - y + 1}
  end

  defp tight_rect(cells) do
    {is, js} = Enum.unzip(cells)
    {x0, x1} = dense_run(js, Enum.max(is) - Enum.min(is) + 1)
    inner = Enum.filter(cells, fn {_, j} -> j >= x0 and j <= x1 end)
    {is, _} = Enum.unzip(inner)
    {y0, y1} = dense_run(is, x1 - x0 + 1)
    {x0, y0, x1 - x0 + 1, y1 - y0 + 1}
  end

  # Plus longue suite de rangs (lignes ou colonnes) où le dessin occupe au moins
  # @art_fill de la largeur `span`.
  defp dense_run(coords, span) do
    counts = Enum.frequencies(coords)
    {lo, hi} = Enum.min_max(coords)

    {best, _} =
      Enum.reduce(lo..hi, {{lo, lo, 0}, nil}, fn k, {{_, _, best_len} = best, start} ->
        if Map.get(counts, k, 0) >= span * @art_fill do
          start = start || k
          len = k - start + 1
          {if(len > best_len, do: {start, k, len}, else: best), start}
        else
          {best, nil}
        end
      end)

    {a, b, _} = best
    {a, b}
  end

  # Composantes connexes (voisinage de 2 cellules : un trait fin ne coupe pas un dessin).
  defp components(cells) do
    {comps, _} =
      Enum.reduce(cells, {[], cells}, fn cell, {comps, left} ->
        if MapSet.member?(left, cell) do
          {comp, left} = flood([cell], MapSet.delete(left, cell), [cell])
          {[comp | comps], left}
        else
          {comps, left}
        end
      end)

    comps
  end

  defp flood([], left, acc), do: {acc, left}

  defp flood([{i, j} | queue], left, acc) do
    near =
      for di <- -2..2, dj <- -2..2, MapSet.member?(left, {i + di, j + dj}), do: {i + di, j + dj}

    left = Enum.reduce(near, left, &MapSet.delete(&2, &1))
    flood(near ++ queue, left, near ++ acc)
  end

  # --- Légende des plans --------------------------------------------------------------------
  #
  #   TEMPLE DE          ← titre (le nom du donjon)
  #   L'ORACLE
  #   1 case = 1,5 m     ← échelle (ancre de la légende)
  #   Gouffre (Zone O)   ← sous-titre (le niveau) et zone des lieux
  #
  # Sans échelle, « (Zone E) » sert d'ancre. Une parenthèse du titre
  # (« LES MINES DE MITHRAL (NIVEAU SUPÉRIEUR) ») est le sous-titre.

  @scale ~r/\b[1lI]\s*(?:case|carr[ée]|carreau|cm|pouce)s?\s*[=:-]\s*\d/iu
  @zone_re ~r/\(?\s*(?i:zone)\s+([A-Z]{1,2})\s*[)}\]]/u
  @legend_dpi 300
  @no_legend %{anchor: nil, title: nil, subtitle: nil, zone: nil}

  @doc false
  def map_legend(words) do
    lines =
      words
      |> Enum.chunk_by(& &1.key)
      |> Enum.map(fn ws ->
        %{
          text: Enum.map_join(ws, " ", & &1.text),
          # Mots sûrs du titre : au moins deux lettres, bien reconnus.
          clean:
            ws
            |> Enum.filter(&(&1.conf >= 40 and &1.text =~ ~r/\p{L}.*\p{L}/u))
            |> Enum.map_join(" ", & &1.text),
          x: ws |> Enum.map(& &1.x) |> Enum.min(),
          y: ws |> Enum.map(& &1.y) |> Enum.min(),
          h: ws |> Enum.map(& &1.h) |> Enum.max()
        }
      end)

    scale = Enum.find(lines, &(&1.text =~ @scale))
    anchor = scale || Enum.find(lines, &(&1.text =~ @zone_re))

    case anchor do
      nil ->
        @no_legend

      anchor ->
        near = fn l -> abs(l.x - anchor.x) < 12 * anchor.h end

        title_lines =
          lines
          |> Enum.filter(&(&1.y < anchor.y and near.(&1) and &1.clean != ""))
          |> Enum.sort_by(& &1.y, :desc)
          |> Enum.reduce_while({anchor, []}, fn l, {prev, acc} ->
            gap = prev.y - (l.y + l.h)

            # Écart large : une ligne du titre en très grandes lettres peut manquer.
            if gap <= 3.5 * max(l.h, prev.h) and capitals?(l.clean),
              do: {:cont, {l, [l | acc]}},
              else: {:halt, {prev, acc}}
          end)
          |> elem(1)

        {title, in_title} =
          title_lines
          |> Enum.map_join(" ", & &1.clean)
          |> split_parenthesis()

        # Sous-titre : sous l'échelle seulement (« Gouffre (Zone O) »).
        below =
          if scale,
            do:
              lines
              |> Enum.filter(&(&1.y > scale.y and &1.y - scale.y < 3 * scale.h and near.(&1)))
              |> Enum.sort_by(& &1.y),
            else: []

        legend_text = Enum.map_join([anchor | title_lines] ++ below, " ", & &1.text)

        zone =
          case Regex.run(@zone_re, legend_text) do
            [_, z] -> z
            _ -> nil
          end

        subtitle =
          below
          |> Enum.map_join(" ", & &1.text)
          |> String.replace(@zone_re, "")
          |> String.replace(~r/[^\p{L}' ’-]/u, "")
          |> String.trim()

        %{
          anchor: anchor,
          title: title,
          subtitle: blank_to_nil(in_title) || blank_to_nil(subtitle),
          zone: zone
        }
    end
  end

  # Ligne de titre : surtout des capitales (le bruit de l'OCR, lui, est mêlé).
  defp capitals?(text) do
    letters = String.replace(text, ~r/[^\p{L}]/u, "")
    upper = String.replace(letters, ~r/[^\p{Lu}]/u, "")
    String.length(letters) >= 2 and String.length(upper) >= String.length(letters) * 0.5
  end

  # « LES MINES DE MITHRAL (NIVEAU SUPÉRIEUR) » → {« LES MINES DE MITHRAL », « NIVEAU SUPÉRIEUR »}.
  defp split_parenthesis(text) do
    case Regex.run(~r/^(.*?)\s*\(([^)]*)\)?\s*$/u, text) do
      [_, title, sub] -> {blank_to_nil(String.trim(title)), String.trim(sub)}
      _ -> {blank_to_nil(String.trim(text)), nil}
    end
  end

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(""), do: nil
  defp blank_to_nil(s), do: s

  # Seconde lecture du rectangle (en cellules) à 300 ppp, en texte épars, par
  # quatre tuiles qui se chevauchent : sur le plan entier, Tesseract se perd
  # dans le dessin. Sans `--dpi` : la résolution déclarée dégrade ici la lecture.
  # Puis une lecture centrée sur la légende trouvée. Le plus long titre l'emporte.
  defp legend_pass(pdf, page, {x, y, w, h}, dir) do
    f = @legend_dpi / @grid_dpi * @cell
    {px, py, pw, ph} = {trunc(x * f), trunc(y * f), trunc(w * f), trunc(h * f)}
    {tw, th} = {trunc(pw * 0.6), trunc(ph * 0.6)}

    tiles =
      for {ox, i} <- Enum.with_index([px, px + pw - tw]),
          {oy, j} <- Enum.with_index([py, py + ph - th]) do
        read_tile(pdf, page, {ox, oy, tw, th}, dir, "legend-#{page}-#{i}#{j}")
      end
      |> Enum.filter(& &1.anchor)

    focused =
      case Enum.max_by(tiles, &String.length(&1.title || ""), fn -> nil end) do
        nil ->
          []

        %{anchor: a} ->
          {ax, ay} = {max(a.x - 25 * a.h, 0), max(a.y - 30 * a.h, 0)}
          [read_tile(pdf, page, {ax, ay, 50 * a.h, 38 * a.h}, dir, "legend-#{page}-f")]
      end

    (focused ++ tiles)
    |> Enum.filter(& &1.anchor)
    |> Enum.max_by(&String.length(&1.title || ""), fn -> @no_legend end)
  end

  # Légende d'une découpe ; ses coordonnées sont ramenées à la page (300 ppp).
  defp read_tile(pdf, page, {ox, oy, tw, th}, dir, name) do
    base = Path.join([dir, "ocr-tmp", name])

    args =
      ~w(-r #{@legend_dpi} -gray -f #{page} -l #{page} -x #{ox} -y #{oy} -W #{tw} -H #{th} -singlefile) ++
        [pdf, base]

    with {:ok, _} <- cmd("pdftoppm", args),
         {:ok, tsv} <-
           cmd(
             "tesseract",
             [base <> ".pgm", "stdout", "-l", "fra", "--psm", "11"] ++
               ["-c", "debug_file=/dev/null", "tsv"],
             env: [{"OMP_THREAD_LIMIT", "1"}]
           ) do
      File.rm(base <> ".pgm")

      tsv
      |> parse_tsv()
      |> Enum.filter(&(&1.conf >= 30))
      |> Enum.map(&%{&1 | x: &1.x + ox, y: &1.y + oy})
      |> map_legend()
    else
      _ -> @no_legend
    end
  end

  # Rectangle d'un plan à partir d'une rangée : rangées de cellules surtout
  # dessinées (le texte courant en a peu, ses mots étant exclus), puis colonnes
  # dessinées sur la plupart de ces rangées.
  defp map_rect(content, row, gw, gh) do
    dense? = dense_rows(content, gw, 0.25)

    case Enum.find(
           Enum.flat_map(0..4, &[row - &1, row + &1]),
           &(&1 in 0..(gh - 1) and dense?.(&1))
         ) do
      nil -> nil
      seed -> block_at(content, seed, dense?, gw, gh)
    end
  end

  # Plus grand bloc de rangées très dessinées (plan sans légende lue sur la page).
  defp dense_block(content, gw, gh) do
    dense? = dense_rows(content, gw, 0.5)

    0..(gh - 1)
    |> Enum.filter(dense?)
    |> Enum.reduce([], fn i, acc ->
      case acc do
        [{a, b} | rest] when i - b <= 3 -> [{a, i} | rest]
        _ -> [{i, i} | acc]
      end
    end)
    |> Enum.max_by(fn {a, b} -> b - a end, fn -> nil end)
    |> case do
      {a, b} when b - a + 1 >= gh * 0.25 ->
        block_at(content, a, dense_rows(content, gw, 0.25), gw, gh)

      _ ->
        nil
    end
  end

  defp dense_rows(content, gw, ratio) do
    density =
      Enum.reduce(content, %{}, fn {i, _j}, acc -> Map.update(acc, i, 1, &(&1 + 1)) end)

    fn i -> Map.get(density, i, 0) >= gw * ratio end
  end

  defp block_at(content, seed, dense?, gw, gh) do
    top = extend(seed, -1, dense?, gh)
    bottom = extend(seed, 1, dense?, gh)
    rows = bottom - top + 1

    cols =
      for j <- 0..(gw - 1),
          Enum.count(top..bottom, &MapSet.member?(content, {&1, j})) >= rows * 0.4,
          do: j

    case cols do
      [] ->
        nil

      _ ->
        {left, right} = Enum.min_max(cols)

        if rows >= gh * 0.2 and right - left + 1 >= gw * 0.3,
          do: {left, top, right - left + 1, rows}
    end
  end

  # Étend la plage de rangées denses, en sautant jusqu'à deux rangées creuses
  # (titre ou numéros sur le plan).
  defp extend(i, step, dense?, gh) do
    Enum.reduce_while(Stream.iterate(i + step, &(&1 + step)), {i, 0}, fn k, {last, gap} ->
      cond do
        k < 0 or k >= gh -> {:halt, {last, gap}}
        dense?.(k) -> {:cont, {k, 0}}
        gap < 2 -> {:cont, {last, gap + 1}}
        true -> {:halt, {last, gap}}
      end
    end)
    |> elem(0)
  end

  defp good_word?(w),
    do: w.conf >= 60 and w.h < 80 and String.match?(w.text, ~r/[\p{L}\d]/u)

  # « 1 carré = 1,5 m (Zone T) » : lettre des lieux du plan.
  defp zone(words) do
    text = Enum.map_join(words, " ", & &1.text)

    case Regex.run(~r/\(\s*Zone\s+([A-Z]{1,2})\s*\)/u, text) do
      [_, z] -> z
      _ -> nil
    end
  end

  defp cell_stats(pixels, row_len, gw, gh) do
    for i <- 0..(gh - 1), j <- 0..(gw - 1), into: %{} do
      bytes =
        for r <- 0..(@cell - 1), into: <<>> do
          binary_part(pixels, (i * @cell + r) * row_len + j * @cell, @cell)
        end

      list = :binary.bin_to_list(bytes)
      n = length(list)
      mean = Enum.sum(list) / n
      var = Enum.reduce(list, 0.0, fn v, acc -> acc + (v - mean) * (v - mean) end) / n
      {{i, j}, {mean, :math.sqrt(var)}}
    end
  end

  # Une cellule vide entourée de dessin (≥ 5 voisines) fait partie du dessin.
  defp fill_holes(content, occupied, gw, gh) do
    for i <- 1..(gh - 2)//1,
        j <- 1..(gw - 2)//1,
        not MapSet.member?(content, {i, j}),
        not MapSet.member?(occupied, {i, j}),
        Enum.count(
          for(di <- -1..1, dj <- -1..1, do: {i + di, j + dj}),
          &MapSet.member?(content, &1)
        ) >= 5,
        reduce: content do
      acc -> MapSet.put(acc, {i, j})
    end
  end

  @doc "Plus grand rectangle de cellules de `cells` : `{aire, {x, y, w, h}}`."
  def largest_rectangle(cells, gw, gh) do
    {best, _} =
      Enum.reduce(0..(gh - 1)//1, {{0, nil}, List.duplicate(0, gw)}, fn i, {best, hist} ->
        hist =
          hist
          |> Enum.with_index()
          |> Enum.map(fn {v, j} -> if MapSet.member?(cells, {i, j}), do: v + 1, else: 0 end)

        {max_in_histogram(hist, i, best), hist}
      end)

    best
  end

  defp max_in_histogram(hist, row, best) do
    {best, _stack} =
      (hist ++ [0])
      |> Enum.with_index()
      |> Enum.reduce({best, []}, fn {hj, j}, {best, stack} ->
        {best, stack, start} = pop(stack, hj, j, row, best, j)
        {best, [{start, hj} | stack]}
      end)

    best
  end

  defp pop([{s, hh} | rest], hj, j, row, {area, _} = best, _start) when hh >= hj do
    a = hh * (j - s)
    best = if a > area, do: {a, {s, row - hh + 1, j - s, hh}}, else: best
    pop(rest, hj, j, row, best, s)
  end

  defp pop(stack, _hj, _j, _row, best, start), do: {best, stack, start}

  # Découpe en couleur de la zone (en cellules) dans le PDF.
  defp crop(pdf, page, {x, y, w, h}, dir, role, zone, _ocr_size, legend, n \\ 1) do
    f = @crop_dpi / @grid_dpi * @cell
    key = "img-#{pad(page)}-#{pad(n)}"
    base = Path.join(dir, key)

    args =
      ~w(-png -r #{@crop_dpi} -f #{page} -l #{page} -x #{trunc(x * f)} -y #{trunc(y * f)} -W #{trunc(w * f)} -H #{trunc(h * f)} -singlefile) ++
        [pdf, base]

    case cmd("pdftoppm", args) do
      {:ok, _} ->
        [
          %Image{
            key: key,
            page: page,
            width: trunc(w * f),
            height: trunc(h * f),
            path: base <> ".png",
            role: role,
            zone: zone,
            title: legend.title,
            subtitle: legend.subtitle,
            overview: Map.get(legend, :overview, false),
            box: box({x, y, w, h})
          }
        ]

      _ ->
        []
    end
  end

  # Rectangle (en cellules) en pixels des lignes OCR.
  defp box({x, y, w, h}) do
    k = @ocr_dpi / @grid_dpi * @cell

    %{
      "x" => round(x * k),
      "y" => round(y * k),
      "x1" => round((x + w) * k),
      "y1" => round((y + h) * k)
    }
  end

  defp pad(n), do: n |> Integer.to_string() |> String.pad_leading(3, "0")

  # --- PGM ------------------------------------------------------------------------------------------

  defp read_pgm(path) do
    with {:ok, bin} <- File.read(path),
         {:ok, {w, h, offset}} <- pgm_header(bin) do
      {:ok, {w, h, binary_part(bin, offset, w * h)}}
    end
  end

  defp pgm_size(path) do
    with {:ok, io} <- File.open(path, [:read, :binary]),
         head = IO.binread(io, 64),
         :ok <- File.close(io),
         {:ok, {w, h, _}} <- pgm_header(head) do
      {:ok, {w, h}}
    end
  end

  # « P5 <l> <h> <max> » suivi d'un octet blanc, puis les pixels.
  defp pgm_header(bin) do
    case Regex.run(~r/\AP5\s+(\d+)\s+(\d+)\s+(\d+)\s/, bin, return: :index) do
      [{0, len}, {ws, wl}, {hs, hl}, _] ->
        w = bin |> binary_part(ws, wl) |> String.to_integer()
        h = bin |> binary_part(hs, hl) |> String.to_integer()
        {:ok, {w, h, len}}

      _ ->
        {:error, :bad_pgm}
    end
  end

  defp cmd(name, args, opts \\ []) do
    case System.find_executable(name) do
      nil ->
        {:error, {:missing_tool, name}}

      exe ->
        case System.cmd(exe, args, Keyword.merge([stderr_to_stdout: false], opts)) do
          {out, 0} -> {:ok, out}
          {_out, code} -> {:error, {name, code}}
        end
    end
  end
end
