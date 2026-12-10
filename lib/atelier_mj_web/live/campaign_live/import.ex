defmodule AtelierMjWeb.CampaignLive.Import do
  @moduledoc """
  Suivi d'un import PDF : avancement de l'analyse, puis **fenêtre de sélection**
  des donjons identifiés (avec leur contenu), puis génération et avertissements.
  """
  use AtelierMjWeb, :live_view

  alias AtelierMj.Campaigns

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case Campaigns.get_import(socket.assigns.current_user, id) do
      nil ->
        {:ok,
         socket |> put_flash(:error, "Import introuvable.") |> push_navigate(to: ~p"/campaigns")}

      import ->
        if connected?(socket),
          do: Phoenix.PubSub.subscribe(AtelierMj.PubSub, Campaigns.topic(import))

        {:ok, socket |> assign(page_title: import.filename) |> assign_import(import)}
    end
  end

  @impl true
  def handle_info({:pdf_import, import}, socket), do: {:noreply, assign_import(socket, import)}

  @impl true
  def handle_event("toggle", %{"id" => id}, socket) do
    sel = socket.assigns.selected
    sel = if MapSet.member?(sel, id), do: MapSet.delete(sel, id), else: MapSet.put(sel, id)
    {:noreply, assign(socket, selected: sel)}
  end

  def handle_event("select_all", %{"value" => value}, socket) do
    ids = if value == "all", do: Enum.map(dungeons(socket.assigns.import), & &1["id"]), else: []
    {:noreply, assign(socket, selected: MapSet.new(ids))}
  end

  def handle_event("options", %{"gen" => opts}, socket) do
    {:noreply,
     assign(socket,
       name: opts["name"] || socket.assigns.name,
       loose: opts["loose"] == "true",
       aidedd_images: opts["aidedd_images"] == "true"
     )}
  end

  def handle_event("generate", _params, socket) do
    %{import: import, selected: selected, name: name, loose: loose, current_user: user} =
      socket.assigns

    if MapSet.size(selected) == 0 and not loose do
      {:noreply, put_flash(socket, :error, "Choisissez au moins un donjon.")}
    else
      opts = %{
        "name" => name,
        "dungeons" => MapSet.to_list(selected),
        "loose" => loose,
        "aidedd_images" => socket.assigns.aidedd_images
      }

      case Campaigns.generate(user, import, opts) do
        {:ok, _} -> {:noreply, assign_import(socket, Campaigns.get_import(user, import.id))}
        _ -> {:noreply, put_flash(socket, :error, "Import non prêt.")}
      end
    end
  end

  defp assign_import(socket, import) do
    first? =
      not Map.has_key?(socket.assigns, :import) or socket.assigns.import.status != import.status

    socket = assign(socket, import: import)

    if first? and import.status == "ready" do
      assign(socket,
        selected: MapSet.new(dungeons(import), & &1["id"]),
        name: (import.analysis || %{})["title"] || import.filename,
        loose: true,
        aidedd_images: true
      )
    else
      socket
      |> assign_new(:selected, fn -> MapSet.new() end)
      |> assign_new(:name, fn -> import.filename end)
      |> assign_new(:loose, fn -> true end)
      |> assign_new(:aidedd_images, fn -> true end)
    end
  end

  defp dungeons(import), do: (import.analysis || %{})["dungeons"] || []

  defp statblock(import, id), do: Enum.find(import.analysis["statblocks"], &(&1["id"] == id))
  defp item(import, id), do: Enum.find(import.analysis["items"], &(&1["id"] == id))

  defp image_src(import, key), do: ~p"/files/imports/#{import.id}/#{key}"

  @impl true
  def render(assigns) do
    ~H"""
    <.header>
      {@import.filename}
      <:subtitle>Import d'un livre de campagne</:subtitle>
      <:actions>
        <.link navigate={~p"/campaigns"} class="btn">← Campagnes</.link>
      </:actions>
    </.header>

    <section
      :if={@import.status in ["pending", "analyzing", "generating"]}
      class="panel-block"
      id="import-progress"
    >
      <p>{@import.message || "En attente…"}</p>
      <progress value={@import.progress} max="100" class="wide-progress">
        {@import.progress}%
      </progress>
    </section>

    <section :if={@import.status == "failed"} class="alert alert-error" id="import-failed">
      {@import.message}
    </section>

    <section :if={@import.status == "generated"} class="panel-block" id="import-done">
      <h2>{@import.message}</h2>
      <.link
        :if={@import.campaign_id}
        navigate={~p"/campaigns/#{@import.campaign_id}"}
        class="btn btn-primary"
        id="open-campaign"
      >
        Ouvrir la campagne
      </.link>
      <div :if={@import.warnings != []} class="alert alert-error warnings" id="import-warnings">
        <strong>À vérifier :</strong>
        <ul>
          <li :for={w <- @import.warnings}>{w}</li>
        </ul>
      </div>
    </section>

    <%!-- Fenêtre de sélection des donjons --%>
    <div
      :if={@import.status == "ready"}
      class="selection-window"
      id="selection-window"
      role="dialog"
      aria-labelledby="selection-title"
    >
      <header class="selection-head">
        <h2 id="selection-title">
          {length(dungeons(@import))} donjon(s) identifié(s) dans « {@import.analysis["title"]} »
        </h2>
        <p class="muted">
          {@import.analysis["pages"]} pages analysées. Cochez les donjons à générer : chacun devient un donjon de
          la campagne avec ses niveaux, son plan, ses fiches de PNJ et monstres, leurs jetons et ses objets magiques.
        </p>
        <p :if={@import.message} class="hint">{@import.message}</p>
      </header>

      <form phx-change="options" id="generation-options" class="field-row">
        <div class="field">
          <label for="gen_name">Nom de la campagne</label>
          <input type="text" name="gen[name]" id="gen_name" value={@name} />
        </div>
        <label class="check-option">
          <input type="hidden" name="gen[loose]" value="false" />
          <input type="checkbox" name="gen[loose]" value="true" checked={@loose} />
          Créer aussi les fiches hors donjon ({length(@import.analysis["loose"]["statblocks"])} PNJ / créatures, {length(
            @import.analysis["loose"]["items"]
          )} objets)
        </label>
        <label class="check-option">
          <input type="hidden" name="gen[aidedd_images]" value="false" />
          <input type="checkbox" name="gen[aidedd_images]" value="true" checked={@aidedd_images} />
          Illustrations des monstres AideDD (usage privé)
        </label>
      </form>

      <div class="btn-row">
        <button type="button" class="btn btn-small" phx-click="select_all" value="all">
          Tout cocher
        </button>
        <button type="button" class="btn btn-small" phx-click="select_all" value="none">
          Tout décocher
        </button>
      </div>

      <p :if={dungeons(@import) == []} class="empty">
        Aucun donjon reconnu (lieux numérotés ou plans). Vous pouvez tout de même créer les fiches hors donjon.
      </p>

      <article
        :for={d <- dungeons(@import)}
        class={["dungeon-candidate", MapSet.member?(@selected, d["id"]) && "selected"]}
        id={"candidate-#{d["id"]}"}
      >
        <label class="candidate-head">
          <input
            type="checkbox"
            checked={MapSet.member?(@selected, d["id"])}
            phx-click="toggle"
            phx-value-id={d["id"]}
          />
          <strong>{d["name"]}</strong>
          <span class="muted">
            pages {Enum.join(d["pages"], "–")} · {length(d["levels"])} niveau(x)
          </span>
        </label>
        <div class="candidate-levels">
          <div :for={l <- d["levels"]} class="candidate-level">
            <img
              :if={l["map"]}
              src={image_src(@import, l["map"])}
              alt={"Plan : #{l["name"]}"}
              class="candidate-map"
            />
            <div :if={!l["map"]} class="candidate-map no-map">Pas de plan</div>
            <div>
              <h3>{l["name"]}</h3>
              <p class="small muted">
                {length(l["locations"])} lieu(x) : {Enum.join(Enum.take(l["locations"], 6), " · ")}{if length(
                                                                                                         l[
                                                                                                           "locations"
                                                                                                         ]
                                                                                                       ) >
                                                                                                         6,
                                                                                                       do:
                                                                                                         "…"}
              </p>
              <ul class="creatures">
                <li :for={c <- l["creatures"]}>
                  <span>{c["count"]} × {c["name"]}</span>
                  <span :if={length(c["locations"] || []) > 1} class="muted">
                    ({Enum.map_join(c["locations"], ", ", fn p ->
                      "#{p["location"] |> String.split(".") |> hd()} : #{p["count"]}"
                    end)})
                  </span>
                  <span :if={c["statblock"]} class="badge badge-ok">bloc dans le livre</span>
                  <span :if={!c["statblock"]} class="badge badge-warn">recherche AideDD</span>
                </li>
              </ul>
            </div>
          </div>
        </div>
        <p :if={d["items"] != []} class="small">
          <strong>Objets :</strong> {Enum.map_join(d["items"], ", ", &item(@import, &1)["name"])}
        </p>
        <div :if={d["statblocks"] != []} class="candidate-art">
          <%= for id <- d["statblocks"], sb = statblock(@import, id), sb["image"] do %>
            <figure>
              <img src={image_src(@import, sb["image"])} alt={sb["name"]} />
              <figcaption>{sb["name"]}</figcaption>
            </figure>
          <% end %>
        </div>
      </article>

      <footer class="selection-foot">
        <span>{MapSet.size(@selected)} donjon(s) sélectionné(s)</span>
        <button type="button" class="btn btn-primary" phx-click="generate" id="generate-campaign">
          Générer la campagne
        </button>
      </footer>
    </div>
    """
  end
end
