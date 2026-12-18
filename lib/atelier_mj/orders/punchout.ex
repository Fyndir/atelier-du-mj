defmodule AtelierMj.Orders.Punchout do
  @moduledoc """
  Planches prédécoupées sur mesure (« Custom Large Punchout » de The Game
  Crafter, 8,25 × 10,5 po) pour les jetons qui n'existent pas en jetons
  standard (2 po, 3 po…).

  - `layout/2` range les jetons (`{jeton, quantité}`) sur le moins de planches
    possible, par rangées ; le même calcul sert au rendu des images et au
    tracé de découpe, qui tombent donc juste l'un sur l'autre.
  - `cut_svg/1` donne le tracé de découpe d'une planche : un contour par
    jeton, coupé de 4 attaches (« nicks ») qui le retiennent dans la planche.

  Règles de l'imprimeur : découpes à 1/8 po au moins des bords et entre
  elles, au moins 3 attaches par forme, aucune image dans le SVG.
  """

  # Dimensions en pouces.
  @sheet {8.25, 10.5}
  # Marge entre le bord et les découpes (1/8 po exigé, un peu plus par prudence).
  @margin 0.2
  # Écart entre deux découpes (1/8 po exigé) ; l'image déborde de la moitié.
  @gap 0.18
  @bleed 0.06
  @nick 0.025

  def sheet, do: @sheet
  def bleed, do: @bleed

  @doc "Le jeton tient-il sur une planche ?"
  def fits?(%{width_in: w, height_in: h}) do
    {sw, sh} = usable()
    (w <= sw and h <= sh) or (h <= sw and w <= sh)
  end

  defp usable do
    {w, h} = @sheet
    {w - 2 * @margin, h - 2 * @margin}
  end

  @doc """
  Planches : `[[%{token: t, x: x, y: y, w: w, h: h, rotated: bool}]]`, positions en pouces
  depuis le coin haut gauche du recto. Les plus grands jetons d'abord ;
  un jeton est tourné d'un quart de tour s'il ne tient que comme ça.
  """
  def layout(items) do
    {sw, sh} = usable()

    items
    |> Enum.filter(fn {t, q} -> q > 0 and fits?(t) end)
    |> Enum.flat_map(fn {t, q} ->
      if t.width_in <= sw and t.height_in <= sh,
        do: List.duplicate({t, t.width_in, t.height_in, false}, q),
        else: List.duplicate({t, t.height_in, t.width_in, true}, q)
    end)
    |> Enum.sort_by(fn {t, w, h, _} -> {-h, -w, t.id} end)
    |> Enum.reduce([], &place(&1, &2, sw, sh))
    |> Enum.reverse()
    |> Enum.map(fn sheet -> sheet.pieces |> Enum.reverse() end)
  end

  # Rangées de hauteur fixe, remplies de gauche à droite ; un petit jeton
  # comble d'abord la place laissée sur les planches déjà commencées.
  # `sheets` : la plus récente en tête.
  defp place({t, w, h, rot}, sheets, sw, sh) do
    {done, placed?} =
      sheets
      |> Enum.reverse()
      |> Enum.map_reduce(false, fn
        sheet, true ->
          {sheet, true}

        sheet, false ->
          case fit(sheet, w, h, sw, sh) do
            {:ok, sheet} -> {add(sheet, t, w, h, rot), true}
            :full -> {sheet, false}
          end
      end)

    if placed?,
      do: Enum.reverse(done),
      else: [add(new_sheet(), t, w, h, rot) | sheets]
  end

  defp new_sheet, do: %{x: 0.0, y: 0.0, row_h: 0.0, pieces: []}

  defp fit(cur, w, h, sw, sh) do
    cond do
      cur.x + w <= sw + 1.0e-6 and cur.y + h <= sh + 1.0e-6 ->
        {:ok, cur}

      cur.y + cur.row_h + @gap + h <= sh + 1.0e-6 and w <= sw + 1.0e-6 ->
        {:ok, %{cur | x: 0.0, y: cur.y + cur.row_h + @gap, row_h: 0.0}}

      true ->
        :full
    end
  end

  defp add(cur, t, w, h, rot) do
    piece = %{token: t, x: @margin + cur.x, y: @margin + cur.y, w: w, h: h, rotated: rot}
    %{cur | x: cur.x + w + @gap, row_h: max(cur.row_h, h), pieces: [piece | cur.pieces]}
  end

  @doc """
  Position d'une pièce sur le verso : la planche se retourne autour de son
  axe vertical, la gauche passe à droite.
  """
  def mirrored(%{x: x, w: w} = piece) do
    {sw, _} = @sheet
    %{piece | x: sw - x - w}
  end

  @doc """
  Tracé de découpe d'une planche (SVG en pixels à 300 ppp, comme la taille
  « size » demandée par l'imprimeur ; tracés écrits en pouces, mis à l'échelle).
  """
  def cut_svg(pieces) do
    {w, h} = @sheet

    paths =
      pieces
      |> Enum.map(&shape_path/1)
      |> Enum.map_join(
        "\n",
        &~s(  <path d="#{&1}" fill="none" stroke="#000000" stroke-width="0.01"/>)
      )

    """
    <?xml version="1.0" encoding="UTF-8"?>
    <svg xmlns="http://www.w3.org/2000/svg" width="#{round(w * 300)}" height="#{round(h * 300)}" viewBox="0 0 #{round(w * 300)} #{round(h * 300)}">
    <g transform="scale(300)">
    #{paths}
    </g>
    </svg>
    """
  end

  # Cercle : 4 arcs entre les attaches (en haut, à droite, en bas, à gauche).
  defp shape_path(%{token: %{shape: "circle"}, x: x, y: y, w: w, h: h}) do
    {cx, cy, rx, ry} = {x + w / 2, y + h / 2, w / 2, h / 2}
    half = @nick / 2 / min(rx, ry)

    [0, 90, 180, 270]
    |> Enum.map_join(" ", fn deg ->
      a0 = deg * :math.pi() / 180 + half
      a1 = (deg + 90) * :math.pi() / 180 - half
      {x0, y0} = {cx + rx * :math.cos(a0), cy + ry * :math.sin(a0)}
      {x1, y1} = {cx + rx * :math.cos(a1), cy + ry * :math.sin(a1)}
      "M #{n(x0)} #{n(y0)} A #{n(rx)} #{n(ry)} 0 0 1 #{n(x1)} #{n(y1)}"
    end)
  end

  # Rectangle : 4 tracés d'un milieu de côté au suivant, coin compris ;
  # l'attache est au milieu de chaque côté.
  defp shape_path(%{x: x, y: y, w: w, h: h}) do
    d = @nick / 2
    {mx, my} = {x + w / 2, y + h / 2}
    {r, b} = {x + w, y + h}

    [
      "M #{n(mx + d)} #{n(y)} L #{n(r)} #{n(y)} L #{n(r)} #{n(my - d)}",
      "M #{n(r)} #{n(my + d)} L #{n(r)} #{n(b)} L #{n(mx + d)} #{n(b)}",
      "M #{n(mx - d)} #{n(b)} L #{n(x)} #{n(b)} L #{n(x)} #{n(my + d)}",
      "M #{n(x)} #{n(my - d)} L #{n(x)} #{n(y)} L #{n(mx - d)} #{n(y)}"
    ]
    |> Enum.join(" ")
  end

  defp n(v), do: :erlang.float_to_binary(v * 1.0, decimals: 4)
end
