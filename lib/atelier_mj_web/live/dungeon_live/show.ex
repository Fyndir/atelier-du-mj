defmodule AtelierMjWeb.DungeonLive.Show do
  @moduledoc """
  Édition d'un donjon : étages et, pour l'étage choisi, sa carte, sa planche de
  jetons, ses PNJ / monstres et ses objets magiques.
  """
  use AtelierMjWeb, :live_view

  alias AtelierMj.{Cards, Dungeons, Maps, Tokens}
  alias AtelierMj.Cards.{AideDD, Card}
  alias AtelierMj.Maps.DungeonMap

  @images ~w(.png .jpg .jpeg .webp .gif)

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = socket.assigns.current_user

    case Dungeons.get_dungeon(user, id) do
      nil ->
        {:ok,
         socket |> put_flash(:error, "Donjon introuvable.") |> push_navigate(to: ~p"/dungeons")}

      dungeon ->
        max = Application.fetch_env!(:atelier_mj, :max_upload_bytes)

        AtelierMjWeb.OrderComponent.subscribe(
          socket,
          AtelierMj.Orders.list_orders(user, "dungeon", dungeon.id)
        )

        {:ok,
         socket
         |> assign(page_title: dungeon.name, importing: nil)
         |> allow_upload(:level_map,
           accept: @images,
           max_entries: 1,
           auto_upload: true,
           max_file_size: max,
           progress: &handle_upload/3
         )
         |> allow_upload(:level_tokens,
           accept: @images,
           max_entries: 20,
           auto_upload: true,
           max_file_size: max,
           progress: &handle_upload/3
         )
         |> allow_upload(:dungeon_cover,
           accept: @images,
           max_entries: 1,
           auto_upload: true,
           max_file_size: max,
           progress: &handle_upload/3
         )
         |> assign_dungeon(dungeon, dungeon.levels |> List.first() |> then(&(&1 && &1.id)))}
    end
  end

  # Étage ouvert dans l'adresse (/dungeons/3?level=7) : le retour arrière du
  # navigateur revient sur le même onglet.
  @impl true
  def handle_params(params, _uri, %{assigns: %{dungeon: dungeon}} = socket) do
    case Integer.parse(params["level"] || "") do
      {id, ""} when id != socket.assigns.level_id ->
        {:noreply, assign_dungeon(socket, dungeon, id)}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  defp patch_level(socket, level_id) do
    push_patch(socket,
      to: ~p"/dungeons/#{socket.assigns.dungeon.id}?#{[level: level_id]}",
      replace: true
    )
  end

  # --- Donjon -----------------------------------------------------------------------

  @impl true
  def handle_event("save_dungeon", %{"dungeon" => attrs}, socket) do
    case Dungeons.update_dungeon(socket.assigns.dungeon, attrs) do
      {:ok, _} -> {:noreply, reload(socket)}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Nom obligatoire.")}
    end
  end

  def handle_event("remove_cover", _params, socket) do
    {:ok, _} = Dungeons.remove_cover(socket.assigns.dungeon)
    {:noreply, socket |> put_flash(:info, "Image du donjon retirée.") |> reload()}
  end

  def handle_event("delete_dungeon", _params, socket) do
    Dungeons.delete_dungeon(socket.assigns.current_user, socket.assigns.dungeon)
    {:noreply, socket |> put_flash(:info, "Donjon supprimé.") |> push_navigate(to: ~p"/dungeons")}
  end

  # --- Étages -----------------------------------------------------------------------

  def handle_event("select_level", %{"id" => id}, socket) do
    {:noreply, patch_level(socket, String.to_integer(id))}
  end

  def handle_event("add_level", _params, socket) do
    {:ok, level} = Dungeons.add_level(socket.assigns.current_user, socket.assigns.dungeon)
    {:noreply, socket |> assign(level_id: level.id) |> reload() |> patch_level(level.id)}
  end

  def handle_event("rename_level", %{"level" => %{"name" => name}}, socket) do
    with_level(socket, fn level ->
      Dungeons.rename_level(level, String.slice(name, 0, 120))
      {:noreply, reload(socket)}
    end)
  end

  def handle_event("move_level", %{"delta" => delta}, socket) do
    with_level(socket, fn level ->
      Dungeons.move_level(level, String.to_integer(delta))
      {:noreply, reload(socket)}
    end)
  end

  def handle_event("delete_level", _params, socket) do
    with_level(socket, fn level ->
      Dungeons.delete_level(socket.assigns.current_user, level)
      {:noreply, socket |> assign(level_id: nil) |> reload()}
    end)
  end

  # --- Carte de l'étage -----------------------------------------------------------------

  def handle_event("set_map", %{"map_id" => map_id}, socket) do
    with_level(socket, fn level ->
      id = if map_id == "", do: nil, else: String.to_integer(map_id)
      Dungeons.set_map(socket.assigns.current_user, level, id)
      {:noreply, reload(socket)}
    end)
  end

  # --- Jetons de l'étage ----------------------------------------------------------------

  def handle_event("add_token", %{"token_id" => ""}, socket), do: {:noreply, socket}

  def handle_event("add_token", %{"token_id" => tid} = params, socket) do
    qty = params |> Map.get("qty", "1") |> to_string() |> Integer.parse() |> elem_or(1)
    change_qty(socket, String.to_integer(tid), &(&1 + max(qty, 1)))
  end

  def handle_event("token_qty", %{"token_id" => tid, "by" => by}, socket) do
    change_qty(socket, String.to_integer(tid), &(&1 + String.to_integer(by)))
  end

  def handle_event("token_double", %{"token_id" => tid}, socket) do
    tid = String.to_integer(tid)
    sheet = socket.assigns.sheet
    item = Enum.find(sheet.items, &(&1.token_id == tid))
    {:ok, _} = Tokens.set_item(sheet, tid, %{double_sided: not (item && item.double_sided)})
    {:noreply, load_level(socket)}
  end

  def handle_event("token_from_card", %{"card_id" => cid}, socket) do
    with_level(socket, fn level ->
      case Dungeons.add_token_from_card(
             socket.assigns.current_user,
             level,
             String.to_integer(cid)
           ) do
        {:ok, _} ->
          {:noreply, socket |> put_flash(:info, "Jeton ajouté à la planche.") |> load_level()}

        _ ->
          {:noreply, put_flash(socket, :error, "Jeton impossible à créer.")}
      end
    end)
  end

  def handle_event("validate_upload", _params, socket), do: {:noreply, socket}

  # --- PNJ / objets -----------------------------------------------------------------------

  def handle_event("add_card", %{"card_id" => ""}, socket), do: {:noreply, socket}

  def handle_event("add_card", %{"card_id" => cid, "role" => role}, socket) do
    with_level(socket, fn level ->
      Dungeons.add_card(socket.assigns.current_user, level, String.to_integer(cid), role(role))
      {:noreply, reload(socket)}
    end)
  end

  def handle_event("remove_card", %{"card_id" => cid, "role" => role}, socket) do
    with_level(socket, fn level ->
      Dungeons.remove_card(socket.assigns.current_user, level, String.to_integer(cid), role(role))
      {:noreply, reload(socket)}
    end)
  end

  def handle_event("new_card", %{"kind" => kind, "role" => role}, socket)
      when kind in ~w(monster npc minor_npc item table) do
    with_level(socket, fn level ->
      {:ok, card} =
        Cards.create_card(socket.assigns.current_user, %{
          kind: kind,
          name:
            case kind do
              "item" -> "Nouvel objet"
              "table" -> "Nouveau tableau"
              _ -> "Nouveau PNJ"
            end,
          data: Card.normalize(kind, %{})
        })

      Dungeons.add_card(socket.assigns.current_user, level, card.id, role(role))
      {:noreply, push_navigate(socket, to: ~p"/cards/#{card.id}")}
    end)
  end

  def handle_event("import_card", %{"url" => url, "role" => role}, socket) do
    if AideDD.valid_url?(url) do
      {:noreply,
       socket
       |> assign(importing: role)
       |> start_async(:import_card, fn -> {role, AideDD.import(url)} end)}
    else
      {:noreply, put_flash(socket, :error, "Collez l'adresse d'une fiche AideDD.")}
    end
  end

  # --- Points d'intérêt -------------------------------------------------------------------------

  def handle_event("add_event", _params, socket) do
    {:ok, _} = Dungeons.add_event(socket.assigns.dungeon)
    {:noreply, load_events(socket)}
  end

  def handle_event("save_event", %{"event_id" => id, "event" => attrs}, socket) do
    case Dungeons.get_event(socket.assigns.dungeon, id) do
      nil ->
        {:noreply, socket}

      event ->
        case Dungeons.update_event(event, attrs) do
          {:ok, _} ->
            # Changement d'étage : ses créatures le suivent.
            {:noreply, reload(socket)}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "Titre du point d'intérêt obligatoire.")}
        end
    end
  end

  def handle_event("delete_event", %{"id" => id}, socket) do
    if e = Dungeons.get_event(socket.assigns.dungeon, id), do: Dungeons.delete_event(e)
    {:noreply, reload(socket)}
  end

  # Créatures d'un point d'intérêt : nombre modifié (0 la retire) ou ajout.
  def handle_event("set_creature", %{"event_id" => eid, "card_id" => cid} = params, socket) do
    user = socket.assigns.current_user

    with {cid, ""} <- Integer.parse(cid),
         %{} = event <- Dungeons.get_event(socket.assigns.dungeon, eid) do
      current =
        Enum.find(socket.assigns.event_creatures[event.id] || [], &(&1.card_id == cid))

      count =
        cond do
          params["add"] -> ((current && current.count) || 0) + 1
          true -> parse_count(params["count"])
        end

      Dungeons.set_event_creature(user, event, cid, count)
      {:noreply, reload(socket)}
    else
      _ -> {:noreply, socket}
    end
  end

  # Objets d'un point d'intérêt : ajout ou retrait.
  def handle_event("set_item", %{"event_id" => eid, "card_id" => cid} = params, socket) do
    with {cid, ""} <- Integer.parse(cid),
         %{} = event <- Dungeons.get_event(socket.assigns.dungeon, eid) do
      Dungeons.set_event_item(socket.assigns.current_user, event, cid, params["remove"] == nil)
      {:noreply, reload(socket)}
    else
      _ -> {:noreply, socket}
    end
  end

  @impl true
  def handle_async(:import_card, {:ok, {role, {:ok, parsed}}}, socket) do
    user = socket.assigns.current_user

    {:ok, card} =
      Cards.create_card(user, %{
        kind: if(role == "item", do: "item", else: parsed.kind),
        name: String.slice(parsed.name, 0, 160),
        data: parsed.data,
        source_url: parsed.source_url
      })

    with_level(socket, fn level ->
      Dungeons.add_card(user, level, card.id, role(role))

      {:noreply,
       socket
       |> assign(importing: nil)
       |> put_flash(:info, "« #{card.name} » importé.")
       |> reload()}
    end)
  end

  def handle_async(:import_card, _result, socket) do
    {:noreply,
     socket
     |> assign(importing: nil)
     |> put_flash(:error, "Import AideDD impossible pour cette fiche.")}
  end

  # --- Envois de fichiers -----------------------------------------------------------------

  defp handle_upload(:dungeon_cover, entry, socket) do
    if entry.done? do
      result =
        consume_uploaded_entry(socket, entry, fn %{path: path} ->
          {:ok, Dungeons.set_cover(socket.assigns.dungeon, path)}
        end)

      case result do
        {:ok, _} ->
          {:noreply,
           socket
           |> put_flash(:info, "Image du donjon enregistrée : elle sera le dessus de sa boîte.")
           |> reload()}

        _ ->
          {:noreply, put_flash(socket, :error, "Image refusée.")}
      end
    else
      {:noreply, socket}
    end
  end

  defp handle_upload(:level_map, entry, socket) do
    if entry.done? do
      user = socket.assigns.current_user

      result =
        consume_uploaded_entry(socket, entry, fn %{path: path} ->
          {:ok, Maps.create_map_from_upload(user, path, entry.client_name)}
        end)

      with {:ok, map} <- result do
        with_level(socket, fn level ->
          Dungeons.set_map(user, level, map.id)

          {:noreply,
           socket |> put_flash(:info, "Map importée : pensez à la calibrer.") |> reload()}
        end)
      else
        _ -> {:noreply, put_flash(socket, :error, "Image de map refusée.")}
      end
    else
      {:noreply, socket}
    end
  end

  defp handle_upload(:level_tokens, entry, socket) do
    if entry.done? do
      user = socket.assigns.current_user

      result =
        consume_uploaded_entry(socket, entry, fn %{path: path} ->
          {:ok, Tokens.create_token_from_upload(user, path, entry.client_name)}
        end)

      case result do
        {:ok, token} -> change_qty(socket, token.id, &(&1 + 1))
        _ -> {:noreply, put_flash(socket, :error, "Image de jeton refusée.")}
      end
    else
      {:noreply, socket}
    end
  end

  # --- Interne ------------------------------------------------------------------------------

  defp role("item"), do: :item
  defp role("table"), do: :table
  defp role(_), do: :npc

  defp elem_or({n, _}, _default), do: n
  defp elem_or(:error, default), do: default

  defp change_qty(socket, token_id, fun) do
    sheet = socket.assigns.sheet

    if sheet && Tokens.get_token(socket.assigns.current_user, token_id) do
      item = Enum.find(sheet.items, &(&1.token_id == token_id))

      {:ok, _} =
        Tokens.set_item(sheet, token_id, %{quantity: max(fun.((item && item.quantity) || 0), 0)})

      {:noreply, load_level(socket)}
    else
      {:noreply, socket}
    end
  end

  defp with_level(socket, fun) do
    %{dungeon: dungeon, level_id: level_id, current_user: user} = socket.assigns

    case level_id && Dungeons.get_level(user, dungeon.id, level_id) do
      nil -> {:noreply, socket}
      level -> fun.(level)
    end
  end

  defp reload(socket) do
    dungeon = Dungeons.get_dungeon(socket.assigns.current_user, socket.assigns.dungeon.id)
    assign_dungeon(socket, dungeon, socket.assigns.level_id)
  end

  defp assign_dungeon(socket, dungeon, level_id) do
    level_id =
      if Enum.any?(dungeon.levels, &(&1.id == level_id)),
        do: level_id,
        else: dungeon.levels |> List.first() |> then(&(&1 && &1.id))

    socket
    |> assign(
      dungeon: dungeon,
      page_title: dungeon.name,
      level_id: level_id,
      dungeon_form: to_form(Dungeons.change_dungeon(dungeon), as: :dungeon)
    )
    |> load_level()
    |> load_events()
  end

  defp load_events(socket) do
    dungeon = socket.assigns.dungeon

    assign(socket,
      events: Dungeons.list_events(dungeon),
      event_creatures: Dungeons.creatures_by_event(dungeon),
      event_items: Dungeons.items_by_event(dungeon),
      item_choices:
        socket.assigns.current_user
        |> Cards.list_cards()
        |> Enum.filter(&(&1.kind == "item"))
        |> Enum.sort_by(&String.downcase(&1.name)),
      creature_choices:
        socket.assigns.current_user
        |> Cards.list_cards()
        |> Enum.filter(&Card.stat_block?(&1.kind))
        |> Enum.sort_by(&String.downcase(&1.name))
    )
  end

  defp parse_count(v) do
    case Integer.parse(to_string(v || "")) do
      {n, _} -> max(n, 0)
      :error -> 0
    end
  end

  defp load_level(socket) do
    user = socket.assigns.current_user
    level = Enum.find(socket.assigns.dungeon.levels, &(&1.id == socket.assigns.level_id))

    if level do
      level = Dungeons.get_level(user, socket.assigns.dungeon.id, level.id)
      sheet = Dungeons.level_sheet(user, level)
      tokens = Tokens.list_tokens(user)
      by_id = Map.new(tokens, &{&1.id, &1})
      all_cards = Cards.list_cards(user)

      assign(socket,
        level: level,
        sheet: sheet,
        sheet_items:
          Enum.flat_map(sheet.items, fn i ->
            if t = by_id[i.token_id], do: [%{token: t, item: i}], else: []
          end),
        tokens: tokens,
        npcs: Dungeons.level_cards(user, level, :npc),
        items: Dungeons.level_cards(user, level, :item),
        tables: Dungeons.level_cards(user, level, :table),
        npc_choices: Enum.filter(all_cards, &Card.stat_block?(&1.kind)),
        item_choices: Enum.filter(all_cards, &(&1.kind == "item")),
        table_choices: Enum.filter(all_cards, &(&1.kind == "table")),
        maps: Maps.list_maps(user)
      )
    else
      assign(socket,
        level: nil,
        sheet: nil,
        sheet_items: [],
        tokens: [],
        npcs: [],
        items: [],
        tables: [],
        npc_choices: [],
        item_choices: [],
        table_choices: [],
        maps: []
      )
    end
  end

  # --- Commande de la boîte --------------------------------------------------------------------

  @impl true
  def handle_info({:order_started, order}, socket) do
    AtelierMjWeb.OrderComponent.subscribe(socket, [order])
    {:noreply, socket}
  end

  def handle_info({:print_order, order}, socket) do
    send_update(AtelierMjWeb.OrderComponent, id: "order-box", order: order)
    {:noreply, socket}
  end

  # --- Rendu ---------------------------------------------------------------------------------

  @impl true
  def render(assigns) do
    ~H"""
    <.header>
      {@dungeon.name}
      <:subtitle>{length(@dungeon.levels)} étage(s)</:subtitle>
      <:actions>
        <.link navigate={~p"/dungeons"} class="btn">← Donjons</.link>
        <.link navigate={~p"/dungeons/#{@dungeon.id}/play"} class="btn" id="play-dungeon">
          Mode interactif
        </.link>
        <a
          href={~p"/print/dungeons/#{@dungeon.id}"}
          target="_blank"
          class="btn btn-primary"
          id="print-dungeon"
        >
          Imprimer le donjon
        </a>
      </:actions>
    </.header>

    <.live_component
      module={AtelierMjWeb.OrderComponent}
      id="order-box"
      subject="dungeon"
      subject_id={@dungeon.id}
      current_user={@current_user}
    />

    <.form for={@dungeon_form} id="dungeon-form" phx-change="save_dungeon" class="dungeon-meta">
      <.input field={@dungeon_form[:name]} label="Nom du donjon" phx-debounce="500" />
      <div class="field">
        <label for="dungeon_notes">Notes</label>
        <textarea name="dungeon[notes]" id="dungeon_notes" rows="2" phx-debounce="800">{@dungeon.notes}</textarea>
      </div>
    </.form>

    <section class="dungeon-cover" id="dungeon-cover">
      <h3>Image du donjon</h3>
      <p class="hint">Dessus de la boîte commandée pour ce donjon (sinon, couverture du livre).</p>
      <img
        :if={@dungeon.cover_path}
        src={~p"/files/dungeons/#{@dungeon.id}/cover"}
        alt={"Image du donjon #{@dungeon.name}"}
        class="dungeon-cover-img"
        id="dungeon-cover-img"
      />
      <form id="dungeon-cover-upload" phx-change="validate_upload">
        <label class="dropzone dropzone-small" phx-drop-target={@uploads.dungeon_cover.ref}>
          <.live_file_input upload={@uploads.dungeon_cover} />
          <span>{if @dungeon.cover_path, do: "Changer l'image", else: "Choisir une image"}</span>
        </label>
      </form>
      <button
        :if={@dungeon.cover_path}
        type="button"
        class="btn"
        phx-click="remove_cover"
        id="remove-dungeon-cover"
      >
        Retirer l'image
      </button>
    </section>

    <nav class="level-tabs" id="level-tabs">
      <button
        :for={l <- @dungeon.levels}
        type="button"
        class={["level-tab", l.id == @level_id && "active"]}
        phx-click="select_level"
        phx-value-id={l.id}
        id={"level-tab-#{l.id}"}
      >
        {l.name}
      </button>
      <button type="button" class="level-tab add" phx-click="add_level" id="add-level">
        + Étage
      </button>
    </nav>

    <p :if={@level == nil} class="empty">Ajoutez un étage pour commencer.</p>

    <div :if={@level} class="level-panel" id={"level-#{@level.id}"}>
      <div class="level-bar">
        <form phx-change="rename_level" id="rename-level" class="inline-form">
          <input
            type="text"
            name="level[name]"
            value={@level.name}
            aria-label="Nom de l'étage"
            phx-debounce="500"
          />
        </form>
        <button type="button" class="btn btn-small" phx-click="move_level" phx-value-delta="-1">
          ↑ Monter
        </button>
        <button type="button" class="btn btn-small" phx-click="move_level" phx-value-delta="1">
          ↓ Descendre
        </button>
        <button
          type="button"
          class="btn btn-small btn-danger"
          phx-click="delete_level"
          data-confirm="Supprimer cet étage ? Sa planche de jetons est supprimée ; cartes et fiches restent dans vos bibliothèques."
        >
          Supprimer l'étage
        </button>
      </div>

      <div class="level-grid">
        <%!-- Map --%>
        <section class="panel-block" id="level-map">
          <h2>Map</h2>
          <div :if={@level.map} class="level-map">
            <.link navigate={~p"/maps/#{@level.map.id}"}>
              <img src={map_src(@level.map)} alt={@level.map.name} />
            </.link>
            <p>
              <strong>{@level.map.name}</strong>
              <span :if={@level.map.gridless} class="badge">Sans grille</span>
              <span :if={DungeonMap.calibrated?(@level.map)} class="badge badge-ok">Calibrée</span>
              <.link
                :if={!DungeonMap.printable?(@level.map)}
                navigate={~p"/maps/#{@level.map.id}"}
                class="badge badge-warn"
              >
                À calibrer
              </.link>
            </p>
          </div>
          <form phx-change="set_map" id="level-map-select">
            <label for="map_id" class="small">Depuis vos maps</label>
            <select name="map_id" id="map_id">
              <option value="">— Aucune map —</option>
              <option :for={m <- @maps} value={m.id} selected={@level.map_id == m.id}>
                {m.name}
              </option>
            </select>
          </form>
          <form id="level-map-upload" phx-change="validate_upload">
            <label class="dropzone dropzone-small" phx-drop-target={@uploads.level_map.ref}>
              <.live_file_input upload={@uploads.level_map} />
              <span>Importer une nouvelle map</span>
            </label>
          </form>
        </section>

        <%!-- Jetons --%>
        <section class="panel-block" id="level-tokens">
          <h2>Jetons</h2>
          <p :if={@sheet_items == []} class="muted">Aucun jeton sur la planche de cet étage.</p>
          <ul class="qty-list">
            <li
              :for={%{token: t, item: i} <- @sheet_items}
              id={"level-token-#{t.id}"}
              class="selected"
            >
              <img src={token_src(t)} style={token_style(t)} alt="" class={"thumb token-#{t.shape}"} />
              <span class="qty-name">{t.name} <small class="muted">{num(t.width_in)} po</small></span>
              <div class="qty-controls">
                <button
                  type="button"
                  class="btn btn-small"
                  phx-click="token_qty"
                  phx-value-token_id={t.id}
                  phx-value-by="-1"
                  aria-label={"Retirer un #{t.name}"}
                >
                  −
                </button>
                <strong class="qty-value">× {i.quantity}</strong>
                <button
                  type="button"
                  class="btn btn-small"
                  phx-click="token_qty"
                  phx-value-token_id={t.id}
                  phx-value-by="1"
                  aria-label={"Ajouter un #{t.name}"}
                >
                  +
                </button>
                <label class="double-toggle">
                  <input
                    type="checkbox"
                    phx-click="token_double"
                    phx-value-token_id={t.id}
                    checked={i.double_sided}
                  /> Recto verso
                </label>
              </div>
            </li>
          </ul>
          <form phx-submit="add_token" id="add-token-form" class="inline-form">
            <select name="token_id" aria-label="Jeton de la bibliothèque">
              <option value="">Depuis vos jetons…</option>
              <option :for={t <- @tokens} value={t.id}>{t.name}</option>
            </select>
            <input
              type="number"
              name="qty"
              value="1"
              min="1"
              max="100"
              aria-label="Quantité"
              class="qty-small"
            />
            <button type="submit" class="btn btn-small">Ajouter</button>
          </form>
          <form id="level-token-upload" phx-change="validate_upload">
            <label class="dropzone dropzone-small" phx-drop-target={@uploads.level_tokens.ref}>
              <.live_file_input upload={@uploads.level_tokens} />
              <span>Importer des images de jetons</span>
            </label>
          </form>
          <p class="hint">
            Astuce : le bouton « Jeton » d'un PNJ crée son jeton (illustration ou initiales).
            <.link :if={@sheet} navigate={~p"/sheets/#{@sheet.id}"}>Mise en page de la planche</.link>
          </p>
        </section>

        <%!-- PNJ et monstres --%>
        <.card_section
          id="level-npcs"
          title="PNJ et monstres"
          role="npc"
          cards={@npcs}
          choices={@npc_choices}
          importing={@importing == "npc"}
          new_kinds={[{"PNJ vierge", "npc"}, {"Monstre vierge", "monster"}]}
          token_button={true}
        />

        <%!-- Objets magiques --%>
        <.card_section
          id="level-items"
          title="Objets magiques"
          role="item"
          cards={@items}
          choices={@item_choices}
          importing={@importing == "item"}
          new_kinds={[{"Objet vierge", "item"}]}
          token_button={false}
        />

        <%!-- Tableaux de référence --%>
        <.card_section
          id="level-tables"
          title="Tableaux de référence"
          role="table"
          cards={@tables}
          choices={@table_choices}
          new_kinds={[{"Tableau vierge", "table"}]}
          import={false}
        />
      </div>
    </div>

    <section class="panel-block events-block" id="dungeon-events">
      <div class="events-head">
        <h2>Points d'intérêt</h2>
        <button type="button" class="btn btn-small" phx-click="add_event" id="add-event">
          + Point d'intérêt
        </button>
      </div>
      <p class="hint">
        Chaque point d'intérêt devient une carte numérotée ; une petite carte récapitulative (numéros, titres,
        déclencheurs) est imprimée pour le MJ.
      </p>
      <p :if={@events == []} class="muted">Aucun point d'intérêt.</p>
      <div :for={e <- @events} class="event-item" id={"event-item-#{e.id}"}>
        <form id={"event-#{e.id}"} class="event-row" phx-change="save_event">
          <input type="hidden" name="event_id" value={e.id} />
          <span class="event-number">{AtelierMj.Dungeons.Links.code(e) || e.number}</span>
          <div class="event-fields">
            <div class="field-row">
              <input
                type="text"
                name="event[title]"
                value={e.title}
                aria-label="Titre"
                placeholder="Titre"
                phx-debounce="500"
              />
              <input
                type="text"
                name="event[trigger]"
                value={e.trigger}
                aria-label="Déclencheur"
                placeholder="Quand / où (pour le MJ)"
                phx-debounce="500"
              />
              <select name="event[level_id]" aria-label="Étage">
                <option value="">Tout le donjon</option>
                <option :for={l <- @dungeon.levels} value={l.id} selected={e.level_id == l.id}>
                  {l.name}
                </option>
              </select>
            </div>
            <textarea
              name="event[text]"
              rows="2"
              aria-label="Texte de la carte"
              placeholder="Texte lu ou montré aux joueurs"
              phx-debounce="700"
            >{e.text}</textarea>
          </div>
          <button
            type="button"
            class="btn btn-small btn-danger"
            phx-click="delete_event"
            phx-value-id={e.id}
            aria-label={"Supprimer le point d'intérêt #{e.number}"}
          >
            ✕
          </button>
        </form>
        <div class="event-creatures" id={"event-creatures-#{e.id}"}>
          <span class="small muted">Créatures :</span>
          <form
            :for={c <- @event_creatures[e.id] || []}
            class="event-creature"
            id={"event-creature-#{c.id}"}
            phx-change="set_creature"
          >
            <input type="hidden" name="event_id" value={e.id} />
            <input type="hidden" name="card_id" value={c.card_id} />
            <.link navigate={~p"/cards/#{c.card_id}"}>{c.card.name}</.link>
            <input
              type="number"
              name="count"
              min="0"
              value={c.count}
              class="event-creature-count"
              aria-label={"Nombre : #{c.card.name}"}
              phx-debounce="400"
            />
            <button
              type="button"
              class="btn btn-small"
              phx-click="set_creature"
              phx-value-event_id={e.id}
              phx-value-card_id={c.card_id}
              phx-value-count="0"
              aria-label={"Retirer #{c.card.name}"}
            >
              ✕
            </button>
          </form>
          <form class="event-creature-add" id={"event-creature-add-#{e.id}"} phx-change="set_creature">
            <input type="hidden" name="event_id" value={e.id} />
            <input type="hidden" name="add" value="1" />
            <select name="card_id" aria-label="Ajouter une créature">
              <option value="">+ Créature…</option>
              <option :for={card <- @creature_choices} value={card.id}>{card.name}</option>
            </select>
          </form>
        </div>
        <div class="event-creatures event-items" id={"event-items-#{e.id}"}>
          <span class="small muted">Objets :</span>
          <span :for={i <- @event_items[e.id] || []} class="event-creature" id={"event-item-#{i.id}"}>
            <.link navigate={~p"/cards/#{i.card_id}"}>{i.card.name}</.link>
            <button
              type="button"
              class="btn btn-small"
              phx-click="set_item"
              phx-value-event_id={e.id}
              phx-value-card_id={i.card_id}
              phx-value-remove="1"
              aria-label={"Retirer #{i.card.name}"}
            >
              ✕
            </button>
          </span>
          <form class="event-creature-add" id={"event-item-add-#{e.id}"} phx-change="set_item">
            <input type="hidden" name="event_id" value={e.id} />
            <select name="card_id" aria-label="Ajouter un objet">
              <option value="">+ Objet…</option>
              <option :for={card <- @item_choices} value={card.id}>{card.name}</option>
            </select>
          </form>
        </div>
      </div>
    </section>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :role, :string, required: true
  attr :cards, :list, required: true
  attr :choices, :list, required: true
  attr :importing, :boolean, default: false
  attr :new_kinds, :list, required: true
  attr :token_button, :boolean, default: false
  attr :import, :boolean, default: true

  defp card_section(assigns) do
    ~H"""
    <section class="panel-block" id={@id}>
      <h2>{@title}</h2>
      <p :if={@cards == []} class="muted">Aucune carte pour cet étage.</p>
      <ul class="card-list">
        <li :for={c <- @cards} id={"#{@id}-card-#{c.id}"}>
          <.link navigate={~p"/cards/#{c.id}"}>{c.name}</.link>
          <small class="muted">{Card.kind_label(c.kind)}</small>
          <span class="spacer"></span>
          <button
            :if={@token_button}
            type="button"
            class="btn btn-small"
            phx-click="token_from_card"
            phx-value-card_id={c.id}
            title="Créer son jeton et l'ajouter à la planche"
          >
            Jeton
          </button>
          <button
            type="button"
            class="btn btn-small btn-danger"
            phx-click="remove_card"
            phx-value-card_id={c.id}
            phx-value-role={@role}
            aria-label={"Retirer #{c.name}"}
          >
            ✕
          </button>
        </li>
      </ul>
      <form phx-submit="add_card" class="inline-form card-add" id={"#{@id}-add"}>
        <input type="hidden" name="role" value={@role} />
        <select name="card_id" aria-label="Carte de la bibliothèque">
          <option value="">Depuis vos cartes…</option>
          <option :for={c <- @choices} value={c.id}>{c.name}</option>
        </select>
        <button type="submit" class="btn btn-small">Ajouter</button>
      </form>
      <form :if={@import} phx-submit="import_card" class="inline-form card-add" id={"#{@id}-import"}>
        <input type="hidden" name="role" value={@role} />
        <input type="text" name="url" placeholder="Lien d'une fiche AideDD" aria-label="Lien AideDD" />
        <button type="submit" class="btn btn-small" disabled={@importing}>
          {if @importing, do: "Import…", else: "Importer"}
        </button>
      </form>
      <div class="btn-row">
        <button
          :for={{label, kind} <- @new_kinds}
          type="button"
          class="btn btn-small"
          phx-click="new_card"
          phx-value-kind={kind}
          phx-value-role={@role}
        >
          {label}
        </button>
      </div>
    </section>
    """
  end
end
