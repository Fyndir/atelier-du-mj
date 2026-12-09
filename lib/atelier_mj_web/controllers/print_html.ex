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

  attr :placement, :map, required: true
  attr :margin, :float, required: true

  @doc "Jeton imprimé : simple (recto ou verso) ou bloc à plier."
  def placed_token(%{placement: %{kind: :fold}} = assigns) do
    ~H"""
    <div
      class="token-fold"
      data-token={@placement.token.name}
      data-side="fold"
      style={"left: #{css_in(@margin + @placement.x)}; top: #{css_in(@margin + @placement.y)}; width: #{css_in(@placement.width)}; height: #{css_in(2 * @placement.height)};"}
    >
      <div
        class={["token-half", "token-#{@placement.token.shape}"]}
        style={"height: #{css_in(@placement.height)};"}
      >
        <img src={token_src(@placement.token, :front)} alt={@placement.token.name} />
      </div>
      <div
        class={["token-half", "token-half-back", "token-#{@placement.token.shape}"]}
        style={"height: #{css_in(@placement.height)};"}
      >
        <img src={token_src(@placement.token, :back)} alt="" />
      </div>
    </div>
    """
  end

  def placed_token(assigns) do
    ~H"""
    <div
      class={["token", "token-#{@placement.token.shape}"]}
      data-token={@placement.token.name}
      data-side={@placement.side}
      style={"left: #{css_in(@margin + @placement.x)}; top: #{css_in(@margin + @placement.y)}; width: #{css_in(@placement.width)}; height: #{css_in(@placement.height)};"}
    >
      <img src={token_src(@placement.token, @placement.side)} alt={@placement.token.name} />
    </div>
    """
  end

  def grid_style(map) do
    size = css_in(map.cell_size_in)
    "background-size: #{size} #{size};"
  end
end
