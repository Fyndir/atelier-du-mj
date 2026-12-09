defmodule AtelierMjWeb.Format do
  @moduledoc "Petits utilitaires d'affichage."

  @doc "Nombre en pouces pour le CSS (`1.25in`)."
  def css_in(value), do: "#{fmt(value, 4)}in"

  @doc "Nombre lisible en français (virgule décimale)."
  def num(value, decimals \\ 2)
  def num(nil, _), do: "—"

  def num(value, decimals) do
    value |> fmt(decimals) |> String.replace(".", ",")
  end

  @doc "Pouces convertis en centimètres, pour information."
  def cm(inches), do: num(inches * 2.54, 1)

  defp fmt(value, decimals) when is_integer(value), do: fmt(value * 1.0, decimals)

  defp fmt(value, decimals) when is_float(value) do
    value
    |> Float.round(decimals)
    |> :erlang.float_to_binary([:compact, decimals: decimals])
    |> String.trim_trailing("0")
    |> String.trim_trailing(".")
  end
end
