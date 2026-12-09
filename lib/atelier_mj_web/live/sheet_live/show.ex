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
    set_qty(socket, tid, parse_int(qty))
  end

  def handle_event("inc", %{"token_id" => tid, "by" => by}, socket) do
    current = Map.get(socket.assigns.quantities, String.to_integer(tid), 0)
    set_qty(socket, tid, current + String.to_integer(by))
  end

  defp set_qty(socket, tid, qty) do
    token_id = String.to_integer(tid)

    if Enum.any?(socket.assigns.tokens, &(&1.id == token_id)) do
      {:ok, sheet} = Tokens.set_quantity(socket.assigns.sheet, token_id, max(qty, 0))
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
      quantities: Map.new(sheet.items, &{&1.token_id, &1.quantity}),
      arrangement: Tokens.sheet_layout(user, sheet)
    )
  end

  defp parse_int(s) do
    case Integer.parse(to_string(s)) do
      {i, _} -> i
      :error -> 0
    end
  end

  defp px(inches, ppi), do: "#{Float.round(inches * ppi * 1.0, 2)}px"

  @impl true
  def render(assigns) do
    ~H"""
    <.header>
      {@sheet.name}
      <:subtitle>
        {length(@arrangement.pages)} page(s) · {Enum.sum(Map.values(@quantities))} jeton(s)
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
          <div
            :for={{page, i} <- Enum.with_index(@arrangement.pages, 1)}
            class="sheet-preview"
            style={"width: #{px(elem(@arrangement.page_size, 0), @ppi)}; height: #{px(elem(@arrangement.page_size, 1), @ppi)};"}
          >
            <span class="page-num">Page {i}</span>
            <img
              :for={p <- page}
              src={~p"/files/tokens/#{p.token.id}"}
              alt={p.token.name}
              class={"token-#{p.token.shape}"}
              style={"left: #{px(@arrangement.margin + p.x, @ppi)}; top: #{px(@arrangement.margin + p.y, @ppi)}; width: #{px(p.width, @ppi)}; height: #{px(p.height, @ppi)};"}
            />
          </div>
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
          <ul class="qty-list" id="qty-list">
            <li :for={t <- @tokens} id={"qty-#{t.id}"}>
              <img src={~p"/files/tokens/#{t.id}"} alt="" class={"thumb token-#{t.shape}"} />
              <span class="qty-name">
                {t.name}<br /><small class="muted">{num(t.width_in)} × {num(t.height_in)} po</small>
              </span>
              <button
                type="button"
                class="btn btn-small"
                phx-click="inc"
                phx-value-token_id={t.id}
                phx-value-by="-1"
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
                  value={Map.get(@quantities, t.id, 0)}
                  aria-label={"Quantité #{t.name}"}
                />
              </form>
              <button
                type="button"
                class="btn btn-small"
                phx-click="inc"
                phx-value-token_id={t.id}
                phx-value-by="1"
              >
                +
              </button>
            </li>
          </ul>
        </section>
      </aside>
    </div>
    """
  end
end
