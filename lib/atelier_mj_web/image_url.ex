defmodule AtelierMjWeb.ImageURL do
  @moduledoc """
  URL des images envoyées. Le paramètre `v` change à chaque modification de
  l'enregistrement, pour que le navigateur ne garde pas une ancienne image en cache.
  """

  @doc "Image d'un jeton : `:front` (recto) ou `:back` (verso, ou recto s'il n'y en a pas)."
  def token_src(token, side \\ :front)

  def token_src(%{id: id, back_image_path: back} = token, :back) when is_binary(back),
    do: "/files/tokens/#{id}/back?v=#{version(token)}"

  def token_src(%{id: id} = token, _side), do: "/files/tokens/#{id}?v=#{version(token)}"

  def map_src(%{id: id} = map), do: "/files/maps/#{id}?v=#{version(map)}"

  defp version(%{updated_at: %DateTime{} = at}), do: DateTime.to_unix(at)
  defp version(_), do: 0
end
