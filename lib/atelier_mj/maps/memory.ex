defmodule AtelierMj.Maps.Memory do
  @moduledoc """
  Réglages d'un plan gardés d'un import à l'autre : calibrage, grille redressée,
  image nettoyée ou agrandie, lignes et colonnes écartées, impression.

  Ils sont rangés sur le disque (`plans-memo/`, hors de la base) sous
  l'empreinte de l'image d'origine : le même plan réimporté les retrouve.
  """
  require Logger

  alias AtelierMj.{Maps, Repo, Storage}
  alias AtelierMj.Maps.DungeonMap

  @fields ~w(width_px height_px cell_w_px cell_h_px offset_x offset_y calibration_source
             cell_size_in paper orientation margin_in full_page excluded_tiles gridless
             board_skip_cols board_skip_rows rotation_deg original_width_px original_height_px)a
  @images [
    image_path: :content_type,
    original_image_path: :original_content_type,
    upscaled_from_path: :upscaled_from_content_type
  ]

  @doc "Garde les réglages d'un plan calibré ou sans grille ; sans effet sinon."
  def save(%DungeonMap{} = map) do
    with true <- DungeonMap.printable?(map),
         {:ok, dir} <- dir(map) do
      File.mkdir_p!(dir)

      images =
        for {field, type} <- @images, rel = Map.get(map, field), into: %{} do
          name = "#{field}#{Path.extname(rel)}"
          {:ok, src} = Storage.absolute_path(rel)
          File.cp!(src, Path.join(dir, name))
          {field, %{file: name, type: Map.get(map, type)}}
        end

      memo = %{settings: Map.take(map, @fields), images: images}
      File.write!(Path.join(dir, "memo.json"), Jason.encode!(memo))
      :ok
    else
      _ -> :none
    end
  rescue
    e ->
      Logger.warning("Réglages du plan non gardés : #{Exception.message(e)}")
      :none
  end

  @doc "Garde les réglages de tous les plans de l'utilisateur."
  def save_all(user), do: user |> Maps.list_maps() |> Enum.each(&save/1)

  @doc """
  Remet les réglages gardés pour ce plan, fraîchement importé. `{:ok, map}`, ou
  `:none` si ce plan n'a jamais été réglé.
  """
  def restore(%DungeonMap{} = map) do
    with {:ok, dir} <- dir(map),
         {:ok, json} <- File.read(Path.join(dir, "memo.json")),
         {:ok, %{"settings" => settings, "images" => images}} <- Jason.decode(json) do
      angle = settings["rotation_deg"] || 0.0

      # Plan redressé : ses points d'intérêt, placés par l'import, tournent avec lui.
      map =
        if angle != 0 and (map.rotation_deg || 0.0) == 0 do
          file = images["image_path"]["file"]
          {:ok, map} = Maps.save_straightened_image(map, Path.join(dir, file), angle)
          map
        else
          map
        end

      old = for {field, _} <- @images, rel = Map.get(map, field), do: rel

      files =
        for {field, type} <- @images, reduce: %{} do
          acc ->
            case images[to_string(field)] do
              %{"file" => file, "type" => content_type} ->
                {:ok, rel, _} = Storage.store_image(Path.join(dir, file), map.user_id, :maps)
                Map.merge(acc, %{field => rel, type => content_type})

              _ ->
                Map.merge(acc, %{field => nil, type => nil})
            end
        end

      settings =
        Map.new(@fields, &{&1, settings[to_string(&1)]}) |> Map.reject(&is_nil(elem(&1, 1)))

      {:ok, updated} =
        map |> Ecto.Changeset.change(cast_floats(Map.merge(settings, files))) |> Repo.update()

      Enum.each(old, &Storage.delete/1)
      Logger.info("Réglages du plan retrouvés « #{map.name} »", event: :map_restored)
      {:ok, updated}
    else
      _ -> :none
    end
  rescue
    e ->
      Logger.warning("Réglages du plan illisibles : #{Exception.message(e)}")
      :none
  end

  # JSON rend « 90 » pour 90.0.
  defp cast_floats(attrs) do
    Map.new(attrs, fn {k, v} ->
      if DungeonMap.__schema__(:type, k) == :float and is_integer(v),
        do: {k, v * 1.0},
        else: {k, v}
    end)
  end

  # Dossier du plan : empreinte de son image telle qu'elle a été importée.
  defp dir(map) do
    with {:ok, path} <-
           Storage.absolute_path(
             map.original_image_path || map.upscaled_from_path || map.image_path
           ),
         {:ok, bytes} <- File.read(path) do
      hash = :crypto.hash(:sha256, bytes) |> Base.encode16(case: :lower) |> binary_part(0, 32)
      {:ok, Path.join([Storage.root(), "plans-memo", to_string(map.user_id), hash])}
    end
  end
end
