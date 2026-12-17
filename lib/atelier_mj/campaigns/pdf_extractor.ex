defmodule AtelierMj.Campaigns.PdfExtractor do
  @moduledoc """
  Extraction du contenu d'un PDF avec les outils Poppler (`pdftotext`,
  `pdfimages`, `pdfinfo`, `pdftoppm`) :

  - les lignes de texte avec leur page, leur position et leur hauteur (qui
    permet de distinguer titres et texte courant) ;
  - les images intégrées (plans, illustrations) avec leur page et leur taille.
  """

  defmodule Line do
    @moduledoc false
    @derive Jason.Encoder
    defstruct [:page, :x, :y, :h, :text, :x1]
  end

  defmodule Image do
    @moduledoc false
    @derive Jason.Encoder
    defstruct [
      :key,
      :page,
      :width,
      :height,
      :path,
      :role,
      :zone,
      :title,
      :subtitle,
      :overview,
      # Emplacement sur la page (pixels de l'OCR, 200 ppp) : %{"x", "y", "x1", "y1"}.
      :box,
      markers: [],
      title_words: []
    ]
  end

  @doc "Vérifie que les outils Poppler sont installés."
  def available? do
    Enum.all?(~w(pdftotext pdfimages pdfinfo pdftoppm), &System.find_executable/1)
  end

  def page_count(pdf) do
    with {:ok, out} <- run("pdfinfo", [pdf]) do
      case Regex.run(~r/^Pages:\s+(\d+)/m, out) do
        [_, n] -> {:ok, String.to_integer(n)}
        _ -> {:error, :not_a_pdf}
      end
    end
  end

  @doc """
  La couche de texte est-elle exploitable ? Non quand le PDF est numérisé
  (pas de texte) ou que son texte OCR est découpé en fragments de lettres :
  la longueur moyenne des mots d'un échantillon de pages est alors très
  inférieure à celle d'un texte normal (≈ 4,5 lettres en français).
  """
  def text_layer_usable?(pdf, pages) do
    sample = Enum.uniq(for i <- 0..9, do: max(1, round(pages * (i + 0.5) / 10)))

    words =
      Enum.flat_map(sample, fn p ->
        case run("pdftotext", ["-f", "#{p}", "-l", "#{p}", "-enc", "UTF-8", pdf, "-"]) do
          {:ok, text} -> Regex.scan(~r/[\p{L}]+/u, text) |> List.flatten()
          _ -> []
        end
      end)

    count = length(words)
    mean = if count > 0, do: Enum.sum(Enum.map(words, &String.length/1)) / count, else: 0

    count >= 20 * length(sample) and mean >= 3.0
  end

  @doc """
  Signets du PDF (premier niveau) : `[%{title, page}]`, lus avec `mutool`
  s'il est installé (sinon liste vide).
  """
  def outline(pdf) do
    case run("mutool", ["show", pdf, "outline"]) do
      {:ok, out} ->
        for line <- String.split(out, "\n"),
            [_, title, page] <- [Regex.run(~r/^[|+-]\t"(.*)"\t#page=(\d+)/u, line)] do
          %{title: pdf_doc_text(title), page: String.to_integer(page)}
        end

      _ ->
        []
    end
  end

  # Titres du sommaire en PDFDocEncoding : guillemets et apostrophes typographiques
  # (octets 0x8D–0x90) lus comme des caractères de contrôle (« l\u0090Ultros »).
  defp pdf_doc_text(text) do
    text
    |> String.replace("\u008D", "“")
    |> String.replace("\u008E", "”")
    |> String.replace("\u008F", "‘")
    |> String.replace("\u0090", "’")
  end

  @doc "Lignes de texte de tout le document (ou des pages `first..last`)."
  def lines(pdf, opts \\ []) do
    range = if r = opts[:pages], do: ["-f", "#{r.first}", "-l", "#{r.last}"], else: []

    with {:ok, html} <-
           run("pdftotext", ["-bbox-layout", "-enc", "UTF-8"] ++ range ++ [pdf, "-"]),
         {:ok, doc} <- Floki.parse_document(html) do
      first = if r = opts[:pages], do: r.first, else: 1

      lines =
        doc
        |> Floki.find("page")
        |> Enum.with_index(first)
        |> Enum.flat_map(fn {page, n} ->
          for line <- Floki.find(page, "line") do
            words = line |> Floki.find("word") |> Enum.map(&Floki.text/1)
            {x, y, h} = box(line)
            x1 = line |> elem(1) |> List.keyfind("xmax", 0) |> elem(1) |> Float.parse() |> elem(0)
            %Line{page: n, x: x, y: y, h: h, x1: x1, text: Enum.join(words, " ")}
          end
        end)
        |> Enum.reject(&(String.trim(&1.text) == ""))

      {:ok, lines}
    end
  end

  defp box({_tag, attrs, _}) do
    get = fn k -> attrs |> List.keyfind(k, 0) |> elem(1) |> Float.parse() |> elem(0) end
    {get.("xmin"), get.("ymin"), get.("ymax") - get.("ymin")}
  end

  @doc "Extrait les images intégrées en PNG dans `dir`. Retourne leur liste."
  def images(pdf, dir, opts \\ []) do
    min_side = Keyword.get(opts, :min_side, 150)
    File.mkdir_p!(dir)

    with {:ok, listing} <- run("pdfimages", ["-list", pdf]),
         {:ok, _} <- run("pdfimages", ["-png", "-p", pdf, Path.join(dir, "img")]) do
      sizes = parse_listing(listing)

      images =
        dir
        |> File.ls!()
        |> Enum.filter(&String.match?(&1, ~r/^img-\d+-\d+\.png$/))
        |> Enum.sort()
        |> Enum.flat_map(fn file ->
          [_, page, num] = Regex.run(~r/^img-(\d+)-(\d+)\.png$/, file)
          path = Path.join(dir, file)
          {w, h} = Map.get(sizes, String.to_integer(num), {0, 0})

          cond do
            # Masques, petits ornements : supprimés.
            w < min_side or h < min_side or Map.get(sizes, {:smask, String.to_integer(num)}) ->
              File.rm(path)
              []

            true ->
              [
                %Image{
                  key: Path.rootname(file),
                  page: String.to_integer(page),
                  width: w,
                  height: h,
                  path: path
                }
              ]
          end
        end)

      {:ok, images}
    end
  end

  # « page num type width height … » ; type « smask » = masque de transparence.
  defp parse_listing(listing) do
    listing
    |> String.split("\n")
    |> Enum.flat_map(fn line ->
      case String.split(line) do
        [_page, num, type, w, h | _] ->
          with {n, ""} <- Integer.parse(num),
               {wi, ""} <- Integer.parse(w),
               {hi, ""} <- Integer.parse(h) do
            if type in ["smask", "mask", "stencil"],
              do: [{{:smask, n}, true}],
              else: [{n, {wi, hi}}]
          else
            _ -> []
          end

        _ ->
          []
      end
    end)
    |> Map.new()
  end

  @doc """
  Couverture (page 1) à 100 ppp, sans la bande du bas (3 %) où les boutiques
  impriment leur filigrane d'achat (nom et n° de commande).
  """
  def render_cover(pdf, dest) do
    dpi = 100

    with {:ok, info} <- run("pdfinfo", ["-f", "1", "-l", "1", pdf]),
         [_, w, h] <- Regex.run(~r/Page\s+1\s+size:\s+([\d.]+)\s+x\s+([\d.]+)/, info) do
      {w, _} = Float.parse(w)
      {h, _} = Float.parse(h)
      width = trunc(w / 72 * dpi)
      height = trunc(h / 72 * dpi * 0.97)

      run("pdftoppm", [
        "-png",
        "-r",
        "#{dpi}",
        "-f",
        "1",
        "-l",
        "1",
        "-x",
        "0",
        "-y",
        "0",
        "-W",
        "#{width}",
        "-H",
        "#{height}",
        "-singlefile",
        pdf,
        Path.rootname(dest)
      ])
    else
      _ -> {:error, :no_cover}
    end
  end

  @doc "Rendu d'une page entière en PNG (plan vectoriel, page de carte…)."
  def render_page(pdf, page, dest, dpi \\ 150) do
    base = Path.rootname(dest)

    with {:ok, _} <-
           run("pdftoppm", [
             "-png",
             "-r",
             "#{dpi}",
             "-f",
             "#{page}",
             "-l",
             "#{page}",
             "-singlefile",
             pdf,
             base
           ]) do
      {:ok, base <> ".png"}
    end
  end

  defp run(cmd, args) do
    case System.find_executable(cmd) do
      nil ->
        {:error, {:missing_tool, cmd}}

      exe ->
        case System.cmd(exe, args, stderr_to_stdout: false) do
          {out, 0} -> {:ok, out}
          {out, code} -> {:error, {cmd, code, String.slice(out, 0, 300)}}
        end
    end
  end
end
