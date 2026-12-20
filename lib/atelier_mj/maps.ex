defmodule AtelierMj.Maps do
  @moduledoc "Cartes de donjon d'un utilisateur."
  import Ecto.Query
  require Logger

  alias AtelierMj.{Repo, Storage, Upscaler}
  alias AtelierMj.Maps.DungeonMap
  alias AtelierMj.Printing.{Paper, Tiler}

  def list_maps(user) do
    Repo.all(
      from m in DungeonMap,
        where: m.user_id == ^user.id,
        order_by: [desc: m.updated_at, desc: m.id]
    )
  end

  @doc "Carte de l'utilisateur, ou `nil` si elle n'existe pas ou appartient à un autre."
  def get_map(user, id), do: Repo.get_by(DungeonMap, id: id, user_id: user.id)

  @doc "Enregistre une image envoyée comme nouvelle carte."
  def create_map_from_upload(user, tmp_path, original_name, opts \\ []) do
    with {:ok, rel, info} <- Storage.store_image(tmp_path, user.id, :maps) do
      attrs = %{
        name: default_name(original_name),
        image_path: rel,
        content_type: info.content_type,
        width_px: info.width,
        height_px: info.height,
        clean_requested: Keyword.get(opts, :clean, false)
      }

      case %DungeonMap{user_id: user.id} |> DungeonMap.create_changeset(attrs) |> Repo.insert() do
        {:ok, map} ->
          Logger.info("Carte importée « #{map.name} » #{info.width}×#{info.height}px",
            event: :map_uploaded,
            map_id: map.id
          )

          {:ok, map}

        error ->
          Storage.delete(rel)
          error
      end
    end
  end

  def calibrate(%DungeonMap{} = map, attrs) do
    with {:ok, map} <- map |> DungeonMap.calibration_changeset(attrs) |> Repo.update() do
      Logger.info(
        "Calibrage #{map.calibration_source} : case #{Float.round(map.cell_w_px, 2)}×#{Float.round(map.cell_h_px, 2)}px",
        event: :map_calibrated,
        map_id: map.id
      )

      {:ok, map}
    end
  end

  def change_print_settings(map, attrs \\ %{}), do: DungeonMap.print_changeset(map, attrs)

  def update_print_settings(map, attrs) do
    map |> DungeonMap.print_changeset(attrs) |> Repo.update()
  end

  # --- Plateau commandé chez l'imprimeur ----------------------------------------

  @doc """
  Plateau commandé : la grille calibrée découpée en colonnes et en lignes de
  cases (bandes partielles des bords comprises), celles écartées par
  l'utilisateur, et la taille du plateau qui reste, en pouces.

  `cols` / `rows` : `[%{i: numéro, pos: début px, size: largeur px, kept: bool}]`.
  Nil pour une map non calibrée.
  """
  def board(%DungeonMap{cell_w_px: cw, cell_h_px: ch, gridless: false} = map)
      when is_number(cw) and is_number(ch) do
    cols = strips(map.width_px, cw, map.offset_x, map.board_skip_cols || [])
    rows = strips(map.height_px, ch, map.offset_y, map.board_skip_rows || [])
    kept = fn strips -> strips |> Enum.filter(& &1.kept) |> Enum.map(& &1.size) |> Enum.sum() end

    %{
      cols: cols,
      rows: rows,
      cells_x: Enum.count(cols, & &1.kept),
      cells_y: Enum.count(rows, & &1.kept),
      width_in: kept.(cols) / cw * map.cell_size_in,
      height_in: kept.(rows) / ch * map.cell_size_in,
      trimmed?: Enum.any?(cols ++ rows, &(not &1.kept))
    }
  end

  def board(_), do: nil

  # Bandes d'une case de large ; une bande de bord de moins d'1/5 de case
  # rejoint sa voisine.
  defp strips(size, cell, offset, skip) do
    start = offset - Float.floor(offset / cell) * cell

    inner =
      start
      |> Stream.iterate(&(&1 + cell))
      |> Enum.take_while(&(&1 < size))
      |> Enum.reject(&(&1 < 0.2 * cell or size - &1 < 0.2 * cell))

    ([0.0 | inner] ++ [size * 1.0])
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.with_index()
    |> Enum.map(fn {[a, b], i} -> %{i: i, pos: a, size: b - a, kept: i not in skip} end)
  end

  @doc """
  Morceaux de l'image qui composent le plateau, recollés sans les colonnes
  et lignes écartées : `[%{src_x, src_y, w, h, dst_x, dst_y}]` en pixels de
  l'image.
  """
  def board_blocks(%{cols: cols, rows: rows}) do
    for r <- runs(rows), c <- runs(cols) do
      %{src_x: c.src, src_y: r.src, w: c.size, h: r.size, dst_x: c.dst, dst_y: r.dst}
    end
  end

  # Suites de bandes gardées contiguës, et leur place une fois recollées.
  defp runs(strips) do
    strips
    |> Enum.chunk_by(& &1.kept)
    |> Enum.filter(&hd(&1).kept)
    |> Enum.map_reduce(0.0, fn run, dst ->
      size = run |> Enum.map(& &1.size) |> Enum.sum()
      {%{src: hd(run).pos, size: size, dst: dst}, dst + size}
    end)
    |> elem(0)
  end

  @doc """
  Écarte ou reprend une colonne (`:col`) ou une ligne (`:row`) du plateau
  commandé. Il reste toujours au moins une colonne et une ligne.
  """
  def toggle_board_strip(%DungeonMap{} = map, axis, i) when axis in [:col, :row] do
    board = board(map)
    strips = if axis == :col, do: board.cols, else: board.rows
    skip = if axis == :col, do: map.board_skip_cols, else: map.board_skip_rows

    cond do
      not Enum.any?(strips, &(&1.i == i)) ->
        {:error, :unknown}

      i in skip ->
        update_board(map, axis, List.delete(skip, i))

      Enum.count(strips, & &1.kept) <= 1 ->
        {:error, :last}

      true ->
        update_board(map, axis, [i | skip])
    end
  end

  defp update_board(map, :col, skip),
    do: map |> DungeonMap.board_changeset(skip, map.board_skip_rows) |> Repo.update()

  defp update_board(map, :row, skip),
    do: map |> DungeonMap.board_changeset(map.board_skip_cols, skip) |> Repo.update()

  @doc "Plateau entier : toutes les colonnes et lignes reprises."
  def reset_board(%DungeonMap{} = map),
    do: map |> DungeonMap.board_changeset([], []) |> Repo.update()

  @doc "Coche ou décoche une tuile (décochée : pas imprimée par défaut)."
  def toggle_tile(%DungeonMap{} = map, label) do
    excluded =
      if label in map.excluded_tiles,
        do: List.delete(map.excluded_tiles, label),
        else: [label | map.excluded_tiles]

    map |> DungeonMap.tiles_changeset(excluded) |> Repo.update()
  end

  @doc "Coche toutes les tuiles (`[]`) ou n'en garde aucune (toutes les étiquettes)."
  def set_excluded_tiles(%DungeonMap{} = map, labels),
    do: map |> DungeonMap.tiles_changeset(labels) |> Repo.update()

  @doc "Tuiles imprimées par défaut : toutes sauf celles décochées au calibrage."
  def default_tiles(%DungeonMap{excluded_tiles: excluded}, plan),
    do: for(t <- plan.tiles, t.label not in (excluded || []), do: t.label)

  @doc """
  Remplace l'image par sa version sans textes. L'image d'origine est conservée
  (une seule fois : un second nettoyage remplace la version nettoyée). L'image
  nettoyée doit avoir les mêmes dimensions, pour garder le calibrage.
  """
  def save_cleaned_image(%DungeonMap{} = map, tmp_path) do
    with {:ok, rel, info} <- Storage.store_image(tmp_path, map.user_id, :maps),
         :ok <- same_size(map, info, rel) do
      attrs =
        if DungeonMap.cleaned?(map) do
          Storage.delete(map.image_path)
          %{image_path: rel, content_type: info.content_type}
        else
          %{
            image_path: rel,
            content_type: info.content_type,
            original_image_path: map.image_path,
            original_content_type: map.content_type
          }
        end

      with {:ok, map} <-
             map
             |> DungeonMap.image_changeset(Map.put(attrs, :clean_requested, false))
             |> Repo.update() do
        Logger.info("Textes effacés sur « #{map.name} »", event: :map_cleaned, map_id: map.id)
        {:ok, map}
      end
    end
  end

  # --- Redressement (grille inclinée) ------------------------------------------------------

  @no_calibration %{
    cell_w_px: nil,
    cell_h_px: nil,
    offset_x: 0.0,
    offset_y: 0.0,
    calibration_source: nil
  }

  @doc """
  Remplace l'image par sa version redressée de `angle` degrés (sens horaire),
  sur un canevas agrandi (rien n'est coupé). L'image d'origine reste
  disponible ; le calibrage est à refaire ; points d'intérêt et jetons posés
  sur le plan suivent la rotation.
  """
  def save_straightened_image(%DungeonMap{} = map, tmp_path, angle) when is_number(angle) do
    if DungeonMap.upscaled?(map) do
      {:error, :upscaled}
    else
      with {:ok, rel, info} <- Storage.store_image(tmp_path, map.user_id, :maps) do
        # Image intermédiaire (déjà nettoyée ou redressée) : l'originale est gardée.
        original =
          if DungeonMap.cleaned?(map) do
            %{}
          else
            %{original_image_path: map.image_path, original_content_type: map.content_type}
          end

        attrs =
          Map.merge(original, %{
            image_path: rel,
            content_type: info.content_type,
            width_px: info.width,
            height_px: info.height,
            original_width_px: map.original_width_px || map.width_px,
            original_height_px: map.original_height_px || map.height_px,
            rotation_deg: normalize_angle((map.rotation_deg || 0.0) + angle)
          })
          |> Map.merge(@no_calibration)

        result =
          Repo.transaction(fn ->
            updated = map |> DungeonMap.straighten_changeset(attrs) |> Repo.update!()
            move_positions(map, {map.width_px, map.height_px}, {info.width, info.height}, angle)
            updated
          end)

        case result do
          {:ok, updated} ->
            if DungeonMap.cleaned?(map), do: Storage.delete(map.image_path)

            Logger.info("Image redressée de #{Float.round(angle * 1.0, 2)}° : « #{map.name} »",
              event: :map_straightened,
              map_id: map.id
            )

            {:ok, updated}

          error ->
            Storage.delete(rel)
            error
        end
      end
    end
  end

  @doc """
  Taille (px) de l'image redressée de `angle` degrés de plus. Une image déjà
  tournée l'est sur un canevas agrandi : la tourner encore l'agrandirait à
  chaque fois (et le plan rétrécirait dedans). Le canevas est donc celui de
  l'image d'origine tournée de l'angle total, centré ; `nil` pour une image
  jamais tournée (canevas qui la contient entière).
  """
  def straighten_target(%DungeonMap{original_width_px: ow, original_height_px: oh} = map, angle)
      when is_integer(ow) and is_integer(oh) do
    t = normalize_angle((map.rotation_deg || 0.0) + angle) * :math.pi() / 180
    {c, s} = {abs(:math.cos(t)), abs(:math.sin(t))}
    {round(ow * c + oh * s), round(ow * s + oh * c)}
  end

  def straighten_target(_map, _angle), do: nil

  # Angle ramené dans ]-180, 180].
  defp normalize_angle(a) do
    a = :math.fmod(a * 1.0, 360.0)

    cond do
      a > 180 -> a - 360
      a <= -180 -> a + 360
      true -> a
    end
  end

  # Positions (en fractions du plan) des points d'intérêt et des jetons des
  # étages qui utilisent cette carte : tournées de `angle` degrés autour du
  # centre, de l'image {w, h} vers l'image {w2, h2}.
  defp move_positions(map, {w, h}, {w2, h2}, angle) do
    t = angle * :math.pi() / 180
    {c, s} = {:math.cos(t), :math.sin(t)}

    move = fn x, y ->
      {px, py} = {x * w - w / 2, y * h - h / 2}

      {clamp01((c * px - s * py + w2 / 2) / w2), clamp01((s * px + c * py + h2 / 2) / h2)}
    end

    levels = from(l in AtelierMj.Dungeons.Level, where: l.map_id == ^map.id, select: l.id)

    for e <-
          Repo.all(
            from e in AtelierMj.Dungeons.Event,
              where: e.level_id in subquery(levels) and not is_nil(e.x) and not is_nil(e.y)
          ) do
      {x, y} = move.(e.x, e.y)
      Repo.update!(AtelierMj.Dungeons.Event.position_changeset(e, x, y))
    end

    for p <- Repo.all(from p in AtelierMj.Dungeons.Piece, where: p.level_id in subquery(levels)) do
      {x, y} = move.(p.x, p.y)
      Repo.update!(Ecto.Changeset.change(p, x: x, y: y))
    end

    # Points d'intérêt d'autres étages qui figurent aussi sur ce plan.
    for p <-
          Repo.all(
            from p in AtelierMj.Dungeons.EventPlacement,
              where: p.level_id in subquery(levels) and not is_nil(p.x) and not is_nil(p.y)
          ) do
      {x, y} = move.(p.x, p.y)
      Repo.update!(Ecto.Changeset.change(p, x: x, y: y))
    end

    :ok
  end

  defp clamp01(v), do: v |> max(0.0) |> min(1.0)

  @doc "Revient à l'image d'origine (avant effacement des textes)."
  def restore_original(%DungeonMap{original_image_path: nil} = map), do: {:ok, map}

  # Agrandie après nettoyage : on revient d'abord à l'image nettoyée, à sa taille.
  def restore_original(%DungeonMap{upscaled_from_path: p} = map) when is_binary(p) do
    with {:ok, map} <- undo_upscale(map), do: restore_original(map)
  end

  # Redressée : retour à l'image d'origine, à sa taille ; positions remises.
  def restore_original(%DungeonMap{original_width_px: ow0} = map) when is_integer(ow0) do
    deg = map.rotation_deg || 0.0
    {ow, oh} = {map.original_width_px, map.original_height_px}

    attrs =
      Map.merge(@no_calibration, %{
        image_path: map.original_image_path,
        content_type: map.original_content_type,
        original_image_path: nil,
        original_content_type: nil,
        original_width_px: nil,
        original_height_px: nil,
        width_px: ow,
        height_px: oh,
        rotation_deg: 0.0
      })

    result =
      Repo.transaction(fn ->
        updated = map |> DungeonMap.straighten_changeset(attrs) |> Repo.update!()
        move_positions(map, {map.width_px, map.height_px}, {ow, oh}, -deg)
        updated
      end)

    with {:ok, updated} <- result do
      Storage.delete(map.image_path)

      Logger.info("Image d'origine restaurée pour « #{map.name} »",
        event: :map_restored,
        map_id: map.id
      )

      {:ok, updated}
    end
  end

  def restore_original(%DungeonMap{} = map) do
    cleaned = map.image_path

    with {:ok, map} <-
           map
           |> DungeonMap.image_changeset(%{
             image_path: map.original_image_path,
             content_type: map.original_content_type,
             original_image_path: nil,
             original_content_type: nil
           })
           |> Repo.update() do
      Storage.delete(cleaned)

      Logger.info("Image d'origine restaurée pour « #{map.name} »",
        event: :map_restored,
        map_id: map.id
      )

      {:ok, map}
    end
  end

  defp same_size(map, info, rel) do
    if {info.width, info.height} == {map.width_px, map.height_px} do
      :ok
    else
      Storage.delete(rel)
      {:error, :size_mismatch}
    end
  end

  # --- Agrandissement par IA ---------------------------------------------------------------

  def topic(%DungeonMap{id: id}), do: "map:#{id}"

  @doc """
  Agrandit l'image ×4 par IA, en tâche de fond. L'image d'avant est gardée pour
  revenir en arrière ; le calibrage suit (les points d'intérêt et les jetons sont
  en fractions du plan et ne bougent pas). Prévient par PubSub (`{:map, map}`).
  """
  def upscale(%DungeonMap{} = map) do
    cond do
      DungeonMap.upscaled?(map) -> {:error, :already}
      map.upscale_status == "running" -> {:error, :running}
      max(map.width_px, map.height_px) > Upscaler.max_side() -> {:error, :too_large}
      not Upscaler.available?() -> {:error, :unavailable}
      true -> start_upscale(map)
    end
  end

  defp start_upscale(map) do
    {:ok, map} =
      map |> DungeonMap.upscale_changeset(%{upscale_status: "running"}) |> Repo.update()

    run(fn -> do_upscale(map) end)
    {:ok, map}
  end

  defp do_upscale(map) do
    {:ok, src} = Storage.absolute_path(map.image_path)

    dest =
      Path.join(System.tmp_dir!(), "upscale-#{map.id}-#{System.unique_integer([:positive])}.jpg")

    started = System.monotonic_time(:second)

    result =
      with :ok <- Upscaler.upscale(src, dest),
           {:ok, rel, info} <- Storage.store_image(dest, map.user_id, :maps) do
        fx = info.width / map.width_px
        fy = info.height / map.height_px

        map
        |> DungeonMap.upscale_changeset(
          %{
            image_path: rel,
            content_type: info.content_type,
            upscaled_from_path: map.image_path,
            upscaled_from_content_type: map.content_type,
            upscale_status: nil,
            width_px: info.width,
            height_px: info.height
          }
          |> Map.merge(scaled_calibration(map, fx, fy))
        )
        |> Repo.update()
      end

    File.rm(dest)

    map =
      case result do
        {:ok, map} ->
          Logger.info(
            "Image agrandie par IA « #{map.name} » : #{map.width_px}×#{map.height_px}px en #{System.monotonic_time(:second) - started} s",
            event: :map_upscaled,
            map_id: map.id
          )

          map

        error ->
          Logger.error("Agrandissement impossible pour « #{map.name} » : #{inspect(error)}",
            event: :map_upscale_failed,
            map_id: map.id
          )

          {:ok, map} =
            map |> DungeonMap.upscale_changeset(%{upscale_status: "failed"}) |> Repo.update()

          map
      end

    Phoenix.PubSub.broadcast(AtelierMj.PubSub, topic(map), {:map, map})
    map
  end

  @doc "Revient à l'image d'avant l'agrandissement."
  def undo_upscale(%DungeonMap{upscaled_from_path: nil} = map), do: {:ok, map}

  def undo_upscale(%DungeonMap{} = map) do
    {:ok, path} = Storage.absolute_path(map.upscaled_from_path)

    with {:ok, info} <- AtelierMj.ImageInfo.read(path),
         {:ok, updated} <-
           map
           |> DungeonMap.upscale_changeset(
             %{
               image_path: map.upscaled_from_path,
               content_type: map.upscaled_from_content_type,
               upscaled_from_path: nil,
               upscaled_from_content_type: nil,
               upscale_status: nil,
               width_px: info.width,
               height_px: info.height
             }
             |> Map.merge(
               scaled_calibration(map, info.width / map.width_px, info.height / map.height_px)
             )
           )
           |> Repo.update() do
      Storage.delete(map.image_path)
      {:ok, updated}
    end
  end

  @doc "Au démarrage : un agrandissement interrompu par un redémarrage est marqué en échec."
  def reset_interrupted_upscales do
    from(m in DungeonMap, where: m.upscale_status == "running")
    |> Repo.update_all(set: [upscale_status: "failed"])
  end

  defp scaled_calibration(map, fx, fy) do
    %{
      cell_w_px: map.cell_w_px && map.cell_w_px * fx,
      cell_h_px: map.cell_h_px && map.cell_h_px * fy,
      offset_x: (map.offset_x || 0.0) * fx,
      offset_y: (map.offset_y || 0.0) * fy
    }
  end

  defp run(fun) do
    if Application.get_env(:atelier_mj, :sync_jobs),
      do: fun.(),
      else: Task.Supervisor.start_child(AtelierMj.TaskSupervisor, fun)
  end

  def delete_map(%DungeonMap{} = map) do
    # Réimporté, ce plan retrouvera son calibrage.
    AtelierMj.Maps.Memory.save(map)

    with {:ok, map} <- Repo.delete(map) do
      Storage.delete(map.image_path)
      if map.original_image_path, do: Storage.delete(map.original_image_path)
      if map.upscaled_from_path, do: Storage.delete(map.upscaled_from_path)
      Logger.info("Carte supprimée « #{map.name} »", event: :map_deleted, map_id: map.id)
      {:ok, map}
    end
  end

  @doc "Plan de découpe en tuiles pour la carte (voir `AtelierMj.Printing.Tiler`)."
  def tile_plan(%DungeonMap{} = map), do: map |> for_print() |> Map.from_struct() |> Tiler.plan()

  def page_counts(%DungeonMap{} = map),
    do: map |> for_print() |> Map.from_struct() |> Tiler.page_counts()

  @doc """
  Map telle qu'imprimée. Sans grille, une « case » vaut un pixel, à l'échelle
  qui fait tenir l'image entière dans la zone imprimable : une seule tuile.
  """
  def for_print(%DungeonMap{gridless: true} = map) do
    margin = if map.full_page, do: 0.0, else: map.margin_in
    {pw, ph} = Paper.printable_area(map.paper, map.orientation, margin)
    scale = min(pw / map.width_px, ph / map.height_px)

    %{map | cell_w_px: 1.0, cell_h_px: 1.0, offset_x: 0.0, offset_y: 0.0, cell_size_in: scale}
  end

  def for_print(map), do: map

  @doc "Renomme une map (carte d'ensemble nommée d'après le livre, par exemple)."
  def rename(%DungeonMap{} = map, name) do
    map |> DungeonMap.rename_changeset(name) |> Repo.update()
  end

  @doc "Marque une map comme sans grille (ou avec)."
  def set_gridless(%DungeonMap{} = map, gridless) when is_boolean(gridless) do
    with {:ok, map} <- map |> DungeonMap.gridless_changeset(gridless) |> Repo.update() do
      Logger.info("Map « #{map.name} » : #{if gridless, do: "sans grille", else: "avec grille"}",
        event: :map_gridless,
        map_id: map.id
      )

      {:ok, map}
    end
  end

  defp default_name(nil), do: "Carte sans nom"

  defp default_name(name) do
    case name |> Path.rootname() |> String.trim() do
      "" -> "Carte sans nom"
      n -> String.slice(n, 0, 120)
    end
  end
end
