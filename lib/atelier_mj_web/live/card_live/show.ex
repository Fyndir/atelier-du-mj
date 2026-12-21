defmodule AtelierMjWeb.CardLive.Show do
  @moduledoc "Édition d'une carte D&D avec aperçu en direct au format choisi."
  use AtelierMjWeb, :live_view

  alias AtelierMj.Campaigns
  alias AtelierMj.Cards
  alias AtelierMj.Cards.{Card, ImageSearch}
  alias AtelierMjWeb.CardComponents
  alias Phoenix.LiveView.JS

  @monster_fields [
    {"meta", "Taille, type, alignement"},
    {"ac", "CA"},
    {"initiative", "Initiative"},
    {"hp", "Points de vie"},
    {"speed", "Vitesse"},
    {"skills", "Compétences"},
    {"vulnerabilities", "Vulnérabilités"},
    {"resistances", "Résistances"},
    {"immunities", "Immunités"},
    {"gear", "Équipement"},
    {"senses", "Sens"},
    {"languages", "Langues"},
    {"cr", "FP"}
  ]

  @spell_fields [
    {"meta", "Niveau, école (classes)"},
    {"casting_time", "Temps d'incantation"},
    {"range", "Portée"},
    {"components", "Composantes"},
    {"duration", "Durée"}
  ]

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case Cards.get_card(socket.assigns.current_user, id) do
      nil ->
        {:ok, socket |> put_flash(:error, "Carte introuvable.") |> push_navigate(to: ~p"/cards")}

      card ->
        {:ok,
         socket
         |> assign(
           card: card,
           page_title: card.name,
           format: CardComponents.default_format(),
           tables: Cards.tables_of(socket.assigns.current_user, card),
           profiles: profiles(socket.assigns.current_user, card),
           token: AtelierMj.Tokens.token_for_card(card),
           book_view: nil,
           errors: []
         )
         |> assign(
           search_form: to_form(%{"q" => card.name}, as: :search),
           search_results: nil,
           searching: false,
           picking: nil,
           framing: false
         )
         |> allow_upload(:art,
           accept: ~w(.png .jpg .jpeg .webp .gif),
           max_entries: 1,
           auto_upload: true,
           progress: &handle_art_progress/3,
           max_file_size: Application.fetch_env!(:atelier_mj, :max_upload_bytes)
         )}
    end
  end

  # Format d'aperçu dans l'adresse (?format=tarot) : gardé au retour arrière.
  @impl true
  def handle_params(params, _uri, %{assigns: %{card: _}} = socket) do
    format =
      if params["format"] in CardComponents.format_keys(),
        do: params["format"],
        else: CardComponents.default_format()

    socket = assign(socket, format: format)
    # Depuis la page « Cadrages » (?framing=1) : l'outil de recadrage ouvert.
    socket = if params["framing"], do: assign(socket, framing: true), else: socket
    {:noreply, socket}
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  @impl true
  def handle_event("save", %{"card" => attrs}, socket) do
    case Cards.update_card(socket.assigns.card, attrs) do
      {:ok, card} ->
        {:noreply,
         assign(socket,
           card: card,
           page_title: card.name,
           errors: [],
           profiles: profiles(socket.assigns.current_user, card),
           token: AtelierMj.Tokens.token_for_card(card)
         )}

      {:error, cs} ->
        {:noreply,
         assign(socket,
           errors: Enum.map(cs.errors, fn {f, e} -> "#{f} #{translate_error(e)}" end)
         )}
    end
  end

  # Notes du livre sur un PNJ : ajout (vide, à remplir) et suppression.
  def handle_event("add_note", _params, socket),
    do: update_notes(socket, &(&1 ++ [%{"page" => "", "text" => ""}]))

  def handle_event("remove_note", %{"index" => i}, socket),
    do: update_notes(socket, &List.delete_at(&1, String.to_integer(i)))

  # Citation lue dans le livre : la page du PDF importé, le passage surligné ;
  # une seule fenêtre, réutilisée d'une citation à l'autre.
  def handle_event("show_note", %{"index" => i}, socket) do
    note = Enum.at(socket.assigns.card.data["notes"] || [], String.to_integer(i)) || %{}

    case book_view(socket.assigns.current_user, note) do
      nil ->
        {:noreply, put_flash(socket, :error, "Page du livre introuvable (import supprimé ?).")}

      view ->
        {:noreply, assign(socket, book_view: Map.put(view, :index, String.to_integer(i)))}
    end
  end

  def handle_event("close_book", _params, socket), do: {:noreply, assign(socket, book_view: nil)}

  # Profil d'un PNJ mineur : statistiques reprises d'une autre fiche.
  def handle_event("set_base", %{"base_id" => id}, socket) do
    user = socket.assigns.current_user

    with {id, ""} <- Integer.parse(id),
         %Card{} = base <- Cards.get_card(user, id),
         {:ok, card} <- Cards.set_base(socket.assigns.card, base) do
      {:noreply, assign(socket, card: card)}
    else
      _ -> {:noreply, put_flash(socket, :error, "Profil impossible à appliquer.")}
    end
  end

  def handle_event("toggle_framing", _params, socket),
    do: {:noreply, assign(socket, framing: !socket.assigns.framing)}

  def handle_event("auto_focus", _params, socket) do
    {:ok, card} = Cards.auto_focus(socket.assigns.card)
    {:noreply, assign(socket, card: card)}
  end

  def handle_event("focus_image", %{"x" => x, "y" => y} = params, socket) do
    zoom = if is_number(params["zoom"]), do: params["zoom"]
    {:ok, card} = Cards.set_image_focus(socket.assigns.card, x, y, zoom)
    {:noreply, assign(socket, card: card)}
  end

  def handle_event("format", %{"format" => format}, socket) do
    format =
      if format in CardComponents.format_keys(), do: format, else: CardComponents.default_format()

    to =
      if format == CardComponents.default_format(),
        do: ~p"/cards/#{socket.assigns.card.id}",
        else: ~p"/cards/#{socket.assigns.card.id}?#{[format: format]}"

    {:noreply, push_patch(socket, to: to, replace: true)}
  end

  def handle_event("add_section", _params, socket) do
    card = socket.assigns.card
    used = Enum.map(card.data["sections"] || [], & &1["title"])
    title = Enum.find(Card.section_titles(), "Actions", &(&1 not in used))

    sections =
      (card.data["sections"] || []) ++ [%{"title" => title, "text" => "Nom. Description."}]

    save_data(socket, Map.put(card.data, "sections", sections))
  end

  def handle_event("remove_section", %{"index" => index}, socket) do
    card = socket.assigns.card
    sections = List.delete_at(card.data["sections"] || [], String.to_integer(index))
    save_data(socket, Map.put(card.data, "sections", sections))
  end

  def handle_event("validate_art", _params, socket), do: {:noreply, socket}

  # --- Illustrations libres (Openverse) ------------------------------------------

  def handle_event("search_images", %{"search" => %{"q" => q}}, socket) do
    {:noreply,
     socket
     |> assign(searching: true, search_form: to_form(%{"q" => q}, as: :search))
     |> start_async(:image_search, fn -> ImageSearch.search(q) end)}
  end

  def handle_event("pick_image", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.search_results || [], &(&1.id == id)) do
      nil ->
        {:noreply, socket}

      result ->
        card = socket.assigns.card

        {:noreply,
         socket
         |> assign(picking: id)
         |> start_async(:image_pick, fn -> Cards.set_image_from_search(card, result) end)}
    end
  end

  def handle_event("close_search", _params, socket),
    do: {:noreply, assign(socket, search_results: nil)}

  def handle_event("remove_image", _params, socket) do
    {:ok, card} = Cards.remove_image(socket.assigns.card)
    {:noreply, socket |> assign(card: card) |> put_flash(:info, "Illustration retirée.")}
  end

  def handle_event("duplicate", _params, socket) do
    {:ok, copy} = Cards.duplicate_card(socket.assigns.current_user, socket.assigns.card)

    {:noreply,
     socket |> put_flash(:info, "Carte dupliquée.") |> push_navigate(to: ~p"/cards/#{copy.id}")}
  end

  def handle_event("delete", _params, socket) do
    {:ok, _} = Cards.delete_card(socket.assigns.card)
    {:noreply, socket |> put_flash(:info, "Carte supprimée.") |> push_navigate(to: ~p"/cards")}
  end

  @impl true
  def handle_async(:image_search, {:ok, {:ok, results}}, socket) do
    {:noreply, assign(socket, searching: false, search_results: results)}
  end

  def handle_async(:image_search, _result, socket) do
    {:noreply,
     socket
     |> assign(searching: false, search_results: nil)
     |> put_flash(:error, "Recherche d'images indisponible pour le moment.")}
  end

  def handle_async(:image_pick, {:ok, {:ok, card}}, socket) do
    {:noreply,
     socket
     |> assign(card: card, picking: nil, search_results: nil)
     |> put_flash(:info, "Illustration ajoutée (crédit indiqué au dos).")}
  end

  def handle_async(:image_pick, _result, socket) do
    {:noreply,
     socket
     |> assign(picking: nil)
     |> put_flash(:error, "Téléchargement de l'image impossible, essayez-en une autre.")}
  end

  defp handle_art_progress(:art, entry, socket) do
    if entry.done? do
      card = socket.assigns.card

      result =
        consume_uploaded_entry(socket, entry, fn %{path: path} ->
          {:ok, Cards.set_image(card, path)}
        end)

      case result do
        {:ok, card} ->
          {:noreply,
           socket |> assign(card: card) |> put_flash(:info, "Illustration enregistrée.")}

        _ ->
          {:noreply, put_flash(socket, :error, "Image refusée.")}
      end
    else
      {:noreply, socket}
    end
  end

  defp save_data(socket, data) do
    card = socket.assigns.card

    {:ok, card} =
      Cards.update_card(card, %{"kind" => card.kind, "name" => card.name, "data" => data})

    {:noreply, assign(socket, card: card)}
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        d: assigns.card.data,
        fields:
          case assigns.card.kind do
            # Joueur : pas de FP ; sa ligne de description dit qui il est.
            "player" ->
              [{"meta", "Espèce, classe et niveau"} | tl(@monster_fields)]
              |> List.delete({"cr", "FP"})

            kind when kind in ["monster", "npc", "minor_npc"] ->
              @monster_fields

            "spell" ->
              @spell_fields

            "table" ->
              [{"meta", "Sous-titre (ex. : livre, chapitre)"}]

            _ ->
              [{"meta", "Type, rareté, harmonisation"}]
          end,
        fmt: CardComponents.format(assigns.format)
      )

    ~H"""
    <.header>
      {@card.name}
      <:subtitle>{Card.kind_label(@card.kind)}</:subtitle>
      <:actions>
        <.link navigate={~p"/cards"} class="btn">← Cartes</.link>
        <a :if={@token} href={~p"/tokens" <> "#token-#{@token.id}"} class="btn" id="card-token-link">
          Voir le jeton
        </a>
        <a
          href={~p"/print/cards?#{[ids: @card.id, format: @format]}"}
          target="_blank"
          class="btn btn-primary"
          id="print-card"
        >
          Imprimer
        </a>
      </:actions>
    </.header>

    <div class="workspace card-workspace">
      <section class="stage-wrap">
        <form phx-change="format" id="preview-format" class="inline-form">
          <label for="format-select" class="small">Format</label>
          <select name="format" id="format-select">
            <option
              :for={{label, key} <- CardComponents.format_options()}
              value={key}
              selected={@format == key}
            >
              {label}
            </option>
          </select>
        </form>
        <div class="card-preview-pair">
          <figure>
            <figcaption>Recto</figcaption>
            <div
              id="card-preview-wrap"
              phx-hook="CardPreview"
              data-width={@fmt.w}
              data-height={@fmt.h}
              data-format={@format}
            >
              <div class="card-sources" aria-hidden="true">
                <CardComponents.card_source card={@card} id="card-source" />
              </div>
              <div id="card-preview" class="card-preview-out" phx-update="ignore"></div>
            </div>
          </figure>
          <figure>
            <figcaption>Dos</figcaption>
            <CardComponents.card_back
              card={@card}
              id="card-back-preview"
              width={@fmt.w}
              height={@fmt.h}
            />
            <button
              :if={@card.image_path && @card.image_fit != "contain"}
              type="button"
              class="btn btn-small"
              phx-click="toggle_framing"
              id="frame-card"
            >
              {if @framing, do: "Fermer le recadrage", else: "Recadrer"}
            </button>
            <div
              :if={@framing && @card.image_path && @card.image_fit != "contain"}
              class="framer-panel"
            >
              <div
                id="card-focus"
                class="framer"
                phx-hook="FocusPicker"
                data-event="focus_image"
                data-mode="point"
                data-ratio="0.71"
                data-id={@card.id}
                data-crop={Jason.encode!(@card.image_focus)}
              >
                <div class="framer-image">
                  <img
                    src={AtelierMjWeb.ImageURL.card_image_src(@card)}
                    alt={"Illustration entière de #{@card.name}"}
                  />
                  <span class="framer-box framer-card" data-window hidden>
                    <span class="framer-safe"></span>
                  </span>
                  <span class="framer-dot" data-mark hidden></span>
                </div>
                <label class="framer-zoom">
                  Zoom
                  <input
                    type="range"
                    min="100"
                    max="400"
                    step="10"
                    value={round(((@card.image_focus || %{})["zoom"] || 1.0) * 100)}
                    data-zoom
                    aria-label="Zoom de l'illustration au dos"
                  />
                </label>
              </div>
              <p class="hint">
                Cliquez sur l'image entière pour choisir le point au centre du dos ; le curseur zoome
                sur ce point.
              </p>
              <button type="button" class="btn btn-small" phx-click="auto_focus" id="auto-focus">
                Cadrage automatique
              </button>
            </div>
          </figure>
        </div>
        <section :if={@tables != []} id="card-tables" class="card-tables">
          <h3>Tableaux de référence</h3>
          <article :for={t <- @tables} id={"card-table-#{t.id}"} class="card-table">
            <h4><.link navigate={~p"/cards/#{t.id}"}>{t.name}</.link></h4>
            <table class="ref-table">
              <colgroup :if={elem(ref_rows(t), 1) > 0}>
                <col
                  :for={
                    w <- AtelierMj.Cards.RefTable.widths(elem(ref_rows(t), 0), elem(ref_rows(t), 1))
                  }
                  style={"width: #{w}%"}
                />
              </colgroup>
              <tr :for={row <- elem(ref_rows(t), 0)}>
                <td :for={cell <- row}>{cell}</td>
              </tr>
            </table>
          </article>
        </section>
        <p class="hint" id="card-count"></p>
        <p :if={@card.source_url} class="hint">
          Fiche d'origine :
          <a href={@card.source_url} target="_blank" rel="noopener noreferrer">{@card.source_url}</a>
        </p>
      </section>

      <aside class="panel">
        <section :if={@card.kind == "minor_npc"} class="panel-block" id="card-base">
          <h3>Profil hérité</h3>
          <p class="hint">
            Fiche de monstre dont ce PNJ reprend les statistiques. En changer remplace
            les statistiques de la carte (et son illustration si le dos est uniforme).
          </p>
          <form id="card-base-form" phx-change="set_base">
            <label for="card_base" class="sr-only">Profil</label>
            <select name="base_id" id="card_base">
              <option value="" selected={is_nil(@card.base_card_id)}>— Choisir un profil —</option>
              <option :for={{name, id} <- @profiles} value={id} selected={@card.base_card_id == id}>
                {name}
              </option>
            </select>
          </form>
          <p :if={@card.base_card_id} class="hint">
            <.link navigate={~p"/cards/#{@card.base_card_id}"} id="card-base-link">
              Voir la fiche du profil
            </.link>
          </p>
        </section>

        <section class="panel-block">
          <p :for={e <- @errors} class="field-error">{e}</p>
          <form id="card-form" phx-change="save" phx-submit="save">
            <%= if Card.stat_block?(@card.kind) do %>
              <div class="field">
                <label for="card_kind">Type</label>
                <select name="card[kind]" id="card_kind">
                  <option value="monster" selected={@card.kind == "monster"}>Monstre</option>
                  <option value="npc" selected={@card.kind == "npc"}>PNJ</option>
                  <option value="minor_npc" selected={@card.kind == "minor_npc"}>PNJ mineur</option>
                  <option value="player" selected={@card.kind == "player"}>Joueur</option>
                </select>
              </div>
            <% else %>
              <input type="hidden" name="card[kind]" value={@card.kind} />
            <% end %>
            <aside
              :if={Card.stat_block?(@card.kind) and present?(@d["variant_rule"])}
              class="variant-rule"
              id="card-variant-rule"
            >
              <h4>Règle de variante</h4>
              <p class="hint">Pour mémoire : elle n'est pas imprimée sur la carte.</p>
              <textarea
                name="card[data][variant_rule]"
                id="card_data_variant_rule"
                rows="5"
                phx-debounce="400"
                aria-label="Règle de variante"
              >{@d["variant_rule"]}</textarea>
            </aside>
            <aside :if={@card.kind in ["npc", "minor_npc"]} class="book-notes" id="card-notes">
              <h4>Dans le livre</h4>
              <p class="hint">
                Ce que le livre dit du personnage, page par page. Pour mémoire : non imprimé sur la carte.
              </p>
              <p :if={(@d["notes"] || []) == []} class="muted small">Aucune note.</p>
              <div
                :for={{n, i} <- Enum.with_index(@d["notes"] || [])}
                class="book-note"
                id={"card-note-#{i}"}
              >
                <div class="book-note-head">
                  <label for={"card_note_page_#{i}"} class="small">Page</label>
                  <input
                    type="text"
                    name={"card[data][notes][#{i}][page]"}
                    id={"card_note_page_#{i}"}
                    value={n["page"]}
                    class="book-note-page"
                    phx-debounce="400"
                  />
                  <input
                    :if={n["source"]}
                    type="hidden"
                    name={"card[data][notes][#{i}][source]"}
                    value={n["source"]}
                  />
                  <button
                    :if={n["source"]}
                    type="button"
                    class="btn btn-small"
                    phx-click="show_note"
                    phx-value-index={i}
                    id={"show-note-#{i}"}
                  >
                    Voir dans le livre
                  </button>
                  <button
                    type="button"
                    class="btn btn-small"
                    phx-click="remove_note"
                    phx-value-index={i}
                    aria-label={"Supprimer la note #{i + 1}"}
                  >
                    ✕
                  </button>
                </div>
                <textarea
                  name={"card[data][notes][#{i}][text]"}
                  rows="4"
                  phx-debounce="500"
                  aria-label={"Note #{i + 1}"}
                >{n["text"]}</textarea>
              </div>
              <button type="button" class="btn btn-small" phx-click="add_note" id="add-note">
                + Ajouter une note
              </button>
            </aside>
            <div :if={@card.image_path} class="field">
              <label for="card_image_fit">Cadrage de l'illustration</label>
              <select name="card[image_fit]" id="card_image_fit">
                <option value="cover" selected={@card.image_fit == "cover"}>
                  Remplir la carte (recadrée)
                </option>
                <option value="contain" selected={@card.image_fit == "contain"}>Image entière</option>
              </select>
            </div>
            <div :if={@card.image_path} class="field field-check">
              <input type="hidden" name="card[plain_back]" value="false" />
              <label>
                <input
                  type="checkbox"
                  name="card[plain_back]"
                  value="true"
                  checked={@card.plain_back}
                  id="card_plain_back"
                /> Dos uniforme (sans l'illustration)
              </label>
            </div>
            <div class="field">
              <label for="card_name">Nom</label>
              <input
                type="text"
                name="card[name]"
                id="card_name"
                value={@card.name}
                phx-debounce="400"
              />
            </div>
            <div :for={{key, label} <- @fields} class="field">
              <label for={"card_data_#{key}"}>{label}</label>
              <input
                type="text"
                name={"card[data][#{key}]"}
                id={"card_data_#{key}"}
                value={@d[key]}
                phx-debounce="400"
              />
            </div>

            <%= if Card.stat_block?(@card.kind) do %>
              <table class="abilities-edit">
                <tr>
                  <th></th>
                  <th>Valeur</th>
                  <th>Mod</th>
                  <th>JdS</th>
                </tr>
                <tr :for={key <- Card.abilities()}>
                  <th>{String.upcase(key)}</th>
                  <td :for={f <- ~w(score mod save)}>
                    <input
                      type="text"
                      name={"card[data][abilities][#{key}][#{f}]"}
                      id={"card_ab_#{key}_#{f}"}
                      value={get_in(@d, ["abilities", key, f])}
                      phx-debounce="400"
                      aria-label={"#{String.upcase(key)} #{f}"}
                    />
                  </td>
                </tr>
              </table>
              <div :for={{section, i} <- Enum.with_index(@d["sections"] || [])} class="section-edit">
                <div class="field-row">
                  <div class="field">
                    <label for={"card_section_#{i}_title"}>Section</label>
                    <input
                      type="text"
                      name={"card[data][sections][#{i}][title]"}
                      id={"card_section_#{i}_title"}
                      value={section["title"]}
                      list="section-titles"
                      phx-debounce="400"
                    />
                  </div>
                  <button
                    type="button"
                    class="btn btn-small btn-danger"
                    phx-click="remove_section"
                    phx-value-index={i}
                  >
                    Retirer
                  </button>
                </div>
                <textarea
                  name={"card[data][sections][#{i}][text]"}
                  id={"card_section_#{i}_text"}
                  rows="6"
                  phx-debounce="600"
                >{section["text"]}</textarea>
              </div>
              <datalist id="section-titles">
                <option :for={t <- Card.section_titles()} value={t} />
              </datalist>
              <p class="hint">Une entrée par ligne : « Nom. Description ».</p>
              <button type="button" class="btn btn-small" phx-click="add_section" id="add-section">
                Ajouter une section
              </button>
            <% end %>

            <%= if @card.kind in ["spell", "item", "table"] do %>
              <div class="field">
                <label for="card_data_text">Description</label>
                <textarea name="card[data][text]" id="card_data_text" rows="10" phx-debounce="600">{@d["text"]}</textarea>
              </div>
            <% end %>
            <div :if={@card.kind == "spell"} class="field">
              <label for="card_data_higher_levels">Aux niveaux supérieurs</label>
              <textarea
                name="card[data][higher_levels]"
                id="card_data_higher_levels"
                rows="3"
                phx-debounce="600"
              >{@d["higher_levels"]}</textarea>
            </div>
            <div class="field">
              <label for="card_data_source">Source</label>
              <input
                type="text"
                name="card[data][source]"
                id="card_data_source"
                value={@d["source"]}
                phx-debounce="400"
              />
            </div>
          </form>
        </section>
        <section class="panel-block" id="art-panel">
          <h2>Illustration du dos</h2>
          <p class="hint">
            Votre propre image du {String.downcase(Card.kind_label(@card.kind))}. Sans illustration,
            le dos affiche un motif qui indique le type de carte.
          </p>
          <form id="art-form" phx-change="validate_art">
            <label class="dropzone dropzone-small" phx-drop-target={@uploads.art.ref}>
              <.live_file_input upload={@uploads.art} />
              <span>
                {if @card.image_path, do: "Remplacer l'illustration", else: "Choisir une image"}
              </span>
            </label>
            <p :for={err <- upload_errors(@uploads.art)} class="field-error">
              {AtelierMjWeb.MapLive.Index.upload_error(err)}
            </p>
          </form>
          <button
            :if={@card.image_path}
            type="button"
            class="btn btn-small btn-danger"
            phx-click="remove_image"
            id="remove-image"
          >
            Retirer l'illustration
          </button>
          <p :if={@card.image_credit} class="hint" id="image-credit">
            Crédit : {@card.image_credit}
            <a
              :if={@card.image_source_url}
              href={@card.image_source_url}
              target="_blank"
              rel="noopener noreferrer"
            >
              (source)
            </a>
          </p>

          <h3 class="subhead">Chercher une illustration libre</h3>
          <p class="hint">
            Images sous licence libre (Creative Commons, domaine public) de Wikimedia Commons,
            Flickr… via Openverse. Les termes anglais donnent souvent plus de résultats.
          </p>
          <.form
            for={@search_form}
            id="image-search-form"
            phx-submit="search_images"
            class="inline-form"
          >
            <input type="text" name="search[q]" value={@search_form[:q].value} aria-label="Recherche" />
            <button type="submit" class="btn btn-small" disabled={@searching}>
              {if @searching, do: "Recherche…", else: "Chercher"}
            </button>
          </.form>
          <div :if={@search_results} class="image-results" id="image-results">
            <p :if={@search_results == []} class="muted">
              Aucune image trouvée : essayez d'autres mots.
            </p>
            <figure
              :for={r <- @search_results}
              class={["image-result", @picking == r.id && "picking"]}
            >
              <button
                type="button"
                phx-click="pick_image"
                phx-value-id={r.id}
                disabled={@picking != nil}
                title={"Utiliser : #{r.title}"}
              >
                <img src={r.thumbnail} alt={r.title || "Illustration"} loading="lazy" />
              </button>
              <figcaption>
                <span class="lic">{ImageSearch.license_label(r.license)}</span>
                {r.creator}
                <a :if={r.landing_url} href={r.landing_url} target="_blank" rel="noopener noreferrer">
                  ↗
                </a>
              </figcaption>
            </figure>
            <button type="button" class="btn btn-small" phx-click="close_search">Fermer</button>
          </div>
        </section>
        <section class="panel-block btn-row">
          <.button phx-click="duplicate">Dupliquer</.button>
          <.button class="btn-danger" phx-click="delete" data-confirm="Supprimer cette carte ?">
            Supprimer
          </.button>
        </section>
      </aside>
    </div>

    <div
      :if={@book_view}
      class="play-modal-backdrop"
      id="book-modal"
      phx-window-keydown="close_book"
      phx-key="Escape"
    >
      <div
        class="play-modal book-modal"
        role="dialog"
        aria-modal="true"
        aria-labelledby="book-title"
        phx-click-away="close_book"
      >
        <header class="play-modal-head">
          <h2 id="book-title">Page {@book_view.label}</h2>
          <button type="button" class="btn btn-small" phx-click="close_book" aria-label="Fermer">
            ×
          </button>
        </header>
        <div class="book-page" id="book-page">
          <div class="book-sheet">
            <img src={@book_view.src} alt={"Page #{@book_view.label} du livre"} />
            <span
              :if={@book_view.box}
              class="book-highlight"
              id="book-highlight"
              style={@book_view.box}
              phx-mounted={JS.dispatch("book:reveal")}
            >
            </span>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp ref_rows(table), do: AtelierMj.Cards.RefTable.rows(table.data["text"])

  # « import:page:dpi:x:y:x1:y1 » : la page rendue et le cadre du passage, en
  # pourcentages de la page (x1 inconnu : jusqu'au bout de la colonne).
  defp book_view(user, %{"source" => source} = note) when is_binary(source) do
    with [id, page, dpi | coords] <- String.split(source, ":"),
         {page, ""} <- Integer.parse(page),
         {dpi, ""} <- Integer.parse(dpi),
         %{} = import <- Campaigns.get_import(user, id),
         {:ok, rel} <- Campaigns.page_image(import, page),
         {:ok, abs} <- AtelierMj.Storage.absolute_path(rel),
         {:ok, {w, h}} <- png_size(abs) do
      # Dimensions de la page dans l'unité du cadre.
      scale = dpi / Campaigns.page_dpi()
      {pw, ph} = {w * scale, h * scale}

      box =
        case Enum.map(coords, &Integer.parse/1) do
          [{x, _}, {y, _}, x1, {y1, _}] ->
            x1 =
              case x1 do
                {x1, _} -> x1
                :error -> if x < pw * 0.45, do: pw * 0.5, else: pw * 0.95
              end

            pad = 0.004 * pw
            pct = fn v, total -> Float.round(100 * v / total, 2) end

            "left: #{pct.(x - pad, pw)}%; top: #{pct.(y - pad, ph)}%; " <>
              "width: #{pct.(x1 - x + 2 * pad, pw)}%; height: #{pct.(y1 - y + 2 * pad, ph)}%"

          _ ->
            nil
        end

      %{
        src: ~p"/files/imports/#{import.id}/pages/#{page}",
        box: box,
        label: present_page(note["page"], page)
      }
    else
      _ -> nil
    end
  end

  defp book_view(_user, _note), do: nil

  defp present_page(p, fallback) when p in [nil, ""], do: "#{fallback} du PDF"
  defp present_page(p, _fallback), do: to_string(p)

  defp png_size(path) do
    case File.open(path, [:read, :binary], &IO.binread(&1, 24)) do
      {:ok, <<_::binary-size(16), w::32, h::32, _::binary>>} -> {:ok, {w, h}}
      _ -> :error
    end
  end

  defp update_notes(socket, fun) do
    card = socket.assigns.card
    notes = fun.(card.data["notes"] || [])

    case Cards.update_card(card, %{"data" => Map.put(card.data, "notes", notes)}) do
      {:ok, card} -> {:noreply, assign(socket, card: card)}
      _ -> {:noreply, socket}
    end
  end

  defp profiles(user, %Card{kind: "minor_npc"}), do: Cards.list_profiles(user)
  defp profiles(_user, _card), do: []

  defp present?(v), do: is_binary(v) and String.trim(v) != ""
end
