defmodule AtelierMj.TestPNG do
  @moduledoc """
  Petit encodeur PNG (niveaux de gris) pour fabriquer des images de test :
  une « carte » avec une grille régulière ou une image unie.
  """

  @doc "Image `w`×`h` avec des lignes de grille sombres tous les `cell` pixels."
  def grid(w, h, cell, offset \\ 0) do
    encode(w, h, fn x, y ->
      if rem(x - offset + cell * 100, cell) in [0, 1] or
           rem(y - offset + cell * 100, cell) in [0, 1],
         do: 40,
         else: 220
    end)
  end

  def solid(w, h, value \\ 180), do: encode(w, h, fn _, _ -> value end)

  def write!(path, bin) do
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, bin)
    path
  end

  def encode(w, h, fun) do
    raw =
      for y <- 0..(h - 1), into: <<>> do
        row = for x <- 0..(w - 1), into: <<>>, do: <<fun.(x, y)>>
        <<0, row::binary>>
      end

    ihdr = <<w::32, h::32, 8, 0, 0, 0, 0>>

    <<0x89, "PNG", 0x0D, 0x0A, 0x1A, 0x0A>> <>
      chunk("IHDR", ihdr) <> chunk("IDAT", :zlib.compress(raw)) <> chunk("IEND", <<>>)
  end

  defp chunk(type, data) do
    <<byte_size(data)::32, type::binary, data::binary, :erlang.crc32(type <> data)::32>>
  end
end
