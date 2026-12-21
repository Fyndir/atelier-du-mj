defmodule AtelierMjWeb.CardLive.Index do
  @moduledoc """
  Cartes D&D : liste, import (lien AideDD ou photo du bloc), sélection à imprimer.
  """
  use AtelierMjWeb, :live_view
  require Logger

  alias AtelierMj.Cards
  alias AtelierMj.Cards.{AideDD, Card, Parser}
  alias AtelierMjWeb.CardComponents

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: "Cartes D&D",
       filter: nil,
       missing: false,
       selected: MapSet.new(),
       format: CardComponents.default_format(),
       importing: false,
       ocr: :idle,
       import_form: to_form(%{"url" => ""}, as: :aidedd)
     )}
  end

  # Filtre et format sont dans l'adresse (/cards?kind=monster&format=tarot) :
  # le retour arrière du navigateur les retrouve.
  @impl true
  def handle_params(params, _uri, socket) do
    kinds = Enum.map(Card.kind_options(), &elem(&1, 1))
    kind = if params["kind"] in kinds, do: params["kind"]

    format =
      if params["format"] in CardComponents.format_keys(),
        do: params["format"],
        else: CardComponents.default_format()

    {:noreply,
     socket
     |> assign(filter: kind, format: format, missing: params["sans_image"] == "1")
     |> load_cards()}
  end

  @impl true
  def handle_event("filter", %{"kind" => kind} = params, socket) do
    socket = assign(socket, missing: params["missing"] == "1")
    {:noreply, patch_list(socket, kind, socket.assigns.format)}
  end

  def handle_event("toggle", %{"id" => id}, socket) do
    id = String.to_integer(id)
    selected = socket.assigns.selected

    selected =
      if MapSet.member?(selected, id),
        do: MapSet.delete(selected, id),
        else: MapSet.put(selected, id)

    {:noreply, assign(socket, selected: selected)}
  end

  def handle_event("select_all", _params, socket) do
    ids = MapSet.new(socket.assigns.cards, & &1.id)

    selected =
      if MapSet.subset?(ids, socket.assigns.selected) and MapSet.size(ids) > 0,
        do: MapSet.difference(socket.assigns.selected, ids),
        else: MapSet.union(socket.assigns.selected, ids)

    {:noreply, assign(socket, selected: selected)}
  end

  def handle_event("format", %{"format" => format}, socket) do
    format =
      if format in CardComponents.format_keys(), do: format, else: CardComponents.default_format()

    {:noreply, patch_list(socket, socket.assigns.filter, format)}
  end

  def handle_event("new", %{"kind" => kind}, socket)
      when kind in ~w(monster npc minor_npc player spell item table) do
    {:ok, card} =
      Cards.create_card(socket.assigns.current_user, %{
        kind: kind,
        name: "Nouvelle carte",
        data: Card.normalize(kind, %{})
      })

    {:noreply, push_navigate(socket, to: ~p"/cards/#{card.id}")}
  end

  # --- Import AideDD ------------------------------------------------------------

  def handle_event("import_aidedd", %{"aidedd" => %{"url" => url}}, socket) do
    if AideDD.valid_url?(url) do
      {:noreply,
       socket
       |> assign(importing: true)
       |> start_async(:aidedd, fn -> AideDD.import(url) end)}
    else
      {:noreply,
       put_flash(
         socket,
         :error,
         "Collez l'adresse d'une fiche AideDD (https://www.aidedd.org/…)."
       )}
    end
  end

  # --- Photo du bloc (OCR dans le navigateur) -------------------------------------

  def handle_event("ocr_started", _params, socket), do: {:noreply, assign(socket, ocr: :running)}

  def handle_event("ocr_failed", _params, socket) do
    {:noreply,
     socket |> assign(ocr: :idle) |> put_flash(:error, "Lecture de la photo impossible.")}
  end

  def handle_event("ocr_text", %{"text" => text}, socket) when is_binary(text) do
    parsed = Parser.parse(text)
    name = if parsed.name == "", do: "Carte importée", else: parsed.name

    Logger.info("Bloc lu depuis une photo : #{name} (#{parsed.kind})", event: :card_imported)

    {:ok, card} =
      Cards.create_card(socket.assigns.current_user, %{
        kind: parsed.kind,
        name: String.slice(name, 0, 160),
        data: parsed.data
      })

    {:noreply,
     socket
     |> assign(ocr: :idle)
     |> put_flash(:info, "Photo lue : vérifiez et corrigez la carte si besoin.")
     |> push_navigate(to: ~p"/cards/#{card.id}")}
  end

  @impl true
  def handle_async(:aidedd, {:ok, {:ok, parsed}}, socket) do
    {:ok, card} =
      Cards.create_card(socket.assigns.current_user, %{
        kind: parsed.kind,
        name: String.slice(parsed.name, 0, 160),
        data: parsed.data,
        source_url: parsed.source_url
      })

    {:noreply,
     socket
     |> assign(importing: false)
     |> put_flash(:info, "Fiche importée : vérifiez la carte avant d'imprimer.")
     |> push_navigate(to: ~p"/cards/#{card.id}")}
  end

  def handle_async(:aidedd, {:ok, {:error, reason}}, socket) do
    {:noreply, socket |> assign(importing: false) |> put_flash(:error, import_error(reason))}
  end

  def handle_async(:aidedd, {:exit, _reason}, socket) do
    {:noreply, socket |> assign(importing: false) |> put_flash(:error, import_error(:network))}
  end

  defp import_error(:invalid_url), do: "Adresse AideDD invalide."
  defp import_error(:not_found), do: "Fiche introuvable sur AideDD."
  defp import_error(:not_recognized), do: "Fiche lue, mais le bloc n'a pas été reconnu."
  defp import_error(:too_large), do: "Page trop volumineuse."
  defp import_error(_), do: "AideDD est injoignable pour le moment, réessayez plus tard."

  # Remplace l'entrée d'historique : le retour arrière ramène à la page
  # précédente, avec ce filtre, sans repasser par chaque changement.
  defp patch_list(socket, kind, format) do
    query =
      [
        kind: kind,
        sans_image: socket.assigns.missing && "1",
        format: format != CardComponents.default_format() && format
      ]
      |> Enum.filter(fn {_, v} -> v not in [nil, false, ""] end)

    to = if query == [], do: ~p"/cards", else: ~p"/cards?#{query}"
    push_patch(socket, to: to, replace: true)
  end

  defp load_cards(socket) do
    cards = Cards.list_cards(socket.assigns.current_user, socket.assigns.filter)

    cards =
      if socket.assigns.missing,
        do: Enum.filter(cards, &Card.missing_image?/1),
        else: cards

    assign(socket, cards: cards)
  end

  defp print_path(selected, format) do
    ids = selected |> Enum.sort() |> Enum.join(",")
    ~p"/print/cards?#{[ids: ids, format: format]}"
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.header>
      Cartes D&D
      <:subtitle>
        Monstres, sorts et objets magiques D&D 2024, mis en forme et imprimés en cartes.
      </:subtitle>
    </.header>

    <div class="import-grid">
      <section class="panel-block">
        <h2>Depuis AideDD</h2>
        <p class="hint">
          Collez l'adresse d'une fiche (monstre, sort ou objet). Elle est lue une seule fois, à votre demande.
        </p>
        <.form for={@import_form} id="aidedd-form" phx-submit="import_aidedd" class="inline-create">
          <.input
            field={@import_form[:url]}
            type="text"
            label="Adresse de la fiche"
            placeholder="https://www.aidedd.org/monster/fr/…"
          />
          <.button type="submit" class="btn-primary" disabled={@importing}>
            {if @importing, do: "Import…", else: "Importer"}
          </.button>
        </.form>
      </section>

      <section class="panel-block">
        <h2>Depuis une photo</h2>
        <p class="hint">
          Photo ou capture d'un bloc de statistiques, d'un sort ou d'un objet (texte en français),
          bien cadrée et nette. Le texte est lu dans votre navigateur.
        </p>
        <div id="statblock-ocr" phx-hook="StatBlockOCR">
          <label class="dropzone dropzone-small">
            <input type="file" accept="image/*" id="statblock-photo" />
            <span>
              {if @ocr == :running, do: "Lecture de la photo…", else: "Choisir une photo"}
            </span>
          </label>
        </div>
      </section>

      <section class="panel-block">
        <h2>Carte vierge</h2>
        <div class="btn-row">
          <.button :for={{label, kind} <- Card.kind_options()} phx-click="new" phx-value-kind={kind}>
            {label}
          </.button>
        </div>
      </section>
    </div>

    <div class="card-toolbar">
      <form phx-change="filter" id="card-filter">
        <select name="kind" aria-label="Filtrer par type">
          <option value="">Tous les types</option>
          <option :for={{label, kind} <- Card.kind_options()} value={kind} selected={@filter == kind}>
            {label}
          </option>
        </select>
        <label class="checkbox" title="Monstres, PNJ et joueurs dont la carte n'a pas d'illustration">
          <input type="checkbox" name="missing" value="1" checked={@missing} id="filter-missing" />
          Sans illustration<span :if={@missing}> ({length(@cards)})</span>
        </label>
      </form>
      <button type="button" class="btn btn-small" phx-click="select_all" id="select-all">
        Tout sélectionner
      </button>
      <form phx-change="format" id="card-format">
        <select name="format" aria-label="Format des cartes">
          <option
            :for={{label, key} <- CardComponents.format_options()}
            value={key}
            selected={@format == key}
          >
            {label}
          </option>
        </select>
      </form>
      <a
        :if={MapSet.size(@selected) > 0}
        href={print_path(@selected, @format)}
        target="_blank"
        class="btn btn-primary"
        id="print-cards"
      >
        Imprimer {MapSet.size(@selected)} carte(s)
      </a>
    </div>

    <p :if={@cards == []} class="empty">Aucune carte pour l'instant.</p>

    <table :if={@cards != []} class="table" id="cards">
      <thead>
        <tr>
          <th></th>
          <th>Nom</th>
          <th>Type</th>
          <th>Détails</th>
        </tr>
      </thead>
      <tbody>
        <tr :for={c <- @cards} id={"card-#{c.id}"}>
          <td>
            <input
              type="checkbox"
              checked={MapSet.member?(@selected, c.id)}
              phx-click="toggle"
              phx-value-id={c.id}
              aria-label={"Sélectionner #{c.name}"}
            />
          </td>
          <td><.link navigate={~p"/cards/#{c.id}"}>{c.name}</.link></td>
          <td>{Card.kind_label(c.kind)}</td>
          <td class="muted small">{c.data["meta"]}</td>
        </tr>
      </tbody>
    </table>
    """
  end
end
