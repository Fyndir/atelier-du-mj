defmodule AtelierMjWeb.MapLive.Show do
  @moduledoc """
  Calibrage d'une carte et réglages d'impression.

  À l'ouverture d'une carte non calibrée, le navigateur cherche une grille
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
        {:ok, socket |> put_flash(:error, "Carte introuvable.") |> push_navigate(to: ~p"/")}

      map ->
        calibrated = DungeonMap.calibrated?(map)

        {:ok,
         socket
         |> assign(
           page_title: map.name,
           map: map,
           proposal: nil,
           mode: :view,
           detect: if(calibrated, do: :skipped, else: :pending),
           span: 1,
           square: true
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

  def handle_event("detect", _params, socket) do
    {:noreply,
     socket |> assign(detect: :pending, mode: :view, proposal: nil) |> push_event("detect", %{})}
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

  def handle_event("delete", _params, socket) do
    {:ok, _} = Maps.delete_map(socket.assigns.map)
    {:noreply, socket |> put_flash(:info, "Carte supprimée.") |> push_navigate(to: ~p"/")}
  end

  # --- Interne -----------------------------------------------------------------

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
      |> assign(:ppi, print_ppi(assigns.map))

    ~H"""
    <.header>
      {@map.name}
      <:subtitle>{@map.width_px} × {@map.height_px} px</:subtitle>
      <:actions>
        <.link navigate={~p"/"} class="btn">← Mes cartes</.link>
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

    <div class="workspace">
      <section class="stage-wrap">
        <div class="calib-status" id="calib-status">
          <%= cond do %>
            <% @mode == :manual -> %>
              <p :if={@detect == :not_found} class="alert alert-error">
                Aucune case étalon détectée sur la carte : placez-la manuellement.
              </p>
              <p class="alert alert-info">
                <strong>Placement manuel :</strong>
                tracez un rectangle sur une case de la carte (cliquer-glisser).
                Pour plus de précision, couvrez un bloc de plusieurs cases et indiquez leur nombre ci-dessous.
              </p>
            <% @detect == :pending -> %>
              <p class="alert alert-info">Recherche d'une grille sur la carte…</p>
            <% @proposal && @proposal.source == "auto" -> %>
              <p class="alert alert-info">
                Case étalon détectée :
                <strong>{num(@proposal.cell_w)} × {num(@proposal.cell_h)} px</strong>
                — vérifiez que la grille bleue tombe sur celle de la carte avant de valider.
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
              <p class="alert alert-error">Carte non calibrée.</p>
          <% end %>
        </div>

        <div
          id="map-stage"
          class={["stage", @mode == :manual && "stage-manual"]}
          phx-hook="GridCalibrator"
          data-detect={detect_flag(assigns)}
          data-mode={@mode}
          data-width={@map.width_px}
          data-height={@map.height_px}
        >
          <img id="map-image" src={~p"/files/maps/#{@map.id}"} alt={@map.name} draggable="false" />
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
                  x={t.src_x}
                  y={t.src_y}
                  width={t.src_w}
                  height={t.src_h}
                  class="tile-rect"
                  vector-effect="non-scaling-stroke"
                />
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
          </svg>
          <div id="drag-layer" class="drag-layer" phx-update="ignore"></div>
        </div>
      </section>

      <aside class="panel">
        <section class="panel-block">
          <h2>Case étalon</h2>
          <div class="btn-row">
            <.button :if={@mode != :manual} phx-click="start_manual" id="start-manual">
              Placer manuellement
            </.button>
            <.button phx-click="detect" id="redetect">Détecter automatiquement</.button>
          </div>

          <.form for={@calib_form} id="calib-form" phx-change="tune" phx-submit="save_calibration">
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
            <div class="field-row">
              <.input
                field={@print_form[:cell_size_in]}
                type="number"
                label="Taille d'une case (po)"
                step="0.05"
                min="0.25"
                max="4"
                hint="1 pouce = 2,54 cm (standard)"
              />
              <.input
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
            <p>
              <strong>{length(@plan.tiles)} page(s)</strong>
              — {@plan.cols} × {@plan.rows} tuiles de {elem(@plan.cells_per_tile, 0)} × {elem(
                @plan.cells_per_tile,
                1
              )} cases max.
            </p>
            <p class="muted">
              Carte entière : {@plan.cells_x} × {@plan.cells_y} cases,
              soit {num(@plan.image_width_in, 1)} × {num(@plan.image_height_in, 1)} po
              ({cm(@plan.image_width_in)} × {cm(@plan.image_height_in)} cm).
            </p>
            <p class="hint" id="print-resolution">
              Résolution à l'impression : <strong>{@ppi} ppp</strong>
              <span :if={@ppi < 100} class="field-error">
                — faible, le rendu sera flou. Utilisez si possible une version haute définition de la carte (150 ppp ou plus, soit {round(
                  150 * @map.cell_size_in
                )} px par case).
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

        <section class="panel-block">
          <.button class="btn-danger" phx-click="delete" data-confirm="Supprimer cette carte ?">
            Supprimer la carte
          </.button>
        </section>
      </aside>
    </div>
    """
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
