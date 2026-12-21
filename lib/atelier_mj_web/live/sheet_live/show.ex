defmodule AtelierMjWeb.SheetLive.Show do
  @moduledoc "Composition d'une planche : quantités de jetons, papier, aperçu des pages."
  use AtelierMjWeb, :live_view

  alias AtelierMj.Tokens
  alias AtelierMj.Printing.Paper

  # Aperçu : pixels par pouce.
  @ppi 40

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = socket.assigns.current_user

    case Tokens.get_sheet(user, id) do
      nil ->
        {:ok,
         socket |> put_flash(:error, "Planche introuvable.") |> push_navigate(to: ~p"/sheets")}

      sheet ->
        {:ok,
         socket
         |> assign(page_title: sheet.name, ppi: @ppi, tokens: Tokens.list_tokens(user))
         |> assign_sheet(sheet)}
    end
  end

  @impl true
  def handle_event("save", %{"sheet" => attrs}, socket) do
    case Tokens.update_sheet(socket.assigns.sheet, attrs) do
      {:ok, sheet} -> {:noreply, assign_sheet(socket, sheet)}
      {:error, cs} -> {:noreply, assign(socket, form: to_form(%{cs | action: :validate}))}
    end
  end

  def handle_event("qty", %{"token_id" => tid, "qty" => qty}, socket) do
    update_item(socket, tid, %{quantity: parse_int(qty)})
  end

  def handle_event("inc", %{"token_id" => tid, "by" => by}, socket) do
    current = socket.assigns.items |> Map.get(String.to_integer(tid), %{quantity: 0})
    update_item(socket, tid, %{quantity: current.quantity + String.to_integer(by)})
  end

  # Bascule recto verso (la case reflète toujours l'état enregistré).
  def handle_event("double", %{"token_id" => tid}, socket) do
    current = double?(socket.assigns.items, String.to_integer(tid))
    update_item(socket, tid, %{double_sided: not current})
  end

  defp update_item(socket, tid, changes) do
    token_id = String.to_integer(tid)

    if Enum.any?(socket.assigns.tokens, &(&1.id == token_id)) do
      {:ok, sheet} = Tokens.set_item(socket.assigns.sheet, token_id, changes)
      {:noreply, assign_sheet(socket, sheet)}
    else
      {:noreply, socket}
    end
  end

  defp assign_sheet(socket, sheet) do
    user = socket.assigns.current_user

    assign(socket,
      sheet: sheet,
      form: to_form(Tokens.change_sheet(sheet)),
      items: Map.new(sheet.items, &{&1.token_id, &1}),
      arrangement: Tokens.sheet_layout(user, sheet)
    )
  end

  defp parse_int(s) do
    case Integer.parse(to_string(s)) do
      {i, _} -> i
      :error -> 0
    end
  end

  defp qty(items, id), do: (items[id] && items[id].quantity) || 0
  defp double?(items, id), do: (items[id] && items[id].double_sided) || false
  defp total(items), do: items |> Map.values() |> Enum.map(& &1.quantity) |> Enum.sum()

  defp double_count(items),
    do:
      items
      |> Map.values()
      |> Enum.filter(& &1.double_sided)
      |> Enum.map(& &1.quantity)
      |> Enum.sum()

  defp px(inches, ppi), do: "#{Float.round(inches * ppi * 1.0, 2)}px"

  @impl true
  def render(assigns) do
    ~H"""
    <.header>
      {@sheet.name}
      <:subtitle>
        {length(@arrangement.pages)} feuille(s) · {total(@items)} jeton(s)
        <span :if={double_count(@items) > 0}>· dont {double_count(@items)} recto verso</span>
      </:subtitle>
      <:actions>
        <.link navigate={~p"/sheets"} class="btn">← Planches</.link>
        <a
          href={~p"/print/sheets/#{@sheet.id}"}
          target="_blank"
          class="btn btn-primary"
          id="print-sheet"
        >
          Imprimer la planche
        </a>
      </:actions>
    </.header>

    <div class="workspace">
      <section class="stage-wrap">
        <p :if={@arrangement.too_large != []} class="alert alert-error">
          Trop grands pour la zone imprimable : {Enum.map_join(
            @arrangement.too_large,
            ", ",
            & &1.name
          )}.
        </p>
        <p :if={@arrangement.pages == []} class="empty">
          Ajoutez des jetons à droite pour remplir la planche.
        </p>
        <div class="sheet-previews" id="sheet-preview">
          <%= for {page, i} <- Enum.with_index(@arrangement.pages, 1),
                  {side, placements} <- [{:front, page.front}, {:back, page.back}],
                  placements != nil do %>
            <div
              class={["sheet-preview", side == :back && "sheet-preview-back"]}
              data-side={side}
              style={"width: #{px(elem(@arrangement.page_size, 0), @ppi)}; height: #{px(elem(@arrangement.page_size, 1), @ppi)};"}
            >
              <span class="page-num">
                Feuille {i} · {if side == :back, do: "verso", else: "recto"}
              </span>
              <%= for p <- placements do %>
                <%= if p.kind == :fold do %>
                  <div
                    class="preview-fold"
                    style={"left: #{px(@arrangement.margin + p.x, @ppi)}; top: #{px(@arrangement.margin + p.y, @ppi)}; width: #{px(p.width, @ppi)}; height: #{px(2 * p.height, @ppi)};"}
                  >
                    <img
                      src={token_src(p.token, :front)}
                      style={token_style(p.token, :front)}
                      alt={p.token.name}
                      class={"token-#{p.token.shape}"}
                    />
                    <img
                      src={token_src(p.token, :back)}
                      style={token_style(p.token, :back)}
                      alt=""
                      class={"flipped token-#{p.token.shape}"}
                    />
                  </div>
                <% else %>
                  <% {ix, iy, iw, ih} =
                    AtelierMjWeb.TokenRing.photo_box(
                      p.token,
                      p.side,
                      {@arrangement.margin + p.x, @arrangement.margin + p.y, p.width, p.height}
                    ) %>
                  <img
                    src={token_src(p.token, p.side)}
                    alt={p.token.name}
                    class={"token-#{p.token.shape}"}
                    style={
                      token_style(
                        p.token,
                        p.side,
                        "left: #{px(ix, @ppi)}; top: #{px(iy, @ppi)}; width: #{px(iw, @ppi)}; height: #{px(ih, @ppi)};"
                      )
                    }
                  />
                  <AtelierMjWeb.TokenRing.ring
                    token={p.token}
                    side={p.side}
                    style={"position: absolute; left: #{px(@arrangement.margin + p.x, @ppi)}; top: #{px(@arrangement.margin + p.y, @ppi)}; width: #{px(p.width, @ppi)}; height: #{px(p.height, @ppi)}; pointer-events: none; border-radius: 0;"}
                  />
                <% end %>
              <% end %>
            </div>
          <% end %>
        </div>
      </section>

      <aside class="panel">
        <section class="panel-block">
          <h2>Mise en page</h2>
          <.form for={@form} id="sheet-form" phx-change="save" phx-submit="save">
            <.input field={@form[:name]} label="Nom" phx-debounce="400" />
            <.input field={@form[:paper]} type="select" label="Papier" options={Paper.options()} />
            <.input
              field={@form[:orientation]}
              type="select"
              label="Orientation"
              options={Paper.orientation_options()}
            />
            <.input
              field={@form[:double_sided_mode]}
              type="select"
              label="Jetons recto verso"
              options={AtelierMj.Tokens.Sheet.double_sided_modes()}
            />
            <div class="field-row">
              <.input
                field={@form[:margin_in]}
                type="number"
                label="Marges (po)"
                step="0.05"
                min="0"
                max="1.5"
              />
              <.input
                field={@form[:gap_in]}
                type="number"
                label="Espacement (po)"
                step="0.05"
                min="0"
                max="1"
              />
            </div>
          </.form>
        </section>

        <section class="panel-block">
          <h2>Jetons</h2>
          <p :if={@tokens == []} class="muted">
            Aucun jeton. <.link navigate={~p"/tokens"}>Importez des images</.link> d'abord.
          </p>
          <p :if={@tokens != []} class="hint">
            Indiquez le nombre d'exemplaires de chaque jeton et cochez « Recto verso »
            pour imprimer aussi son dos (son image de verso, ou à défaut la même image).
          </p>
          <ul class="qty-list" id="qty-list">
            <li :for={t <- @tokens} id={"qty-#{t.id}"} class={qty(@items, t.id) > 0 && "selected"}>
              <img src={token_src(t)} style={token_style(t)} alt="" class={"thumb token-#{t.shape}"} />
              <span class="qty-name">
                {t.name}<br />
                <small class="muted">
                  {num(t.width_in)} × {num(t.height_in)} po{if t.back_image_path, do: " · verso"}
                </small>
              </span>
              <div class="qty-controls">
                <button
                  type="button"
                  class="btn btn-small"
                  phx-click="inc"
                  phx-value-token_id={t.id}
                  phx-value-by="-1"
                  aria-label={"Retirer un #{t.name}"}
                >
                  −
                </button>
                <form phx-change="qty" phx-submit="qty" class="qty-form">
                  <input type="hidden" name="token_id" value={t.id} />
                  <input
                    type="number"
                    name="qty"
                    min="0"
                    max="500"
                    value={qty(@items, t.id)}
                    aria-label={"Quantité #{t.name}"}
                    phx-debounce="300"
                  />
                </form>
                <button
                  type="button"
                  class="btn btn-small"
                  phx-click="inc"
                  phx-value-token_id={t.id}
                  phx-value-by="1"
                  aria-label={"Ajouter un #{t.name}"}
                >
                  +
                </button>
                <label class="double-toggle">
                  <input
                    type="checkbox"
                    phx-click="double"
                    phx-value-token_id={t.id}
                    value="true"
                    checked={double?(@items, t.id)}
                  /> Recto verso
                </label>
              </div>
            </li>
          </ul>
        </section>
      </aside>
    </div>
    """
  end
end
