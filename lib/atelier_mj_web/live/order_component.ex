defmodule AtelierMjWeb.OrderComponent do
  @moduledoc """
  Bouton « Commander la boîte » d'une campagne ou d'un donjon : contenu prévu,
  identifiants The Game Crafter, avancement puis lien vers le jeu chez l'imprimeur.
  La vue parente s'abonne aux mises à jour (`subscribe/2`) et les relaie avec
  `send_update/2`.
  """
  use AtelierMjWeb, :live_component

  alias AtelierMj.Orders

  @doc "Abonne la vue parente aux commandes en cours de ce sujet."
  def subscribe(socket, orders) do
    if Phoenix.LiveView.connected?(socket) do
      Enum.each(orders, &Phoenix.PubSub.subscribe(AtelierMj.PubSub, Orders.topic(&1)))
    end
  end

  @impl true
  def mount(socket) do
    {:ok,
     assign(socket,
       open: false,
       error: nil,
       summary: nil,
       format: "poker",
       markers: true,
       replace: nil,
       players: [],
       chosen: %{}
     )}
  end

  @impl true
  def update(%{order: order}, socket) do
    {:ok, assign(socket, order: order)}
  end

  def update(assigns, socket) do
    user = assigns.current_user
    last = user |> Orders.list_orders(assigns.subject, assigns.subject_id) |> List.first()

    {:ok,
     socket
     |> assign(assigns)
     |> assign_new(:order, fn -> last end)
     |> assign(unavailable: Orders.unavailable_reason())}
  end

  @impl true
  def handle_event("toggle", _params, socket) do
    socket =
      if socket.assigns.open,
        do: assign(socket, open: false),
        else:
          open_panel(assign(socket, replace: nil, format: "poker", markers: true, chosen: %{}))

    {:noreply, socket}
  end

  # Nouvelle commande avec les options de la précédente (contenu relu : plans
  # calibrés, cartes ajoutées depuis…), qui la remplace chez l'imprimeur.
  def handle_event("regenerate", _params, socket) do
    order = socket.assigns.order
    options = order.options || %{}

    {:noreply,
     socket
     |> assign(
       replace: order.game_id && order.id,
       format: options["format"] || "poker",
       markers: options["markers"] != false,
       chosen: Map.new(options["players"] || [], &{&1["id"], &1["card"] == true})
     )
     |> open_panel()}
  end

  def handle_event("submit", %{"order" => params}, socket) do
    a = socket.assigns

    case Orders.start_order(a.current_user, a.subject, a.subject_id, params) do
      {:ok, order} ->
        send(self(), {:order_started, order})
        # Relu : la commande a pu avancer (ou finir) avant l'abonnement.
        order = Orders.get_order(a.current_user, order.id)
        {:noreply, assign(socket, order: order, error: nil, open: false)}

      {:error, reason} when is_binary(reason) ->
        {:noreply, assign(socket, error: reason)}

      {:error, _} ->
        {:noreply, assign(socket, error: "Commande impossible.")}
    end
  end

  defp open_panel(socket) do
    a = socket.assigns
    {:ok, contents} = Orders.contents(a.current_user, a.subject, a.subject_id)

    assign(socket,
      open: true,
      summary: Orders.summary(contents, a.format),
      players: AtelierMj.Cards.list_cards(a.current_user, "player")
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <section class="order-box" id={@id}>
      <button type="button" class="btn" phx-click="toggle" phx-target={@myself} id={"#{@id}-toggle"}>
        📦 Commander la boîte imprimée
      </button>

      <div :if={@order} class={"order-status order-#{@order.status}"} id={"#{@id}-status"}>
        <strong>Commande « {@order.name} »</strong>
        — {@order.message}
        <progress :if={@order.status in ~w(pending running)} max="100" value={@order.progress}>
        </progress>
        <a
          :if={@order.cart_url}
          href={@order.cart_url}
          target="_blank"
          rel="noopener"
          class="btn btn-primary"
          id={"#{@id}-cart"}
        >
          Ouvrir le jeu chez The Game Crafter (bouton « Buy »)
        </a>
        <ul :if={@order.warnings != []} class="warnings">
          <li :for={w <- @order.warnings}>{w}</li>
        </ul>
        <button
          :if={@order.status in ~w(done failed)}
          type="button"
          class="btn"
          phx-click="regenerate"
          phx-target={@myself}
          id={"#{@id}-regenerate"}
        >
          🔄 Régénérer la commande
        </button>
      </div>

      <div :if={@open} class="order-panel" id={"#{@id}-panel"}>
        <p>
          Le jeu est créé dans <strong>votre compte The Game Crafter</strong>
          : vous l'ouvrez, vérifiez les épreuves, le mettez au panier (« Buy »)
          et payez sur leur site. Rien n'est payé ici.
        </p>
        <h3>Contenu de la boîte</h3>
        <ul class="order-contents">
          <li>
            Boîte : {@summary.cover_label}
          </li>
          <li :for={b <- @summary.boards}>{b}</li>
          <li :if={@summary.boards == []}>Aucun plan calibré.</li>
          <li :for={u <- @summary.uncalibrated} class="muted">{u} : plan non calibré, ignoré</li>
          <li>{@summary.cards} carte(s) (PNJ, monstres, objets, tableaux, points d'intérêt)</li>
          <li :if={@summary.gm_cards > 0}>{@summary.gm_cards} carte(s) d'aide du MJ (mini)</li>
          <li>{@summary.tokens} jeton(s) prédécoupé(s) standard (½, ¾ ou 1 po, carrés ou ronds)</li>
          <li :if={@summary.punch_tokens > 0}>
            {@summary.punch_tokens} grand(s) jeton(s) sur {@summary.punch_sheets} planche(s) prédécoupée(s) sur mesure (8,25 × 10,5 po)
          </li>
          <li :if={@summary.big_tokens != []} class="muted">
            Non commandés (trop grands pour une planche) : {Enum.join(@summary.big_tokens, ", ")}
          </li>
        </ul>
        <p class="hint">
          <strong>Écriture au feutre effaçable</strong>
          : activez « Surfacing › UV coating » sur la page du jeu chez
          The Game Crafter (≈ 0,25 $ par planche) ; leur API ne permet pas de le faire d'ici.
        </p>

        <p :if={@unavailable} class="alert alert-error">{@unavailable}</p>
        <p :if={@error} class="alert alert-error" id={"#{@id}-error"}>{@error}</p>

        <form
          :if={!@unavailable}
          phx-submit="submit"
          phx-target={@myself}
          id={"#{@id}-form"}
          class="order-form"
        >
          <div class="field">
            <label for={"#{@id}-format"}>Format des cartes</label>
            <select name="order[format]" id={"#{@id}-format"}>
              <option value="poker" selected={@format == "poker"}>Poker (2,5 × 3,5 po)</option>
              <option value="tarot" selected={@format == "tarot"}>Tarot (2,75 × 4,75 po)</option>
              <option value="mini" selected={@format == "mini"}>Mini (1,75 × 2,5 po)</option>
            </select>
          </div>
          <fieldset class="order-players" id={"#{@id}-players"}>
            <legend>Joueurs</legend>
            <p :if={@players == []} class="muted">
              Aucune carte « Joueur » : créez-en une dans Cartes D&amp;D pour ajouter son pion.
            </p>
            <div :for={p <- @players} class="order-player" id={"#{@id}-player-#{p.id}"}>
              <label class="checkbox">
                <input
                  type="checkbox"
                  name={"order[players][#{p.id}][pawn]"}
                  value="true"
                  checked={Map.has_key?(@chosen, p.id)}
                /> {p.name} : son pion (jeton)
              </label>
              <label class="checkbox">
                <input
                  type="checkbox"
                  name={"order[players][#{p.id}][card]"}
                  value="true"
                  checked={@chosen[p.id] == true}
                /> avec sa carte
              </label>
            </div>
          </fieldset>
          <label class="checkbox">
            <input type="checkbox" name="order[markers]" value="true" checked={@markers} />
            Ajouter des feutres effaçables
          </label>
          <%= if @replace do %>
            <input type="hidden" name="order[replace]" value={@replace} />
            <label class="checkbox">
              <input
                type="checkbox"
                name="order[delete_previous]"
                value="true"
                checked
                id={"#{@id}-delete-previous"}
              /> Supprimer l'ancien jeu chez The Game Crafter une fois le nouveau prêt
            </label>
          <% end %>
          <div class="field">
            <label for={"#{@id}-username"}>Identifiant The Game Crafter</label>
            <input
              type="text"
              name="order[username]"
              id={"#{@id}-username"}
              required
              autocomplete="username"
            />
          </div>
          <div class="field">
            <label for={"#{@id}-password"}>Mot de passe The Game Crafter</label>
            <input
              type="password"
              name="order[password]"
              id={"#{@id}-password"}
              required
              autocomplete="current-password"
            />
            <small class="muted">Utilisé pour cette commande seulement, jamais enregistré.</small>
          </div>
          <button type="submit" class="btn btn-primary">Créer le jeu chez The Game Crafter</button>
        </form>
      </div>
    </section>
    """
  end
end
