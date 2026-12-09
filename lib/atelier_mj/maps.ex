defmodule AtelierMj.Maps do
  @moduledoc "Cartes de donjon d'un utilisateur."
  import Ecto.Query
  require Logger

  alias AtelierMj.{Repo, Storage}
  alias AtelierMj.Maps.DungeonMap
  alias AtelierMj.Printing.Tiler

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
  def create_map_from_upload(user, tmp_path, original_name) do
    with {:ok, rel, info} <- Storage.store_image(tmp_path, user.id, :maps) do
      attrs = %{
        name: default_name(original_name),
        image_path: rel,
        content_type: info.content_type,
        width_px: info.width,
        height_px: info.height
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

  def delete_map(%DungeonMap{} = map) do
    with {:ok, map} <- Repo.delete(map) do
      Storage.delete(map.image_path)
      Logger.info("Carte supprimée « #{map.name} »", event: :map_deleted, map_id: map.id)
      {:ok, map}
    end
  end

  @doc "Plan de découpe en tuiles pour la carte (voir `AtelierMj.Printing.Tiler`)."
  def tile_plan(%DungeonMap{} = map), do: Tiler.plan(Map.from_struct(map))

  def page_counts(%DungeonMap{} = map), do: Tiler.page_counts(Map.from_struct(map))

  defp default_name(nil), do: "Carte sans nom"

  defp default_name(name) do
    case name |> Path.rootname() |> String.trim() do
      "" -> "Carte sans nom"
      n -> String.slice(n, 0, 120)
    end
  end
end
