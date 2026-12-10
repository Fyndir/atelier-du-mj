defmodule AtelierMjWeb.MapLive.Index do
  use AtelierMjWeb, :live_view

  alias AtelierMj.Maps
  alias AtelierMj.Maps.DungeonMap

  @accept ~w(.png .jpg .jpeg .webp .gif)

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Mes maps", maps: Maps.list_maps(socket.assigns.current_user))
     |> allow_upload(:map,
       accept: @accept,
       max_entries: 5,
       max_file_size: Application.fetch_env!(:atelier_mj, :max_upload_bytes)
     )}
  end

  @impl true
  def handle_event("validate", _params, socket), do: {:noreply, socket}

  def handle_event("cancel-upload", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :map, ref)}
  end

  def handle_event("save", params, socket) do
    user = socket.assigns.current_user
    clean = params["clean"] == "true"

    results =
      consume_uploaded_entries(socket, :map, fn %{path: path}, entry ->
        {:ok, Maps.create_map_from_upload(user, path, entry.client_name, clean: clean)}
      end)

    {created, failed} = Enum.split_with(results, &match?({:ok, _}, &1))

    socket =
      if failed != [],
        do:
          put_flash(
            socket,
            :error,
            "#{length(failed)} fichier(s) refusé(s) : ce ne sont pas des images valides."
          ),
        else: socket

    case created do
      [{:ok, map}] ->
        {:noreply, push_navigate(socket, to: ~p"/maps/#{map.id}")}

      _ ->
        {:noreply, assign(socket, maps: Maps.list_maps(user))}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    user = socket.assigns.current_user

    if map = Maps.get_map(user, id) do
      {:ok, _} = Maps.delete_map(map)
    end

    {:noreply, socket |> put_flash(:info, "Map supprimée.") |> assign(maps: Maps.list_maps(user))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.header>
      Mes maps
      <:subtitle>
        Importez une map de donjon, calibrez la grille, puis imprimez-la en tuiles (1 case = 1 pouce par défaut).
      </:subtitle>
    </.header>

    <form id="map-upload-form" phx-submit="save" phx-change="validate" class="upload-box">
      <label class="dropzone" phx-drop-target={@uploads.map.ref}>
        <.live_file_input upload={@uploads.map} />
        <span>Glissez une image ici ou cliquez pour choisir (PNG, JPEG, WebP, GIF).</span>
      </label>
      <label class="check-option">
        <input type="hidden" name="clean" value="false" />
        <input type="checkbox" name="clean" value="true" id="clean-option" />
        Effacer les textes et numéros de la map
        <small class="muted">
          (titre, numéros de salles… détectés automatiquement, vérifiables avant effacement)
        </small>
      </label>
      <div :for={entry <- @uploads.map.entries} class="upload-entry">
        <span>{entry.client_name}</span>
        <progress value={entry.progress} max="100">{entry.progress}%</progress>
        <button
          type="button"
          class="btn btn-small"
          phx-click="cancel-upload"
          phx-value-ref={entry.ref}
        >
          Annuler
        </button>
        <p :for={err <- upload_errors(@uploads.map, entry)} class="field-error">
          {upload_error(err)}
        </p>
      </div>
      <p :for={err <- upload_errors(@uploads.map)} class="field-error">{upload_error(err)}</p>
      <.button type="submit" class="btn-primary" disabled={@uploads.map.entries == []}>
        Importer
      </.button>
    </form>

    <p :if={@maps == []} class="empty">Aucune map pour l'instant.</p>

    <div class="card-grid" id="maps">
      <article :for={map <- @maps} class="card" id={"map-#{map.id}"}>
        <.link navigate={~p"/maps/#{map.id}"} class="card-thumb">
          <img src={map_src(map)} alt={map.name} loading="lazy" />
        </.link>
        <div class="card-body">
          <h2><.link navigate={~p"/maps/#{map.id}"}>{map.name}</.link></h2>
          <p class="muted">{map.width_px} × {map.height_px} px</p>
          <span :if={map.gridless} class="badge">Sans grille</span>
          <span :if={DungeonMap.calibrated?(map)} class="badge badge-ok">Calibrée</span>
          <span :if={!DungeonMap.printable?(map)} class="badge badge-warn">À calibrer</span>
        </div>
        <div class="card-actions">
          <a
            :if={DungeonMap.printable?(map)}
            href={~p"/print/maps/#{map.id}"}
            target="_blank"
            class="btn btn-small"
          >
            Imprimer
          </a>
          <button
            type="button"
            class="btn btn-small btn-danger"
            phx-click="delete"
            phx-value-id={map.id}
            data-confirm="Supprimer cette map ?"
          >
            Supprimer
          </button>
        </div>
      </article>
    </div>
    """
  end

  def upload_error(:too_large), do: "Fichier trop volumineux."
  def upload_error(:not_accepted), do: "Format non accepté."
  def upload_error(:too_many_files), do: "Trop de fichiers à la fois."
  def upload_error(other), do: "Erreur : #{inspect(other)}"
end
