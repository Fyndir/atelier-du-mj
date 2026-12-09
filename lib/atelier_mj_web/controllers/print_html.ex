defmodule AtelierMjWeb.PrintHTML do
  use AtelierMjWeb, :html

  embed_templates "print_html/*"

  @doc "Règle `@page` correspondant au papier choisi."
  def page_rule({w, h}), do: "@page { size: #{css_in(w)} #{css_in(h)}; margin: 0; }"

  @doc "Nom de page CSS (pages nommées) pour une taille de papier."
  def page_name({w, h}), do: "p#{round(w * 1000)}x#{round(h * 1000)}"

  @doc "Règles `@page` nommées pour chaque taille de papier du document."
  def named_page_rules(sizes) do
    sizes
    |> Enum.uniq()
    |> Enum.map_join("\n", fn {w, h} = size ->
      "@page #{page_name(size)} { size: #{css_in(w)} #{css_in(h)}; margin: 0; }"
    end)
  end

  defp sheet_style({w, h} = size),
    do: "width: #{css_in(w)}; height: #{css_in(h)}; page: #{page_name(size)};"

  attr :page, :any, required: true

  @doc "Verso blanc : garde l'alignement recto / verso d'un document imprimé en recto verso."
  def blank_page(assigns) do
    ~H"""
    <section class="sheet blank-page" style={sheet_style(@page)}></section>
    """
  end

  attr :map, :map, required: true
  attr :plan, :map, required: true
  attr :show_grid, :boolean, default: false
  attr :duplex, :boolean, default: false, doc: "ajoute un verso blanc après chaque tuile"

  @doc "Pages de tuiles d'une carte."
  def map_tiles(assigns) do
    ~H"""
    <%= for tile <- @plan.tiles do %>
      <section class="sheet" data-tile={tile.label} style={sheet_style(@plan.page)}>
        <div
          class="tile"
          style={"left: #{css_in(@map.margin_in)}; top: #{css_in(@map.margin_in)}; width: #{css_in(tile.width_in)}; height: #{css_in(tile.height_in)};"}
        >
          <img src={map_src(@map)} alt="" style={tile_image_style(@map, @plan, tile)} />
          <div :if={@show_grid} class="tile-grid" style={grid_style(@map)}></div>
        </div>
        <div
          :if={@map.margin_in >= 0.15}
          class="tile-label"
          style={"left: #{css_in(@map.margin_in)}; top: #{css_in(@map.margin_in + tile.height_in + 0.03)};"}
        >
          {@map.name} — tuile {tile.label} (ligne {tile.row + 1}, colonne {tile.col + 1}) · {tile.cells_w} × {tile.cells_h} cases
        </div>
      </section>
      <.blank_page :if={@duplex} page={@plan.page} />
    <% end %>
    """
  end

  attr :arrangement, :map, required: true
  attr :duplex, :boolean, default: false, doc: "verso blanc après les pages sans verso"

  @doc "Pages d'une planche de jetons (rectos, versos ou blocs à plier)."
  def token_pages(assigns) do
    ~H"""
    <%= for {page, i} <- Enum.with_index(@arrangement.pages, 1),
            {side, placements} <- [{:front, page.front}, {:back, page.back}],
            placements != nil do %>
      <section
        class={["sheet", side == :back && "sheet-back"]}
        data-page={"#{i}-#{side}"}
        style={sheet_style(@arrangement.page_size)}
      >
        <.placed_token :for={p <- placements} placement={p} margin={@arrangement.margin} />
      </section>
      <.blank_page
        :if={@duplex and side == :front and page.back == nil}
        page={@arrangement.page_size}
      />
    <% end %>
    """
  end

  attr :cards, :list, required: true
  attr :fmt, :map, required: true
  attr :backs, :boolean, default: true
  attr :page, :any, required: true
  attr :export, :boolean, default: false
  attr :bleed, :any, default: 0

  @doc "Groupe de cartes D&D : sources cachées, mises en page par `CardLayout` (JS)."
  def card_group(assigns) do
    ~H"""
    <div class="card-group" data-card-group>
      <div class="card-sources" aria-hidden="true">
        <AtelierMjWeb.CardComponents.card_source :for={card <- @cards} card={card} />
        <AtelierMjWeb.CardComponents.card_back :for={card <- @cards} :if={@backs} card={card} />
      </div>
      <div
        class="card-print"
        data-card-print
        data-width={@fmt.w}
        data-height={@fmt.h}
        data-page-width={elem(@page, 0)}
        data-page-height={elem(@page, 1)}
        data-page-name={page_name(@page)}
        data-backs={to_string(@backs)}
        data-export={to_string(@export)}
        data-bleed={@bleed}
      >
      </div>
    </div>
    """
  end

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
