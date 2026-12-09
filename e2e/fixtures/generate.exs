# Génère les images utilisées par les tests de bout en bout.
#
#   elixir e2e/fixtures/generate.exs
#
# - grid-map.png    : carte de donjon avec grille de 70 px (décalée de 23 / 41 px)
# - no-grid-map.png : illustration sans grille (calibrage manuel)
# - token-*.png     : visuels de jetons

defmodule Fixture do
  def png(w, h, fun) do
    raw =
      for y <- 0..(h - 1), into: <<>> do
        row = for x <- 0..(w - 1), into: <<>>, do: <<clamp(fun.(x, y))>>
        <<0, row::binary>>
      end

    <<0x89, "PNG", 0x0D, 0x0A, 0x1A, 0x0A>> <>
      chunk("IHDR", <<w::32, h::32, 8, 0, 0, 0, 0>>) <>
      chunk("IDAT", :zlib.compress(raw)) <> chunk("IEND", <<>>)
  end

  defp chunk(type, data), do: <<byte_size(data)::32, type::binary, data::binary, :erlang.crc32(type <> data)::32>>
  defp clamp(v), do: v |> round() |> max(0) |> min(255)

  # Bruit pseudo-aléatoire déterministe.
  def noise(x, y), do: :erlang.phash2({x, y}, 23) - 11
end

dir = Path.dirname(__ENV__.file)

# Salles (rectangles en cases) dessinées en sombre sur un fond clair.
rooms = [{1, 1, 6, 4}, {9, 2, 5, 6}, {2, 7, 4, 5}, {7, 10, 9, 3}]
cell = 70
{ox, oy} = {23, 41}

in_room? = fn x, y ->
  Enum.any?(rooms, fn {cx, cy, cw, ch} ->
    x >= ox + cx * cell and x < ox + (cx + cw) * cell and y >= oy + cy * cell and y < oy + (cy + ch) * cell
  end)
end

grid =
  Fixture.png(1260, 980, fn x, y ->
    on_line = rem(x - ox + 10 * cell, cell) in [0, 1] or rem(y - oy + 10 * cell, cell) in [0, 1]

    cond do
      on_line -> 70
      in_room?.(x, y) -> 225 + Fixture.noise(x, y)
      true -> 120 + Fixture.noise(x, y) * 2
    end
  end)

File.write!(Path.join(dir, "grid-map.png"), grid)

no_grid =
  Fixture.png(900, 700, fn x, y ->
    d = :math.sqrt(:math.pow(x - 450, 2) + :math.pow(y - 350, 2))
    blob = if :math.sin(x / 37) * :math.cos(y / 53) > 0.6, do: -60, else: 0
    180 - d / 6 + blob + Fixture.noise(x, y)
  end)

File.write!(Path.join(dir, "no-grid-map.png"), no_grid)

for {name, shade} <- [{"goblin", 90}, {"dragon", 160}] do
  token =
    Fixture.png(128, 128, fn x, y ->
      if :math.sqrt(:math.pow(x - 64, 2) + :math.pow(y - 64, 2)) < 50, do: shade, else: 240
    end)

  File.write!(Path.join(dir, "token-#{name}.png"), token)
end

IO.puts("Images générées dans #{dir}")
