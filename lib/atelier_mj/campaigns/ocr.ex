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
    lines = results |> Enum.flat_map(&elem(&1, 0)) |> drop_running_heads()
    images = Enum.flat_map(results, &elem(&1, 1))
    {:ok, lines, images}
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
      lines = lines(words, n, h)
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

  defp lines(words, page, page_h) do
    words
    |> Enum.chunk_by(& &1.key)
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
              y: y,
              h: median(Enum.map(ws, & &1.h)),
              text: text
            }
          ]
      end
    end)
  end

  defp median(list) do
    sorted = Enum.sort(list)
    Enum.at(sorted, div(length(sorted), 2)) * 1.0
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

    cond do
      length(good) < 80 and coverage >= 0.35 ->
        drawn = for i <- 0..(gh - 1), j <- 0..(gw - 1), drawn?.(i, j), do: {i, j}
        {is, js} = Enum.unzip(drawn)

        rect =
          {Enum.min(js), Enum.min(is), Enum.max(js) - Enum.min(js) + 1,
           Enum.max(is) - Enum.min(is) + 1}

        crop(pdf, page, rect, dir, "map", zone(words), {w, h})

      true ->
        case largest_rectangle(content, gw, gh) do
          {area, {_x, _y, rw, rh} = rect} when area >= gw * gh * 0.05 and rw >= 6 and rh >= 6 ->
            crop(pdf, page, rect, dir, "art", nil, {w, h})

          _ ->
            []
        end
    end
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
  defp crop(pdf, page, {x, y, w, h}, dir, role, zone, _ocr_size) do
    f = @crop_dpi / @grid_dpi * @cell
    key = "img-#{pad(page)}-001"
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
            zone: zone
          }
        ]

      _ ->
        []
    end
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
