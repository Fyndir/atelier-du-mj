defmodule AtelierMjWeb.DungeonLive.Play do
  @moduledoc """
  Mode interactif d'un donjon : le plan de l'étage avec ses points d'intérêt,
  une fiche par point (texte, monstres et objets cités, renvois vers les autres
  points) et les jetons des monstres qu'on fait apparaître puis déplace sur le
  plan.
  """
  use AtelierMjWeb, :live_view

  alias AtelierMj.Dungeons
  alias AtelierMj.Dungeons.Links
  alias AtelierMjWeb.ImageURL

  # Case par défaut (fraction de la largeur du plan) quand rien ne la donne.
  @default_cell 0.025

  # Paliers du zoom du plan.
  @zooms [1.0, 1.5, 2.0, 3.0, 4.0]

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case Dungeons.get_dungeon(socket.assigns.current_user, id) do
      nil ->
        {:ok,
         socket |> put_flash(:error, "Donjon introuvable.") |> push_navigate(to: ~p"/dungeons")}

      dungeon ->
        {:ok,
         socket
         |> assign(
           page_title: "#{dungeon.name} — partie",
           dungeon: dungeon,
           selected: nil,
           placing: nil,
           zoom: 1.0
         )
         |> load_level(dungeon.levels |> List.first() |> then(&(&1 && &1.id)))}
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket =
      case Integer.parse(params["level"] || "") do
        {id, ""} -> if id != level_id(socket), do: load_level(socket, id), else: socket
        _ -> socket
      end

    socket =
      case Integer.parse(params["poi"] || "") do
        {id, ""} -> assign(socket, selected: Enum.find(socket.assigns.events, &(&1.id == id)))
        _ -> socket
      end

    {:noreply, socket}
  end

  defp level_id(%{assigns: %{level: %{id: id}}}), do: id
  defp level_id(_), do: nil

  defp load_level(socket, level_id) do
    %{dungeon: dungeon, current_user: user} = socket.assigns
    level = Enum.find(dungeon.levels, &(&1.id == level_id)) || List.first(dungeon.levels)
    all_events = Dungeons.list_events(dungeon)
    single = length(dungeon.levels) <= 1
    placements = Dungeons.placements_by_event(dungeon)

    events =
      cond do
        level == nil -> []
        single -> Enum.filter(all_events, &(&1.level_id in [level.id, nil]))
        true -> Dungeons.events_on_level(all_events, placements, level.id)
      end

    assign(socket,
      level: level,
      all_events: all_events,
      events: events,
      placements: placements,
      event_creatures: Dungeons.creatures_by_event(dungeon),
      event_items: Dungeons.items_by_event(dungeon),
      monsters: if(level, do: Dungeons.level_cards(user, level, :npc), else: []),
      items: if(level, do: Dungeons.level_cards(user, level, :item), else: []),
      pieces: if(level, do: Dungeons.list_pieces(level), else: []),
      cell: level && Dungeons.play_cell(level),
      selected: nil,
      placing: nil
    )
  end

  defp put_level(socket, level) do
    dungeon = socket.assigns.dungeon
    levels = Enum.map(dungeon.levels, &if(&1.id == level.id, do: level, else: &1))

    assign(socket,
      level: level,
      dungeon: %{dungeon | levels: levels},
      cell: Dungeons.play_cell(level)
    )
  end

  defp reload_pieces(socket),
    do: assign(socket, pieces: Dungeons.list_pieces(socket.assigns.level))

  defp play_path(socket, params),
    do: ~p"/dungeons/#{socket.assigns.dungeon.id}/play?#{params}"

  # --- Points d'intérêt ----------------------------------------------------------------

  @impl true
  def handle_event("select_level", %{"id" => id}, socket),
    do: {:noreply, push_patch(socket, to: play_path(socket, level: id), replace: true)}

  def handle_event("open_event", %{"id" => id}, socket) do
    id = to_int(id)

    case Enum.find(socket.assigns.all_events, &(&1.id == id)) do
      nil ->
        {:noreply, socket}

      %{level_id: lid} = event when lid != nil ->
        here = Enum.find(socket.assigns.events, &(&1.id == id))

        if here do
          {:noreply, assign(socket, selected: here, placing: nil)}
        else
          {:noreply, push_patch(socket, to: play_path(socket, level: lid, poi: event.id))}
        end

      event ->
        {:noreply, assign(socket, selected: event, placing: nil)}
    end
  end

  # Point d'intérêt rangé au mauvais étage : déplacé, il quitte ce plan.
  def handle_event("move_event", %{"event_id" => id, "level_id" => lid}, socket) do
    with %{} = event <- Enum.find(socket.assigns.all_events, &(&1.id == to_int(id))),
         %{} = level <- Enum.find(socket.assigns.dungeon.levels, &(&1.id == to_int(lid))),
         true <- level.id != event.level_id,
         {:ok, _} <- Dungeons.update_event(event, %{"level_id" => level.id}) do
      {:noreply,
       socket
       |> load_level(level_id(socket))
       |> put_flash(:info, "« #{event.title} » déplacé vers « #{level.name} ».")}
    else
      _ -> {:noreply, socket}
    end
  end

  # Point visible aussi sur le plan d'un autre étage (puits, ascenseur…).
  def handle_event("add_event_level", %{"event_id" => id, "level_id" => lid}, socket) do
    with %{} = event <- Enum.find(socket.assigns.all_events, &(&1.id == to_int(id))),
         %{} = level <- Enum.find(socket.assigns.dungeon.levels, &(&1.id == to_int(lid))),
         {:ok, _} <- Dungeons.add_event_level(event, level.id) do
      {:noreply,
       socket
       |> reload_events(event.id)
       |> put_flash(
         :info,
         "« #{event.title} » figure aussi sur « #{level.name} » : placez-le sur ce plan."
       )}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("remove_event_level", %{"event_id" => id, "level_id" => lid}, socket) do
    with %{} = event <- Enum.find(socket.assigns.all_events, &(&1.id == to_int(id))) do
      :ok = Dungeons.remove_event_level(event, to_int(lid))

      {:noreply,
       reload_events(socket, if(to_int(lid) == level_id(socket), do: nil, else: event.id))}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("close_event", _params, socket), do: {:noreply, assign(socket, selected: nil)}

  def handle_event("start_placing", %{"id" => id}, socket) do
    {:noreply,
     socket
     |> assign(placing: Enum.find(socket.assigns.events, &(&1.id == to_int(id))), selected: nil)}
  end

  def handle_event("cancel_placing", _params, socket),
    do: {:noreply, assign(socket, placing: nil)}

  def handle_event(
        "board_click",
        %{"x" => x, "y" => y},
        %{assigns: %{placing: %{} = event}} = socket
      )
      when is_number(x) and is_number(y) do
    {:ok, event} = Dungeons.place_event_on(event, level_id(socket), x, y)
    {:noreply, socket |> replace_event(event) |> assign(placing: nil)}
  end

  def handle_event("board_click", _params, socket), do: {:noreply, socket}

  def handle_event("unplace_event", %{"id" => id}, socket) do
    with %{} = event <- Enum.find(socket.assigns.events, &(&1.id == to_int(id))),
         {:ok, event} <- Dungeons.place_event_on(event, level_id(socket), nil, nil) do
      {:noreply, socket |> replace_event(event) |> assign(selected: event)}
    else
      _ -> {:noreply, socket}
    end
  end

  # --- Jetons -------------------------------------------------------------------------

  def handle_event("spawn", %{"card_id" => cid} = params, socket) do
    event =
      params["event_id"] &&
        Enum.find(socket.assigns.events, &(&1.id == to_int(params["event_id"])))

    count = to_int(params["count"] || "1")

    case Dungeons.spawn_pieces(
           socket.assigns.current_user,
           socket.assigns.level,
           to_int(cid),
           count,
           event
         ) do
      {:ok, n} ->
        {:noreply,
         socket
         |> reload_pieces()
         |> assign(selected: nil)
         |> put_flash(:info, "#{n} jeton(s) sur le plan.")}

      _ ->
        {:noreply, put_flash(socket, :error, "Monstre introuvable.")}
    end
  end

  def handle_event("spawn_all", %{"event_id" => eid}, socket) do
    %{current_user: user, level: level, events: events, monsters: monsters} = socket.assigns

    case Enum.find(events, &(&1.id == to_int(eid))) do
      nil ->
        {:noreply, socket}

      event ->
        n =
          for {card, count} <- event_monsters(socket, event, monsters), reduce: 0 do
            acc ->
              {:ok, k} = Dungeons.spawn_pieces(user, level, card.id, count, event)
              acc + k
          end

        {:noreply,
         socket
         |> reload_pieces()
         |> assign(selected: nil)
         |> put_flash(:info, "#{n} jeton(s) sur le plan.")}
    end
  end

  # Échelle : case détectée dans l'image (plan non calibré) ou réglée à la main.
  def handle_event("grid_detected", %{"cell" => cell}, %{assigns: %{cell: nil}} = socket)
      when is_number(cell) and cell > 0 do
    {:ok, level} = Dungeons.set_play_cell(socket.assigns.level, cell)
    {:noreply, put_level(socket, level)}
  end

  def handle_event("grid_detected", _params, socket), do: {:noreply, socket}

  def handle_event("zoom", %{"by" => by}, socket) do
    z = socket.assigns.zoom

    zoom =
      case by do
        "in" -> Enum.find(@zooms, List.last(@zooms), &(&1 > z))
        "out" -> @zooms |> Enum.filter(&(&1 < z)) |> List.last() || 1.0
        _ -> 1.0
      end

    {:noreply, assign(socket, zoom: zoom)}
  end

  def handle_event("scale", %{"by" => by}, socket) do
    factor = if by == "up", do: 1.12, else: 1 / 1.12

    {:ok, level} =
      Dungeons.set_play_cell(
        socket.assigns.level,
        (socket.assigns.cell || @default_cell) * factor
      )

    {:noreply, put_level(socket, level)}
  end

  def handle_event("move_piece", %{"id" => id, "x" => x, "y" => y}, socket)
      when is_number(x) and is_number(y) do
    Dungeons.move_piece(socket.assigns.level, to_int(id), x, y)
    {:noreply, reload_pieces(socket)}
  end

  def handle_event("remove_piece", %{"id" => id}, socket) do
    Dungeons.remove_piece(socket.assigns.level, to_int(id))
    {:noreply, reload_pieces(socket)}
  end

  def handle_event("clear_pieces", _params, socket) do
    Dungeons.clear_pieces(socket.assigns.level)
    {:noreply, reload_pieces(socket)}
  end

  # Créatures rattachées au point d'intérêt, sinon celles que cite son texte.
  defp event_monsters(socket, event, monsters) do
    case socket.assigns.event_creatures[event.id] do
      [_ | _] = creatures -> Enum.map(creatures, &{&1.card, &1.count})
      _ -> Links.monsters(event.text, monsters)
    end
  end

  # Points d'intérêt relus (étages partagés changés) ; garde la fiche ouverte.
  defp reload_events(socket, selected_id) do
    %{dungeon: dungeon, level: level} = socket.assigns
    all = Dungeons.list_events(dungeon)
    placements = Dungeons.placements_by_event(dungeon)

    events =
      if length(dungeon.levels) <= 1,
        do: Enum.filter(all, &(&1.level_id in [level.id, nil])),
        else: Dungeons.events_on_level(all, placements, level.id)

    assign(socket,
      all_events: all,
      events: events,
      placements: placements,
      selected: selected_id && Enum.find(events, &(&1.id == selected_id))
    )
  end

  defp replace_event(socket, event) do
    swap = fn list -> Enum.map(list, &if(&1.id == event.id, do: event, else: &1)) end

    # Position sur un autre étage que le sien : la liste du donjon garde la sienne.
    if event.shown_on,
      do: assign(socket, events: swap.(socket.assigns.events)),
      else:
        assign(socket,
          events: swap.(socket.assigns.events),
          all_events: swap.(socket.assigns.all_events)
        )
  end

  defp to_int(v) when is_integer(v), do: v

  defp to_int(v) do
    case Integer.parse(to_string(v)) do
      {i, _} -> i
      :error -> 0
    end
  end

  # --- Rendu --------------------------------------------------------------------------

  @impl true
  def render(assigns) do
    ~H"""
    <.header>
      {@dungeon.name}
      <:subtitle>Mode interactif</:subtitle>
      <:actions>
        <.link navigate={~p"/dungeons/#{@dungeon.id}"} class="btn" id="back-to-dungeon">
          ← Préparation
        </.link>
      </:actions>
    </.header>

    <nav class="level-tabs" id="play-level-tabs">
      <button
        :for={l <- @dungeon.levels}
        type="button"
        class={["level-tab", @level && l.id == @level.id && "active"]}
        phx-click="select_level"
        phx-value-id={l.id}
      >
        {l.name}
      </button>
    </nav>

    <p :if={@level == nil} class="empty">Ce donjon n'a pas encore d'étage.</p>

    <div :if={@level} class="play" id="play">
      <section class="play-board-wrap">
        <div :if={@placing} class="play-placing" id="placing-banner">
          Cliquez sur le plan à l'endroit de <strong>{@placing.title}</strong>.
          <button type="button" class="btn btn-small" phx-click="cancel_placing">Annuler</button>
        </div>
        <p :if={@level.map == nil} class="empty">
          Pas de plan pour cet étage : ajoutez-en un depuis la préparation du donjon.
        </p>
        <div :if={@level.map} class="play-viewport" id="play-viewport">
          <div
            id="play-board"
            style={"width: #{round(@zoom * 100)}%"}
            class={["play-board", @placing && "placing"]}
            phx-hook="DungeonBoard"
            data-placing={@placing && "true"}
            data-detect-grid={@cell == nil && !@level.map.gridless && "true"}
          >
            <img src={ImageURL.map_src(@level.map)} alt={@level.map.name} draggable="false" />
            <button
              :for={e <- @events}
              :if={e.x}
              type="button"
              class={["play-marker", @selected && @selected.id == e.id && "active"]}
              style={"left: #{e.x * 100}%; top: #{e.y * 100}%"}
              phx-click="open_event"
              phx-value-id={e.id}
              id={"marker-#{e.id}"}
              title={e.title}
            >
              {Links.code(e) || e.number}
            </button>
            <div
              :for={p <- @pieces}
              class="play-piece"
              data-piece={p.id}
              id={"piece-#{p.id}"}
              style={"left: #{p.x * 100}%; top: #{p.y * 100}%; #{piece_size(p, @cell, @level.map)}"}
              title={p.label}
            >
              <img
                :if={ImageURL.card_image_src(p.card)}
                src={ImageURL.card_image_src(p.card)}
                alt=""
                draggable="false"
              />
              <span :if={!ImageURL.card_image_src(p.card)} class="play-piece-initials">
                {initials(p.card.name)}
              </span>
              <span class="play-piece-num">{piece_number(p.label)}</span>
              <button
                type="button"
                class="play-piece-remove"
                phx-click="remove_piece"
                phx-value-id={p.id}
                aria-label={"Retirer #{p.label}"}
              >
                ×
              </button>
            </div>
          </div>
        </div>
        <div :if={@level.map} class="play-board-bar">
          <span class="play-scale" id="play-zoom">
            Zoom
            <button
              type="button"
              class="btn btn-small"
              phx-click="zoom"
              phx-value-by="out"
              id="zoom-out"
              aria-label="Dézoomer"
            >
              −
            </button>
            <button
              type="button"
              class="btn btn-small"
              phx-click="zoom"
              phx-value-by="reset"
              id="zoom-reset"
              title="Plan entier"
            >
              {round(@zoom * 100)} %
            </button>
            <button
              type="button"
              class="btn btn-small"
              phx-click="zoom"
              phx-value-by="in"
              id="zoom-in"
              aria-label="Zoomer"
            >
              +
            </button>
          </span>
          <span class="play-scale" id="play-scale">
            Échelle des jetons
            <button
              type="button"
              class="btn btn-small"
              phx-click="scale"
              phx-value-by="down"
              id="scale-down"
              aria-label="Jetons plus petits"
            >
              −
            </button>
            <button
              type="button"
              class="btn btn-small"
              phx-click="scale"
              phx-value-by="up"
              id="scale-up"
              aria-label="Jetons plus grands"
            >
              +
            </button>
          </span>
          <span :if={@pieces != []}>{length(@pieces)} jeton(s) sur le plan</span>
          <button
            :if={@pieces != []}
            type="button"
            class="btn btn-small"
            phx-click="clear_pieces"
            id="clear-pieces"
            data-confirm="Retirer tous les jetons du plan ?"
          >
            Tout retirer
          </button>
        </div>
      </section>

      <aside class="play-side">
        <h3>Points d'intérêt</h3>
        <p :if={@events == []} class="hint">Aucun point d'intérêt sur cet étage.</p>
        <ul class="play-pois" id="play-pois">
          <li :for={e <- @events} id={"poi-#{e.id}"}>
            <button type="button" class="play-poi" phx-click="open_event" phx-value-id={e.id}>
              <span class={["play-poi-dot", e.x && "placed"]}></span>
              {e.title}
            </button>
            <span :if={monster_total(e, @monsters) > 0} class="play-poi-count" title="Monstres cités">
              {monster_total(e, @monsters)}
            </span>
          </li>
        </ul>
      </aside>
    </div>

    <.poi_modal
      :if={@selected}
      event={@selected}
      monsters={@monsters}
      items={@items}
      all_events={@all_events}
      creatures={@event_creatures[@selected.id] || []}
      linked_items={@event_items[@selected.id] || []}
      has_map={@level.map != nil}
      levels={@dungeon.levels}
      also={@placements[@selected.id] || []}
    />
    """
  end

  defp poi_modal(assigns) do
    assigns =
      assign(assigns,
        # Créatures rattachées au point, sinon celles que cite son texte.
        found_monsters:
          if(assigns.creatures != [],
            do: Enum.map(assigns.creatures, &{&1.card, &1.count}),
            else: Links.monsters(assigns.event.text, assigns.monsters)
          ),
        found_items:
          if(assigns.linked_items != [],
            do: Enum.map(assigns.linked_items, & &1.card),
            else: Links.items(assigns.event.text, assigns.items)
          ),
        refs: Links.refs(assigns.event.text, assigns.all_events, assigns.event)
      )

    ~H"""
    <div class="play-modal-backdrop" id="poi-modal" phx-window-keydown="close_event" phx-key="Escape">
      <div
        class="play-modal"
        role="dialog"
        aria-modal="true"
        aria-labelledby="poi-title"
        phx-click-away="close_event"
      >
        <header class="play-modal-head">
          <h2 id="poi-title">{@event.title}</h2>
          <button type="button" class="btn btn-small" phx-click="close_event" aria-label="Fermer">
            ×
          </button>
        </header>
        <p :if={@event.trigger} class="hint">{@event.trigger}</p>

        <form
          :if={length(@levels) > 1}
          id="poi-level-form"
          class="inline-form"
          phx-change="move_event"
        >
          <input type="hidden" name="event_id" value={@event.id} />
          <label for="poi-level" class="small">Étage</label>
          <select name="level_id" id="poi-level">
            <option :for={l <- @levels} value={l.id} selected={@event.level_id == l.id}>
              {l.name}
            </option>
          </select>
        </form>

        <div :if={length(@levels) > 1} class="play-also" id="poi-also">
          <span class="small">Figure aussi sur :</span>
          <span :for={p <- @also} class="tag" id={"poi-also-#{p.level_id}"}>
            {level_name(@levels, p.level_id)}
            <span :if={p.x == nil} class="muted">(à placer)</span>
            <button
              type="button"
              class="btn btn-small"
              phx-click="remove_event_level"
              phx-value-event_id={@event.id}
              phx-value-level_id={p.level_id}
              aria-label={"Retirer de #{level_name(@levels, p.level_id)}"}
            >
              ×
            </button>
          </span>
          <form
            :if={other_levels(@levels, @event, @also) != []}
            id="poi-also-form"
            class="inline-form"
            phx-submit="add_event_level"
          >
            <input type="hidden" name="event_id" value={@event.id} />
            <select name="level_id" aria-label="Autre étage">
              <option :for={l <- other_levels(@levels, @event, @also)} value={l.id}>
                {l.name}
              </option>
            </select>
            <button type="submit" class="btn btn-small">Ajouter</button>
          </form>
        </div>

        <div class="play-modal-text" id="poi-text">
          )
          <p :for={para <- paragraphs(@event.text)}>
            <%= for seg <- Links.segments(para, @all_events) do %>
              <%= case seg do %>
                <% {:text, t} -> %>
                  {t}
                <% {:ref, code, ev} -> %>
                  <button
                    type="button"
                    class="play-ref"
                    phx-click="open_event"
                    phx-value-id={ev.id}
                    title={ev.title}
                  >
                    {code}
                  </button>
              <% end %>
            <% end %>
          </p>
        </div>

        <section :if={@found_monsters != []} class="play-modal-block" id="poi-monsters">
          <h3>
            Monstres
            <button
              type="button"
              class="btn btn-small btn-primary"
              phx-click="spawn_all"
              phx-value-event_id={@event.id}
              id="spawn-all"
            >
              Faire apparaître tout
            </button>
          </h3>
          <ul class="play-links">
            <li :for={{card, n} <- @found_monsters}>
              <.link navigate={~p"/cards/#{card.id}"}>{card.name}</.link>
              <span class="play-count">× {n}</span>
              <button
                type="button"
                class="btn btn-small"
                phx-click="spawn"
                phx-value-card_id={card.id}
                phx-value-count={n}
                phx-value-event_id={@event.id}
                id={"spawn-#{card.id}"}
              >
                Faire apparaître
              </button>
            </li>
          </ul>
        </section>

        <section :if={@found_items != []} class="play-modal-block" id="poi-items">
          <h3>Objets</h3>
          <ul class="play-links">
            <li :for={card <- @found_items}>
              <.link navigate={~p"/cards/#{card.id}"}>{card.name}</.link>
            </li>
          </ul>
        </section>

        <section :if={@refs != []} class="play-modal-block">
          <h3>Lieux cités</h3>
          <ul class="play-links">
            <li :for={ev <- @refs}>
              <button type="button" class="play-ref" phx-click="open_event" phx-value-id={ev.id}>
                {ev.title}
              </button>
            </li>
          </ul>
        </section>

        <footer class="play-modal-foot">
          <button
            :if={@has_map}
            type="button"
            class="btn btn-small"
            phx-click="start_placing"
            phx-value-id={@event.id}
            id="place-poi"
          >
            {if @event.x, do: "Déplacer sur le plan", else: "Placer sur le plan"}
          </button>
          <button
            :if={@event.x}
            type="button"
            class="btn btn-small"
            phx-click="unplace_event"
            phx-value-id={@event.id}
          >
            Retirer du plan
          </button>
        </footer>
      </div>
    </div>
    """
  end

  defp level_name(levels, id), do: Enum.find_value(levels, "?", &(&1.id == id && &1.name))

  # Étages où le point pourrait figurer en plus : ni le sien, ni ceux déjà ajoutés.
  defp other_levels(levels, event, also) do
    taken = MapSet.new([event.level_id | Enum.map(also, & &1.level_id)])
    Enum.reject(levels, &MapSet.member?(taken, &1.id))
  end

  defp paragraphs(text),
    do:
      (text || "")
      |> String.split(~r/\n\s*\n|\n/u, trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

  defp monster_total(event, monsters),
    do: event.text |> Links.monsters(monsters) |> Enum.map(&elem(&1, 1)) |> Enum.sum()

  defp initials(name),
    do:
      name
      |> String.split(~r/[\s,'’-]+/u, trim: true)
      |> Enum.take(2)
      |> Enum.map_join(&String.first/1)
      |> String.upcase()

  # Taille du jeton en % du plan : case × taille de la créature (G : 2 cases…).
  # La hauteur suit le rapport largeur / hauteur du plan pour rester un disque.
  defp piece_size(piece, cell, map) do
    size = AtelierMj.Tokens.size_from_meta(get_in(piece.card.data || %{}, ["meta"]) || "")
    w = (cell || @default_cell) * size * 100
    ratio = if map.height_px > 0, do: map.width_px / map.height_px, else: 1.0
    "width: #{Float.round(w, 3)}%; height: #{Float.round(w * ratio, 3)}%"
  end

  defp piece_number(label) do
    case Regex.run(~r/(\d+)$/, label) do
      [_, n] -> n
      _ -> ""
    end
  end
end
