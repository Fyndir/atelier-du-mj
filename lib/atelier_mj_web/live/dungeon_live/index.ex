defmodule AtelierMjWeb.DungeonLive.Index do
  use AtelierMjWeb, :live_view

  alias AtelierMj.Dungeons
  alias AtelierMj.Dungeons.Dungeon

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Donjons")
     |> assign(form: to_form(Dungeons.change_dungeon(%Dungeon{}), as: :dungeon), levels: 1)
     |> load()}
  end

  @impl true
  def handle_event("create", %{"dungeon" => attrs}, socket) do
    case Dungeons.create_dungeon(socket.assigns.current_user, attrs) do
      {:ok, dungeon} ->
        {:noreply, push_navigate(socket, to: ~p"/dungeons/#{dungeon.id}")}

      {:error, cs} ->
        {:noreply, assign(socket, form: to_form(cs, as: :dungeon))}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    user = socket.assigns.current_user
    if d = Dungeons.get_dungeon(user, id), do: Dungeons.delete_dungeon(user, d)
    {:noreply, socket |> put_flash(:info, "Donjon supprimé.") |> load()}
  end

  defp load(socket),
    do: assign(socket, dungeons: Dungeons.list_dungeons(socket.assigns.current_user))

  @impl true
  def render(assigns) do
    ~H"""
    <.header>
      Donjons
      <:subtitle>
        Un donjon réunit, étage par étage, la carte, les jetons, les PNJ et les objets magiques — et s'imprime d'un coup.
      </:subtitle>
    </.header>

    <section class="panel-block">
      <h2>Nouveau donjon</h2>
      <.form for={@form} id="new-dungeon-form" phx-submit="create" class="inline-create">
        <.input field={@form[:name]} label="Nom" required />
        <div class="field">
          <label for="dungeon_levels">Nombre d'étages</label>
          <input
            type="number"
            name="dungeon[levels]"
            id="dungeon_levels"
            value={@levels}
            min="1"
            max={Dungeons.max_levels()}
          />
        </div>
        <.button type="submit" class="btn-primary">Créer</.button>
      </.form>
    </section>

    <p :if={@dungeons == []} class="empty">Aucun donjon pour l'instant.</p>

    <table :if={@dungeons != []} class="table" id="dungeons">
      <thead>
        <tr>
          <th>Nom</th>
          <th>Étages</th>
          <th></th>
        </tr>
      </thead>
      <tbody>
        <tr :for={d <- @dungeons} id={"dungeon-#{d.id}"}>
          <td><.link navigate={~p"/dungeons/#{d.id}"}>{d.name}</.link></td>
          <td>{length(d.levels)}</td>
          <td class="actions">
            <a href={~p"/print/dungeons/#{d.id}"} target="_blank" class="btn btn-small">Imprimer</a>
            <button
              type="button"
              class="btn btn-small btn-danger"
              phx-click="delete"
              phx-value-id={d.id}
              data-confirm={"Supprimer le donjon « #{d.name} » ? Les cartes, jetons et fiches restent dans vos bibliothèques."}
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
