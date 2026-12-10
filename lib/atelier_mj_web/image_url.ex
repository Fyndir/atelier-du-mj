defmodule AtelierMjWeb.ImageURL do
  @moduledoc """
  URL des images envoyées. Le paramètre `v` dérive du chemin du fichier stocké
  (nouveau nom à chaque nouvelle image) : le navigateur ne garde jamais une
  ancienne image en cache.
  """

  @doc "Image d'un jeton : `:front` (recto) ou `:back` (verso, ou recto s'il n'y en a pas)."
  def token_src(token, side \\ :front)

  def token_src(%{id: id, back_image_path: back}, :back) when is_binary(back),
    do: "/files/tokens/#{id}/back?v=#{version(back)}"

  def token_src(%{id: id, image_path: path}, _side), do: "/files/tokens/#{id}?v=#{version(path)}"

  @doc "Style du cadrage de l'image d'un jeton (recto, ou verso sans image propre)."
  def token_style(token, side \\ :front)
  def token_style(%{back_image_path: back}, :back) when is_binary(back), do: nil
  def token_style(%{crop: crop}, _side), do: AtelierMj.Tokens.Framing.style(crop)
  def token_style(_, _), do: nil

  @doc "Cadrage du jeton suivi d'autres déclarations CSS (taille, position), en un seul attribut style."
  def token_style(token, side, extra) do
    [token_style(token, side), extra] |> Enum.reject(&is_nil/1) |> Enum.join("; ")
  end

  @doc """
  Position de l'illustration recadrée d'une carte : son point focal reste
  visible, au centre autant que possible.
  """
  def focus_style(%{image_fit: fit, image_focus: %{"x" => x, "y" => y} = focus})
      when fit != "contain" do
    pos = "#{Float.round(x * 100.0, 2)}% #{Float.round(y * 100.0, 2)}%"

    case focus["zoom"] do
      z when is_number(z) and z > 1 ->
        "object-position: #{pos}; transform: scale(#{z}); transform-origin: #{pos}"

      _ ->
        "object-position: #{pos}"
    end
  end

  def focus_style(_), do: nil

  def card_image_src(%{id: id, image_path: path}) when is_binary(path),
    do: "/files/cards/#{id}?v=#{version(path)}"

  def card_image_src(_), do: nil

  def map_src(%{id: id, image_path: path}), do: "/files/maps/#{id}?v=#{version(path)}"

  defp version(path), do: path |> :erlang.phash2() |> Integer.to_string(36)
end
