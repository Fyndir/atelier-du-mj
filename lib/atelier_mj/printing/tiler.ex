defmodule AtelierMj.Printing.Tiler do
  @moduledoc """
  Découpe une carte calibrée en tuiles imprimables.

  Le calibrage donne la taille d'une case en pixels (`cell_w_px`, `cell_h_px`)
  et la position d'une ligne de grille (`offset_x`, `offset_y`). À l'impression,
  une case mesure `cell_size_in` pouces (1 pouce par défaut).

  Les tuiles sont découpées le long des lignes de la grille : chaque tuile
  contient un nombre entier de cases, le plus grand possible dans la zone
  imprimable du papier choisi. Une bande partielle de moins de 15 % d'une case
  en bord d'image est ignorée.
  """

  alias AtelierMj.Printing.Paper

  @sliver 0.15

  defmodule Tile do
    @moduledoc false
    defstruct [
      :row,
      :col,
      :label,
      :src_x,
      :src_y,
      :src_w,
      :src_h,
      :cells_w,
      :cells_h,
      :width_in,
      :height_in
    ]
  end

  @type params :: %{
          required(:width_px) => pos_integer(),
          required(:height_px) => pos_integer(),
          required(:cell_w_px) => number(),
          required(:cell_h_px) => number(),
          required(:offset_x) => number(),
          required(:offset_y) => number(),
          required(:cell_size_in) => number(),
          required(:paper) => String.t(),
          required(:orientation) => String.t(),
          required(:margin_in) => number()
        }

  @doc """
  Calcule la grille de tuiles. Retourne `{:ok, plan}` ou `{:error, raison}`.
  """
  def plan(%{cell_w_px: cw, cell_h_px: ch}) when not (is_number(cw) and is_number(ch)),
    do: {:error, :not_calibrated}

  def plan(%{cell_w_px: cw, cell_h_px: ch}) when cw <= 0 or ch <= 0,
    do: {:error, :not_calibrated}

  def plan(%{cell_size_in: size}) when not is_number(size) or size <= 0,
    do: {:error, :invalid_cell_size}

  # Pleine page : la tuile fait toute la feuille, coupée où elle tombe sur la
  # grille ; les feuilles posées bord à bord reconstituent la carte.
  def plan(%{full_page: true} = p) do
    {pw, ph} = Paper.dimensions(p.paper, p.orientation)
    {origin_x, cells_x} = axis(p.width_px, p.cell_w_px, p.offset_x)
    {origin_y, cells_y} = axis(p.height_px, p.cell_h_px, p.offset_y)
    per_x = pw / p.cell_size_in
    per_y = ph / p.cell_size_in
    cols = max(trunc(Float.ceil(cells_x / per_x - 1.0e-6)), 1)
    rows = max(trunc(Float.ceil(cells_y / per_y - 1.0e-6)), 1)

    tiles =
      for row <- 0..(rows - 1), col <- 0..(cols - 1) do
        cells_w = min(per_x, cells_x - col * per_x)
        cells_h = min(per_y, cells_y - row * per_y)

        %Tile{
          row: row,
          col: col,
          label: "#{<<?A + rem(row, 26)>>}#{col + 1}",
          src_x: origin_x + col * per_x * p.cell_w_px,
          src_y: origin_y + row * per_y * p.cell_h_px,
          src_w: cells_w * p.cell_w_px,
          src_h: cells_h * p.cell_h_px,
          cells_w: cells_w,
          cells_h: cells_h,
          width_in: cells_w * p.cell_size_in,
          height_in: cells_h * p.cell_size_in
        }
      end

    {:ok, summary(p, tiles, cols, rows, cells_x, cells_y, {per_x, per_y}, origin_x, origin_y)}
  end

  def plan(p) do
    {pw, ph} = Paper.printable_area(p.paper, p.orientation, p.margin_in)
    per_x = trunc(Float.floor(pw / p.cell_size_in + 1.0e-9))
    per_y = trunc(Float.floor(ph / p.cell_size_in + 1.0e-9))

    if per_x < 1 or per_y < 1 do
      {:error, :cell_larger_than_page}
    else
      {origin_x, cells_x} = axis(p.width_px, p.cell_w_px, p.offset_x)
      {origin_y, cells_y} = axis(p.height_px, p.cell_h_px, p.offset_y)

      cols = ceil_div(cells_x, per_x)
      rows = ceil_div(cells_y, per_y)

      tiles =
        for row <- 0..(rows - 1), col <- 0..(cols - 1) do
          cells_w = min(per_x, cells_x - col * per_x)
          cells_h = min(per_y, cells_y - row * per_y)

          %Tile{
            row: row,
            col: col,
            label: "#{<<?A + rem(row, 26)>>}#{col + 1}",
            src_x: origin_x + col * per_x * p.cell_w_px,
            src_y: origin_y + row * per_y * p.cell_h_px,
            src_w: cells_w * p.cell_w_px,
            src_h: cells_h * p.cell_h_px,
            cells_w: cells_w,
            cells_h: cells_h,
            width_in: cells_w * p.cell_size_in,
            height_in: cells_h * p.cell_size_in
          }
        end

      {:ok, summary(p, tiles, cols, rows, cells_x, cells_y, {per_x, per_y}, origin_x, origin_y)}
    end
  end

  defp summary(p, tiles, cols, rows, cells_x, cells_y, per, origin_x, origin_y) do
    %{
      tiles: tiles,
      cols: cols,
      rows: rows,
      cells_x: cells_x,
      cells_y: cells_y,
      cells_per_tile: per,
      origin_x: origin_x,
      origin_y: origin_y,
      # Taille de l'image entière une fois imprimée (pouces).
      image_width_in: p.width_px / p.cell_w_px * p.cell_size_in,
      image_height_in: p.height_px / p.cell_h_px * p.cell_size_in,
      page: Paper.dimensions(p.paper, p.orientation)
    }
  end

  @doc "Nombre de pages pour chaque orientation, pour suggérer la plus économe."
  def page_counts(p) do
    for o <- Paper.orientations(), into: %{} do
      case plan(%{p | orientation: o}) do
        {:ok, plan} -> {o, length(plan.tiles)}
        _ -> {o, nil}
      end
    end
  end

  # Premier bord de grille utilisé et nombre de cases couvrant l'image sur un axe.
  defp axis(size_px, cell, offset) do
    phase = offset - Float.floor(offset / cell) * cell
    origin = if phase <= cell * @sliver, do: phase, else: phase - cell
    cells = trunc(Float.ceil((size_px - origin) / cell - @sliver))
    {origin, max(cells, 1)}
  end

  defp ceil_div(a, b), do: div(a + b - 1, b)
end
