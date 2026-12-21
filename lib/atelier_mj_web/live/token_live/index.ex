defmodule AtelierMjWeb.TokenLive.Index do
  @moduledoc "Bibliothèque de jetons : import d'images et dimensions en pouces."
  use AtelierMjWeb, :live_view

  alias AtelierMj.Tokens
  alias AtelierMj.Tokens.{Framing, Token}

  # Aperçu à l'écran : même taille pour tous les jetons (plus grand côté, en
  # pixels), aux proportions du jeton ; la taille réelle est écrite dessous.
  @preview_px 80

  # Depuis la page « Cadrages » (?framing=<id>) : le recadrage de ce jeton ouvert.
  @impl true
  def handle_params(%{"framing" => id}, _uri, socket) do
    case Integer.parse(id) do
      {id, ""} -> {:noreply, assign(socket, framing: id)}
      _ -> {:noreply, socket}
    end
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(
       page_title: "Mes jetons",
       defaults: to_form(%{"size" => "1.0", "shape" => "square"}, as: :defaults),
       preview_px: @preview_px
     )
     |> load_tokens()
     |> assign(verso_for: nil, framing: nil)
     |> allow_upload(:back,
       accept: ~w(.png .jpg .jpeg .webp .gif),
       max_entries: 1,
       auto_upload: true,
       progress: &handle_back_progress/3,
       max_file_size: Application.fetch_env!(:atelier_mj, :max_upload_bytes)
     )
     |> allow_upload(:tokens,
       accept: ~w(.png .jpg .jpeg .webp .gif),
       max_entries: 30,
       max_file_size: Application.fetch_env!(:atelier_mj, :max_upload_bytes)
     )}
  end

  @impl true
  def handle_event("validate", %{"defaults" => d}, socket) do
    {:noreply, assign(socket, defaults: to_form(d, as: :defaults))}
  end

  def handle_event("validate", _params, socket), do: {:noreply, socket}

  def handle_event("cancel-upload", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :tokens, ref)}
  end

  def handle_event("save", params, socket) do
    user = socket.assigns.current_user
    d = params["defaults"] || %{}
    size = d["size"] || "1.0"
    attrs = %{width_in: size, height_in: size, shape: d["shape"] || "square"}

    results =
      consume_uploaded_entries(socket, :tokens, fn %{path: path}, entry ->
        {:ok, Tokens.create_token_from_upload(user, path, entry.client_name, attrs)}
      end)

    failed = Enum.count(results, &(not match?({:ok, _}, &1)))

    socket =
      if failed > 0,
        do: put_flash(socket, :error, "#{failed} fichier(s) refusé(s)."),
        else: put_flash(socket, :info, "#{length(results)} jeton(s) importé(s).")

    {:noreply, load_tokens(socket)}
  end

  def handle_event("update", %{"token_id" => id, "token" => attrs}, socket) do
    with_token(socket, id, fn token ->
      case Tokens.update_token(token, attrs) do
        {:ok, _} ->
          {:noreply, socket |> update(:errors, &Map.delete(&1, token.id)) |> load_tokens()}

        {:error, cs} ->
          msg =
            Enum.map_join(cs.errors, " ; ", fn {f, e} ->
              "#{field_label(f)} #{translate_error(e)}"
            end)

          {:noreply, update(socket, :errors, &Map.put(&1, token.id, msg))}
      end
    end)
  end

  def handle_event("preset", %{"id" => id, "size" => size}, socket) do
    with_token(socket, id, fn token ->
      {:ok, _} = Tokens.update_token(token, %{width_in: size, height_in: size})
      {:noreply, load_tokens(socket)}
    end)
  end

  def handle_event("delete", %{"id" => id}, socket) do
    with_token(socket, id, fn token ->
      {:ok, _} = Tokens.delete_token(token)
      {:noreply, socket |> put_flash(:info, "Jeton supprimé.") |> load_tokens()}
    end)
  end

  # --- Recadrage à la main -----------------------------------------------------

  def handle_event("frame", %{"id" => id}, socket) do
    id = String.to_integer(id)
    {:noreply, assign(socket, framing: if(socket.assigns.framing == id, do: nil, else: id))}
  end

  def handle_event("frame_token", %{"id" => id, "x" => x, "y" => y} = params, socket) do
    with_token(socket, id, fn token ->
      iw = params["iw"] || 0
      ih = params["ih"] || 0

      if iw > 0 and ih > 0 do
        zoom = params["zoom"] || 1.0
        {:ok, _} = Tokens.set_crop(token, Framing.centered(x, y, zoom, iw, ih))
      end

      {:noreply, load_tokens(socket)}
    end)
  end

  def handle_event("auto_frame", %{"id" => id}, socket) do
    with_token(socket, id, fn token ->
      {:ok, _} = Tokens.auto_crop(token)
      {:noreply, socket |> put_flash(:info, "Cadrage automatique rétabli.") |> load_tokens()}
    end)
  end

  # --- Verso -------------------------------------------------------------------

  def handle_event("pick_back", %{"id" => id}, socket) do
    {:noreply, assign(socket, verso_for: String.to_integer(id))}
  end

  def handle_event("cancel_back", _params, socket) do
    socket =
      Enum.reduce(socket.assigns.uploads.back.entries, socket, &cancel_upload(&2, :back, &1.ref))

    {:noreply, assign(socket, verso_for: nil)}
  end

  def handle_event("validate_back", _params, socket), do: {:noreply, socket}

  def handle_event("remove_back", %{"id" => id}, socket) do
    with_token(socket, id, fn token ->
      {:ok, _} = Tokens.remove_back_image(token)
      {:noreply, socket |> put_flash(:info, "Verso retiré.") |> load_tokens()}
    end)
  end

  defp handle_back_progress(:back, entry, socket) do
    if entry.done? do
      token = Tokens.get_token(socket.assigns.current_user, socket.assigns.verso_for || 0)

      result =
        consume_uploaded_entry(socket, entry, fn %{path: path} ->
          {:ok, if(token, do: Tokens.set_back_image(token, path), else: {:error, :not_found})}
        end)

      socket =
        case result do
          {:ok, _} -> put_flash(socket, :info, "Verso enregistré.")
          _ -> put_flash(socket, :error, "Image de verso refusée.")
        end

      {:noreply, socket |> assign(verso_for: nil) |> load_tokens()}
    else
      {:noreply, socket}
    end
  end

  # Zoom actuel du cadrage (en %), pour le curseur : le côté du carré rapporté au
  # petit côté de l'image, soit la plus grande des deux fractions.
  defp zoom_percent(%{crop: %{"w" => w, "h" => h}}), do: round(max(w, h) * 100)
  defp zoom_percent(_), do: 100

  defp preview_size(t, px) do
    side = max(t.width_in, t.height_in)

    "width: #{Float.round(px * t.width_in / side, 1)}px; height: #{Float.round(px * t.height_in / side, 1)}px;"
  end

  defp with_token(socket, id, fun) do
    case Tokens.get_token(socket.assigns.current_user, id) do
      nil -> {:noreply, put_flash(socket, :error, "Jeton introuvable.")}
      token -> fun.(token)
    end
  end

  defp load_tokens(socket) do
    socket
    |> assign(:tokens, Tokens.list_tokens(socket.assigns.current_user))
    |> assign_new(:errors, fn -> %{} end)
  end

  defp field_label(:width_in), do: "Largeur"
  defp field_label(:height_in), do: "Hauteur"
  defp field_label(:name), do: "Nom"
  defp field_label(f), do: to_string(f)

  defp size_options, do: Enum.map(Token.presets(), fn {label, v} -> {label, to_string(v)} end)

  @impl true
  def render(assigns) do
    ~H"""
    <.header>
      Mes jetons
      <:subtitle>
        Taille standard : 1 × 1 pouce. Chaque jeton peut être redimensionné (en pouces) et imprimé sur une planche.
      </:subtitle>
      <:actions>
        <.link navigate={~p"/sheets"} class="btn btn-primary">Planches de jetons →</.link>
      </:actions>
    </.header>

    <form id="token-upload-form" phx-submit="save" phx-change="validate" class="upload-box">
      <label class="dropzone" phx-drop-target={@uploads.tokens.ref}>
        <.live_file_input upload={@uploads.tokens} />
        <span>Glissez une ou plusieurs images ici ou cliquez pour choisir.</span>
      </label>
      <div class="field-row">
        <.input
          field={@defaults[:size]}
          type="select"
          label="Taille par défaut"
          options={size_options()}
        />
        <.input
          field={@defaults[:shape]}
          type="select"
          label="Forme"
          options={[{"Carré", "square"}, {"Rond", "circle"}]}
        />
      </div>
      <div :for={entry <- @uploads.tokens.entries} class="upload-entry">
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
      </div>
      <p :for={err <- upload_errors(@uploads.tokens)} class="field-error">
        {AtelierMjWeb.MapLive.Index.upload_error(err)}
      </p>
      <.button type="submit" class="btn-primary" disabled={@uploads.tokens.entries == []}>
        Importer
      </.button>
    </form>

    <p :if={@tokens == []} class="empty">Aucun jeton pour l'instant.</p>

    <div class="token-grid" id="tokens">
      <article :for={t <- @tokens} class="card token-card" id={"token-#{t.id}"}>
        <div class="token-preview">
          <figure>
            <span class="token-ringed" style={preview_size(t, @preview_px)}>
              <img
                src={token_src(t)}
                alt={t.name}
                class={"token-#{t.shape}"}
                style={
                  token_style(
                    t,
                    :front,
                    AtelierMjWeb.TokenRing.photo_style(t, :front) || "width: 100%; height: 100%"
                  )
                }
              />
              <AtelierMjWeb.TokenRing.ring token={t} />
            </span>
            <figcaption>Recto</figcaption>
          </figure>
          <figure :if={t.back_image_path} class="token-back-preview">
            <img
              src={token_src(t, :back)}
              alt={"Verso de #{t.name}"}
              class={"token-#{t.shape}"}
              style={
                token_style(
                  t,
                  :back,
                  preview_size(t, @preview_px)
                )
              }
            />
            <figcaption>Verso</figcaption>
          </figure>
        </div>
        <div class="verso-row">
          <.link
            :if={t.card_id}
            navigate={~p"/cards/#{t.card_id}"}
            class="btn btn-small"
            id={"token-card-#{t.id}"}
          >
            Voir la carte
          </.link>
          <button
            :if={t.content_type != "image/svg+xml"}
            type="button"
            class="btn btn-small"
            phx-click="frame"
            phx-value-id={t.id}
            id={"frame-btn-#{t.id}"}
          >
            {if @framing == t.id, do: "Fermer le recadrage", else: "Recadrer"}
          </button>
          <%= if @verso_for == t.id do %>
            <form id={"back-form-#{t.id}"} phx-change="validate_back" class="verso-form">
              <label class="dropzone dropzone-small" phx-drop-target={@uploads.back.ref}>
                <.live_file_input upload={@uploads.back} />
                <span>Image du verso</span>
              </label>
              <p :for={err <- upload_errors(@uploads.back)} class="field-error">
                {AtelierMjWeb.MapLive.Index.upload_error(err)}
              </p>
              <button type="button" class="btn btn-small" phx-click="cancel_back">Annuler</button>
            </form>
          <% else %>
            <button
              type="button"
              class="btn btn-small"
              phx-click="pick_back"
              phx-value-id={t.id}
              id={"pick-back-#{t.id}"}
            >
              {if t.back_image_path, do: "Changer le verso", else: "Ajouter un verso"}
            </button>
            <button
              :if={t.back_image_path}
              type="button"
              class="btn btn-small btn-danger"
              phx-click="remove_back"
              phx-value-id={t.id}
            >
              Retirer le verso
            </button>
          <% end %>
        </div>
        <div :if={@framing == t.id} class="framer-panel">
          <div
            id={"framer-#{t.id}"}
            class="framer"
            phx-hook="FocusPicker"
            data-event="frame_token"
            data-mode="square"
            data-id={t.id}
            data-crop={Jason.encode!(t.crop)}
          >
            <div class="framer-image">
              <img src={token_src(t)} alt={"Image entière de #{t.name}"} />
              <span class={["framer-box", t.shape == "circle" && "framer-round"]} data-mark hidden>
                <span class="framer-safe"></span>
              </span>
            </div>
            <label class="framer-zoom">
              Zoom
              <input
                type="range"
                min="20"
                max="100"
                step="5"
                value={zoom_percent(t)}
                data-zoom
                aria-label="Part de l'image gardée"
              />
            </label>
          </div>
          <p class="hint">
            Cliquez sur l'image pour centrer le jeton sur ce point ; le curseur règle la part de l'image gardée.
          </p>
          <button type="button" class="btn btn-small" phx-click="auto_frame" phx-value-id={t.id}>
            Cadrage automatique
          </button>
        </div>
        <.form
          for={to_form(Tokens.change_token(t), as: :token)}
          id={"token-form-#{t.id}"}
          phx-change="update"
          phx-submit="update"
        >
          <input type="hidden" name="token_id" value={t.id} />
          <.input
            name="token[name]"
            value={t.name}
            label="Nom"
            id={"token-#{t.id}-name"}
            phx-debounce="400"
          />
          <div class="field-row">
            <.input
              name="token[width_in]"
              value={t.width_in}
              type="number"
              step="0.05"
              min="0.25"
              max="10"
              label="Largeur (po)"
              phx-debounce="400"
              id={"token-#{t.id}-width"}
            />
            <.input
              name="token[height_in]"
              value={t.height_in}
              type="number"
              step="0.05"
              min="0.25"
              max="10"
              label="Hauteur (po)"
              phx-debounce="400"
              id={"token-#{t.id}-height"}
            />
          </div>
          <.input
            name="token[shape]"
            value={t.shape}
            type="select"
            label="Forme"
            options={[{"Carré", "square"}, {"Rond", "circle"}]}
            id={"token-#{t.id}-shape"}
          />
        </.form>
        <p :if={@errors[t.id]} class="field-error">{@errors[t.id]}</p>
        <p class="muted small">
          {num(t.width_in)} × {num(t.height_in)} po · {cm(t.width_in)} × {cm(t.height_in)} cm
        </p>
        <div class="btn-row">
          <button
            :for={
              {label, v} <- [{"½", "0.5"}, {"1", "1.0"}, {"2", "2.0"}, {"3", "3.0"}, {"4", "4.0"}]
            }
            type="button"
            class="btn btn-small"
            phx-click="preset"
            phx-value-id={t.id}
            phx-value-size={v}
            title={"#{label} pouce"}
          >
            {label}″
          </button>
          <button
            type="button"
            class="btn btn-small btn-danger"
            phx-click="delete"
            phx-value-id={t.id}
            data-confirm="Supprimer ce jeton ?"
          >
            Supprimer
          </button>
        </div>
      </article>
    </div>
    """
  end
end
