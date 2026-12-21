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
  attr :selected, :list, default: nil, doc: "libellés des tuiles à imprimer (toutes si nil)"

  @doc "Pages de tuiles d'une carte."
  def map_tiles(assigns) do
    ~H"""
    <%= for tile <- @plan.tiles, @selected == nil or tile.label in @selected do %>
      <section class="sheet" data-tile={tile.label} style={sheet_style(@plan.page)}>
        <div
          class={["tile", @map.full_page && "tile-full"]}
          style={"left: #{css_in(margin(@map))}; top: #{css_in(margin(@map))}; width: #{css_in(tile.width_in)}; height: #{css_in(tile.height_in)};"}
        >
          <img src={map_src(@map)} alt="" style={tile_image_style(@map, @plan, tile)} />
          <div :if={@show_grid} class="tile-grid" style={grid_style(@map, @plan, tile)}></div>
        </div>
        <div
          :if={!@map.full_page and @map.margin_in >= 0.15}
          class="tile-label"
          style={"left: #{css_in(@map.margin_in)}; top: #{css_in(@map.margin_in + tile.height_in + 0.03)};"}
        >
          {@map.name} — tuile {tile.label} (ligne {tile.row + 1}, colonne {tile.col + 1})<span :if={
            !@map.gridless
          }> · {tile.cells_w} × {tile.cells_h} cases</span>
        </div>
      </section>
      <div :if={@map.full_page} class="tile-corner">{tile.label}</div>
      <.blank_page :if={@duplex} page={@plan.page} />
    <% end %>
    """
  end

  attr :map, :map, required: true
  attr :plan, :map, required: true
  attr :selected, :list, required: true
  attr :show_grid, :boolean, default: false

  @doc """
  Choix des tuiles à imprimer : une case à cocher par tuile, disposées comme sur
  la carte, chacune avec son morceau de carte en vignette.
  """
  def tile_picker(assigns) do
    ~H"""
    <form
      class="tile-picker no-print"
      method="get"
      action={~p"/print/maps/#{@map.id}"}
      id="tile-picker"
    >
      <input :if={@show_grid} type="hidden" name="grid" value="1" />
      <.tile_grid map={@map} plan={@plan} selected={@selected} name="tiles[]" />
      <div class="tile-picker-actions">
        <span>{length(@selected)} / {length(@plan.tiles)} tuile(s) à imprimer</span>
        <a href={map_print_path(@map, @show_grid, Enum.map(@plan.tiles, & &1.label))} class="btn">
          Tout cocher
        </a>
        <a href={map_print_path(@map, @show_grid, [])} class="btn">Tout décocher</a>
        <noscript><button type="submit" class="btn">Appliquer</button></noscript>
      </div>
    </form>
    """
  end

  attr :map, :map, required: true
  attr :plan, :map, required: true
  attr :selected, :list, required: true
  attr :name, :string, required: true, doc: "nom des cases (« tiles[] », « tiles[12][] »)"

  @doc """
  Vignettes des tuiles disposées comme sur la map, une case à cocher chacune ;
  cocher ou décocher renvoie le formulaire qui les contient. Une valeur vide
  distingue « aucune tuile cochée » de « pas de choix » (toutes).
  """
  def tile_grid(assigns) do
    assigns = assign(assigns, :k, picker_scale(assigns.plan))

    ~H"""
    <input type="hidden" name={@name} value="" />
    <div class="tile-picker-grid">
      <label
        :for={t <- @plan.tiles}
        class={["tile-pick", t.label not in @selected && "tile-pick-off"]}
        title={"Tuile #{t.label}"}
        style={tile_pick_style(@map, t, @k)}
      >
        <input
          type="checkbox"
          name={@name}
          value={t.label}
          checked={t.label in @selected}
          onchange="this.form.submit()"
        />
        <span>{t.label}</span>
      </label>
    </div>
    """
  end

  @doc "Adresse d'impression d'une carte, avec ou sans grille, pour une sélection de tuiles."
  def map_print_path(map, show_grid, selected) do
    query =
      [grid: show_grid && "1", tiles: selected != :all && Enum.join(selected, ",")]
      |> Enum.reject(fn {_k, v} -> v in [nil, false] end)

    case query do
      [] -> ~p"/print/maps/#{map.id}"
      _ -> ~p"/print/maps/#{map.id}?#{query}"
    end
  end

  @doc "Sélection à garder dans les liens : `:all` (choix du calibrage) quand elle n'a pas changé."
  def selection(selected, map, plan),
    do: if(selected == AtelierMj.Maps.default_tiles(map, plan), do: :all, else: selected)

  # Échelle des vignettes (rem par pixel de la carte) : la grille tient dans
  # 18 rem de large et 14 rem de haut.
  defp picker_scale(plan) do
    w = plan.tiles |> Enum.filter(&(&1.row == 0)) |> Enum.map(& &1.src_w) |> Enum.sum()
    h = plan.tiles |> Enum.filter(&(&1.col == 0)) |> Enum.map(& &1.src_h) |> Enum.sum()
    min(18 / max(w, 1), 14 / max(h, 1))
  end

  defp tile_pick_style(map, t, k) do
    rem = fn px -> "#{Float.round(px * k, 3)}rem" end

    "grid-row: #{t.row + 1}; grid-column: #{t.col + 1}; " <>
      "width: #{rem.(t.src_w)}; height: #{rem.(t.src_h)}; " <>
      "background-image: url('#{map_src(map)}'); " <>
      "background-size: #{rem.(map.width_px)} #{rem.(map.height_px)}; " <>
      "background-position: #{rem.(-t.src_x)} #{rem.(-t.src_y)};"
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

  @doc "Marge des tuiles : aucune en pleine page."
  def margin(%{full_page: true}), do: 0.0
  def margin(map), do: map.margin_in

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
        <img
          src={token_src(@placement.token, :front)}
          style={token_style(@placement.token, :front)}
          alt={@placement.token.name}
        />
        <span :if={@placement.number} class="token-num">{@placement.number}</span>
      </div>
      <div
        class={["token-half", "token-half-back", "token-#{@placement.token.shape}"]}
        style={"height: #{css_in(@placement.height)};"}
      >
        <img
          src={token_src(@placement.token, :back)}
          style={token_style(@placement.token, :back)}
          alt=""
        />
        <span :if={@placement.number} class="token-num">{@placement.number}</span>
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
      data-number={@placement.number}
      style={"left: #{css_in(@margin + @placement.x)}; top: #{css_in(@margin + @placement.y)}; width: #{css_in(@placement.width)}; height: #{css_in(@placement.height)};"}
    >
      <img
        src={token_src(@placement.token, @placement.side)}
        style={
          token_style(
            @placement.token,
            @placement.side,
            AtelierMjWeb.TokenRing.photo_style(@placement.token, @placement.side)
          )
        }
        alt={@placement.token.name}
      />
      <AtelierMjWeb.TokenRing.ring token={@placement.token} side={@placement.side} />
      <span :if={@placement.number} class="token-num">{@placement.number}</span>
    </div>
    """
  end

  def grid_style(map, plan, tile) do
    size = css_in(map.cell_size_in)
    # Pleine page : la tuile peut commencer au milieu d'une case.
    dx = phase((tile.src_x - plan.origin_x) / map.cell_w_px) * map.cell_size_in
    dy = phase((tile.src_y - plan.origin_y) / map.cell_h_px) * map.cell_size_in
    "background-size: #{size} #{size}; background-position: #{css_in(-dx)} #{css_in(-dy)};"
  end

  defp phase(cells), do: cells - Float.floor(cells * 1.0)
end
