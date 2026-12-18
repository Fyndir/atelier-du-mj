defmodule AtelierMjWeb.MapLive.Show do
  @moduledoc """
  Calibrage d’une map et réglages d'impression.

  À l'ouverture d’une map non calibrée, le navigateur cherche une grille
  régulière dans l'image (hook `GridCalibrator`). Si une grille est trouvée, la
  case étalon détectée est proposée ; sinon l'utilisateur la place à la main en
  traçant un rectangle sur une case (ou sur un bloc de N × N cases).
  """
  use AtelierMjWeb, :live_view
  require Logger

  alias AtelierMj.Maps
  alias AtelierMj.Maps.DungeonMap
  alias AtelierMj.Printing.Paper

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    case Maps.get_map(socket.assigns.current_user, id) do
      nil ->
        {:ok, socket |> put_flash(:error, "Map introuvable.") |> push_navigate(to: ~p"/")}

      map ->
        calibrated = DungeonMap.calibrated?(map)

        if connected?(socket),
          do: Phoenix.PubSub.subscribe(AtelierMj.PubSub, Maps.topic(map))

        {:ok,
         socket
         |> assign(
           page_title: map.name,
           map: map,
           proposal: nil,
           mode: :view,
           detect: if(calibrated or map.gridless, do: :skipped, else: :pending),
           span: 1,
           square: true,
           zones: [],
           # Analyse OCR automatique si l'effacement a été demandé à l'import.
           ocr:
             if(map.clean_requested and not DungeonMap.cleaned?(map), do: :pending, else: :idle),
           erasing: false,
           # Rotation en cours (degrés) : image redressée en route.
           straightening: nil
         )
         |> allow_upload(:straightened,
           accept: ~w(.png),
           max_entries: 1,
           auto_upload: true,
           max_file_size: 200_000_000,
           progress: &handle_straightened_progress/3
         )
         |> allow_upload(:cleaned,
           accept: ~w(.png),
           max_entries: 1,
           auto_upload: true,
           max_file_size: 200_000_000,
           progress: &handle_cleaned_progress/3
         )
         |> assign_print_form(Maps.change_print_settings(map))
         |> assign_plan()}
    end
  end

  # --- Détection automatique (envoyée par le hook) -----------------------------

  @impl true
  def handle_event("auto_detected", params, socket) do
    with {:ok, cw} <- fetch_num(params, "cell_w"),
         {:ok, ch} <- fetch_num(params, "cell_h"),
         {:ok, ox} <- fetch_num(params, "offset_x"),
         {:ok, oy} <- fetch_num(params, "offset_y") do
      confidence = params |> fetch_num("confidence") |> elem(1)

      Logger.info("Grille détectée : #{cw}×#{ch}px (confiance #{confidence})",
        event: :grid_detected,
        map_id: socket.assigns.map.id
      )

      {:noreply,
       assign(socket,
         detect: :found,
         mode: :view,
         proposal: %{
           cell_w: cw,
           cell_h: ch,
           offset_x: ox,
           offset_y: oy,
           source: "auto",
           confidence: confidence
         }
       )}
    else
      _ -> handle_event("auto_failed", %{}, socket)
    end
  end

  def handle_event("auto_failed", _params, socket) do
    Logger.info("Aucune grille détectée, calibrage manuel demandé",
      event: :grid_not_found,
      map_id: socket.assigns.map.id
    )

    {:noreply, assign(socket, detect: :not_found, mode: :manual, proposal: nil)}
  end

  # --- Grille inclinée : image redressée (rotation en degrés, sens horaire) -----

  def handle_event("straightening", %{"rotation" => r}, socket) when is_number(r) do
    {:noreply, assign(socket, straightening: r * 1.0, detect: :straightening, proposal: nil)}
  end

  def handle_event("straighten_failed", _params, socket) do
    {:noreply,
     socket
     |> assign(straightening: nil, detect: :not_found, mode: :manual)
     |> put_flash(:error, "Impossible de redresser l'image.")}
  end

  def handle_event("straighten", %{"rotation" => value}, socket) do
    case Float.parse(to_string(value)) do
      {r, _} when r != 0.0 and r >= -90 and r <= 90 ->
        target =
          case Maps.straighten_target(socket.assigns.map, r) do
            {w, h} -> %{w: w, h: h}
            nil -> nil
          end

        {:noreply,
         socket
         |> assign(straightening: r)
         |> push_event("straighten", %{rotation: r, target: target})}

      _ ->
        {:noreply, put_flash(socket, :error, "Angle invalide (entre -90 et 90°).")}
    end
  end

  def handle_event("detect", _params, socket) do
    {:noreply,
     socket |> assign(detect: :pending, mode: :view, proposal: nil) |> push_event("detect", %{})}
  end

  # --- Nom ---------------------------------------------------------------------

  def handle_event("rename", %{"name" => name}, socket) do
    case Maps.rename(socket.assigns.map, name) do
      {:ok, map} ->
        {:noreply,
         socket |> assign(map: map, page_title: map.name) |> put_flash(:info, "Map renommée.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Nom invalide (1 à 120 caractères).")}
    end
  end

  # --- Map sans grille ---------------------------------------------------------

  def handle_event("gridless", params, socket) do
    gridless = params["gridless"] == "true"

    case Maps.set_gridless(socket.assigns.map, gridless) do
      {:ok, map} ->
        {:noreply,
         socket
         |> assign(map: map, mode: :view, proposal: nil, detect: :skipped)
         |> assign_plan()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Impossible de modifier la map.")}
    end
  end

  # --- Calibrage manuel --------------------------------------------------------

  def handle_event("start_manual", _params, socket) do
    {:noreply, assign(socket, mode: :manual)}
  end

  def handle_event("cancel", _params, socket) do
    {:noreply, assign(socket, mode: :view, proposal: nil)}
  end

  def handle_event("manual_rect", params, socket) do
    with {:ok, x} <- fetch_num(params, "x"),
         {:ok, y} <- fetch_num(params, "y"),
         {:ok, w} <- fetch_num(params, "w"),
         {:ok, h} <- fetch_num(params, "h"),
         true <- w >= 4 and h >= 4 do
      {:noreply, assign(socket, proposal: manual_proposal(x, y, w, h, socket.assigns))}
    else
      _ ->
        {:noreply,
         put_flash(socket, :error, "Rectangle trop petit : tracez-le sur une case entière.")}
    end
  end

  def handle_event("tune", %{"calib" => c}, socket) do
    span = c |> Map.get("span", "1") |> parse_int(1) |> max(1) |> min(50)
    square = c["square"] == "true"
    layout_changed? = span != socket.assigns.span or square != socket.assigns.square
    socket = assign(socket, span: span, square: square)

    proposal =
      case socket.assigns.proposal do
        %{rect: {x, y, w, h}} when layout_changed? ->
          manual_proposal(x, y, w, h, socket.assigns)

        p ->
          base = p || current_calibration(socket.assigns.map) || %{}

          ~w(cell_w cell_h offset_x offset_y)a
          |> Enum.reduce(base, fn key, acc ->
            case fetch_num(c, Atom.to_string(key)) do
              {:ok, v} -> Map.put(acc, key, v)
              _ -> acc
            end
          end)
          |> Map.delete(:rect)
          |> Map.put(:source, "manual")
      end

    if Enum.all?(~w(cell_w cell_h offset_x offset_y)a, &is_number(proposal[&1])) do
      {:noreply, assign(socket, proposal: proposal)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("save_calibration", _params, socket) do
    %{map: map, proposal: p} = socket.assigns

    attrs = %{
      cell_w_px: p.cell_w,
      cell_h_px: p.cell_h,
      offset_x: p.offset_x,
      offset_y: p.offset_y,
      calibration_source: p.source
    }

    case Maps.calibrate(map, attrs) do
      {:ok, map} ->
        {:noreply,
         socket
         |> assign(map: map, proposal: nil, mode: :view, detect: :skipped)
         |> assign_print_form(Maps.change_print_settings(map))
         |> assign_plan()
         |> put_flash(:info, "Calibrage enregistré.")}

      {:error, cs} ->
        msg = Enum.map_join(cs.errors, ", ", fn {f, e} -> "#{f} #{translate_error(e)}" end)
        {:noreply, put_flash(socket, :error, "Calibrage invalide : #{msg}")}
    end
  end

  # --- Réglages d'impression ---------------------------------------------------

  def handle_event("save_print", %{"dungeon_map" => attrs}, socket) do
    case Maps.update_print_settings(socket.assigns.map, attrs) do
      {:ok, map} ->
        {:noreply,
         socket
         |> assign(map: map, page_title: map.name)
         |> assign_print_form(Maps.change_print_settings(map))
         |> assign_plan()}

      {:error, cs} ->
        {:noreply, assign_print_form(socket, %{cs | action: :validate})}
    end
  end

  # --- Tuiles à imprimer -------------------------------------------------------

  def handle_event("toggle_tile", %{"label" => label}, socket) do
    if socket.assigns.plan && Enum.any?(socket.assigns.plan.tiles, &(&1.label == label)) do
      {:ok, map} = Maps.toggle_tile(socket.assigns.map, label)
      {:noreply, assign(socket, map: map)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("tiles_all", %{"keep" => keep}, socket) do
    excluded = if keep == "none", do: Enum.map(socket.assigns.plan.tiles, & &1.label), else: []
    {:ok, map} = Maps.set_excluded_tiles(socket.assigns.map, excluded)
    {:noreply, assign(socket, map: map)}
  end

  # --- Effacement des textes et numéros ---------------------------------------

  def handle_event("ocr", _params, socket) do
    {:noreply, socket |> assign(ocr: :running, mode: :view) |> push_event("ocr", %{})}
  end

  def handle_event("ocr_started", _params, socket), do: {:noreply, assign(socket, ocr: :running)}

  def handle_event("ocr_done", %{"zones" => zones}, socket) when is_list(zones) do
    zones =
      zones
      |> Enum.flat_map(fn z ->
        with {:ok, x} <- fetch_num(z, "x"),
             {:ok, y} <- fetch_num(z, "y"),
             {:ok, w} <- fetch_num(z, "w"),
             {:ok, h} <- fetch_num(z, "h") do
          [%{x: x, y: y, w: w, h: h, text: to_string(z["text"] || "")}]
        else
          _ -> []
        end
      end)
      |> Enum.take(500)
      |> Enum.with_index(1)
      |> Enum.map(fn {z, i} -> Map.put(z, :id, i) end)

    Logger.info("OCR : #{length(zones)} zone(s) de texte trouvée(s)",
      event: :text_detected,
      map_id: socket.assigns.map.id
    )

    {:noreply, assign(socket, ocr: :done, zones: zones)}
  end

  def handle_event("ocr_failed", params, socket) do
    Logger.warning("OCR impossible : #{inspect(params["reason"])}",
      event: :text_detection_failed,
      map_id: socket.assigns.map.id
    )

    {:noreply,
     socket
     |> assign(ocr: :idle)
     |> put_flash(
       :error,
       "Analyse des textes impossible. Vous pouvez tracer les zones à la main."
     )}
  end

  # --- Plateau commandé : colonnes et lignes écartées ------------------------

  def handle_event("board_mode", _params, socket) do
    {:noreply, assign(socket, mode: if(socket.assigns.mode == :board, do: :view, else: :board))}
  end

  def handle_event("board_toggle", %{"axis" => axis, "i" => i}, socket)
      when axis in ["col", "row"] do
    with {i, ""} <- Integer.parse(i),
         {:ok, map} <-
           Maps.toggle_board_strip(socket.assigns.map, String.to_existing_atom(axis), i) do
      {:noreply, socket |> assign(map: map) |> assign_plan()}
    else
      {:error, :last} ->
        {:noreply,
         put_flash(socket, :error, "Le plateau garde au moins une colonne et une ligne.")}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_event("board_reset", _params, socket) do
    {:ok, map} = Maps.reset_board(socket.assigns.map)
    {:noreply, socket |> assign(map: map) |> assign_plan()}
  end

  def handle_event("zones_mode", _params, socket) do
    {:noreply, assign(socket, mode: if(socket.assigns.mode == :zones, do: :view, else: :zones))}
  end

  def handle_event("add_zone", params, socket) do
    with {:ok, x} <- fetch_num(params, "x"),
         {:ok, y} <- fetch_num(params, "y"),
         {:ok, w} <- fetch_num(params, "w"),
         {:ok, h} <- fetch_num(params, "h"),
         true <- w >= 2 and h >= 2 do
      next_id = socket.assigns.zones |> Enum.map(& &1.id) |> Enum.max(fn -> 0 end) |> Kernel.+(1)
      zone = %{id: next_id, x: x, y: y, w: w, h: h, text: ""}
      {:noreply, assign(socket, zones: socket.assigns.zones ++ [zone])}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("remove_zone", %{"id" => id}, socket) do
    id = parse_int(id, -1)
    {:noreply, assign(socket, zones: Enum.reject(socket.assigns.zones, &(&1.id == id)))}
  end

  def handle_event("clear_zones", _params, socket) do
    {:noreply, assign(socket, zones: [], mode: :view)}
  end

  def handle_event("erase", _params, socket) do
    %{zones: zones, map: map} = socket.assigns

    if zones == [] do
      {:noreply, socket}
    else
      payload = %{
        zones: Enum.map(zones, &Map.take(&1, [:x, :y, :w, :h])),
        cell_w: map.cell_w_px,
        cell_h: map.cell_h_px,
        offset_x: map.offset_x,
        offset_y: map.offset_y
      }

      {:noreply, socket |> assign(erasing: true, mode: :view) |> push_event("erase", payload)}
    end
  end

  def handle_event("erase_failed", _params, socket) do
    {:noreply,
     socket
     |> assign(erasing: false)
     |> put_flash(:error, "L'effacement a échoué dans le navigateur.")}
  end

  def handle_event("validate_cleaned", _params, socket), do: {:noreply, socket}

  def handle_event("restore", _params, socket) do
    # Redressée : calibrage effacé ; pas de détection automatique, qui la
    # redresserait à nouveau.
    was_straightened = DungeonMap.straightened?(socket.assigns.map)
    {:ok, map} = Maps.restore_original(socket.assigns.map)

    socket =
      if was_straightened,
        do:
          socket
          |> assign(map: map, proposal: nil, detect: :not_found, mode: :manual)
          |> assign_plan(),
        else: assign(socket, map: map)

    {:noreply, put_flash(socket, :info, "Image d'origine restaurée.")}
  end

  def handle_event("upscale", _params, socket) do
    case Maps.upscale(socket.assigns.map) do
      {:ok, map} ->
        {:noreply, assign(socket, map: map)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, upscale_error(reason))}
    end
  end

  def handle_event("undo_upscale", _params, socket) do
    {:ok, map} = Maps.undo_upscale(socket.assigns.map)

    {:noreply,
     socket
     |> assign(map: map)
     |> assign_print_form(Maps.change_print_settings(map))
     |> assign_plan()
     |> put_flash(:info, "Image d'avant l'agrandissement restaurée.")}
  end

  def handle_event("delete", _params, socket) do
    {:ok, _} = Maps.delete_map(socket.assigns.map)
    {:noreply, socket |> put_flash(:info, "Map supprimée.") |> push_navigate(to: ~p"/")}
  end

  @impl true
  def handle_info({:map, map}, socket) do
    socket =
      socket
      |> assign(map: map)
      |> assign_print_form(Maps.change_print_settings(map))
      |> assign_plan()

    {:noreply,
     case map.upscale_status do
       "failed" -> put_flash(socket, :error, "L'agrandissement a échoué.")
       nil -> put_flash(socket, :info, "Image agrandie : #{map.width_px} × #{map.height_px} px.")
       _ -> socket
     end}
  end

  # --- Interne -----------------------------------------------------------------
  defp upscale_error(:already), do: "Cette image est déjà agrandie."
  defp upscale_error(:running), do: "Agrandissement déjà en cours."

  defp upscale_error(:too_large),
    do: "Image déjà en haute résolution (plus de #{AtelierMj.Upscaler.max_side()} px de côté)."

  defp upscale_error(:unavailable), do: "Agrandissement par IA indisponible sur ce serveur."

  defp handle_cleaned_progress(:cleaned, entry, socket) do
    if entry.done? do
      map = socket.assigns.map

      result =
        consume_uploaded_entry(socket, entry, fn %{path: path} ->
          {:ok, Maps.save_cleaned_image(map, path)}
        end)

      case result do
        {:ok, map} ->
          {:noreply,
           socket
           |> assign(map: map, zones: [], erasing: false, ocr: :idle)
           |> put_flash(:info, "Textes effacés. L'image d'origine reste disponible.")}

        _ ->
          {:noreply,
           socket |> assign(erasing: false) |> put_flash(:error, "Image nettoyée refusée.")}
      end
    else
      {:noreply, socket}
    end
  end

  defp handle_straightened_progress(:straightened, entry, socket) do
    if entry.done? do
      map = socket.assigns.map
      rotation = socket.assigns.straightening || 0.0

      result =
        consume_uploaded_entry(socket, entry, fn %{path: path} ->
          {:ok, Maps.save_straightened_image(map, path, rotation)}
        end)

      case result do
        {:ok, map} ->
          {:noreply,
           socket
           |> assign(map: map, straightening: nil, proposal: nil, detect: :pending, mode: :view)
           |> assign_plan()
           |> put_flash(
             :info,
             "Grille inclinée : image tournée de #{num(rotation)}°. L'image d'origine reste disponible."
           )
           |> push_event("detect", %{})}

        {:error, :upscaled} ->
          {:noreply,
           socket
           |> assign(straightening: nil, detect: :not_found, mode: :manual)
           |> put_flash(:error, "Image agrandie : revenez à l'image d'origine pour la redresser.")}

        _ ->
          {:noreply,
           socket
           |> assign(straightening: nil, detect: :not_found, mode: :manual)
           |> put_flash(:error, "Image redressée refusée.")}
      end
    else
      {:noreply, socket}
    end
  end

  defp manual_proposal(x, y, w, h, %{span: span, square: square}) do
    {cw, ch} = {w / span, h / span}
    {cw, ch} = if square, do: {(cw + ch) / 2, (cw + ch) / 2}, else: {cw, ch}
    %{cell_w: cw, cell_h: ch, offset_x: x, offset_y: y, source: "manual", rect: {x, y, w, h}}
  end

  defp current_calibration(map) do
    if DungeonMap.calibrated?(map) do
      %{
        cell_w: map.cell_w_px,
        cell_h: map.cell_h_px,
        offset_x: map.offset_x,
        offset_y: map.offset_y,
        source: map.calibration_source
      }
    end
  end

  defp assign_print_form(socket, changeset), do: assign(socket, :print_form, to_form(changeset))

  defp assign_plan(socket) do
    map = socket.assigns.map

    socket = assign(socket, board: Maps.board(map))

    case Maps.tile_plan(map) do
      {:ok, plan} ->
        assign(socket, plan: plan, plan_error: nil, page_counts: Maps.page_counts(map))

      {:error, reason} ->
        assign(socket, plan: nil, plan_error: reason, page_counts: %{})
    end
  end

  defp fetch_num(params, key) do
    case Map.get(params, key) do
      n when is_number(n) -> {:ok, n * 1.0}
      s when is_binary(s) -> parse_float(s)
      _ -> :error
    end
  end

  defp parse_float(s) do
    case Float.parse(String.replace(s, ",", ".")) do
      {f, _} -> {:ok, f}
      :error -> :error
    end
  end

  defp parse_int(s, default) do
    case Integer.parse(to_string(s)) do
      {i, _} -> i
      :error -> default
    end
  end

  defp shown_calibration(assigns), do: assigns.proposal || current_calibration(assigns.map)

  defp calib_form(assigns) do
    c = shown_calibration(assigns) || %{}

    to_form(
      %{
        "cell_w" => fmt(c[:cell_w]),
        "cell_h" => fmt(c[:cell_h]),
        "offset_x" => fmt(c[:offset_x]),
        "offset_y" => fmt(c[:offset_y]),
        "span" => assigns.span,
        "square" => assigns.square
      },
      as: :calib
    )
  end

  defp fmt(nil), do: ""
  defp fmt(n), do: n |> Float.round(2) |> to_string()

  defp ocr_flag(%{ocr: :pending}), do: "true"
  defp ocr_flag(_), do: "false"

  defp detect_flag(%{detect: :pending, mode: :view}), do: "true"
  defp detect_flag(_), do: "false"

  # --- Rendu ---------------------------------------------------------------------

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:calib, shown_calibration(assigns))
      |> assign(:calib_form, calib_form(assigns))
      |> assign(:better, better_orientation(assigns.page_counts, assigns.map.orientation))
      |> assign(:ppi, print_ppi(Maps.for_print(assigns.map)))

    ~H"""
    <.header>
      {@map.name}
      <:subtitle>{@map.width_px} × {@map.height_px} px</:subtitle>
      <:actions>
        <.link navigate={~p"/"} class="btn">← Mes maps</.link>
        <a
          :if={@plan && !@proposal}
          href={~p"/print/maps/#{@map.id}"}
          target="_blank"
          class="btn btn-primary"
          id="print-map"
        >
          Imprimer les tuiles
        </a>
      </:actions>
    </.header>
    <form id="map-rename" phx-submit="rename" class="map-rename">
      <label for="map-name">Nom</label>
      <input type="text" id="map-name" name="name" value={@map.name} maxlength="120" required />
      <button type="submit" class="btn btn-small">Renommer</button>
    </form>

    <div class="workspace">
      <section class="stage-wrap">
        <div class="calib-status" id="calib-status">
          <%= cond do %>
            <% @map.gridless -> %>
              <p class="alert alert-ok" id="gridless-status">
                Map sans grille : elle est imprimée en entier, sur une seule feuille.
              </p>
            <% @mode == :manual -> %>
              <p :if={@detect == :not_found} class="alert alert-error">
                Aucune case étalon détectée sur la map : placez-la manuellement.
              </p>
              <p class="alert alert-info">
                <strong>Placement manuel :</strong>
                tracez un rectangle sur une case de la map (cliquer-glisser).
                Pour plus de précision, couvrez un bloc de plusieurs cases et indiquez leur nombre ci-dessous.
              </p>
            <% @detect == :straightening -> %>
              <p class="alert alert-info" id="straightening">
                Grille inclinée : l'image est tournée de {num(@straightening)}° pour remettre les cases droites…
              </p>
            <% @detect == :pending -> %>
              <p class="alert alert-info">Recherche d'une grille sur la map…</p>
            <% @proposal && @proposal.source == "auto" -> %>
              <p class="alert alert-info">
                Case étalon détectée :
                <strong>{num(@proposal.cell_w)} × {num(@proposal.cell_h)} px</strong>
                — vérifiez que la grille bleue tombe sur celle de la map avant de valider.
              </p>
            <% @detect == :not_found -> %>
              <p class="alert alert-error">Aucune case étalon détectée.</p>
            <% DungeonMap.calibrated?(@map) -> %>
              <p class="alert alert-ok">
                Grille calibrée ({if @map.calibration_source == "auto",
                  do: "automatique",
                  else: "manuelle"}) :
                case de {num(@map.cell_w_px)} × {num(@map.cell_h_px)} px.
              </p>
            <% true -> %>
              <p class="alert alert-error">Map non calibrée.</p>
          <% end %>
        </div>

        <div
          id="map-stage"
          class={["stage", @mode == :manual && "stage-manual", @mode == :zones && "stage-zones"]}
          hidden={@mode == :board}
          phx-hook="GridCalibrator"
          data-detect={detect_flag(assigns)}
          data-straightened={to_string(DungeonMap.straightened?(@map))}
          data-ocr={ocr_flag(assigns)}
          data-mode={@mode}
          data-width={@map.width_px}
          data-height={@map.height_px}
        >
          <img id="map-image" src={map_src(@map)} alt={@map.name} draggable="false" />
          <svg
            class="overlay"
            viewBox={"0 0 #{@map.width_px} #{@map.height_px}"}
            preserveAspectRatio="none"
            aria-hidden="true"
          >
            <defs :if={@calib}>
              <pattern
                id="grid-pattern"
                patternUnits="userSpaceOnUse"
                x={@calib.offset_x}
                y={@calib.offset_y}
                width={@calib.cell_w}
                height={@calib.cell_h}
              >
                <path
                  d={"M #{@calib.cell_w} 0 L 0 0 0 #{@calib.cell_h}"}
                  fill="none"
                  class="grid-line"
                  vector-effect="non-scaling-stroke"
                />
              </pattern>
            </defs>
            <rect :if={@calib} width="100%" height="100%" fill="url(#grid-pattern)" />
            <rect
              :if={@calib}
              class="etalon"
              x={@calib.offset_x}
              y={@calib.offset_y}
              width={@calib.cell_w}
              height={@calib.cell_h}
              vector-effect="non-scaling-stroke"
            />
            <g :if={@plan && !@proposal} class="tiles">
              <g :for={t <- @plan.tiles}>
                <rect
                  id={"tile-#{t.label}"}
                  x={t.src_x}
                  y={t.src_y}
                  width={t.src_w}
                  height={t.src_h}
                  class={[
                    "tile-rect",
                    @mode == :view && "tile-rect-pick",
                    t.label in @map.excluded_tiles && "tile-rect-off"
                  ]}
                  vector-effect="non-scaling-stroke"
                  phx-click={@mode == :view && "toggle_tile"}
                  phx-value-label={t.label}
                >
                  <title>
                    Tuile {t.label} : {if t.label in @map.excluded_tiles,
                      do: "pas imprimée (cliquer pour l'imprimer)",
                      else: "imprimée (cliquer pour l'écarter)"}
                  </title>
                </rect>
                <text
                  x={t.src_x + t.src_w / 2}
                  y={t.src_y + t.src_h / 2}
                  class="tile-text"
                  font-size={min(t.src_w, t.src_h) / 5}
                >
                  {t.label}
                </text>
              </g>
            </g>
            <rect
              :for={z <- @zones}
              id={"zone-#{z.id}"}
              class="text-zone"
              x={z.x}
              y={z.y}
              width={z.w}
              height={z.h}
              vector-effect="non-scaling-stroke"
              phx-click="remove_zone"
              phx-value-id={z.id}
            >
              <title>
                {if z.text != "",
                  do: "« #{z.text} » — cliquer pour garder",
                  else: "Cliquer pour retirer"}
              </title>
            </rect>
          </svg>
          <div id="drag-layer" class="drag-layer" phx-update="ignore"></div>
        </div>

        <div :if={@mode == :board and @board != nil} id="board-editor" class="board-editor">
          <p class="hint">
            Cliquez sur un numéro de colonne ou de ligne pour l'écarter du plateau (ou le reprendre).
            Les parties grisées ne sont pas imprimées : le reste est recollé.
          </p>
          <svg viewBox={board_viewbox(@map)} role="img" aria-label="Plateau commandé">
            <image
              href={map_src(@map)}
              x="0"
              y="0"
              width={@map.width_px}
              height={@map.height_px}
              preserveAspectRatio="none"
            />
            <rect
              :for={c <- Enum.reject(@board.cols, & &1.kept)}
              class="board-off"
              x={c.pos}
              y="0"
              width={c.size}
              height={@map.height_px}
            />
            <rect
              :for={r <- Enum.reject(@board.rows, & &1.kept)}
              class="board-off"
              x="0"
              y={r.pos}
              width={@map.width_px}
              height={r.size}
            />
            <g :for={c <- @board.cols}>
              <rect
                id={"board-col-#{c.i}"}
                class={["board-head", !c.kept && "board-head-off"]}
                x={c.pos}
                y={-board_band(@map)}
                width={c.size}
                height={board_band(@map)}
                phx-click="board_toggle"
                phx-value-axis="col"
                phx-value-i={c.i}
              >
                <title>Colonne {c.i + 1} : {if c.kept, do: "imprimée", else: "écartée"}</title>
              </rect>
              <text
                class="board-head-text"
                x={c.pos + c.size / 2}
                y={-board_band(@map) / 2}
                font-size={board_band(@map) * 0.45}
              >
                {c.i + 1}
              </text>
            </g>
            <g :for={r <- @board.rows}>
              <rect
                id={"board-row-#{r.i}"}
                class={["board-head", !r.kept && "board-head-off"]}
                x={-board_band(@map)}
                y={r.pos}
                width={board_band(@map)}
                height={r.size}
                phx-click="board_toggle"
                phx-value-axis="row"
                phx-value-i={r.i}
              >
                <title>Ligne {r.i + 1} : {if r.kept, do: "imprimée", else: "écartée"}</title>
              </rect>
              <text
                class="board-head-text"
                x={-board_band(@map) / 2}
                y={r.pos + r.size / 2}
                font-size={board_band(@map) * 0.45}
              >
                {r.i + 1}
              </text>
            </g>
          </svg>
        </div>
      </section>

      <aside class="panel">
        <section class="panel-block" id="upscale-panel">
          <h2>Qualité d'impression</h2>
          <%= cond do %>
            <% @map.upscale_status == "running" -> %>
              <p class="alert alert-info" id="upscale-status">
                Agrandissement par IA en cours… (quelques minutes, vous pouvez quitter la page)
              </p>
            <% DungeonMap.upscaled?(@map) -> %>
              <p class="hint" id="upscale-status">
                Image agrandie ×4 par IA.
                <button type="button" class="btn btn-small" phx-click="undo_upscale" id="undo-upscale">
                  Revenir à l'image d'avant
                </button>
              </p>
            <% true -> %>
              <p class="muted">
                Agrandit l'image ×4 par IA (Real-ESRGAN) : contours et grille plus nets à
                l'impression. Le détail ajouté est deviné ; l'image d'avant est gardée.
              </p>
              <p :if={@map.upscale_status == "failed"} class="alert alert-error">
                Le dernier agrandissement a échoué.
              </p>
              <.button
                phx-click="upscale"
                id="upscale-button"
                disabled={max(@map.width_px, @map.height_px) > AtelierMj.Upscaler.max_side()}
              >
                Agrandir par IA (×4)
              </.button>
          <% end %>
        </section>

        <section class="panel-block" id="text-panel">
          <h2>Textes et numéros</h2>
          <form id="cleaned-upload-form" phx-change="validate_cleaned" hidden>
            <.live_file_input upload={@uploads.cleaned} />
          </form>
          <form id="straightened-upload-form" phx-change="validate_cleaned" hidden>
            <.live_file_input upload={@uploads.straightened} />
          </form>
          <%= cond do %>
            <% @erasing -> %>
              <p class="alert alert-info">Effacement en cours…</p>
            <% @ocr in [:pending, :running] -> %>
              <p class="alert alert-info" id="ocr-status">
                Recherche des textes sur la map… (quelques secondes au premier lancement)
              </p>
            <% @zones != [] -> %>
              <p id="ocr-status">
                <span class="zone-count">{length(@zones)} zone(s) à effacer</span>
                en rose sur la map. Cliquez sur une zone pour la garder ; ajoutez-en en
                traçant un rectangle.
              </p>
            <% @ocr == :done -> %>
              <p id="ocr-status" class="muted">
                Aucun texte trouvé. Tracez à la main les zones à effacer.
              </p>
            <% true -> %>
              <p class="muted">
                Efface le titre, les numéros de salles et autres textes. Les zones sont
                reconstituées à partir des cases voisines.
              </p>
          <% end %>
          <div class="btn-row">
            <.button phx-click="ocr" id="ocr-button" disabled={@ocr == :running or @erasing}>
              Détecter les textes
            </.button>
            <.button phx-click="zones_mode" id="zones-mode">
              {if @mode == :zones, do: "Terminer le tracé", else: "Tracer une zone"}
            </.button>
          </div>
          <div :if={@zones != []} class="btn-row">
            <.button phx-click="erase" class="btn-primary" id="erase-button" disabled={@erasing}>
              Effacer {length(@zones)} zone(s)
            </.button>
            <.button phx-click="clear_zones">Tout annuler</.button>
          </div>
          <p :if={DungeonMap.cleaned?(@map)} class="hint">
            {if DungeonMap.straightened?(@map),
              do: "Image redressée (cases de travers).",
              else: "Textes effacés sur cette map."}
            <button type="button" class="btn btn-small" phx-click="restore" id="restore-original">
              Revenir à l'original
            </button>
          </p>
          <p :if={!DungeonMap.calibrated?(@map)} class="hint">
            Astuce : calibrez d'abord la grille, le remplissage suivra les cases.
          </p>
        </section>

        <section class="panel-block">
          <h2>Case étalon</h2>
          <form id="gridless-form" phx-change="gridless">
            <input type="hidden" name="gridless" value="false" />
            <label class="check-option">
              <input
                type="checkbox"
                name="gridless"
                value="true"
                checked={@map.gridless}
                id="gridless-check"
              /> Map sans grille (plan d'ensemble, illustration)
            </label>
          </form>
          <div :if={!@map.gridless} class="btn-row">
            <.button :if={@mode != :manual} phx-click="start_manual" id="start-manual">
              Placer manuellement
            </.button>
            <.button phx-click="detect" id="redetect">Détecter automatiquement</.button>
          </div>

          <form :if={!@map.gridless} id="straighten-form" class="field-row" phx-submit="straighten">
            <label>
              Cases de travers ? Tourner l'image de (°, sens horaire)
              <input type="number" name="rotation" step="0.1" min="-90" max="90" value="0" />
            </label>
            <.button type="submit" id="straighten-button" disabled={@straightening != nil}>
              Redresser
            </.button>
          </form>
          <p :if={DungeonMap.straightened?(@map)} class="hint" id="straightened-note">
            Image redressée de {num(@map.rotation_deg)}° (l'originale reste disponible).
          </p>

          <.form
            :if={!@map.gridless}
            for={@calib_form}
            id="calib-form"
            phx-change="tune"
            phx-submit="save_calibration"
          >
            <div :if={@mode == :manual} class="field-row">
              <.input
                field={@calib_form[:span]}
                type="number"
                label="Cases couvertes par côté"
                min="1"
                max="50"
                step="1"
              />
              <.input field={@calib_form[:square]} type="checkbox" label="Cases carrées" />
            </div>
            <div class="field-row">
              <.input
                field={@calib_form[:cell_w]}
                type="number"
                label="Largeur d'une case (px)"
                step="0.01"
                min="4"
              />
              <.input
                field={@calib_form[:cell_h]}
                type="number"
                label="Hauteur d'une case (px)"
                step="0.01"
                min="4"
              />
            </div>
            <div class="field-row">
              <.input
                field={@calib_form[:offset_x]}
                type="number"
                label="Décalage X (px)"
                step="0.01"
              />
              <.input
                field={@calib_form[:offset_y]}
                type="number"
                label="Décalage Y (px)"
                step="0.01"
              />
            </div>
            <div :if={@proposal} class="btn-row">
              <.button type="submit" class="btn-primary" id="save-calibration">
                Valider ce calibrage
              </.button>
              <.button phx-click="cancel">Annuler</.button>
            </div>
          </.form>
        </section>

        <section class="panel-block">
          <h2>Impression</h2>
          <.form for={@print_form} id="print-form" phx-change="save_print" phx-submit="save_print">
            <.input field={@print_form[:name]} label="Nom" />
            <.input
              field={@print_form[:paper]}
              type="select"
              label="Papier"
              options={Paper.options()}
            />
            <.input
              field={@print_form[:orientation]}
              type="select"
              label="Orientation"
              options={Paper.orientation_options()}
            />
            <.input
              field={@print_form[:full_page]}
              type="checkbox"
              label="Pleine page, sans marge (feuilles à poser bord à bord)"
            />
            <div class="field-row">
              <.input
                :if={!@map.gridless}
                field={@print_form[:cell_size_in]}
                type="number"
                label="Taille d'une case (po)"
                step="0.05"
                min="0.25"
                max="4"
                hint="1 pouce = 2,54 cm (standard)"
              />
              <.input
                :if={!@map.full_page}
                field={@print_form[:margin_in]}
                type="number"
                label="Marges (po)"
                step="0.05"
                min="0"
                max="1.5"
              />
            </div>
          </.form>

          <div :if={@plan} class="plan-summary" id="plan-summary">
            <p :if={@map.gridless} id="gridless-size">
              <strong>1 page</strong>
              — map imprimée en {num(@plan.image_width_in, 1)} × {num(@plan.image_height_in, 1)} po
              ({cm(@plan.image_width_in)} × {cm(@plan.image_height_in)} cm).
            </p>
            <p :if={!@map.gridless} id="tiles-choice">
              <strong>
                {length(Maps.default_tiles(@map, @plan))} / {length(@plan.tiles)} tuile(s) à imprimer
              </strong>
              <span class="muted">
                — cliquez sur une tuile de la map pour l'écarter ou la reprendre.
              </span>
              <.button
                :if={@map.excluded_tiles != []}
                type="button"
                phx-click="tiles_all"
                phx-value-keep="all"
              >
                Tout cocher
              </.button>
              <.button type="button" phx-click="tiles_all" phx-value-keep="none">
                Tout décocher
              </.button>
            </p>
            <p :if={!@map.gridless}>
              <strong>{length(@plan.tiles)} page(s)</strong>
              — {@plan.cols} × {@plan.rows} tuiles de {num(elem(@plan.cells_per_tile, 0), 1)} × {num(
                elem(@plan.cells_per_tile, 1),
                1
              )} cases max.
            </p>
            <p :if={!@map.gridless} class="muted">
              Map entière : {@plan.cells_x} × {@plan.cells_y} cases,
              soit {num(@plan.image_width_in, 1)} × {num(@plan.image_height_in, 1)} po
              ({cm(@plan.image_width_in)} × {cm(@plan.image_height_in)} cm).
            </p>
            <p class="hint" id="print-resolution">
              Résolution à l'impression : <strong>{@ppi} ppp</strong>
              <span :if={@ppi < 100} class="field-error">
                — faible, le rendu sera flou. Utilisez si possible une version haute définition de la map (150 ppp ou plus<span :if={
                  !@map.gridless
                }>, soit {round(150 * @map.cell_size_in)} px par case</span>), ou agrandissez-la par IA.
              </span>
            </p>
            <p :if={@better} class="hint">
              Astuce : en {if @better == "landscape", do: "paysage", else: "portrait"}, {@page_counts[
                @better
              ]} page(s) suffiraient.
            </p>
          </div>
          <p :if={@plan_error == :cell_larger_than_page} class="field-error">
            Une case ne tient pas dans la zone imprimable : réduisez les marges ou la taille de case.
          </p>
          <p :if={@plan_error == :not_calibrated} class="muted">
            Calibrez la grille pour voir le découpage en tuiles.
          </p>
        </section>

        <section class="panel-block" id="board-panel">
          <h2>Plateau de la boîte imprimée</h2>
          <%= cond do %>
            <% @board -> %>
              <p id="board-size">
                <strong>{@board.cells_x} × {@board.cells_y} cases</strong>
                — {num(@board.width_in, 1)} × {num(@board.height_in, 1)} po
                → {AtelierMj.Orders.board_hint({@board.width_in, @board.height_in})}
                <span :if={@board.trimmed?} class="muted">
                  (map entière : {length(@board.cols)} × {length(@board.rows)} cases)
                </span>
              </p>
              <p class="hint">
                Retirez les colonnes et lignes inutiles pour un plateau plus petit (et moins cher).
              </p>
              <div class="field-row">
                <.button phx-click="board_mode" id="board-mode">
                  {if @mode == :board, do: "Terminer", else: "Choisir les cases du plateau"}
                </.button>
                <.button :if={@board.trimmed?} phx-click="board_reset" id="board-reset">
                  Plateau entier
                </.button>
              </div>
            <% @map.gridless -> %>
              <p class="muted">Map sans grille : imprimée entière.</p>
            <% true -> %>
              <p class="muted">Calibrez la grille pour choisir les cases du plateau.</p>
          <% end %>
        </section>

        <section class="panel-block">
          <.button class="btn-danger" phx-click="delete" data-confirm="Supprimer cette map ?">
            Supprimer la map
          </.button>
        </section>
      </aside>
    </div>
    """
  end

  # Bandeau des numéros de colonnes et de lignes, en pixels de l'image.
  defp board_band(map), do: max(map.cell_w_px, map.cell_h_px) * 0.9

  defp board_viewbox(map) do
    b = board_band(map)
    "#{-b} #{-b} #{map.width_px + b} #{map.height_px + b}"
  end

  # Pixels de l'image par pouce imprimé.
  defp print_ppi(%{cell_w_px: w, cell_size_in: size}) when is_number(w) and size > 0,
    do: round(w / size)

  defp print_ppi(_), do: 0

  defp better_orientation(counts, current) do
    with cur when is_integer(cur) <- counts[current],
         {other, n} when is_integer(n) and n < cur <-
           Enum.find(counts, fn {o, _} -> o != current end) do
      other
    else
      _ -> nil
    end
  end
end
