defmodule AtelierMjWeb.CardLive.Show do
  @moduledoc "Édition d'une carte D&D avec aperçu en direct au format choisi."
  use AtelierMjWeb, :live_view

  alias AtelierMj.Cards
  alias AtelierMj.Cards.Card
  alias AtelierMjWeb.CardComponents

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
        {:ok, assign(socket, card: card, page_title: card.name, format: "poker", errors: [])}
    end
  end

  @impl true
  def handle_event("save", %{"card" => attrs}, socket) do
    case Cards.update_card(socket.assigns.card, attrs) do
      {:ok, card} ->
        {:noreply, assign(socket, card: card, page_title: card.name, errors: [])}

      {:error, cs} ->
        {:noreply,
         assign(socket,
           errors: Enum.map(cs.errors, fn {f, e} -> "#{f} #{translate_error(e)}" end)
         )}
    end
  end

  def handle_event("format", %{"format" => format}, socket) do
    format = if format in CardComponents.format_keys(), do: format, else: "poker"
    {:noreply, assign(socket, format: format)}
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

  def handle_event("duplicate", _params, socket) do
    {:ok, copy} = Cards.duplicate_card(socket.assigns.current_user, socket.assigns.card)

    {:noreply,
     socket |> put_flash(:info, "Carte dupliquée.") |> push_navigate(to: ~p"/cards/#{copy.id}")}
  end

  def handle_event("delete", _params, socket) do
    {:ok, _} = Cards.delete_card(socket.assigns.card)
    {:noreply, socket |> put_flash(:info, "Carte supprimée.") |> push_navigate(to: ~p"/cards")}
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
            "monster" -> @monster_fields
            "spell" -> @spell_fields
            _ -> [{"meta", "Type, rareté, harmonisation"}]
          end,
        fmt: CardComponents.format(assigns.format)
      )

    ~H"""
    <.header>
      {@card.name}
      <:subtitle>{Card.kind_label(@card.kind)}</:subtitle>
      <:actions>
        <.link navigate={~p"/cards"} class="btn">← Cartes</.link>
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
        <p class="hint" id="card-count"></p>
        <p :if={@card.source_url} class="hint">
          Fiche d'origine :
          <a href={@card.source_url} target="_blank" rel="noopener noreferrer">{@card.source_url}</a>
        </p>
      </section>

      <aside class="panel">
        <section class="panel-block">
          <p :for={e <- @errors} class="field-error">{e}</p>
          <form id="card-form" phx-change="save" phx-submit="save">
            <input type="hidden" name="card[kind]" value={@card.kind} />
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

            <%= if @card.kind == "monster" do %>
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

            <%= if @card.kind in ["spell", "item"] do %>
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
        <section class="panel-block btn-row">
          <.button phx-click="duplicate">Dupliquer</.button>
          <.button class="btn-danger" phx-click="delete" data-confirm="Supprimer cette carte ?">
            Supprimer
          </.button>
        </section>
      </aside>
    </div>
    """
  end
end
