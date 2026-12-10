defmodule AtelierMj.Maps do
  @moduledoc "Cartes de donjon d'un utilisateur."
  import Ecto.Query
  require Logger

  alias AtelierMj.{Repo, Storage}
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

  @doc "Revient à l'image d'origine (avant effacement des textes)."
  def restore_original(%DungeonMap{original_image_path: nil} = map), do: {:ok, map}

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

  def delete_map(%DungeonMap{} = map) do
    with {:ok, map} <- Repo.delete(map) do
      Storage.delete(map.image_path)
      if map.original_image_path, do: Storage.delete(map.original_image_path)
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
    {pw, ph} = Paper.printable_area(map.paper, map.orientation, map.margin_in)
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
