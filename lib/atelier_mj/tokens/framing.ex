defmodule AtelierMj.Tokens.Framing do
  @moduledoc """
  Cadrage d'une illustration sur son sujet, pour un jeton rond ou carré.

  L'image est réduite en niveaux de gris (`mutool draw`). Le sujet est fait des
  pixels qui s'écartent du fond (couleur des bords). On garde un carré autour
  du sujet : en haut d'une silhouette plus haute que large, là où est la tête ;
  au centre sinon. Si les bords ne sont pas unis (peinture pleine page), c'est
  le carré le plus riche en détails.

  Le résultat (`%{"x", "y", "w", "h"}`, fractions de l'image) est `nil` quand
  l'image ne peut pas être lue : le jeton montre alors l'image entière.
  """

  require Logger

  @size 96

  @doc "Cadrage du fichier image `path`, ou nil."
  def crop(path) do
    face_crop(path) || subject_crop_of(path)
  end

  # Un visage net (personnage, PNJ) : la tête, avec un peu d'air et les épaules.
  defp face_crop(path) do
    with {:ok, info} <- AtelierMj.ImageInfo.read(path),
         [_ | _] = faces <- AtelierMj.Faces.detect(path) do
      face_square(faces, info.width, info.height)
    else
      _ -> nil
    end
  end

  @doc """
  Carré autour du visage le plus marquant (grand et sûr) : environ 2,6 fois sa
  taille, la tête dans le haut du carré. Nil sans visage assez sûr.
  """
  def face_square(faces, iw, ih) do
    faces
    |> Enum.filter(&(&1["score"] >= 0.65))
    |> Enum.max_by(&(&1["w"] * iw * &1["h"] * ih * &1["score"]), fn -> nil end)
    |> case do
      nil ->
        nil

      f ->
        fw = f["w"] * iw
        fh = f["h"] * ih
        short = min(iw, ih)
        side = (max(fw, fh) * 2.6) |> max(short * 0.3) |> min(short)
        cx = (f["x"] + f["w"] / 2) * iw
        cy = (f["y"] + f["h"] / 2) * ih + fh * 0.35

        fractions(
          clamp(cx - side / 2, 0, iw - side),
          clamp(cy - side / 2, 0, ih - side),
          side,
          iw,
          ih
        )
    end
  end

  defp subject_crop_of(path) do
    with exe when is_binary(exe) <- System.find_executable("mutool"),
         {:ok, {w, h, pixels}} <- render(exe, path) do
      subject_crop(w, h, gray(pixels), skin(pixels))
    else
      _ -> nil
    end
  rescue
    e ->
      Logger.warning("Cadrage impossible : #{Exception.message(e)}")
      nil
  end

  defp render(exe, path) do
    out = Path.join(System.tmp_dir!(), "framing-#{System.unique_integer([:positive])}.ppm")

    try do
      args = ["draw", "-q", "-F", "ppm", "-w", "#{@size}", "-h", "#{@size}", "-o", out, path]

      case System.cmd(exe, args, stderr_to_stdout: true) do
        {_, 0} -> out |> File.read!() |> parse_ppm()
        _ -> :error
      end
    after
      File.rm(out)
    end
  end

  defp parse_ppm(bin) do
    case Regex.run(~r/\AP6\s+(\d+)\s+(\d+)\s+(\d+)\s/, bin, return: :index) do
      [{0, len}, {ws, wl}, {hs, hl} | _] ->
        w = bin |> binary_part(ws, wl) |> String.to_integer()
        h = bin |> binary_part(hs, hl) |> String.to_integer()
        pixels = binary_part(bin, len, w * h * 3)
        {:ok, {w, h, pixels}}

      _ ->
        :error
    end
  end

  defp gray(rgb), do: for(<<r, g, b <- rgb>>, into: <<>>, do: <<div(r * 3 + g * 6 + b, 10)>>)

  # Teinte de peau (règle RVB classique, peaux claires à foncées) : 1, sinon 0.
  defp skin(rgb) do
    for <<r, g, b <- rgb>>, into: <<>> do
      hi = max(r, max(g, b))
      lo = min(r, min(g, b))

      if r > 95 and g > 40 and b > 20 and r > g and r > b and r - g > 15 and hi - lo > 15 and
           g * 10 > r * 4 and b * 10 < r * 9 and g > b,
         do: <<1>>,
         else: <<0>>
    end
  end

  @doc false
  # Cadrage à partir des pixels gris (binaire de w × h octets).
  def subject_crop(w, h, pixels, skin \\ nil)

  def subject_crop(w, h, pixels, skin) when w >= 8 and h >= 8 do
    at = fn x, y -> :binary.at(pixels, y * w + x) end

    border =
      for(x <- 0..(w - 1), y <- [0, 1, h - 2, h - 1], do: at.(x, y)) ++
        for(y <- 2..(h - 3)//1, x <- [0, 1, w - 2, w - 1], do: at.(x, y))

    bg = median(border)
    plain_border? = Enum.count(border, &(abs(&1 - bg) <= 24)) / length(border) >= 0.6

    if plain_border? do
      points = for y <- 0..(h - 1), x <- 0..(w - 1), abs(at.(x, y) - bg) > 28, do: {x, y}
      if length(points) >= w * h * 0.01, do: square(points, w, h)
    else
      skin_at = fn x, y -> if skin, do: :binary.at(skin, y * w + x), else: 0 end
      detail_window(w, h, at, skin_at)
    end
  end

  def subject_crop(_, _, _, _), do: nil

  # Peinture pleine page : le carré (75 % du petit côté) le plus riche en
  # détails (somme des gradients), un peu favorisé vers le haut, où sont les
  # visages. Les fonds (ciel, murs, flou) ont peu de détails.
  defp detail_window(w, h, at, skin_at) do
    # Contraste plafonné (une chevelure noire sur fond clair ne l'emporte pas
    # sur un visage), plus un bonus pour la peau.
    grad = fn x, y ->
      g =
        if x in 1..(w - 2) and y in 1..(h - 2),
          do: abs(at.(x + 1, y) - at.(x - 1, y)) + abs(at.(x, y + 1) - at.(x, y - 1)),
          else: 0

      min(g, 40) + skin_at.(x, y) * 30
    end

    total = for y <- 0..(h - 1), x <- 0..(w - 1), reduce: 0, do: (acc -> acc + grad.(x, y))

    if total < w * h * 2 do
      nil
    else
      sat = integral(w, h, grad)
      side = round(min(w, h) * 0.75)

      {_score, x, y} =
        for y <- 0..(h - side)//2, x <- 0..(w - side)//2, reduce: {-1, 0, 0} do
          {best, _, _} = acc ->
            sum = window_sum(sat, w, x, y, side)

            score =
              sum * (1.12 - 0.24 * (y + side / 2) / h) *
                (1 - 0.3 * abs((x + side / 2) / w - 0.5))

            if score > best, do: {score, x, y}, else: acc
        end

      fractions(x, y, side, w, h)
    end
  end

  # Table des sommes cumulées ((w + 1) × (h + 1)).
  defp integral(w, h, value) do
    {rows, _} =
      Enum.map_reduce(0..(h - 1), List.duplicate(0, w + 1), fn y, above ->
        running = 0..(w - 1) |> Enum.map(&value.(&1, y)) |> Enum.scan(&+/2)
        row = [0 | Enum.zip_with(tl(above), running, &+/2)]
        {row, row}
      end)

    [List.duplicate(0, w + 1) | rows] |> Enum.map(&List.to_tuple/1) |> List.to_tuple()
  end

  defp window_sum(sat, _w, x, y, side) do
    a = sat |> elem(y) |> elem(x)
    b = sat |> elem(y) |> elem(x + side)
    c = sat |> elem(y + side) |> elem(x)
    d = sat |> elem(y + side) |> elem(x + side)
    d - b - c + a
  end

  defp fractions(x, y, side, w, h) do
    %{
      "x" => Float.round(x / w, 4),
      "y" => Float.round(y / h, 4),
      "w" => Float.round(side / w, 4),
      "h" => Float.round(side / h, 4)
    }
  end

  defp square(points, w, h) do
    xs = points |> Enum.map(&elem(&1, 0)) |> Enum.sort()
    ys = points |> Enum.map(&elem(&1, 1)) |> Enum.sort()
    {left, right} = {quantile(xs, 0.03), quantile(xs, 0.97)}
    {top, bottom} = {quantile(ys, 0.02), quantile(ys, 0.98)}
    bw = right - left + 1
    bh = bottom - top + 1
    short = min(w, h)

    # Pas plus serré qu'une demi-image (l'illustration reste lisible), pas plus
    # large que l'image.
    min_side = short * 0.45

    {side, cx, cy} =
      if bh > bw * 1.25 do
        # Silhouette debout : un carré un peu plus large qu'elle, calé en haut.
        side = bw * 1.15
        head = Enum.filter(points, fn {_, y} -> y <= top + side end)
        cx = head |> Enum.map(&elem(&1, 0)) |> mean(left + bw / 2)
        {side, cx, top - side * 0.06 + side / 2}
      else
        {max(bw, bh) * 1.08, left + bw / 2, top + bh / 2}
      end

    side = side |> max(min_side) |> min(short)
    fractions(clamp(cx - side / 2, 0, w - side), clamp(cy - side / 2, 0, h - side), side, w, h)
  end

  @doc """
  Cadrage automatique d'une illustration au dos d'une carte (portrait, rapport
  largeur / hauteur `ratio`) : le point gardé au centre (le sujet, la tête d'une
  silhouette debout) et un zoom modéré quand le sujet est petit sur un fond uni.
  Même forme que le cadrage à la main (`%{"x", "y", "zoom"}`) ; nil si illisible.
  """
  def card_focus(path, iw, ih, ratio \\ 0.7) do
    case crop(path) do
      %{"x" => x, "y" => y, "w" => w, "h" => h} when iw > 0 and ih > 0 ->
        # Part de l'image visible dans le cadre (« cover »).
        vw = min(1.0, ih * ratio / iw)
        vh = min(1.0, iw / (ih * ratio))
        zoom = min(vw / (w * 1.05), vh / (h * 1.05)) |> clamp(1.0, 1.6)

        %{
          "x" => Float.round(x + w / 2, 4),
          "y" => Float.round(y + h / 2, 4),
          "zoom" => Float.round(zoom * 1.0, 2)
        }

      _ ->
        nil
    end
  end

  @doc """
  Cadrage choisi à la main : un carré centré sur (`cx`, `cy`), fractions de
  l'image, dont le côté vaut `zoom` fois le petit côté de l'image (0,2 à 1).
  `iw` × `ih` : taille de l'image en pixels. Le carré reste dans l'image.
  """
  def centered(cx, cy, zoom, iw, ih) when iw > 0 and ih > 0 do
    side = min(iw, ih) * clamp(zoom, 0.2, 1.0)

    fractions(
      clamp(cx * iw - side / 2, 0, iw - side),
      clamp(cy * ih - side / 2, 0, ih - side),
      side,
      iw,
      ih
    )
  end

  @doc "Centre (fractions) et zoom d'un cadrage ; sans cadrage, le centre et tout le petit côté."
  def center_zoom(%{"x" => x, "y" => y, "w" => w, "h" => h}, iw, ih) when iw > 0 and ih > 0,
    do: {x + w / 2, y + h / 2, w * iw / min(iw, ih)}

  def center_zoom(_, _, _), do: {0.5, 0.5, 1.0}

  @doc """
  Style CSS d'une image de jeton cadrée : `object-view-box` (Chromium) et, pour
  les autres navigateurs, `object-position` sur le centre du cadrage.
  """
  def style(%{"x" => x, "y" => y, "w" => cw, "h" => ch}) do
    inset =
      [y, 1 - x - cw, 1 - y - ch, x]
      |> Enum.map_join(" ", &"#{pct(max(&1, 0))}%")

    {px, py} = position(x, y, cw, ch)
    "object-view-box: inset(#{inset}); object-position: #{pct(px)}% #{pct(py)}%"
  end

  def style(_), do: nil

  # Position « cover » dans un cadre carré : seule la grande dimension déborde.
  defp position(x, y, cw, ch) do
    cond do
      # Image plus haute que large : visible sur une fraction cw/ch de la hauteur.
      ch < cw -> {0.5, slide(y + ch / 2, ch / cw)}
      cw < ch -> {slide(x + cw / 2, cw / ch), 0.5}
      true -> {0.5, 0.5}
    end
  end

  defp slide(center, visible) when visible < 1 do
    clamp(center - visible / 2, 0, 1 - visible) / (1 - visible)
  end

  defp slide(_, _), do: 0.5

  # `* 100.0` : un cadrage peut contenir des entiers (0, 1) ou être rogné à 0.
  defp pct(f), do: Float.round(f * 100.0, 2)

  defp median(list), do: list |> Enum.sort() |> Enum.at(div(length(list), 2))
  defp quantile(sorted, q), do: Enum.at(sorted, round((length(sorted) - 1) * q))
  defp mean([], default), do: default
  defp mean(list, _), do: Enum.sum(list) / length(list)
  defp clamp(v, lo, hi), do: v |> max(lo) |> min(max(hi, lo))
end
