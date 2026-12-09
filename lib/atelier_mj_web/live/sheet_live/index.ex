defmodule AtelierMjWeb.SheetLive.Index do
  use AtelierMjWeb, :live_view

  alias AtelierMj.Tokens
  alias AtelierMj.Tokens.Sheet
  alias AtelierMj.Printing.Paper

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Planches de jetons")
     |> assign(sheets: Tokens.list_sheets(socket.assigns.current_user))
     |> assign(form: to_form(Tokens.change_sheet(%Sheet{name: "Nouvelle planche"})))}
  end

  @impl true
  def handle_event("create", %{"sheet" => attrs}, socket) do
    case Tokens.create_sheet(socket.assigns.current_user, attrs) do
      {:ok, sheet} -> {:noreply, push_navigate(socket, to: ~p"/sheets/#{sheet.id}")}
      {:error, cs} -> {:noreply, assign(socket, form: to_form(cs))}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    user = socket.assigns.current_user
    if sheet = Tokens.get_sheet(user, id), do: Tokens.delete_sheet(sheet)

    {:noreply,
     socket |> put_flash(:info, "Planche supprimée.") |> assign(sheets: Tokens.list_sheets(user))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.header>
      Planches de jetons
      <:subtitle>Une planche regroupe des jetons et leurs quantités, prête à imprimer.</:subtitle>
      <:actions>
        <.link navigate={~p"/tokens"} class="btn">Mes jetons</.link>
      </:actions>
    </.header>

    <.form for={@form} id="new-sheet-form" phx-submit="create" class="inline-create">
      <.input field={@form[:name]} label="Nom de la planche" required />
      <.input field={@form[:paper]} type="select" label="Papier" options={Paper.options()} />
      <.button type="submit" class="btn-primary">Créer</.button>
    </.form>

    <p :if={@sheets == []} class="empty">Aucune planche pour l'instant.</p>

    <table :if={@sheets != []} class="table" id="sheets">
      <thead>
        <tr>
          <th>Nom</th>
          <th>Papier</th>
          <th>Jetons</th>
          <th></th>
        </tr>
      </thead>
      <tbody>
        <tr :for={s <- @sheets} id={"sheet-#{s.id}"}>
          <td><.link navigate={~p"/sheets/#{s.id}"}>{s.name}</.link></td>
          <td>{Paper.label(s.paper)}</td>
          <td>{Enum.sum(Enum.map(s.items, & &1.quantity))}</td>
          <td class="actions">
            <a href={~p"/print/sheets/#{s.id}"} target="_blank" class="btn btn-small">Imprimer</a>
            <button
              type="button"
              class="btn btn-small btn-danger"
              phx-click="delete"
              phx-value-id={s.id}
              data-confirm="Supprimer cette planche ?"
            >
              Supprimer
            </button>
          </td>
        </tr>
      </tbody>
    </table>
    """
  end
end
