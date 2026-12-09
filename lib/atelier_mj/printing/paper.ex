defmodule AtelierMj.Printing.Paper do
  @moduledoc """
  Formats de papier standard, exprimés en pouces (portrait).
  """

  @formats %{
    "a5" => %{label: "A5 (148 × 210 mm)", width: 5.827, height: 8.268},
    "a4" => %{label: "A4 (210 × 297 mm)", width: 8.268, height: 11.693},
    "a3" => %{label: "A3 (297 × 420 mm)", width: 11.693, height: 16.535},
    "a2" => %{label: "A2 (420 × 594 mm)", width: 16.535, height: 23.386},
    "letter" => %{label: "US Letter (8,5 × 11 in)", width: 8.5, height: 11.0},
    "legal" => %{label: "US Legal (8,5 × 14 in)", width: 8.5, height: 14.0},
    "tabloid" => %{label: "Tabloid (11 × 17 in)", width: 11.0, height: 17.0}
  }

  @order ~w(a5 a4 a3 a2 letter legal tabloid)

  def keys, do: @order
  def orientations, do: ~w(portrait landscape)

  @doc "Options pour un `<select>`."
  def options, do: Enum.map(@order, &{@formats[&1].label, &1})

  def orientation_options, do: [{"Portrait", "portrait"}, {"Paysage", "landscape"}]

  @doc "Dimensions `{largeur, hauteur}` en pouces, orientation appliquée."
  def dimensions(key, orientation \\ "portrait") do
    %{width: w, height: h} = Map.fetch!(@formats, key)
    if orientation == "landscape", do: {h, w}, else: {w, h}
  end

  def label(key), do: @formats[key][:label] || key

  @doc "Zone imprimable `{largeur, hauteur}` une fois les marges retirées."
  def printable_area(key, orientation, margin_in) do
    {w, h} = dimensions(key, orientation)
    {max(w - 2 * margin_in, 0.0), max(h - 2 * margin_in, 0.0)}
  end
end
