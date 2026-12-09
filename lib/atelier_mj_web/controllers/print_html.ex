defmodule AtelierMjWeb.PrintHTML do
  use AtelierMjWeb, :html

  embed_templates "print_html/*"

  @doc "Règle `@page` correspondant au papier choisi."
  def page_rule({w, h}), do: "@page { size: #{css_in(w)} #{css_in(h)}; margin: 0; }"

  @doc "Position de l'image entière à l'intérieur d'une tuile."
  def tile_image_style(map, plan, tile) do
    scale_x = map.cell_size_in / map.cell_w_px
    scale_y = map.cell_size_in / map.cell_h_px

    "width: #{css_in(plan.image_width_in)}; height: #{css_in(plan.image_height_in)}; " <>
      "left: #{css_in(-tile.src_x * scale_x)}; top: #{css_in(-tile.src_y * scale_y)};"
  end

  def grid_style(map) do
    size = css_in(map.cell_size_in)
    "background-size: #{size} #{size};"
  end
end
