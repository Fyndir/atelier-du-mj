defmodule AtelierMjWeb.CampaignLive.Show do
  use AtelierMjWeb, :live_view

  alias AtelierMj.{Campaigns, Dungeons}
  alias AtelierMj.Cards.Card

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case Campaigns.get_campaign(socket.assigns.current_user, id) do
      nil ->
        {:ok,
         socket |> put_flash(:error, "Campagne introuvable.") |> push_navigate(to: ~p"/campaigns")}

      c ->
        {:ok, assign_campaign(socket, c)}
    end
  end

  @impl true
  def handle_event("save", %{"campaign" => attrs}, socket) do
    {:ok, _} = Campaigns.update_campaign(socket.assigns.campaign, attrs)
    {:noreply, reload(socket)}
  end

  def handle_event("add_dungeon", _params, socket) do
    user = socket.assigns.current_user
    {:ok, d} = Dungeons.create_dungeon(user, %{"name" => "Nouveau donjon", "levels" => "1"})
    {:ok, _} = Dungeons.update_dungeon(d, %{campaign_id: socket.assigns.campaign.id})
    {:noreply, push_navigate(socket, to: ~p"/dungeons/#{d.id}")}
  end

  def handle_event("delete", _params, socket) do
    Campaigns.delete_campaign(socket.assigns.current_user, socket.assigns.campaign)

    {:noreply,
     socket |> put_flash(:info, "Campagne supprimée.") |> push_navigate(to: ~p"/campaigns")}
  end

  defp reload(socket),
    do:
      assign_campaign(
        socket,
        Campaigns.get_campaign(socket.assigns.current_user, socket.assigns.campaign.id)
      )

  defp assign_campaign(socket, c) do
    assign(socket,
      campaign: c,
      page_title: c.name,
      form: to_form(Campaigns.change_campaign(c), as: :campaign),
      cards: Campaigns.campaign_cards(socket.assigns.current_user, c)
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.header>
      {@campaign.name}
      <:subtitle>{length(@campaign.dungeons)} donjon(s)</:subtitle>
      <:actions>
        <.link navigate={~p"/campaigns"} class="btn">← Campagnes</.link>
        <.button
          class="btn-danger"
          phx-click="delete"
          data-confirm="Supprimer la campagne et ses donjons ? Les fiches et cartes restent dans vos bibliothèques."
        >
          Supprimer
        </.button>
      </:actions>
    </.header>

    <.form for={@form} id="campaign-form" phx-change="save" class="dungeon-meta">
      <.input field={@form[:name]} label="Nom" phx-debounce="500" />
      <div class="field">
        <label for="campaign_notes">Notes</label>
        <textarea name="campaign[notes]" id="campaign_notes" rows="2" phx-debounce="800">{@campaign.notes}</textarea>
      </div>
    </.form>

    <h2>Donjons</h2>
    <table class="table" id="campaign-dungeons">
      <tbody>
        <tr :for={d <- @campaign.dungeons} id={"campaign-dungeon-#{d.id}"}>
          <td><.link navigate={~p"/dungeons/#{d.id}"}>{d.name}</.link></td>
          <td>{Enum.map_join(d.levels, " · ", & &1.name)}</td>
          <td class="actions">
            <a href={~p"/print/dungeons/#{d.id}"} target="_blank" class="btn btn-small">Imprimer</a>
          </td>
        </tr>
      </tbody>
    </table>
    <button type="button" class="btn btn-small" phx-click="add_dungeon" id="add-dungeon">
      + Donjon
    </button>

    <h2 :if={@cards != []}>Fiches hors donjon</h2>
    <ul :if={@cards != []} class="card-list" id="campaign-cards">
      <li :for={c <- @cards}>
        <.link navigate={~p"/cards/#{c.id}"}>{c.name}</.link>
        <small class="muted">{Card.kind_label(c.kind)}</small>
      </li>
    </ul>
    """
  end
end
